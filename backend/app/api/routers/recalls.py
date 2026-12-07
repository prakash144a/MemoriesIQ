"""Recall history: the conversations someone has had with their memories.

Read and delete only. A conversation is written as a side effect of asking — by
`POST /chat` and by a voice session on `/live` — never through this router, so
there is no way to put words into a history that were not actually exchanged.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query, status

from app.core.activity import track_activity
from app.core.security import CurrentUser, get_current_user
from app.models.recall import RecallConversation, RecallSummary
from app.pipeline.recall_history import list_history
from app.services.firestore import get_repository

router = APIRouter(prefix="/recalls", tags=["recalls"], dependencies=[Depends(track_activity)])


@router.get("", response_model=list[RecallSummary])
def list_recalls(
    days: int = Query(
        default=30,
        ge=0,
        le=36500,
        description="How far back to look, by when a conversation was last added to. 0 for all.",
    ),
    q: str = Query(default="", max_length=100, description="Text to find in the title."),
    user: CurrentUser = Depends(get_current_user),
) -> list[RecallSummary]:
    """Past conversations, most recently active first — titles, not turns."""
    return list_history(user.uid, days=days, query=q)


@router.get("/{conversation_id}", response_model=RecallConversation)
def get_recall(
    conversation_id: str,
    user: CurrentUser = Depends(get_current_user),
) -> RecallConversation:
    conversation = get_repository().get_recall(user.uid, conversation_id)
    if conversation is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Recall not found")
    return conversation


@router.delete("/{conversation_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_recall(
    conversation_id: str,
    user: CurrentUser = Depends(get_current_user),
) -> None:
    """Erase one conversation. The memories it drew on are not touched."""
    if not get_repository().delete_recall(user.uid, conversation_id):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Recall not found")
