"""add finance wallets, transfers, and transaction wallet_id

Revision ID: 0006
Revises: 0005
Create Date: 2026-12-24

"""

from collections import defaultdict
from collections.abc import Sequence
from datetime import UTC, datetime
from decimal import Decimal
from uuid import uuid4

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0006"
down_revision: str | None = "0005"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "finance_wallets",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "user_id",
            sa.String(36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("name", sa.String(60), nullable=False),
        sa.Column("normalized_name", sa.String(180), nullable=False),
        sa.Column("wallet_type", sa.String(24), nullable=False),
        sa.Column("icon", sa.String(32), nullable=False),
        sa.Column("color", sa.String(7), nullable=False),
        sa.Column("currency", sa.String(8), nullable=False),
        sa.Column("initial_balance", sa.Numeric(14, 2), nullable=False),
        sa.Column("sort_order", sa.Integer(), nullable=False),
        sa.Column("is_default", sa.Boolean(), nullable=False),
        sa.Column("is_archived", sa.Boolean(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint(
            "user_id",
            "normalized_name",
            name="uq_finance_wallets_user_normalized_name",
        ),
    )
    op.create_index("ix_finance_wallets_user_id", "finance_wallets", ["user_id"])
    op.create_index(
        "ix_finance_wallets_user_order",
        "finance_wallets",
        ["user_id", "sort_order", "created_at"],
    )
    op.create_index(
        "uq_finance_wallets_user_default",
        "finance_wallets",
        ["user_id"],
        unique=True,
        sqlite_where=sa.text("is_default = 1"),
        postgresql_where=sa.text("is_default IS TRUE"),
    )

    op.create_table(
        "finance_transfers",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column(
            "user_id",
            sa.String(36),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "from_wallet_id",
            sa.String(36),
            sa.ForeignKey("finance_wallets.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "to_wallet_id",
            sa.String(36),
            sa.ForeignKey("finance_wallets.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("amount", sa.Numeric(14, 2), nullable=False),
        sa.Column("currency", sa.String(8), nullable=False),
        sa.Column("occurred_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("notes", sa.Text(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_finance_transfers_user_id", "finance_transfers", ["user_id"])
    op.create_index(
        "ix_finance_transfers_from_wallet_id",
        "finance_transfers",
        ["from_wallet_id"],
    )
    op.create_index(
        "ix_finance_transfers_to_wallet_id",
        "finance_transfers",
        ["to_wallet_id"],
    )
    op.create_index(
        "ix_finance_transfers_user_occurred",
        "finance_transfers",
        ["user_id", "occurred_at"],
    )

    with op.batch_alter_table("finance_transactions") as batch_op:
        batch_op.add_column(sa.Column("wallet_id", sa.String(36), nullable=True))

    # Backfill wallets for existing transactions (skipped in offline --sql mode)
    if not op.get_context().as_sql:
        bind = op.get_bind()
        tx_table = sa.table(
            "finance_transactions",
            sa.column("user_id", sa.String(36)),
            sa.column("currency", sa.String(8)),
            sa.column("wallet_id", sa.String(36)),
        )
        wallet_table = sa.table(
            "finance_wallets",
            sa.column("id", sa.String(36)),
            sa.column("user_id", sa.String(36)),
            sa.column("name", sa.String(60)),
            sa.column("normalized_name", sa.String(180)),
            sa.column("wallet_type", sa.String(24)),
            sa.column("icon", sa.String(32)),
            sa.column("color", sa.String(7)),
            sa.column("currency", sa.String(8)),
            sa.column("initial_balance", sa.Numeric(14, 2)),
            sa.column("sort_order", sa.Integer()),
            sa.column("is_default", sa.Boolean()),
            sa.column("is_archived", sa.Boolean()),
            sa.column("created_at", sa.DateTime(timezone=True)),
            sa.column("updated_at", sa.DateTime(timezone=True)),
        )

        rows = bind.execute(
            sa.select(
                tx_table.c.user_id,
                tx_table.c.currency,
                sa.func.count().label("tx_count"),
            ).group_by(tx_table.c.user_id, tx_table.c.currency)
        ).fetchall()

        by_user: dict[str, list[tuple[str, int]]] = defaultdict(list)
        for row in rows:
            by_user[row[0]].append((row[1], int(row[2])))

        now = datetime.now(UTC)
        for user_id, currency_counts in by_user.items():
            currency_counts.sort(key=lambda item: (-item[1], item[0]))
            for sort_order, (currency, _count) in enumerate(currency_counts):
                is_default = sort_order == 0
                wallet_id = str(uuid4())
                name = "Main Wallet" if is_default else f"Main Wallet ({currency})"
                bind.execute(
                    sa.insert(wallet_table).values(
                        id=wallet_id,
                        user_id=user_id,
                        name=name,
                        normalized_name=name.casefold(),
                        wallet_type="cash",
                        icon="wallet",
                        color="#2563EB",
                        currency=currency,
                        initial_balance=Decimal("0.00"),
                        sort_order=sort_order,
                        is_default=is_default,
                        is_archived=False,
                        created_at=now,
                        updated_at=now,
                    )
                )
                bind.execute(
                    sa.update(tx_table)
                    .where(
                        tx_table.c.user_id == user_id,
                        tx_table.c.currency == currency,
                    )
                    .values(wallet_id=wallet_id)
                )

    with op.batch_alter_table("finance_transactions") as batch_op:
        batch_op.alter_column("wallet_id", existing_type=sa.String(36), nullable=False)
        batch_op.create_foreign_key(
            "fk_finance_transactions_wallet_id",
            "finance_wallets",
            ["wallet_id"],
            ["id"],
            ondelete="CASCADE",
        )
        batch_op.create_index("ix_finance_transactions_wallet_id", ["wallet_id"])


def downgrade() -> None:
    with op.batch_alter_table("finance_transactions") as batch_op:
        batch_op.drop_index("ix_finance_transactions_wallet_id")
        batch_op.drop_constraint("fk_finance_transactions_wallet_id", type_="foreignkey")
        batch_op.drop_column("wallet_id")

    op.drop_index("ix_finance_transfers_user_occurred", table_name="finance_transfers")
    op.drop_index("ix_finance_transfers_to_wallet_id", table_name="finance_transfers")
    op.drop_index("ix_finance_transfers_from_wallet_id", table_name="finance_transfers")
    op.drop_index("ix_finance_transfers_user_id", table_name="finance_transfers")
    op.drop_table("finance_transfers")

    op.drop_index("uq_finance_wallets_user_default", table_name="finance_wallets")
    op.drop_index("ix_finance_wallets_user_order", table_name="finance_wallets")
    op.drop_index("ix_finance_wallets_user_id", table_name="finance_wallets")
    op.drop_table("finance_wallets")
