"""Asking before a guess, and what the user changes on an approval card."""

from pathlib import Path
from typing import Any

import pytest
from fastapi import HTTPException

from app.services.context_builder import build_chat_messages
from app.services.llm_config import ResolvedLLMConfig
from tests.assistant import Assistant, assistant


async def _wallet(ai: Assistant, name: str, *, other: bool = False) -> str:
    return (await ai.send("POST", "/finance/wallets", {"name": name}, other=other))["id"]


def _income(**more: Any) -> dict[str, Any]:
    return {"tx_type": "income", "amount": 50000, "description": "Cash", **more}


async def test_the_only_wallet_is_used_and_a_missing_category_is_asked(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        for raw in (None, "jajan"):
            extra = {"category": raw} if raw else {}
            result = await ai.call("record_transaction", **_income(**extra))
            assert result.proposal is None
            assert result.output["error"] == "CATEGORY_UNDECIDED"
            assert "Salary" in result.output["available_categories"]
        done = await ai.runs("record_transaction", **_income(category="salary", wallet="dompet"))
        wallets = (await ai.get("/finance/wallets"))["items"]
        assert done.payload["wallet_id"] == wallets[0]["id"]


async def test_one_question_for_the_wallet_and_the_category(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.get("/finance/wallets")
        await _wallet(ai, "BCA")
        result = await ai.call("record_transaction", **_income(wallet="my wallet"))
        assert result.proposal is None
        assert result.output["error"] == "WALLET_UNDECIDED"
        assert "BCA" in result.output["available_wallets"]
        assert result.output["available_categories"]
        rule = await ai.call(
            "create_recurring_transaction",
            **_income(category="salary", frequency="monthly", start_date="2030-01-01"),
        )
        assert rule.output["error"] == "WALLET_UNDECIDED"


async def test_a_wallet_named_dompet_is_that_wallet(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.get("/finance/wallets")
        dompet = await _wallet(ai, "Dompet")
        done = await ai.runs("record_transaction", **_income(category="other", wallet="dompet"))
        assert done.payload["wallet_id"] == dompet


async def test_edited_values_are_what_is_stored(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        await ai.get("/finance/wallets")
        bca = await _wallet(ai, "BCA")
        card = await ai.asks(
            "record_transaction",
            require_approval=True,
            **_income(category="other", wallet="Main Wallet", currency="IDR"),
        )
        done = await ai.approve(
            card, wallet_id=bca, category="food", tx_type="expense", notes=None
        )
        assert done.payload["wallet_name"] == "BCA"
        assert done.result is not None
        stored = done.result["transaction"]
        assert (stored["wallet_id"], stored["category"], stored["tx_type"]) == (
            bca,
            "food",
            "expense",
        )


async def test_a_wallet_of_another_user_is_refused(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        theirs = await _wallet(ai, "Theirs", other=True)
        card = await ai.asks(
            "record_transaction", require_approval=True, **_income(category="other")
        )
        with pytest.raises(HTTPException) as refused:
            await ai.approve(card, wallet_id=theirs)
        assert refused.value.status_code == 404
        assert (await ai.get("/finance/transactions"))["total"] == 0


async def test_a_main_task_renamed_on_the_card_is_renamed(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        main = await ai.send("POST", "/tasks", {"title": "Move house"})
        card = await ai.asks(
            "propose_task_breakdown",
            require_approval=True,
            project_title="Move house",
            tasks=[{"title": "Pack"}],
        )
        done = await ai.approve(card, project_title="Move out", tasks=[{"title": "Pack books"}])
        titles = {item["id"]: item["title"] for item in (await ai.get("/tasks"))["items"]}
        assert titles[main["id"]] == "Move out"
        assert "Pack books" in titles.values()
        await ai.undo(done)
        titles = {item["id"]: item["title"] for item in (await ai.get("/tasks"))["items"]}
        assert titles == {main["id"]: "Move house"}


async def test_the_prompt_names_the_model_of_the_turn(tmp_path: Path) -> None:
    async with assistant(tmp_path) as ai:
        llm = ResolvedLLMConfig(
            slot="smart",
            provider="gemini",
            model_name="gemini-test-model",
            base_url=None,
            api_key="k",
            source="user",
        )
        messages = await build_chat_messages(
            ai.db, ai.user_id, "none", user_message="Which model are you?", llm=llm
        )
        assert "'gemini-test-model' from Google" in messages[0]["content"]
        assert "ask one short question" in messages[0]["content"]
