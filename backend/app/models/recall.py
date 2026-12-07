"""Recall history: the conversations someone has had with their own memories.

A conversation is a title and the turns under it. It is stored as one document
— the list view needs only the summary fields and reads those alone, and a
conversation is opened far less often than it is listed.

Everything here is content. A question says what someone was wondering about
their own life, an answer quotes their memories back, and the title is the
first question. None of it may reach an `/admin` response (see
`tests/test_admin_privacy.py`).
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Literal

from pydantic import BaseModel, Field

from app.models.chat import Citation

# Long enough to be the question, short enough for one line of a list.
MAX_RECALL_TITLE_LEN = 60

# A conversation is one document, and a document has a size limit. Past this a
# conversation is full and the next exchange starts a new one.
MAX_RECALL_MESSAGES = 200

# One turn's text. A typed question has no other cap, and one enormous paste
# should not be able to fill the document on its own.
MAX_RECALL_TEXT_LEN = 8000


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


class RecallMessage(BaseModel):
    role: Literal["user", "assistant"]
    text: str
    citations: list[Citation] = Field(default_factory=list)
    # Set on an answer drawn from one journal — see `ChatResponse`.
    journal_id: str = ""
    journal_name: str = ""
    # Said aloud in voice mode rather than typed. The text is then a transcript
    # of the audio, and can be imperfect in the way transcripts are.
    spoken: bool = False
    at: datetime = Field(default_factory=_utcnow)


class RecallSummary(BaseModel):
    """One row of the history list. Defaults throughout, so a document caught
    half-written still lists rather than failing the whole page."""

    id: str
    title: str = ""
    created_at: datetime = Field(default_factory=_utcnow)
    # When it was last added to. The list is ordered and filtered by this, so a
    # conversation picked up again after a month counts as recent.
    updated_at: datetime = Field(default_factory=_utcnow)
    message_count: int = 0


class RecallConversation(RecallSummary):
    messages: list[RecallMessage] = Field(default_factory=list)

    def summary(self) -> RecallSummary:
        return RecallSummary(**self.model_dump(exclude={"messages"}))


__all__ = [
    "MAX_RECALL_MESSAGES",
    "MAX_RECALL_TEXT_LEN",
    "MAX_RECALL_TITLE_LEN",
    "RecallConversation",
    "RecallMessage",
    "RecallSummary",
]
