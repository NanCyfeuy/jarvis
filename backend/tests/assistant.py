"""An assistant for the tests: its tools, with what the user then does with the cards."""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any

from httpx import AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import build_engine, build_session_factory
from app.schemas.autonomy import ActionProposalOut
from app.services.autonomy import approve_action_proposal, undo_action_proposal
from app.services.tools import dispatch_tool_call
from tests.test_core_crud import _make_client, _register_user, _setup_owner


class Assistant:
    def __init__(
        self,
        client: AsyncClient,
        db: AsyncSession,
        owner: tuple[dict[str, str], str],
        other: tuple[dict[str, str], str],
    ) -> None:
        self.client = client
        self.db = db
        self.headers, self.user_id = owner
        self.other_headers, self.other_id = other

    async def get(self, path: str, **params: Any) -> Any:
        found = await self.client.get(f"/api/v1{path}", headers=self.headers, params=params)
        assert found.status_code == 200, found.text
        return found.json()

    async def send(self, method: str, path: str, body: Any = None, *, other: bool = False) -> Any:
        headers = self.other_headers if other else self.headers
        sent = await self.client.request(method, f"/api/v1{path}", headers=headers, json=body)
        assert sent.is_success, sent.text
        return sent.json() if sent.content else None

    async def call(self, tool: str, *, require_approval: bool = False, **args: Any) -> Any:
        self.db.expire_all()
        return await dispatch_tool_call(
            self.db,
            self.user_id,
            conversation_id=None,
            tool_name=tool,
            arguments=args,
            require_approval=require_approval,
        )

    async def fails(self, tool: str, **args: Any) -> str:
        """What the assistant is told when it cannot be done."""
        result = await self.call(tool, **args)
        assert result.state == "failed" and result.proposal is None, result.output
        return result.output["error"]

    async def runs(self, tool: str, **args: Any) -> ActionProposalOut:
        """Done at once."""
        result = await self.call(tool, **args)
        assert result.state == "completed", result.output
        assert result.proposal is not None and result.proposal.status == "executed"
        return result.proposal

    async def asks(self, tool: str, **args: Any) -> ActionProposalOut:
        """Left for the user to approve."""
        result = await self.call(tool, **args)
        assert result.state == "completed", result.output
        assert result.proposal is not None and result.proposal.status == "pending"
        return result.proposal

    async def approve(self, proposal: ActionProposalOut, **changes: Any) -> ActionProposalOut:
        self.db.expire_all()
        return await approve_action_proposal(self.db, self.user_id, proposal.id, changes or None)

    async def undo(self, proposal: ActionProposalOut) -> ActionProposalOut:
        self.db.expire_all()
        assert proposal.can_undo
        return await undo_action_proposal(self.db, self.user_id, proposal.id)


@asynccontextmanager
async def assistant(tmp_path: Path) -> AsyncIterator[Assistant]:
    make_client = asynccontextmanager(_make_client)
    async with make_client(tmp_path / "assistant.db", allow_signup=True) as (client, cfg):
        owner = await _setup_owner(client)
        other = await _register_user(client, "other@example.com", "other")
        engine = build_engine(cfg)
        try:
            async with build_session_factory(engine)() as db:
                yield Assistant(client, db, owner, other)
        finally:
            await engine.dispose()
