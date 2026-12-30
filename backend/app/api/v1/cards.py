from fastapi import APIRouter, Query, status

from app.api.deps import CurrentUserDep, DbSessionDep, SettingsDep
from app.schemas.card import (
    AnswerCard,
    CardOut,
    CardOverview,
    CardsCreate,
    CardSettingsUpdate,
    CardUpdate,
    DeckCards,
    DeckCreate,
    DeckOut,
    DeckUpdate,
    ReviewOut,
    SuggestedCards,
)
from app.services import card as service

router = APIRouter(prefix="/cards", tags=["cards"])


@router.get("/decks", response_model=CardOverview)
async def get_decks(current_user: CurrentUserDep, db: DbSessionDep) -> CardOverview:
    return await service.get_overview(db, current_user.id)


@router.post("/decks", response_model=DeckOut, status_code=status.HTTP_201_CREATED)
async def post_deck(req: DeckCreate, current_user: CurrentUserDep, db: DbSessionDep) -> DeckOut:
    return await service.create_deck(db, current_user.id, req)


@router.get("/decks/{deck_id}", response_model=DeckCards)
async def get_deck(deck_id: str, current_user: CurrentUserDep, db: DbSessionDep) -> DeckCards:
    return await service.get_deck_cards(db, current_user.id, deck_id)


@router.patch("/decks/{deck_id}", response_model=DeckOut)
async def patch_deck(
    deck_id: str, req: DeckUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> DeckOut:
    return await service.update_deck(db, current_user.id, deck_id, req)


@router.delete("/decks/{deck_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_deck(deck_id: str, current_user: CurrentUserDep, db: DbSessionDep) -> None:
    await service.delete_deck(db, current_user.id, deck_id)


@router.post(
    "/decks/{deck_id}/cards", response_model=DeckCards, status_code=status.HTTP_201_CREATED
)
async def post_cards(
    deck_id: str, req: CardsCreate, current_user: CurrentUserDep, db: DbSessionDep
) -> DeckCards:
    return await service.create_cards(db, current_user.id, deck_id, req)


@router.get("/review", response_model=ReviewOut)
async def get_review(
    current_user: CurrentUserDep,
    db: DbSessionDep,
    deck_id: str | None = Query(default=None, max_length=36),
) -> ReviewOut:
    return await service.get_review(db, current_user.id, deck_id)


@router.put("/settings", response_model=CardOverview)
async def put_settings(
    req: CardSettingsUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> CardOverview:
    await service.set_card_settings(db, current_user.id, req)
    return await service.get_overview(db, current_user.id)


@router.post("/from-note/{note_id}", response_model=SuggestedCards)
async def post_from_note(
    note_id: str, current_user: CurrentUserDep, db: DbSessionDep, settings: SettingsDep
) -> SuggestedCards:
    return await service.suggest_cards(db, current_user.id, note_id, settings)


@router.patch("/{card_id}", response_model=CardOut)
async def patch_card(
    card_id: str, req: CardUpdate, current_user: CurrentUserDep, db: DbSessionDep
) -> CardOut:
    return await service.update_card(db, current_user.id, card_id, req)


@router.delete("/{card_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_card(card_id: str, current_user: CurrentUserDep, db: DbSessionDep) -> None:
    await service.delete_card(db, current_user.id, card_id)


@router.post("/{card_id}/answer", response_model=CardOut)
async def post_answer(
    card_id: str, req: AnswerCard, current_user: CurrentUserDep, db: DbSessionDep
) -> CardOut:
    return await service.answer_card(db, current_user.id, card_id, req)
