"""Talk-to-AI real-time channel.

Carries two protocols on one socket, because they are two halves of the same
conversation and the client switches between them without reconnecting:

**Text** (unchanged) — the client sends ``{"question": ...}`` and gets one
``ChatResponse`` back. This is the Recall screen's chat.

**Audio** — the client sends ``{"type": "audio_start"}``, then streams raw
microphone PCM as binary frames. It gets binary PCM back to play, plus JSON
frames for transcripts, citations, interruptions and turn boundaries. The bridge
to Gemini Live lives in ``services.live``; this router is only the wire.

Binary frames are audio and JSON frames are control — that is the whole framing
rule, in both directions.
"""

from __future__ import annotations

import asyncio
import contextlib
import json

from fastapi import APIRouter, Query, WebSocket, WebSocketDisconnect

from app.core.config import get_settings
from app.core.quotas import record_text_recall_quietly, text_recall_refusal, voice_recall_budget
from app.core.security import CurrentUser
from app.models.chat import ChatRequest, Citation
from app.pipeline.rag import answer_question
from app.pipeline.recall_history import record_exchange_quietly, valid_conversation_id
from app.services.live import LiveEvent, LiveSession, open_live_session

router = APIRouter(tags=["live"])


def _holds_the_session(uid: str, session_id: str | None) -> bool:
    """Whether this socket belongs to a device currently signed in.

    Either surface will do — a spoken recall from the browser is as legitimate
    as one from the phone. As in `require_live_session`, holding an unguessable
    session id that is still in one of the slots is the whole proof.

    Checked here rather than as a router dependency because a dependency on a
    WebSocket route can only refuse the handshake, and the app has to be able to
    tell "signed out elsewhere" apart from "the network dropped".
    """
    from app.services.firestore import get_repository

    presented = (session_id or "").strip()
    if not presented:
        return False
    slots = get_repository().get_sessions(uid)
    return any(held.session_id == presented for held in slots.values())


async def _resolve_ws_user(websocket: WebSocket, token: str | None) -> CurrentUser | None:
    settings = get_settings()
    if settings.effective_mock:
        uid = token or websocket.query_params.get("uid")
        if not uid:
            return None
        return CurrentUser(uid=uid, email=f"{uid}@mock.local")
    # Real mode: verify the Firebase token passed as a query param on connect.
    from app.core.security import _verify_firebase_token  # pragma: no cover

    if not token:  # pragma: no cover
        return None
    try:  # pragma: no cover
        return _verify_firebase_token(token, settings)
    except Exception:  # pragma: no cover
        return None


class _Wire:
    """Serializes sends, since the audio forwarder and the request loop share one socket."""

    def __init__(self, websocket: WebSocket) -> None:
        self._ws = websocket
        self._lock = asyncio.Lock()

    async def json(self, payload: dict) -> None:
        async with self._lock:
            await self._ws.send_json(payload)

    async def audio(self, pcm: bytes) -> None:
        async with self._lock:
            await self._ws.send_bytes(pcm)


class _SpokenTurns:
    """Keeps a voice conversation in recall history, one exchange at a time.

    It reads the same events the client is sent — what was heard, what was said
    back, which memories were drawn on — and files them when the turn completes,
    so a spoken recall is in the history beside the typed ones. Transcripts
    arrive in pieces and are joined in the order they came.

    Only an exchange that got an answer is kept. A question the model never
    replied to, because it was talked over or the call ended, is not a
    conversation anyone would look for later.
    """

    def __init__(self, uid: str, conversation_id: str | None) -> None:
        self._uid = uid
        self._conversation_id = conversation_id
        self._heard = ""
        self._spoken = ""
        self._citations: list[dict] = []

    def note(self, event: LiveEvent) -> bool:
        """Take in one event. True when it is the one that ends an exchange."""
        if event.kind == "input_transcript":
            self._heard += str(event.payload.get("text", ""))
        elif event.kind == "output_transcript":
            self._spoken += str(event.payload.get("text", ""))
        elif event.kind == "citations":
            self._citations.extend(event.payload.get("citations") or [])
        return event.kind == "turn_complete"

    async def flush(self) -> None:
        heard, spoken, cited = self._heard.strip(), self._spoken.strip(), self._citations
        self._heard, self._spoken, self._citations = "", "", []
        if not spoken:
            return
        try:
            citations = [Citation(**c) for c in cited]
        except Exception:
            # The answer is worth keeping even if what it cited will not parse.
            citations = []
        # Off the event loop: this is a database write, and the loop it would
        # block is the one carrying the audio.
        kept_under = await asyncio.to_thread(
            record_exchange_quietly,
            self._uid,
            self._conversation_id,
            heard,
            spoken,
            citations,
            spoken=True,
        )
        # Later turns of this call go under the same conversation, including
        # one the server had to name because the client sent no id.
        self._conversation_id = kept_under or self._conversation_id


async def _forward(session: LiveSession, wire: _Wire, turns: _SpokenTurns) -> None:
    """Drain the bridge onto the socket until the session ends."""
    try:
        async for event in session.events():
            if event.kind == "audio":
                await wire.audio(event.audio)
                continue
            await wire.json({"type": event.kind, **event.payload})
            if turns.note(event):
                await turns.flush()
    finally:
        # Whatever was said before the call ended, or before the socket went.
        with contextlib.suppress(Exception):
            await turns.flush()


@router.websocket("/live")
async def live(
    websocket: WebSocket,
    token: str | None = Query(default=None),
    session: str | None = Query(default=None),
) -> None:
    user = await _resolve_ws_user(websocket, token)
    if user is None:
        await websocket.close(code=4401)  # unauthorized
        return
    if not _holds_the_session(user.uid, session):
        # A distinct code from 4401 so the app can say "you were signed out"
        # rather than "your login failed" — the socket is the one place a
        # takeover is likely to be noticed first, mid-conversation.
        await websocket.close(code=4403)  # session is no longer the live one
        return
    await websocket.accept()

    wire = _Wire(websocket)
    session: LiveSession | None = None
    pump: asyncio.Task | None = None

    async def stop_audio() -> None:
        nonlocal session, pump
        if session is not None:
            await session.aclose()
        if pump is not None:
            # The forwarder may be mid-send on a socket the client just closed.
            # That is the ordinary way a call ends, not a failure to report.
            with contextlib.suppress(Exception):
                await pump
        session, pump = None, None

    try:
        while True:
            frame = await websocket.receive()
            if frame["type"] == "websocket.disconnect":
                return

            # Binary is always microphone audio for an open session. Arriving
            # with no session is not an error worth closing over — it is the
            # normal race between the client's first frames and its own
            # audio_start — so it is dropped quietly.
            pcm = frame.get("bytes")
            if pcm is not None:
                if session is not None:
                    await session.send_audio(pcm)
                continue

            try:
                msg = json.loads(frame.get("text") or "{}")
            except json.JSONDecodeError:
                await wire.json({"error": "expected JSON"})
                continue
            if not isinstance(msg, dict):
                await wire.json({"error": "expected a JSON object"})
                continue

            kind = msg.get("type")

            if kind == "audio_start":
                if session is not None:
                    await stop_audio()
                from app.services.firestore import get_repository

                _seconds, _scope, refused = voice_recall_budget(get_repository(), user.uid)
                if refused is not None:
                    # The same frame a call that runs out of time ends with, so
                    # the app has one way to say "this month's minutes are gone".
                    await wire.json(
                        {"type": "limit_reached", "limit_sec": 0, "scope": "month", **refused}
                    )
                    continue
                session = open_live_session(user.uid, msg.get("journal_id"))
                await session.start()
                # The conversation the Recall screen already has open, when
                # voice mode was started from one: its spoken turns join it.
                turns = _SpokenTurns(user.uid, valid_conversation_id(msg.get("conversation_id")))
                pump = asyncio.create_task(_forward(session, wire, turns))
                continue

            if kind == "audio_end":
                await stop_audio()
                continue

            if kind == "text_turn":
                # A typed turn inside a voice conversation: same session, same
                # voice answering, so switching to the keyboard mid-conversation
                # does not restart it.
                if session is None:
                    await wire.json(
                        {"type": "error", "message": "no live session; send audio_start first"}
                    )
                    continue
                await session.send_text(str(msg.get("text", "")))
                continue

            question = str(msg.get("question", "")).strip()
            if not question:
                await wire.json({"error": "expected {'question': ...}"})
                continue
            from app.services.firestore import get_repository

            repo = get_repository()
            refused = text_recall_refusal(repo, user.uid)
            if refused is not None:
                await wire.json(refused)
                continue
            resp = answer_question(
                user.uid,
                ChatRequest(
                    question=question,
                    answer_language=msg.get("answer_language"),
                    journal_id=msg.get("journal_id"),
                ),
            )
            resp.conversation_id = record_exchange_quietly(
                user.uid,
                valid_conversation_id(msg.get("conversation_id")),
                question,
                resp.answer,
                resp.citations,
                journal_id=resp.journal_id,
                journal_name=resp.journal_name,
            )
            record_text_recall_quietly(repo, user.uid)
            await wire.json(resp.model_dump(mode="json"))
    except WebSocketDisconnect:
        return
    finally:
        await stop_audio()
