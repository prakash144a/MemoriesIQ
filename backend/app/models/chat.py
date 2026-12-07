from __future__ import annotations

from datetime import date

from pydantic import BaseModel, Field

from app.models.recording import RecordingSource

# What a client may send as a conversation id. The app makes one up when a
# conversation starts, so that typed and spoken turns can be filed under the same
# conversation without a round trip to ask the server for a name. It is only
# ever used as a document id under the caller's own `users/{uid}`.
CONVERSATION_ID_PATTERN = r"^[A-Za-z0-9_-]{8,64}$"


class ChatRequest(BaseModel):
    question: str
    # Optional date filter to scope retrieval (e.g. "trips this year").
    date_from: date | None = None
    date_to: date | None = None
    # "auto" matches the question language; or an ISO code like "en".
    answer_language: str | None = None
    top_k: int | None = None
    # Which journal to answer from. Three-state, and the distinction matters:
    #   None  -> no scope chosen; the question itself may name one
    #   ""    -> the user explicitly asked across everything; do not infer
    #   "abc" -> that journal, and only that journal
    journal_id: str | None = None
    # Which conversation this question belongs to, so recall history can keep
    # the exchange under it. The app makes the id up when a conversation starts;
    # a client that sends none has each question kept as a conversation of its
    # own. Nothing about answering depends on it — every question is still
    # answered alone.
    conversation_id: str | None = Field(default=None, pattern=CONVERSATION_ID_PATTERN)


class Citation(BaseModel):
    recording_id: str
    event_date: date
    snippet: str
    score: float
    # So the client knows whether to offer playback. Without it a cited typed
    # memory renders a play button that can only fail.
    source: RecordingSource = RecordingSource.voice


class ChatResponse(BaseModel):
    answer: str
    citations: list[Citation] = Field(default_factory=list)
    # Which journal this answer came from, empty when it drew on everything.
    # Echoed back because the scope may have been inferred from the question,
    # and an answer narrowed without saying so is an answer that looks wrong.
    journal_id: str = ""
    journal_name: str = ""
    # The conversation the exchange was kept under. Usually the one sent; a new
    # one when none was sent or the one sent was full, which is why the client
    # carries on under whatever comes back.
    conversation_id: str = ""
