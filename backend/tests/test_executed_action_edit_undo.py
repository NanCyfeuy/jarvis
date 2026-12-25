"""Undo removes the created object also after it was edited."""

from pathlib import Path

import pytest

from tests.test_action_integrity import _chat
from tests.test_memory_retrieval import _make_client, _setup_owner


@pytest.mark.anyio
@pytest.mark.parametrize(
    ("kind", "payload"),
    [
        ("task", {"title": "Buy milk"}),
        ("reminder", {"title": "Buy milk", "remind_at": "2099-01-02T03:04:00Z"}),
    ],
)
async def test_undo_after_edit_removes_the_object(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, kind: str, payload: dict[str, str]
) -> None:
    async for client, _cfg in _make_client(tmp_path / "undo.db"):
        headers, _uid = await _setup_owner(client)
        events = await _chat(client, headers, monkeypatch, [[(f"create_{kind}", payload)]])
        event = events[0][1]
        url = f"/api/v1/{kind}s/{event['result'][f'{kind}_id']}"
        edited = await client.patch(url, headers=headers, json={"title": "Buy oat milk"})
        assert edited.status_code == 200
        assert (await client.get(url, headers=headers)).json()["title"] == "Buy oat milk"
        undone = await client.post(
            f"/api/v1/actions/{event['proposal_id']}/undo", headers=headers
        )
        assert undone.status_code == 200
        assert (await client.get(url, headers=headers)).status_code == 404
