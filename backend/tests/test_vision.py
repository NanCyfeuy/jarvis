"""Acceptance tests for Phase 4b Camera & Visual Input (R47)."""

import base64
import json
from pathlib import Path
from typing import Any

import httpx
import pytest

from tests.test_memory_retrieval import _make_client, _setup_owner

# Minimal valid magic-byte payloads for JPEG, PNG, and WEBP.
JPEG_BYTES = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
PNG_BYTES = (
    b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00"
)
WEBP_BYTES = b"RIFF\x1a\x00\x00\x00WEBPVP8 \x0e\x00\x00\x00\x00\x00\x00\x00"

JPEG_B64 = base64.b64encode(JPEG_BYTES).decode("ascii")
PNG_B64 = base64.b64encode(PNG_BYTES).decode("ascii")
WEBP_B64 = base64.b64encode(WEBP_BYTES).decode("ascii")


_REAL_ASYNC_CLIENT = httpx.AsyncClient


class _VisionProviderStub:
    """Captures outgoing multimodal HTTP requests and returns stubbed provider responses."""

    def __init__(self, monkeypatch: pytest.MonkeyPatch, reply_text: str) -> None:
        self.urls: list[str] = []
        self.bodies: list[dict[str, Any]] = []
        self._reply_text = reply_text
        monkeypatch.setattr(
            httpx,
            "AsyncClient",
            lambda **_kwargs: _REAL_ASYNC_CLIENT(transport=httpx.MockTransport(self._handle)),
        )

    def _handle(self, request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        self.urls.append(url)
        self.bodies.append(json.loads(request.content))
        if ":generateContent" in url:
            payload = {
                "candidates": [
                    {"content": {"role": "model", "parts": [{"text": self._reply_text}]}}
                ]
            }
        elif url.endswith("/messages"):
            payload = {
                "content": [{"type": "text", "text": self._reply_text}],
                "stop_reason": "end_turn",
            }
        else:
            payload = {
                "choices": [{"message": {"role": "assistant", "content": self._reply_text}}]
            }
        return httpx.Response(200, json=payload)


async def _configure_slot(
    client: Any,
    headers: dict[str, str],
    provider: str,
    slot: str = "smart",
) -> None:
    resp = await client.put(
        f"/api/v1/llm-configs/{slot}",
        headers=headers,
        json={
            "provider": provider,
            "model_name": "vision-stub-model",
            "api_key": "demo-vision-key",
        },
    )
    assert resp.status_code == 200, resp.text


@pytest.mark.anyio
async def test_vision_receipt_gemini_creates_pending_finance_proposal_and_approves(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "vision_gemini.db"):
        headers, _uid = await _setup_owner(client)
        await _configure_slot(client, headers, "gemini", slot="smart")

        llm_json = json.dumps(
            {
                "detected_kind": "receipt",
                "summary": "Coffee receipt from Kopi Kenangan totaling 25,000 IDR.",
                "extracted_text": "Kopi Kenangan\nEs Kopi Susu 25000\nTOTAL 25000",
                "items": [
                    {
                        "action_type": "record_transaction",
                        "payload": {
                            "tx_type": "expense",
                            "amount": 25000,
                            "currency": "IDR",
                            "description": "Kopi Kenangan",
                        },
                    }
                ],
            }
        )
        stub = _VisionProviderStub(monkeypatch, llm_json)

        resp = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={
                "image_base64": JPEG_B64,
                "mime_type": "image/jpeg",
                "mode": "receipt",
                "prompt": "Catat struk kopi ini",
            },
        )
        assert resp.status_code == 200, resp.text
        data = resp.json()
        assert data["mode"] == "receipt"
        assert data["detected_kind"] == "receipt"
        assert "Kopi Kenangan" in data["summary"]
        assert "25000" in data["extracted_text"]
        assert data["provider"] == "gemini"
        assert data["model_name"] == "vision-stub-model"
        assert len(data["extracted_items"]) == 1
        assert len(data["proposals"]) == 1

        # Visually extracted finance actions MUST stay pending even when autonomy is Level 4.
        prop = data["proposals"][0]
        assert prop["action_type"] == "record_transaction"
        assert prop["status"] == "pending"
        assert prop["payload"]["amount"] == 25000
        assert prop["payload"]["category"] == "food"

        # Verify Gemini inlineData multimodal request format.
        user_parts = stub.bodies[0]["contents"][0]["parts"]
        inline_parts = [p["inlineData"] for p in user_parts if "inlineData" in p]
        assert len(inline_parts) == 1
        assert inline_parts[0]["mimeType"] == "image/jpeg"
        assert inline_parts[0]["data"] == JPEG_B64

        # Finance transactions remain empty until explicit approval.
        tx_before = (await client.get("/api/v1/finance/transactions", headers=headers)).json()
        assert tx_before["total"] == 0

        # Approving the vision proposal executes and records the transaction.
        approve = await client.post(
            f"/api/v1/actions/{prop['id']}/approve",
            headers=headers,
            json={},
        )
        assert approve.status_code == 200, approve.text
        assert approve.json()["status"] == "executed"

        tx_after = (await client.get("/api/v1/finance/transactions", headers=headers)).json()
        assert tx_after["total"] == 1
        assert tx_after["items"][0]["description"] == "Kopi Kenangan"
        assert tx_after["items"][0]["amount"] == 25000.0


@pytest.mark.anyio
@pytest.mark.parametrize("provider", ["openai", "openrouter", "ollama"])
async def test_vision_openai_compatible_multimodal_format_and_note_proposals(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, provider: str
) -> None:
    async for client, _cfg in _make_client(tmp_path / f"vision_{provider}.db"):
        headers, _uid = await _setup_owner(client)
        await _configure_slot(client, headers, provider, slot="smart")

        llm_json = (
            "```json\n"
            + json.dumps(
                {
                    "detected_kind": "note",
                    "summary": "Shopping and project notes.",
                    "extracted_text": "- Buy oat milk\n- Client prefers Tuesday standups",
                    "items": [
                        {
                            "action_type": "create_task",
                            "payload": {"title": "Buy oat milk", "priority": "low"},
                        },
                        {
                            "action_type": "save_memory",
                            "payload": {
                                "category": "fact",
                                "content": "Client prefers Tuesday standups",
                                "explicit": True,
                                "user_id": "spoofed-user",
                            },
                        },
                    ],
                }
            )
            + "\n```"
        )
        stub = _VisionProviderStub(monkeypatch, llm_json)

        resp = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={
                "image_base64": f"data:image/png;base64,{PNG_B64}",
                "mime_type": "image/png",
                "mode": "note",
            },
        )
        assert resp.status_code == 200, resp.text
        data = resp.json()
        assert data["detected_kind"] == "note"
        assert len(data["proposals"]) == 2
        assert all(p["status"] == "pending" for p in data["proposals"])
        mem_prop = next(p for p in data["proposals"] if p["action_type"] == "save_memory")
        assert mem_prop["payload"].get("explicit") is False
        assert "user_id" not in mem_prop["payload"]

        # Verify OpenAI-compatible image_url content block and no leaked raw "images" key.
        sent_messages = stub.bodies[0]["messages"]
        user_msg = next(m for m in sent_messages if m["role"] == "user")
        assert "images" not in user_msg
        assert isinstance(user_msg["content"], list)
        img_blocks = [b for b in user_msg["content"] if b.get("type") == "image_url"]
        assert len(img_blocks) == 1
        assert img_blocks[0]["image_url"]["url"] == f"data:image/png;base64,{PNG_B64}"


@pytest.mark.anyio
async def test_vision_anthropic_multimodal_format_and_preview_only_mode(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "vision_anthropic.db"):
        headers, _uid = await _setup_owner(client)
        await _configure_slot(client, headers, "anthropic", slot="fast")

        llm_json = json.dumps(
            {
                "detected_kind": "document",
                "summary": "Invoice due next Friday.",
                "extracted_text": "Invoice #42 - Pay domain renewal",
                "items": [
                    {
                        "action_type": "create_task",
                        "payload": {"title": "Pay domain renewal"},
                    }
                ],
            }
        )
        stub = _VisionProviderStub(monkeypatch, llm_json)

        resp = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={
                "image_base64": WEBP_B64,
                "mime_type": "image/webp",
                "mode": "document",
                "create_proposals": False,
            },
        )
        assert resp.status_code == 200, resp.text
        data = resp.json()
        assert data["provider"] == "anthropic"
        assert data["detected_kind"] == "document"
        assert len(data["extracted_items"]) == 1
        assert data["proposals"] == []

        # Verify Anthropic image block format.
        user_msg = stub.bodies[0]["messages"][0]
        assert user_msg["role"] == "user"
        assert isinstance(user_msg["content"], list)
        img_blocks = [b for b in user_msg["content"] if b.get("type") == "image"]
        assert len(img_blocks) == 1
        assert img_blocks[0]["source"] == {
            "type": "base64",
            "media_type": "image/webp",
            "data": WEBP_B64,
        }


@pytest.mark.anyio
async def test_vision_rejects_unsupported_mime_and_magic_byte_spoofing(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "vision_mime.db"):
        headers, _uid = await _setup_owner(client)
        await _configure_slot(client, headers, "gemini", slot="smart")

        bad_mime = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={
                "image_base64": base64.b64encode(b"<svg></svg>").decode("ascii"),
                "mime_type": "image/svg+xml",
            },
        )
        assert bad_mime.status_code == 422

        # PNG bytes pretending to be JPEG must fail magic-byte validation.
        spoofed = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={
                "image_base64": PNG_B64,
                "mime_type": "image/jpeg",
            },
        )
        assert spoofed.status_code == 400
        assert spoofed.json()["error"]["code"] == "INVALID_IMAGE_CONTENT"


@pytest.mark.anyio
async def test_vision_rejects_invalid_base64_and_oversized_image(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "vision_size.db"):
        headers, _uid = await _setup_owner(client)
        await _configure_slot(client, headers, "gemini", slot="smart")

        bad_b64 = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={
                "image_base64": "!!!not-valid-base64!!!",
                "mime_type": "image/jpeg",
            },
        )
        assert bad_b64.status_code == 400
        assert bad_b64.json()["error"]["code"] == "INVALID_IMAGE_BASE64"

        oversized_bytes = JPEG_BYTES + (b"\x00" * (5 * 1024 * 1024 + 10))
        oversized_b64 = base64.b64encode(oversized_bytes).decode("ascii")
        too_big = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={
                "image_base64": oversized_b64,
                "mime_type": "image/jpeg",
            },
        )
        assert too_big.status_code == 413
        assert too_big.json()["error"]["code"] == "IMAGE_TOO_LARGE"


@pytest.mark.anyio
async def test_vision_returns_503_when_no_llm_slot_configured(tmp_path: Path) -> None:
    async for client, _cfg in _make_client(tmp_path / "vision_nollm.db"):
        headers, _uid = await _setup_owner(client)

        resp = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={
                "image_base64": JPEG_B64,
                "mime_type": "image/jpeg",
            },
        )
        assert resp.status_code == 503
        assert resp.json()["error"]["code"] == "LLM_NOT_CONFIGURED"


@pytest.mark.anyio
async def test_vision_gracefully_handles_plain_text_and_malformed_llm_items(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "vision_fallback.db"):
        headers, _uid = await _setup_owner(client)
        await _configure_slot(client, headers, "openai", slot="smart")

        # 1) Plain text (non-JSON) reply degrades cleanly without 500.
        _VisionProviderStub(monkeypatch, "This looks like a sunny desk with a notebook.")
        plain_resp = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={"image_base64": JPEG_B64, "mime_type": "image/jpeg"},
        )
        assert plain_resp.status_code == 200, plain_resp.text
        plain_data = plain_resp.json()
        assert plain_data["detected_kind"] == "general"
        assert "sunny desk" in plain_data["summary"]
        assert plain_data["proposals"] == []

        # 2) Mixed valid + invalid/disallowed items: invalid skipped, valid kept, capped at 5.
        mixed_json = json.dumps(
            {
                "detected_kind": "receipt",
                "summary": "Mixed items",
                "extracted_text": "Receipt",
                "items": [
                    {"action_type": "send_email", "payload": {"to": "a@b.com"}},
                    {"action_type": "record_transaction", "payload": {"amount": -50}},
                    {"action_type": "create_task", "payload": {"title": "Valid Task 1"}},
                    {"action_type": "create_task", "payload": {"title": "Valid Task 2"}},
                    {"action_type": "create_task", "payload": {"title": "Valid Task 3"}},
                    {"action_type": "create_task", "payload": {"title": "Valid Task 4"}},
                    {"action_type": "create_task", "payload": {"title": "Valid Task 5"}},
                    {"action_type": "create_task", "payload": {"title": "Overflow Task 6"}},
                ],
            }
        )
        _VisionProviderStub(monkeypatch, mixed_json)
        mixed_resp = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={"image_base64": JPEG_B64, "mime_type": "image/jpeg"},
        )
        assert mixed_resp.status_code == 200, mixed_resp.text
        mixed_data = mixed_resp.json()
        assert len(mixed_data["extracted_items"]) == 5
        assert len(mixed_data["proposals"]) == 5
        assert all(p["action_type"] == "create_task" for p in mixed_data["proposals"])


@pytest.mark.anyio
async def test_vision_enforces_conversation_isolation_between_users(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "vision_iso.db", allow_signup=True):
        headers_a, _uid_a = await _setup_owner(client)
        conv_a = (await client.post("/api/v1/conversations", headers=headers_a, json={})).json()

        reg_b = await client.post(
            "/api/v1/auth/register",
            json={
                "email": "userb@example.com",
                "username": "userb",
                "password": "UserBPass123!",
            },
        )
        assert reg_b.status_code == 201, reg_b.text
        headers_b = {"Authorization": f"Bearer {reg_b.json()['access_token']}"}
        await _configure_slot(client, headers_b, "gemini", slot="smart")
        _VisionProviderStub(
            monkeypatch,
            json.dumps({"detected_kind": "note", "summary": "ok", "items": []}),
        )

        # User B cannot attach proposals to User A's conversation_id.
        resp = await client.post(
            "/api/v1/vision/analyze",
            headers=headers_b,
            json={
                "image_base64": JPEG_B64,
                "mime_type": "image/jpeg",
                "conversation_id": conv_a["id"],
            },
        )
        assert resp.status_code == 404
        assert resp.json()["error"]["code"] == "CONVERSATION_NOT_FOUND"


@pytest.mark.anyio
async def test_vision_holdout_data_uri_mime_mismatch_and_upstream_502_redacts_api_key(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    secret_key = "demo-vision-secret-token-987654"
    async for client, _cfg in _make_client(tmp_path / "vision_holdout_err.db"):
        headers, _uid = await _setup_owner(client)
        put = await client.put(
            "/api/v1/llm-configs/smart",
            headers=headers,
            json={
                "provider": "openai",
                "model_name": "vision-stub-model",
                "api_key": secret_key,
            },
        )
        assert put.status_code == 200

        # Mismatched data URI MIME vs declared mime_type -> 400 INVALID_IMAGE_FORMAT.
        mismatch = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={
                "image_base64": f"data:image/png;base64,{PNG_B64}",
                "mime_type": "image/jpeg",
            },
        )
        assert mismatch.status_code == 400
        assert mismatch.json()["error"]["code"] == "INVALID_IMAGE_FORMAT"

        # Upstream 500 echoing API key must return 502 and redact the key.
        monkeypatch.setattr(
            httpx,
            "AsyncClient",
            lambda **_kwargs: _REAL_ASYNC_CLIENT(
                transport=httpx.MockTransport(
                    lambda _req: httpx.Response(
                        500, text=f"Upstream failed for key {secret_key}"
                    )
                )
            ),
        )
        err_resp = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={"image_base64": JPEG_B64, "mime_type": "image/jpeg"},
        )
        assert err_resp.status_code == 502
        assert secret_key not in err_resp.text
        assert "[REDACTED]" in err_resp.json()["error"]["message"]


@pytest.mark.anyio
async def test_vision_holdout_links_own_conversation_and_skips_past_reminder_or_level1(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "vision_holdout_skip.db"):
        headers, _uid = await _setup_owner(client)
        await _configure_slot(client, headers, "gemini", slot="smart")
        conv = (await client.post("/api/v1/conversations", headers=headers, json={})).json()

        # Disable implicit memory proposals (level 1 -> 403 ACTION_NOT_PERMITTED).
        pref_res = await client.patch(
            "/api/v1/preferences",
            headers=headers,
            json={"autonomy_rules": {"save_memory_implicit": 1}},
        )
        assert pref_res.status_code == 200

        llm_json = json.dumps(
            {
                "detected_kind": "note",
                "summary": "Whiteboard action items",
                "extracted_text": "Ship release, remember old date, note preference",
                "items": [
                    {
                        "action_type": "create_task",
                        "payload": {"title": "Ship vision release"},
                    },
                    {
                        "action_type": "create_reminder",
                        "payload": {
                            "title": "Stale past reminder",
                            "remind_at": "2020-01-01T00:00:00Z",
                        },
                    },
                    {
                        "action_type": "save_memory",
                        "payload": {
                            "category": "fact",
                            "content": "Blocked by autonomy level 1",
                        },
                    },
                ],
            }
        )
        _VisionProviderStub(monkeypatch, llm_json)

        resp = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={
                "image_base64": JPEG_B64,
                "mime_type": "image/jpeg",
                "conversation_id": conv["id"],
            },
        )
        assert resp.status_code == 200, resp.text
        data = resp.json()
        assert len(data["extracted_items"]) == 3
        assert len(data["proposals"]) == 1
        assert data["proposals"][0]["action_type"] == "create_task"
        assert data["proposals"][0]["conversation_id"] == conv["id"]
        assert data["proposals"][0]["status"] == "pending"


@pytest.mark.anyio
async def test_vision_holdout_rejects_bool_amount_and_approves_normalized_memory(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "vision_holdout_mem.db"):
        headers, _uid = await _setup_owner(client)
        await _configure_slot(client, headers, "gemini", slot="smart")

        llm_json = json.dumps(
            {
                "detected_kind": "note",
                "summary": "Receipt and note",
                "extracted_text": "Note text",
                "items": [
                    {
                        "action_type": "record_transaction",
                        "payload": {
                            "tx_type": "expense",
                            "amount": True,
                            "description": "Hallucinated boolean amount",
                        },
                    },
                    {
                        "action_type": "save_memory",
                        "payload": {
                            "category": "fact",
                            "content": "Prefers oat milk in latte",
                            "tags": ["coffee", "vision"],
                        },
                    },
                ],
            }
        )
        _VisionProviderStub(monkeypatch, llm_json)

        resp = await client.post(
            "/api/v1/vision/analyze",
            headers=headers,
            json={"image_base64": JPEG_B64, "mime_type": "image/jpeg"},
        )
        assert resp.status_code == 200, resp.text
        data = resp.json()
        assert len(data["extracted_items"]) == 1
        assert len(data["proposals"]) == 1
        prop = data["proposals"][0]
        assert prop["action_type"] == "save_memory"
        assert prop["payload"]["category"] == "persistent"
        assert prop["payload"]["explicit"] is False

        approve = await client.post(
            f"/api/v1/actions/{prop['id']}/approve",
            headers=headers,
            json={},
        )
        assert approve.status_code == 200, approve.text
        assert approve.json()["status"] == "executed"

        mems = (await client.get("/api/v1/memories", headers=headers)).json()
        assert any("oat milk" in m["content"] for m in mems["items"])


@pytest.mark.anyio
async def test_vision_reads_money_of_a_screenshot_and_records_nothing(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async for client, _cfg in _make_client(tmp_path / "vision_money.db"):
        headers, _uid = await _setup_owner(client)
        await _configure_slot(client, headers, "anthropic", slot="fast")
        top_up = {
            "detected_kind": "receipt",
            "summary": "Top-up of a wallet.",
            "money": {
                "direction": "transfer",
                "amount": 50000,
                "party": "Example Wallet",
                "occurred_at": "2027-01-02T09:30:00",
            },
            "items": [
                {
                    "action_type": "record_transaction",
                    "payload": {"tx_type": "expense", "amount": 50000, "description": "Top-up"},
                }
            ],
        }

        async def analyze(
            reply: dict[str, Any], client: Any = client, headers: dict[str, str] = headers
        ) -> dict[str, Any]:
            stub = _VisionProviderStub(monkeypatch, json.dumps(reply))
            resp = await client.post(
                "/api/v1/vision/analyze",
                headers=headers,
                json={
                    "image_base64": PNG_B64,
                    "mime_type": "image/png",
                    "mode": "receipt",
                    "create_proposals": False,
                },
            )
            assert resp.status_code == 200, resp.text
            assert "top-up or transfer" in json.dumps(stub.bodies[0])
            return resp.json()

        data = await analyze(top_up)
        assert data["money"]["direction"] == "transfer"
        assert data["money"]["amount"] == 50000
        assert data["money"]["occurred_at"] == "2027-01-02T09:30:00"
        # A transfer between own wallets is no expense.
        assert data["extracted_items"] == []
        assert data["proposals"] == []

        # A time that cannot be read does not lose the amount.
        data = await analyze(
            {"money": {"direction": "income", "amount": 20000, "occurred_at": "today"}}
        )
        assert data["money"]["direction"] == "income"
        assert data["money"]["occurred_at"] is None

        for money in ({"direction": "income", "amount": 0}, {"amount": 5}, "none"):
            assert (await analyze({"money": money}))["money"] is None

        listed = await client.get("/api/v1/finance/transactions", headers=headers)
        assert listed.json()["items"] == []
