"""Recall history: keep each exchange, list them, and forget what a deleted memory said.

The answering itself is unchanged and knows nothing about this — `pipeline.rag`
still answers each question on its own, with nothing carried between them. This
module only writes down what was asked and what was answered, afterwards.
"""

from __future__ import annotations

import logging
import re
import uuid
from datetime import datetime, timedelta, timezone

from app.models.chat import CONVERSATION_ID_PATTERN, Citation
from app.models.recall import (
    MAX_RECALL_MESSAGES,
    MAX_RECALL_TEXT_LEN,
    MAX_RECALL_TITLE_LEN,
    RecallMessage,
    RecallSummary,
)
from app.services.firestore import get_repository

log = logging.getLogger(__name__)

_CONVERSATION_ID_RE = re.compile(CONVERSATION_ID_PATTERN)

# What a conversation is called when its first turn had no words to take a
# title from — a spoken one the transcript missed.
UNTITLED = "Voice recall"


def valid_conversation_id(value: object) -> str | None:
    """A client-supplied conversation id, or None when it is not usable as one."""
    if isinstance(value, str) and _CONVERSATION_ID_RE.match(value):
        return value
    return None


def title_for(question: str) -> str:
    """A conversation's title: its first question, on one line, cut at a word.

    Not a model call. The question is already what the conversation is about in
    the person's own words, which is what they will search for later, and a
    title that costs nothing can be given to every conversation.
    """
    text = " ".join(question.split())
    if not text:
        return UNTITLED
    if len(text) <= MAX_RECALL_TITLE_LEN:
        return text
    cut = text[:MAX_RECALL_TITLE_LEN]
    # Back to the last whole word, unless that would throw most of it away.
    head, _, _ = cut.rpartition(" ")
    if len(head) >= MAX_RECALL_TITLE_LEN // 2:
        cut = head
    return cut.rstrip(" ,.;:!?-") + "…"


def record_exchange(
    uid: str,
    conversation_id: str | None,
    question: str,
    answer: str,
    citations: list[Citation] | None = None,
    *,
    journal_id: str = "",
    journal_name: str = "",
    spoken: bool = False,
) -> str:
    """File one question and its answer under a conversation. Returns its id.

    The id is the caller's when it gave one and a new one otherwise, so a client
    that knows nothing about conversations still has every question kept — each
    as a conversation of its own. A conversation that is full is left as it is
    and the exchange starts another; the caller is told which, and carries on
    under the id it gets back.
    """
    repo = get_repository()
    now = datetime.now(timezone.utc)
    cid = conversation_id or uuid.uuid4().hex

    existing = repo.get_recall(uid, cid)
    if existing is not None and len(existing.messages) + 2 > MAX_RECALL_MESSAGES:
        cid, existing = uuid.uuid4().hex, None

    messages: list[RecallMessage] = []
    question = question.strip()
    if question:
        messages.append(
            RecallMessage(role="user", text=question[:MAX_RECALL_TEXT_LEN], spoken=spoken, at=now)
        )
    messages.append(
        RecallMessage(
            role="assistant",
            text=answer[:MAX_RECALL_TEXT_LEN],
            citations=citations or [],
            journal_id=journal_id,
            journal_name=journal_name,
            spoken=spoken,
            at=now,
        )
    )
    # A title only for a conversation that is being created: one that exists
    # keeps the name it was given by its first question.
    repo.append_recall(uid, cid, messages, title_for(question) if existing is None else None, now)
    return cid


def record_exchange_quietly(uid: str, conversation_id: str | None, *args, **kwargs) -> str:
    """`record_exchange`, for a caller that already holds the answer.

    History is a record of the conversation, not part of it. If it cannot be
    written the person still gets the answer they asked for; the id they sent is
    handed back so the next exchange tries the same conversation again.
    """
    try:
        return record_exchange(uid, conversation_id, *args, **kwargs)
    except Exception:
        log.exception("failed to record a recall exchange for uid %s", uid)
        return conversation_id or ""


def list_history(uid: str, days: int = 30, query: str = "") -> list[RecallSummary]:
    """The conversations to show, most recently active first.

    `days` counts back from now over when a conversation was last added to; zero
    means all of them. `query` matches the title only, anywhere in it and in any
    case — never the turns, which is a deliberate limit on what a search box can
    surface from someone's history.
    """
    items = get_repository().list_recalls(uid)
    if days > 0:
        cutoff = datetime.now(timezone.utc) - timedelta(days=days)
        items = [c for c in items if c.updated_at >= cutoff]
    needle = query.strip().casefold()
    if needle:
        items = [c for c in items if needle in c.title.casefold()]
    items.sort(key=lambda c: c.updated_at, reverse=True)
    return items


def without_recording(messages: list[RecallMessage], recording_id: str) -> list[RecallMessage]:
    """The turns that are left once a memory's words are taken out.

    An answer that cited the memory goes, since it was written from it, and so
    does the question that drew it: left alone, the question would sit there
    unanswered, and it was about the memory too.
    """
    kept: list[RecallMessage] = []
    for message in messages:
        cites = message.role == "assistant" and any(
            c.recording_id == recording_id for c in message.citations
        )
        if not cites:
            kept.append(message)
            continue
        if kept and kept[-1].role == "user":
            kept.pop()
    return kept


def forget_recording(uid: str, recording_id: str) -> None:
    """Remove a deleted memory from every conversation that quoted it.

    Deleting a memory promises that nothing made from it survives. A saved
    answer is made from it — it paraphrases the memory and carries a snippet of
    it — so history is one more place its words have to be taken out of. A
    conversation that was about nothing else goes entirely.
    """
    repo = get_repository()
    for conversation in repo.list_recall_conversations(uid):
        kept = without_recording(conversation.messages, recording_id)
        if len(kept) == len(conversation.messages):
            continue
        if not kept:
            repo.delete_recall(uid, conversation.id)
            continue
        conversation.messages = kept
        conversation.message_count = len(kept)
        # The first question may be one of the turns that went, and the title was
        # taken from it.
        first = next((m.text for m in kept if m.role == "user"), "")
        conversation.title = title_for(first)
        repo.save_recall(uid, conversation)
