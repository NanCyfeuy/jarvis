"""Cross-process end-to-end HTTP/SSE smoke verification for JARVIS backend.

Starts an isolated local OpenAI-compatible stub server and a real uvicorn
instance backed by a temporary SQLite database migrated with Alembic, then
verifies Auth/JWT rotation, keyless Ollama BYOK config, real HTTP SSE chat
streaming with tool execution, task Undo, Dashboard summary, and Audit logs.
"""

from __future__ import annotations

import json
import os
import secrets
import socket
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

import httpx
from cryptography.fernet import Fernet


class _StubLLMHandler(BaseHTTPRequestHandler):
    """Minimal OpenAI-compatible /v1/chat/completions stub for smoke verification."""

    def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
        return

    def _send_json(self, status_code: int, payload: dict[str, Any]) -> None:
        raw = json.dumps(payload).encode("utf-8")
        self.send_response(status_code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_POST(self) -> None:
        if self.path != "/v1/chat/completions":
            self._send_json(404, {"error": {"message": "Not found"}})
            return

        content_length = int(self.headers.get("Content-Length", "0"))
        body_raw = self.rfile.read(content_length) if content_length > 0 else b"{}"
        body = json.loads(body_raw.decode("utf-8"))
        messages = body.get("messages", [])
        has_tool_result = any(
            isinstance(msg, dict) and msg.get("role") == "tool" for msg in messages
        )

        if not has_tool_result:
            self._send_json(
                200,
                {
                    "id": "chatcmpl-smoke-1",
                    "object": "chat.completion",
                    "choices": [
                        {
                            "index": 0,
                            "message": {
                                "role": "assistant",
                                "content": "",
                                "tool_calls": [
                                    {
                                        "id": "call_smoke_1",
                                        "type": "function",
                                        "function": {
                                            "name": "create_task",
                                            "arguments": json.dumps(
                                                {
                                                    "title": "Smoke E2E task",
                                                    "priority": "high",
                                                }
                                            ),
                                        },
                                    }
                                ],
                            },
                            "finish_reason": "tool_calls",
                        }
                    ],
                    "usage": {"prompt_tokens": 12, "completion_tokens": 8},
                },
            )
            return

        self._send_json(
            200,
            {
                "id": "chatcmpl-smoke-2",
                "object": "chat.completion",
                "choices": [
                    {
                        "index": 0,
                        "message": {
                            "role": "assistant",
                            "content": "Created your smoke E2E task.",
                            "tool_calls": [],
                        },
                        "finish_reason": "stop",
                    }
                ],
                "usage": {"prompt_tokens": 18, "completion_tokens": 7},
            },
        )


def _find_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


def _require(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


def _wait_for_health(
    client: httpx.Client,
    proc: subprocess.Popen[str],
    timeout_seconds: float = 15.0,
) -> dict[str, Any]:
    deadline = time.monotonic() + timeout_seconds
    last_error = "server did not respond"
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            stdout, stderr = proc.communicate(timeout=2)
            raise RuntimeError(
                f"uvicorn exited early (code={proc.returncode}). "
                f"stdout={stdout[-500:]!r} stderr={stderr[-500:]!r}"
            )
        try:
            resp = client.get("/health")
            if resp.status_code == 200:
                return resp.json()
            last_error = f"HTTP {resp.status_code}"
        except httpx.HTTPError as exc:
            last_error = str(exc)
        time.sleep(0.2)
    raise TimeoutError(f"Timed out waiting for /health after {timeout_seconds}s: {last_error}")


def _parse_sse_stream(response: httpx.Response) -> list[tuple[str, dict[str, Any]]]:
    events: list[tuple[str, dict[str, Any]]] = []
    current_event: str | None = None
    data_lines: list[str] = []

    def _flush() -> None:
        nonlocal current_event, data_lines
        if current_event is None and not data_lines:
            return
        raw_data = "\n".join(data_lines).strip()
        parsed: dict[str, Any] = json.loads(raw_data) if raw_data else {}
        events.append((current_event or "message", parsed))
        current_event = None
        data_lines = []

    for line in response.iter_lines():
        if line == "":
            _flush()
        elif line.startswith("event:"):
            current_event = line.partition(":")[2].strip()
        elif line.startswith("data:"):
            data_lines.append(line.partition(":")[2].strip())

    _flush()
    return events


def _stop_process(proc: subprocess.Popen[str]) -> None:
    try:
        if proc.poll() is None:
            if os.name == "nt":
                subprocess.run(
                    ["taskkill", "/F", "/T", "/PID", str(proc.pid)],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    check=False,
                )
            else:
                proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=5)
    finally:
        if proc.stdout is not None:
            proc.stdout.close()
        if proc.stderr is not None:
            proc.stderr.close()


def run_smoke() -> int:
    backend_dir = Path(__file__).resolve().parent.parent
    alembic_ini = backend_dir / "alembic.ini"
    _require(alembic_ini.is_file(), f"Missing alembic.ini at {alembic_ini}")

    stub_server = ThreadingHTTPServer(("127.0.0.1", 0), _StubLLMHandler)
    stub_port = int(stub_server.server_address[1])
    stub_thread = threading.Thread(target=stub_server.serve_forever, daemon=True)
    stub_thread.start()

    api_port = _find_free_port()
    base_url = f"http://127.0.0.1:{api_port}"
    stub_base_url = f"http://127.0.0.1:{stub_port}"

    proc: subprocess.Popen[str] | None = None

    try:
        with tempfile.TemporaryDirectory(prefix="jarvis-smoke-") as tmp_dir:
            db_path = (Path(tmp_dir) / "smoke.db").resolve()
            db_url = f"sqlite+aiosqlite:///{db_path.as_posix()}"

            child_env = os.environ.copy()
            child_env.update(
                {
                    "DATABASE_URL": db_url,
                    "JARVIS_ENV": "production",
                    "JARVIS_JWT_SECRET": secrets.token_urlsafe(32),
                    "JARVIS_ENCRYPTION_KEY": Fernet.generate_key().decode("utf-8"),
                    "ALLOW_SIGNUP": "false",
                    "JARVIS_LLM_SMART_PROVIDER": "gemini",
                    "JARVIS_LLM_SMART_MODEL": "",
                    "JARVIS_LLM_SMART_API_KEY": "",
                    "JARVIS_LLM_SMART_BASE_URL": "",
                    "JARVIS_LLM_FAST_PROVIDER": "gemini",
                    "JARVIS_LLM_FAST_MODEL": "",
                    "JARVIS_LLM_FAST_API_KEY": "",
                    "JARVIS_LLM_FAST_BASE_URL": "",
                }
            )

            try:
                # Step 1: Alembic migration on fresh temp SQLite DB + real uvicorn startup
                subprocess.run(
                    [sys.executable, "-m", "alembic", "-c", str(alembic_ini), "upgrade", "head"],
                    cwd=str(backend_dir),
                    env=child_env,
                    check=True,
                    capture_output=True,
                    text=True,
                )

                proc = subprocess.Popen(
                    [
                        sys.executable,
                        "-m",
                        "uvicorn",
                        "app.main:app",
                        "--host",
                        "127.0.0.1",
                        "--port",
                        str(api_port),
                    ],
                    cwd=str(backend_dir),
                    env=child_env,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    text=True,
                )

                with httpx.Client(base_url=base_url, timeout=20.0) as client:
                    health = _wait_for_health(client, proc, timeout_seconds=15.0)
                    print(
                        f"[1/7] Alembic upgrade + uvicorn production startup OK "
                        f"(port={api_port})"
                    )

                    # Step 2: GET /health and GET /api/v1/auth/status
                    _require(health.get("status") == "ok", f"Unexpected /health payload: {health}")
                    _require(health.get("db") == "sqlite", f"Expected sqlite db, got: {health}")

                    auth_status_resp = client.get("/api/v1/auth/status")
                    _require(
                        auth_status_resp.status_code == 200,
                        f"GET /api/v1/auth/status failed: {auth_status_resp.status_code}",
                    )
                    auth_status = auth_status_resp.json()
                    _require(
                        auth_status.get("needs_setup") is True,
                        f"Expected needs_setup=True, got: {auth_status}",
                    )
                    print("[2/7] /health (ok) & /api/v1/auth/status (needs_setup=true) OK")

                    # Step 3: Auth setup, refresh rotation, and old refresh token replay rejection
                    ephemeral_pw = f"SmokePass-{secrets.token_hex(8)}!"
                    setup_resp = client.post(
                        "/api/v1/auth/setup",
                        json={
                            "email": "smoke@jarvis.local",
                            "username": "smoke_owner",
                            "password": ephemeral_pw,
                        },
                    )
                    _require(
                        setup_resp.status_code == 201,
                        f"POST /api/v1/auth/setup failed: {setup_resp.status_code}",
                    )
                    setup_data = setup_resp.json()
                    old_refresh_token = setup_data["refresh_token"]

                    refresh_resp = client.post(
                        "/api/v1/auth/refresh",
                        json={"refresh_token": old_refresh_token},
                    )
                    _require(
                        refresh_resp.status_code == 200,
                        f"POST /api/v1/auth/refresh failed: {refresh_resp.status_code}",
                    )
                    refresh_data = refresh_resp.json()
                    access_token = refresh_data["access_token"]
                    new_refresh_token = refresh_data["refresh_token"]
                    _require(
                        bool(access_token) and new_refresh_token != old_refresh_token,
                        "Refresh token did not rotate",
                    )

                    replay_resp = client.post(
                        "/api/v1/auth/refresh",
                        json={"refresh_token": old_refresh_token},
                    )
                    _require(
                        replay_resp.status_code == 401,
                        f"Expected 401 on replayed refresh token, got {replay_resp.status_code}",
                    )
                    auth_headers = {"Authorization": f"Bearer {access_token}"}
                    print(
                        "[3/7] Auth setup (201), refresh rotation (200), "
                        "replay rejected (401) OK"
                    )

                    # Step 4: Configure keyless Ollama BYOK pointing to local HTTP stub
                    llm_resp = client.put(
                        "/api/v1/llm-configs/smart",
                        headers=auth_headers,
                        json={
                            "provider": "ollama",
                            "model_name": "smoke-stub-model",
                            "base_url": stub_base_url,
                            "is_active": True,
                        },
                    )
                    _require(
                        llm_resp.status_code == 200,
                        f"PUT /api/v1/llm-configs/smart failed: {llm_resp.status_code}",
                    )
                    llm_data = llm_resp.json()
                    _require(
                        llm_data.get("provider") == "ollama" and llm_data.get("source") == "db",
                        f"Unexpected LLM config response: {llm_data}",
                    )
                    print("[4/7] Keyless Ollama BYOK smart slot configured to local stub OK")

                    # Step 5: Create conversation + stream real HTTP SSE with create_task tool
                    conv_resp = client.post(
                        "/api/v1/conversations",
                        headers=auth_headers,
                        json={"title": "Smoke E2E Conversation"},
                    )
                    _require(
                        conv_resp.status_code == 201,
                        f"POST /api/v1/conversations failed: {conv_resp.status_code}",
                    )
                    conv_id = conv_resp.json()["id"]

                    with client.stream(
                        "POST",
                        f"/api/v1/conversations/{conv_id}/messages",
                        headers=auth_headers,
                        json={"content": "Create a high priority smoke E2E task"},
                    ) as sse_resp:
                        _require(
                            sse_resp.status_code == 200,
                            f"SSE message request failed: {sse_resp.status_code}",
                        )
                        content_type = sse_resp.headers.get("content-type", "")
                        _require(
                            "text/event-stream" in content_type,
                            f"Expected text/event-stream, got {content_type!r}",
                        )
                        sse_events = _parse_sse_stream(sse_resp)

                    event_names = [name for name, _ in sse_events]
                    _require("error" not in event_names, f"SSE stream returned error: {sse_events}")
                    for required_event in (
                        "message_start",
                        "tool_status",
                        "action_executed",
                        "token",
                        "done",
                    ):
                        _require(
                            required_event in event_names,
                            f"Missing SSE event {required_event!r}; got {event_names}",
                        )

                    action_events = [
                        payload
                        for name, payload in sse_events
                        if name == "action_executed"
                    ]
                    _require(
                        len(action_events) == 1,
                        f"Expected 1 action_executed: {action_events}",
                    )
                    executed_action = action_events[0]
                    _require(
                        executed_action.get("action_type") == "create_task",
                        f"Unexpected action_type: {executed_action}",
                    )
                    _require(
                        executed_action.get("can_undo") is True,
                        f"Expected can_undo=True: {executed_action}",
                    )
                    proposal_id = str(executed_action.get("proposal_id") or "")
                    _require(bool(proposal_id), f"Missing proposal_id: {executed_action}")

                    streamed_text = "".join(
                        str(payload.get("delta", ""))
                        for name, payload in sse_events
                        if name == "token"
                    )
                    _require(
                        streamed_text == "Created your smoke E2E task.",
                        f"Unexpected streamed assistant text: {streamed_text!r}",
                    )
                    print(
                        f"[5/7] Real HTTP SSE stream + create_task tool OK "
                        f"(events={len(sse_events)})"
                    )

                    # Step 6: Verify task persisted in DB, then Undo and confirm removal
                    tasks_before_resp = client.get("/api/v1/tasks", headers=auth_headers)
                    _require(
                        tasks_before_resp.status_code == 200,
                        f"GET /api/v1/tasks failed: {tasks_before_resp.status_code}",
                    )
                    tasks_before = tasks_before_resp.json()
                    _require(
                        tasks_before.get("total") == 1
                        and any(
                            item.get("title") == "Smoke E2E task"
                            for item in tasks_before.get("items", [])
                        ),
                        f"Created task not found in DB: {tasks_before}",
                    )

                    undo_resp = client.post(
                        f"/api/v1/actions/{proposal_id}/undo",
                        headers=auth_headers,
                    )
                    _require(
                        undo_resp.status_code == 200,
                        f"POST /api/v1/actions/{proposal_id}/undo failed: {undo_resp.status_code}",
                    )
                    undo_data = undo_resp.json()
                    _require(
                        undo_data.get("status") == "undone",
                        f"Expected status='undone', got: {undo_data}",
                    )

                    tasks_after_resp = client.get("/api/v1/tasks", headers=auth_headers)
                    _require(
                        tasks_after_resp.status_code == 200,
                        f"GET /api/v1/tasks after undo failed: {tasks_after_resp.status_code}",
                    )
                    tasks_after = tasks_after_resp.json()
                    _require(
                        tasks_after.get("total") == 0,
                        f"Expected 0 tasks after undo, got: {tasks_after}",
                    )
                    print("[6/7] Task persisted (total=1) & Undo reverted (total=0) OK")

                    # Step 7: Dashboard summary & Audit logs
                    dashboard_resp = client.get("/api/v1/dashboard/summary", headers=auth_headers)
                    _require(
                        dashboard_resp.status_code == 200,
                        f"GET /api/v1/dashboard/summary failed: {dashboard_resp.status_code}",
                    )
                    dashboard_data = dashboard_resp.json()
                    for field in (
                        "today_tasks",
                        "overdue_count",
                        "upcoming_reminders",
                        "pending_approvals_count",
                        "active_memories_count",
                    ):
                        _require(field in dashboard_data, f"Missing dashboard field {field!r}")

                    audit_resp = client.get("/api/v1/audit-logs", headers=auth_headers)
                    _require(
                        audit_resp.status_code == 200,
                        f"GET /api/v1/audit-logs failed: {audit_resp.status_code}",
                    )
                    audit_data = audit_resp.json()
                    audit_total = int(audit_data.get("total", 0))
                    _require(
                        audit_total >= 1 and len(audit_data.get("items", [])) >= 1,
                        f"Expected audit logs total >= 1, got: {audit_data}",
                    )
                    print(f"[7/7] Dashboard summary (200) & Audit logs (total={audit_total}) OK")

                    print(f"SMOKE_E2E: PASS (steps=7, sse_events={len(sse_events)})")
                    return 0
            finally:
                if proc is not None:
                    _stop_process(proc)
    finally:
        stub_server.shutdown()
        stub_server.server_close()


if __name__ == "__main__":
    raise SystemExit(run_smoke())
