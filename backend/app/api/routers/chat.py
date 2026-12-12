from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException

from app.core.activity import track_activity
from app.core.quotas import record_text_recall_quietly, text_recall_refusal
from app.core.security import CurrentUser, get_current_user
from app.models.chat import ChatRequest, ChatResponse
from app.pipeline.rag import answer_question
from app.pipeline.recall_history import record_exchange_quietly

router = APIRouter(prefix="/chat", tags=["chat"], dependencies=[Depends(track_activity)])


@router.post("", response_model=ChatResponse)
def ask(
    body: ChatRequest,
    user: CurrentUser = Depends(get_current_user),
) -> ChatResponse:
    """Ask anything about your past memories (text RAG). Voice uses the /live WebSocket.

    The exchange is kept in recall history under the conversation it belongs to
    (see `/recalls`). That happens after the answer exists and cannot fail the
    request: someone who asked a question gets the answer either way.
    """
    from app.services.firestore import get_repository

    repo = get_repository()
    # Refused before the model is called: the allowance is there to bound what
    # answering costs, so a question over it must not cost anything either.
    refused = text_recall_refusal(repo, user.uid)
    if refused is not None:
        raise HTTPException(status_code=429, detail=refused)
    resp = answer_question(user.uid, body)
    # Counted only once there is an answer: a question that failed to be
    # answered has not used anything up.
    record_text_recall_quietly(repo, user.uid)
    resp.conversation_id = record_exchange_quietly(
        user.uid,
        body.conversation_id,
        body.question,
        resp.answer,
        resp.citations,
        journal_id=resp.journal_id,
        journal_name=resp.journal_name,
    )
    return resp
