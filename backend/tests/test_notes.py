"""Notes: their life cycle, lines to tick, photos, reminders, the AI summary and the tools."""

import sqlite3
from contextlib import asynccontextmanager
from datetime import timedelta
from pathlib import Path
from typing import Any

import pytest
from cryptography.fernet import Fernet
from httpx import AsyncClient
from sqlalchemy import text

from app.core.config import Settings
from app.core.database import build_engine, build_session_factory
from app.core.note_lines import without_marks
from app.models.base import utcnow
from app.services import note as note_service
from app.services.autonomy import approve_action_proposal, undo_action_proposal
from app.services.backup import create_backup, stage_restore
from app.services.tools import dispatch_tool_call
from tests.conftest import TEST_POSTGRES_URL
from tests.test_backup import _MIGRATIONS, _PASSWORD
from tests.test_core_crud import _make_client, _register_user, _setup_owner
from tests.test_finance_wallet_budgets import _run_alembic
from tests.test_vision import (
    JPEG_B64,
    JPEG_BYTES,
    PNG_B64,
    PNG_BYTES,
    _configure_slot,
    _VisionProviderStub,
)

BASE = "/api/v1/notes"
Headers = dict[str, str]


PHOTO = {"image_base64": JPEG_B64, "mime_type": "image/jpeg"}
_client = asynccontextmanager(_make_client)


async def _create(client: AsyncClient, headers: Headers, **fields: Any) -> dict[str, Any]:
    response = await client.post(BASE, headers=headers, json=fields)
    assert response.status_code == 201, response.text
    return response.json()


async def _names(client: AsyncClient, headers: Headers, **query: Any) -> list[str]:
    response = await client.get(BASE, headers=headers, params=query)
    assert response.status_code == 200, response.text
    return [item["name"] for item in response.json()["items"]]


async def _run_sql(cfg: Settings, statement: str) -> list[Any]:
    engine = build_engine(cfg)
    async with engine.begin() as db:
        rows = (await db.execute(text(statement))).all()
    await engine.dispose()
    return list(rows)


def _code(response: Any) -> str:
    return response.json()["error"]["code"]


async def test_a_note_can_be_written_changed_and_deleted(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        assert (await client.get(BASE, headers=headers)).json() == {"items": [], "total": 0}

        body = "Intro\r\n- [x] Read\r\n- [ ] Write\r\nEnd"
        note = await _create(client, headers, title="  Anova ", body=body, course=" Statistika ")
        assert (note["title"], note["course"]) == ("Anova", "Statistika")
        assert note["body"] == "Intro\n- [x] Read\n- [ ] Write\nEnd"
        assert (note["ticks_done"], note["ticks_total"]) == (1, 2)
        assert note["preview"] == "Intro\nEnd"
        assert note["photo_ids"] == []

        url = f"{BASE}/{note['id']}"
        changed = await client.patch(
            url, headers=headers, json={"title": "", "is_pinned": True, "course": None}
        )
        assert changed.status_code == 200
        # Without a title a note goes by its first line, which the preview does not repeat.
        assert (changed.json()["name"], changed.json()["preview"]) == ("Intro", "End")
        assert (changed.json()["course"], changed.json()["is_pinned"]) == (None, True)
        assert (await client.get(url, headers=headers)).json()["body"] == note["body"]

        assert (await client.delete(url, headers=headers)).status_code == 204
        gone = await client.get(url, headers=headers)
        assert (gone.status_code, _code(gone)) == (404, "NOTE_NOT_FOUND")


async def test_a_blank_note_is_allowed_and_a_very_long_one_is_not(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        blank = await _create(client, headers)
        assert (blank["name"], blank["body"], blank["ticks_total"]) == ("", "", 0)

        longest = "a" * 100_000
        note = await _create(client, headers, body=longest)
        assert note["body"] == longest
        listed = (await client.get(BASE, headers=headers)).json()["items"][0]
        assert len(listed["name"]) == 100
        assert "body" not in listed
        for fields in ({"body": longest + "a"}, {"title": "a" * 256}, {"course": "a" * 101}):
            response = await client.post(BASE, headers=headers, json=fields)
            assert response.status_code == 422, fields
        # A text that is nothing but lines to tick has them counted, not repeated.
        ticks = await _create(client, headers, title="List", body="- [ ]\n- [X] b\n* [ ] c\n-[ ] d")
        assert (ticks["ticks_done"], ticks["ticks_total"], ticks["preview"]) == (1, 3, "-[ ] d")


async def test_notes_are_listed_by_pin_and_change_and_found_by_words(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        pinned = await _create(client, headers, title="Pinned", is_pinned=True, course="Basis Data")
        first = await _create(client, headers, title="100% sure", body="Élan vital", course="Bio")
        await _create(client, headers, title="Second", body="snake_case and a\\b, pinned")
        assert await _names(client, headers) == ["Pinned", "Second", "100% sure"]
        await client.patch(f"{BASE}/{first['id']}", headers=headers, json={"body": "ÉLAN Vital"})
        assert await _names(client, headers) == ["Pinned", "100% sure", "Second"]
        page = (await client.get(BASE, headers=headers, params={"limit": 1, "offset": 1})).json()
        assert ([n["name"] for n in page["items"]], page["total"]) == (["100% sure"], 3)

        for query, expected in {
            "%": ["100% sure"],
            "_": ["Second"],
            "\\": ["Second"],
            "/": [],
            "VITAL sure": ["100% sure"],
            "vital second": [],
            "basis": ["Pinned"],
            # A hit in the title comes first.
            "pinned": ["Pinned", "Second"],
            "  ": ["Pinned", "100% sure", "Second"],
        }.items():
            assert await _names(client, headers, q=query) == expected, query
        assert await _names(client, headers, course="basis data") == ["Pinned"]
        assert (await client.get(BASE, headers=headers, params={"q": "a" * 201})).status_code == 422
        assert pinned["is_pinned"]


@pytest.mark.skipif(bool(TEST_POSTGRES_URL), reason="depends on the locale of the server")
async def test_search_ignores_the_case_of_every_letter(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        await _create(client, headers, title="ÉLAN Vital")
        assert await _names(client, headers, q="élan") == ["ÉLAN Vital"]


async def test_a_hit_far_down_the_text_is_shown(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        body = "filler word " * 200 + "\n- [ ] the Needle is here " + "tail " * 200
        await _create(client, headers, title="Long", body=body)
        found = (await client.get(BASE, headers=headers, params={"q": "needle"})).json()["items"]
        preview = found[0]["preview"]
        assert "the Needle is here" in preview
        assert preview.startswith("…") and preview.endswith("…") and "[ ]" not in preview
        assert len(preview) <= 162


async def test_the_sign_of_a_heading_is_no_text(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        body = "# Asumsi\n- [ ] Normal\nF#1 # 2\n# Hasil"
        note = await _create(client, headers, body=body)
        assert (note["name"], note["body"]) == ("Asumsi", body)
        assert note["preview"] == "F#1 # 2\nHasil"
        titled = await _create(client, headers, title="Uji", body="# Syarat\n#tag\n## Dua")
        assert titled["preview"] == "Syarat\n#tag\n## Dua"
        await _create(client, headers, title="Kosong", body="# ")
        await _create(client, headers, title="Satu", body="# Satu")

        for query, names in {
            "asumsi": ["Asumsi"],
            "hasil": ["Asumsi"],
            "#": ["Uji", "Asumsi"],
            "#tag": ["Uji"],
        }.items():
            found = (await client.get(BASE, headers=headers, params={"q": query})).json()
            assert [item["name"] for item in found["items"]] == names, query
        found = (await client.get(BASE, headers=headers, params={"q": "hasil"})).json()
        assert found["items"][0]["preview"] == "Asumsi Normal F#1 # 2 Hasil"


async def test_photos_belong_to_their_note(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, cfg):
        headers, _uid = await _setup_owner(client)
        note = await _create(client, headers)
        photos = f"{BASE}/{note['id']}/photos"
        ids = []
        for photo in (PHOTO, {"image_base64": PNG_B64, "mime_type": "image/png"}):
            added = await client.post(photos, headers=headers, json=photo)
            assert added.status_code == 201, added.text
            ids.append(added.json()["id"])
        assert (await client.get(BASE, headers=headers)).json()["items"][0]["photo_ids"] == ids
        picture = await client.get(f"{photos}/{ids[1]}", headers=headers)
        assert picture.headers["content-type"] == "image/png"
        assert picture.content == PNG_BYTES

        bad = await client.post(
            photos, headers=headers, json={"image_base64": "aGk=", "mime_type": "image/jpeg"}
        )
        assert bad.status_code in (400, 415, 422)
        assert (await client.delete(f"{photos}/{ids[0]}", headers=headers)).status_code == 204
        again = await client.delete(f"{photos}/{ids[0]}", headers=headers)
        assert (again.status_code, _code(again)) == (404, "NOTE_PHOTO_NOT_FOUND")

        await client.delete(f"{BASE}/{note['id']}", headers=headers)
        assert (await client.get(f"{photos}/{ids[1]}", headers=headers)).status_code == 404
        assert await _run_sql(cfg, "SELECT id FROM note_photos") == []


async def test_photos_have_limits(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    size = len(JPEG_BYTES)
    async with _client(tmp_path / "notes.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        note, other = await _create(client, headers), await _create(client, headers)

        async def add(to: dict[str, Any]) -> tuple[int, str]:
            url = f"{BASE}/{to['id']}/photos"
            response = await client.post(url, headers=headers, json=PHOTO)
            return response.status_code, "" if response.is_success else _code(response)

        monkeypatch.setattr(note_service, "MAX_PHOTO_BYTES", size - 1)
        assert await add(note) == (413, "IMAGE_TOO_LARGE")
        monkeypatch.setattr(note_service, "MAX_PHOTO_BYTES", size)
        monkeypatch.setattr(note_service, "MAX_PHOTOS_PER_NOTE", 1)
        monkeypatch.setattr(note_service, "MAX_PHOTO_BYTES_PER_USER", 2 * size)
        assert await add(note) == (201, "")
        assert await add(note) == (400, "NOTE_PHOTO_LIMIT")
        assert await add(other) == (201, "")
        third = await _create(client, headers)
        assert await add(third) == (400, "NOTE_PHOTOS_FULL")


async def test_notes_are_private(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db", allow_signup=True) as (client, _):
        headers, _uid = await _setup_owner(client)
        other, _ = await _register_user(client, "other@example.com", "other")
        note = await _create(client, headers, title="Mine")
        url = f"{BASE}/{note['id']}"
        added = await client.post(f"{url}/photos", headers=headers, json=PHOTO)
        photo_url = f"{url}/photos/{added.json()['id']}"
        own = await _create(client, other, title="Theirs")

        for method, target, body in [
            ("GET", url, None),
            ("PATCH", url, {"title": "x"}),
            ("DELETE", url, None),
            ("POST", f"{url}/summary", None),
            ("POST", f"{url}/photos", PHOTO),
            ("GET", photo_url, None),
            ("DELETE", photo_url, None),
            # A photo does not open through a note of one's own either.
            ("GET", photo_url.replace(note["id"], own["id"]), None),
            ("DELETE", photo_url.replace(note["id"], own["id"]), None),
        ]:
            response = await client.request(method, target, headers=other, json=body)
            assert response.status_code == 404, (method, target)
            assert (await client.request(method, target, json=body)).status_code == 401
        reminder = {"title": "x", "remind_at": "2030-01-01T00:00:00Z", "note_id": note["id"]}
        linked = await client.post("/api/v1/reminders", headers=other, json=reminder)
        assert (linked.status_code, _code(linked)) == (404, "NOTE_NOT_FOUND")
        assert await _names(client, other) == ["Theirs"]
        assert (await client.get(photo_url, headers=headers)).status_code == 200


async def test_reminders_of_a_note_go_with_it(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        note = await _create(client, headers, title="Kisi-kisi")
        reminders = "/api/v1/reminders"
        remind_at = (utcnow() + timedelta(days=1)).isoformat()
        for note_id in (note["id"], None):
            made = await client.post(
                reminders,
                headers=headers,
                json={"title": "Read", "remind_at": remind_at, "note_id": note_id},
            )
            assert made.status_code == 201, made.text
            assert made.json()["note_id"] == note_id
        await client.delete(f"{BASE}/{note['id']}", headers=headers)
        left = (await client.get(reminders, headers=headers)).json()["items"]
        assert [item["note_id"] for item in left] == [None]


async def test_saving_while_writing_is_one_entry_in_the_history(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, cfg):
        headers, _uid = await _setup_owner(client)
        note = await _create(client, headers, title="Draft")

        async def save_twice() -> list[str]:
            for body in ("a", "ab"):
                await client.patch(f"{BASE}/{note['id']}", headers=headers, json={"body": body})
            logs = (await client.get("/api/v1/audit-logs", headers=headers)).json()["items"]
            return sorted(log["action_type"] for log in logs if log["target_type"] == "note")

        assert await save_twice() == ["create_note"]
        await _run_sql(cfg, "UPDATE notes SET updated_at = '2026-01-01 00:00:00' RETURNING id")
        assert await save_twice() == ["create_note", "update_note"]


async def test_a_summary_uses_the_model_of_the_user(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async with _client(tmp_path / "notes.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        empty = await _create(client, headers, title="Only a title")
        response = await client.post(f"{BASE}/{empty['id']}/summary", headers=headers)
        assert (response.status_code, _code(response)) == (400, "NOTE_WITHOUT_TEXT")

        note = await _create(client, headers, title="Anova", body="# Rumus\nSST = SSB + SSW")
        url = f"{BASE}/{note['id']}/summary"
        response = await client.post(url, headers=headers)
        assert (response.status_code, _code(response)) == (503, "LLM_NOT_CONFIGURED")

        await _configure_slot(client, headers, "openai")
        stub = _VisionProviderStub(monkeypatch, "# Isi\n • Variance is split \n")
        response = await client.post(url, headers=headers)
        assert response.status_code == 200, response.text
        assert response.json()["summary"] == "Isi\n • Variance is split"
        assert "\n\nRumus\nSST = SSB + SSW" in stub.bodies[0]["messages"][-1]["content"]
        # Nothing about the note changes until the user takes the summary over.
        assert (await client.get(f"{BASE}/{note['id']}", headers=headers)).json() == note

        _VisionProviderStub(monkeypatch, "  ")
        assert (await client.post(url, headers=headers)).status_code == 502


async def test_a_backup_holds_the_photos(tmp_path: Path) -> None:
    path = tmp_path / "notes.db"
    async with _client(path) as (client, cfg):
        headers, _uid = await _setup_owner(client)
        note = await _create(client, headers, title="With a photo", body="- [ ] text")
        added = await client.post(f"{BASE}/{note['id']}/photos", headers=headers, json=PHOTO)
        photo_id = added.json()["id"]
        body = f"- [ ] text\n![photo]({photo_id})"
        await client.patch(f"{BASE}/{note['id']}", headers=headers, json={"body": body})
        key = cfg.jarvis_encryption_key
    backup = create_backup(path, key, _PASSWORD)
    phone = tmp_path / "phone" / "jarvis.db"
    phone.parent.mkdir()
    stage_restore(backup, _PASSWORD, phone, Fernet.generate_key().decode(), _MIGRATIONS)
    with sqlite3.connect(phone.with_name("jarvis.db.restore")) as db:
        rows = db.execute(
            "SELECT title, body, note_photos.id, content"
            " FROM notes JOIN note_photos ON note_id = notes.id"
        ).fetchall()
    db.close()
    # The ids stay, so the text still names its photo.
    assert rows == [("With a photo", body, photo_id, JPEG_BYTES)]


async def test_the_line_of_a_photo_is_no_text(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async with _client(tmp_path / "notes.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        note = await _create(client, headers)
        url = f"{BASE}/{note['id']}"
        ids = []
        for _ in range(2):
            added = await client.post(f"{url}/photos", headers=headers, json=PHOTO)
            ids.append(added.json()["id"])
        first, second = (f"![photo]({photo_id})" for photo_id in ids)

        async def write(body: str) -> dict[str, Any]:
            response = await client.patch(url, headers=headers, json={"body": body})
            assert response.status_code == 200, response.text
            return response.json()

        only = await write(f"{first}\n{second}")
        assert (only["name"], only["preview"]) == ("", "")
        await _configure_slot(client, headers, "openai")
        response = await client.post(f"{url}/summary", headers=headers)
        assert (response.status_code, _code(response)) == (400, "NOTE_WITHOUT_TEXT")
        response = await client.post(f"/api/v1/cards/from-note/{note['id']}", headers=headers)
        assert (response.status_code, _code(response)) == (400, "NOTE_WITHOUT_TEXT")

        body = f"{first}\n# Rumus\nsee ![photo](x)\n{second}\nSST"
        written = await write(body)
        assert written["body"] == body
        assert (written["name"], written["preview"]) == ("Rumus", "see ![photo](x)\nSST")
        # Neither the word in the line nor the id of the photo is found.
        assert await _names(client, headers, q=ids[0]) == []
        assert await _names(client, headers, q="rumus sst") == ["Rumus"]
        found = (await client.get(BASE, headers=headers, params={"q": "sst"})).json()
        assert found["items"][0]["preview"] == "Rumus see ![photo](x) SST"

        stub = _VisionProviderStub(monkeypatch, "Short")
        assert (await client.post(f"{url}/summary", headers=headers)).status_code == 200
        sent = stub.bodies[0]["messages"][-1]["content"]
        assert sent.endswith("\n\nRumus\nsee ![photo](x)\nSST")

        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:
            read = await dispatch_tool_call(
                db, user_id, tool_name="read_note", arguments={"note_id": note["id"]}
            )
            assert read.output["body"] == "[photo]\n# Rumus\nsee ![photo](x)\n[photo]\nSST"
            # What the assistant adds goes below the last photo.
            await write(f"SST\n{first}\n{second}")
            added = await dispatch_tool_call(
                db,
                user_id,
                tool_name="update_note",
                arguments={"note_id": note["id"], "add_text": "SSB"},
            )
            assert added.proposal.status == "executed"
        await engine.dispose()
        assert (await client.get(url, headers=headers)).json()["body"] == (
            f"SST\n{first}\n{second}\nSSB"
        )

        # A deleted photo takes its line along.
        assert (await client.delete(f"{url}/photos/{ids[0]}", headers=headers)).status_code == 204
        left = (await client.get(url, headers=headers)).json()
        assert (left["body"], left["photo_ids"]) == (f"SST\n{second}\nSSB", [ids[1]])


async def test_the_assistant_reads_and_writes_notes(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:

            async def call(tool: str, **arguments: Any) -> Any:
                return await dispatch_tool_call(db, user_id, tool_name=tool, arguments=arguments)

            async def body_of(note_id: str) -> dict[str, Any]:
                return (await client.get(f"{BASE}/{note_id}", headers=headers)).json()

            assert (await call("create_note", title=" ", body=" ")).state == "failed"
            made = await call("create_note", title="Belanja", body="- [ ] Telur", course="Rumah")
            assert made.proposal.status == "executed" and made.proposal.can_undo
            note_id = made.proposal.result["note_id"]

            listed = await call("list_notes", query="telur")
            assert [n["id"] for n in listed.output["items"]] == [note_id]
            read = await call("read_note", note_id=note_id)
            assert (read.output["body"], read.output["is_cut"]) == ("- [ ] Telur", False)
            assert (await call("read_note", note_id="missing")).state == "failed"

            # It adds, and an undo takes away no more than what it added.
            added = await call(
                "update_note", note_id=note_id, add_text="- [ ] Susu", title="Toko", body="gone"
            )
            assert added.proposal.payload["note_title"] == "Belanja"
            note = await body_of(note_id)
            assert (note["title"], note["body"]) == ("Toko", "- [ ] Telur\n- [ ] Susu")
            await client.patch(
                f"{BASE}/{note_id}", headers=headers, json={"body": note["body"] + "\n- [ ] Roti"}
            )
            await undo_action_proposal(db, user_id, added.proposal.id)
            note = await body_of(note_id)
            assert (note["title"], note["body"]) == ("Belanja", "- [ ] Telur\n- [ ] Roti")
            too_long = await call("update_note", note_id=note_id, add_text="a" * 100_000)
            assert too_long.state == "failed"

            reminder = await call(
                "create_reminder",
                title="Belanja",
                note_id=note_id,
                remind_at=(utcnow() + timedelta(days=1)).isoformat(),
            )
            reminder_id = reminder.proposal.result["reminder_id"]
            asked = await call("delete_note", note_id=note_id)
            assert asked.proposal.status == "pending"
            assert asked.proposal.payload["note_title"] == "Belanja"
            deleted = await approve_action_proposal(db, user_id, asked.proposal.id)
            assert deleted.can_undo and await _names(client, headers) == []
            await undo_action_proposal(db, user_id, asked.proposal.id)
            assert (await body_of(note_id)) | {"updated_at": 0} == note | {"updated_at": 0}
            back = await client.get(f"/api/v1/reminders/{reminder_id}", headers=headers)
            assert back.json()["note_id"] == note_id

            # Photos are not kept for an undo, and the question says that there are some.
            await client.post(f"{BASE}/{note_id}/photos", headers=headers, json=PHOTO)
            asked = await call("delete_note", note_id=note_id)
            assert asked.proposal.payload["photo_count"] == 1
            deleted = await approve_action_proposal(db, user_id, asked.proposal.id)
            assert deleted.status == "executed" and not deleted.can_undo
        await engine.dispose()


async def test_a_long_note_is_cut_for_the_assistant(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        note = await _create(client, headers, body="a" * 20_001)
        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:
            read = await dispatch_tool_call(
                db, user_id, tool_name="read_note", arguments={"note_id": note["id"]}
            )
        await engine.dispose()
        assert (len(read.output["body"]), read.output["is_cut"]) == (20_000, True)


def test_the_migration_keeps_the_reminders(tmp_path: Path) -> None:
    path = tmp_path / "migration.db"

    def run(*args: str) -> None:
        result = _run_alembic(path, *args)
        assert result.returncode == 0, result.stderr

    def query(*statements: str) -> list[tuple[Any, ...]]:
        with sqlite3.connect(path) as db:
            for statement in statements:
                rows = db.execute(statement).fetchall()
        db.close()
        return rows

    now = "2026-12-01 00:00:00"
    reminder = (
        "INSERT INTO reminders (id, user_id, title, remind_at, status, created_at, updated_at{})"
        " VALUES ('{}', 'u', 'R', '" + now + "', 'scheduled', '" + now + "', '" + now + "'{})"
    )
    run("upgrade", "0014")
    query(
        "INSERT INTO users (id, username, email, password_hash, role, is_active, created_at,"
        f" updated_at) VALUES ('u', 'u', 'u@x.test', 'h', 'owner', 1, '{now}', '{now}')",
        reminder.format("", "r1", ""),
    )
    run("upgrade", "head")
    query(
        "INSERT INTO notes (id, user_id, title, body, is_pinned, created_at, updated_at)"
        f" VALUES ('n', 'u', 'N', '', 0, '{now}', '{now}')",
        "INSERT INTO note_photos (id, note_id, mime_type, size, created_at, content)"
        f" VALUES ('p', 'n', 'image/png', 1, '{now}', x'00')",
        reminder.format(", note_id", "r2", ", 'n'"),
    )
    run("downgrade", "0014")
    assert query("SELECT id FROM reminders ORDER BY id") == [("r1",), ("r2",)]
    run("upgrade", "head")
    assert query("SELECT id, note_id FROM reminders ORDER BY id") == [("r1", None), ("r2", None)]
    assert query("SELECT count(*) FROM notes") == [(0,)]


async def test_the_mark_of_a_list_is_no_part_of_the_name(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, _):
        headers, _uid = await _setup_owner(client)
        note = await _create(client, headers, body="- Eggs\n  - Milk\n12. Rice\n-no")
        assert (note["name"], note["preview"]) == ("Eggs", "Milk\nRice\n-no")


@pytest.mark.parametrize(
    ("written", "read"),
    [
        ("**bold** and *italic*, ~~gone~~.", "bold and italic, gone."),
        ("***both*** (~~**x y**~~)", "both (x y)"),
        ("2*3*4 = 24, 2 * 3 * 4", "2*3*4 = 24, 2 * 3 * 4"),
        ("*.txt and *.md in src/*.js, lib/*", "*.txt and *.md in src/*.js, lib/*"),
        ("**kwargs, **args and a~~b~~c", "**kwargs, **args and a~~b~~c"),
        ("*one\ntwo*", "*one\ntwo*"),
        ("~5 to ~10 **🎉 party**", "~5 to ~10 🎉 party"),
    ],
)
def test_marks_are_read_only_around_words(written: str, read: str) -> None:
    assert without_marks(written) == read


async def test_marks_are_no_text_in_lists_and_searches(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, _):
        headers, _ = await _setup_owner(client)
        body = "**Big** plan\n- [ ] ~~old~~ step\nsay *hello*: 2*3*4"
        note = await _create(client, headers, body=body)
        assert note["body"] == body
        assert note["name"] == "Big plan"
        assert note["preview"] == "say hello: 2*3*4"
        assert await _names(client, headers, q="hello:") == ["Big plan"]


async def test_a_note_has_a_colour_and_an_archive(tmp_path: Path) -> None:
    async with _client(tmp_path / "notes.db") as (client, cfg):
        headers, user_id = await _setup_owner(client)
        kept = await _create(client, headers, title="Kept plan")
        old = await _create(client, headers, title="Old plan", color="blue")
        assert (kept["color"], kept["is_archived"]) == (None, False)
        url = f"{BASE}/{old['id']}"

        wrong = await client.patch(url, headers=headers, json={"color": "pink"})
        assert wrong.status_code == 422
        changed = await client.patch(url, headers=headers, json={"is_archived": True})
        assert (changed.json()["color"], changed.json()["is_archived"]) == ("blue", True)

        assert await _names(client, headers) == ["Kept plan"]
        assert await _names(client, headers, archived=True) == ["Old plan"]
        assert await _names(client, headers, q="plan") == ["Kept plan", "Old plan"]
        assert await _names(client, headers, q="plan", archived=False) == ["Kept plan"]

        engine = build_engine(cfg)
        async with build_session_factory(engine)() as db:
            for args, found in (({}, 1), ({"query": "plan"}, 1), ({"include_archived": True}, 2)):
                result = await dispatch_tool_call(
                    db, user_id, tool_name="list_notes", arguments=args
                )
                assert result.output["total"] == found, args
        await engine.dispose()

        cleared = await client.patch(url, headers=headers, json={"color": None})
        assert (cleared.json()["color"], cleared.json()["is_archived"]) == (None, True)


def test_old_notes_are_not_archived_by_the_migration(tmp_path: Path) -> None:
    path = tmp_path / "old.db"
    now = "2026-12-28 00:00:00"

    def run(*args: str) -> None:
        result = _run_alembic(path, *args)
        assert result.returncode == 0, result.stderr

    def query(*statements: str) -> list[tuple[Any, ...]]:
        with sqlite3.connect(path) as db:
            for statement in statements:
                rows = db.execute(statement).fetchall()
        db.close()
        return rows

    run("upgrade", "0027")
    query(
        "INSERT INTO users (id, username, email, password_hash, role, is_active, created_at,"
        f" updated_at) VALUES ('u', 'u', 'u@x.test', 'h', 'owner', 1, '{now}', '{now}')",
        "INSERT INTO notes (id, user_id, title, body, is_pinned, created_at, updated_at)"
        f" VALUES ('n', 'u', 'Before', 'text', 0, '{now}', '{now}')",
    )
    run("upgrade", "head")
    rows = query("SELECT title, body, color, is_archived FROM notes")
    assert rows == [("Before", "text", None, 0)]
    run("downgrade", "0027")
    assert query("SELECT title, body FROM notes") == [("Before", "text")]
