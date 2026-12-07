"""Recall history: every exchange kept, listed by title, deletable, and scrubbed.

What is being promised on screen:

- a recall asked today can be found again later, typed or spoken;
- the list shows the last 30 days unless asked for more, and its search looks
  at titles and nothing else;
- deleting a conversation removes it, and deleting a *memory* removes what any
  conversation said about it.
"""

from datetime import datetime, timedelta, timezone

from app.models.recall import MAX_RECALL_MESSAGES, MAX_RECALL_TITLE_LEN
from app.pipeline.recall_history import title_for, without_recording
from app.services.firestore import get_repository
from tests.conftest import admin_auth, auth, ws_url

CONV = "c0ffee00c0ffee00c0ffee00c0ffee00"
OTHER = "deadbeefdeadbeefdeadbeefdeadbeef"


def _ask(client, uid: str, question: str, conversation_id: str | None = None, **extra) -> dict:
    body = {"question": question, **extra}
    if conversation_id is not None:
        body["conversation_id"] = conversation_id
    resp = client.post("/chat", json=body, headers=auth(uid))
    assert resp.status_code == 200, resp.text
    return resp.json()


def _list(client, uid: str, **params) -> list[dict]:
    resp = client.get("/recalls", params=params, headers=auth(uid))
    assert resp.status_code == 200, resp.text
    return resp.json()


def _open(client, uid: str, conversation_id: str):
    return client.get(f"/recalls/{conversation_id}", headers=auth(uid))


def _age(uid: str, conversation_id: str, days: int) -> None:
    """Move a conversation's last activity into the past."""
    repo = get_repository()
    conversation = repo.get_recall(uid, conversation_id)
    conversation.updated_at = datetime.now(timezone.utc) - timedelta(days=days)
    repo.save_recall(uid, conversation)


# -- keeping -----------------------------------------------------------------


def test_a_question_and_its_answer_are_kept(make_text_memory, client):
    rec = make_text_memory("alice", "We planted tomatoes in the garden last spring.")

    answer = _ask(client, "alice", "What did we plant in the garden?", CONV)

    assert answer["conversation_id"] == CONV
    conversation = _open(client, "alice", CONV).json()
    assert conversation["title"] == "What did we plant in the garden?"
    assert conversation["message_count"] == 2
    asked, answered = conversation["messages"]
    assert (asked["role"], asked["text"]) == ("user", "What did we plant in the garden?")
    assert (answered["role"], answered["text"]) == ("assistant", answer["answer"])
    # The citations come back too, so a past answer can still open its memory.
    assert answered["citations"][0]["recording_id"] == rec["id"]
    assert asked["spoken"] is False


def test_later_questions_join_the_same_conversation_and_keep_its_title(client):
    _ask(client, "alice", "What did we plant?", CONV)
    _ask(client, "alice", "And when was that?", CONV)

    conversation = _open(client, "alice", CONV).json()
    assert [m["text"] for m in conversation["messages"] if m["role"] == "user"] == [
        "What did we plant?",
        "And when was that?",
    ]
    assert conversation["title"] == "What did we plant?"
    assert len(_list(client, "alice")) == 1


def test_a_client_that_sends_no_id_still_has_its_questions_kept(client):
    """An app built before history existed: each question is its own conversation."""
    first = _ask(client, "alice", "What did we plant?")
    second = _ask(client, "alice", "Where did we travel?")

    assert first["conversation_id"] and second["conversation_id"]
    assert first["conversation_id"] != second["conversation_id"]
    assert {c["title"] for c in _list(client, "alice")} == {
        "What did we plant?",
        "Where did we travel?",
    }


def test_an_answer_that_found_nothing_is_still_part_of_the_conversation(client):
    _ask(client, "alice", "What did I say about sailing?", CONV)

    messages = _open(client, "alice", CONV).json()["messages"]
    assert messages[1]["text"] == "I couldn't find any memories related to that yet."


def test_the_journal_an_answer_came_from_is_kept(make_text_memory, client):
    journal = client.post("/journals", json={"name": "Travel"}, headers=auth("alice")).json()
    rec = make_text_memory("alice", "We flew to Lisbon and walked the old town.")
    client.patch(
        f"/recordings/{rec['id']}", json={"journal_id": journal["id"]}, headers=auth("alice")
    )

    _ask(client, "alice", "Lisbon old town?", CONV, journal_id=journal["id"])

    answered = _open(client, "alice", CONV).json()["messages"][1]
    assert answered["journal_name"] == "Travel"


def test_a_malformed_conversation_id_is_refused(client):
    resp = client.post(
        "/chat", json={"question": "hi", "conversation_id": "../x"}, headers=auth("alice")
    )
    assert resp.status_code == 422


def test_a_history_that_cannot_be_written_does_not_cost_the_answer(client, monkeypatch):
    def broken(*_args, **_kwargs):
        raise RuntimeError("database is down")

    monkeypatch.setattr(get_repository(), "append_recall", broken)

    answer = _ask(client, "alice", "What did we plant?", CONV)

    assert answer["answer"]
    # The id is handed back so the next question tries the same conversation.
    assert answer["conversation_id"] == CONV


def test_a_full_conversation_starts_another(client):
    repo = get_repository()
    _ask(client, "alice", "First question", CONV)
    full = repo.get_recall("alice", CONV)
    full.messages = full.messages[:1] * MAX_RECALL_MESSAGES
    repo.save_recall("alice", full)

    answer = _ask(client, "alice", "One more", CONV)

    assert answer["conversation_id"] != CONV, "the client is told where it went"
    assert len(repo.get_recall("alice", CONV).messages) == MAX_RECALL_MESSAGES
    assert _open(client, "alice", answer["conversation_id"]).json()["title"] == "One more"


# -- titles ------------------------------------------------------------------


def test_the_title_is_the_first_question_on_one_line():
    assert title_for("  What did  I say\nabout the garden? ") == "What did I say about the garden?"


def test_a_long_question_is_cut_at_a_word():
    title = title_for("What did my grandmother tell me about the house in Madurai before we left")

    assert len(title) <= MAX_RECALL_TITLE_LEN + 1
    assert title.endswith("…")
    assert title == "What did my grandmother tell me about the house in Madurai…"


def test_a_conversation_with_no_words_still_has_a_title():
    assert title_for("   ") == "Voice recall"


# -- the list: 30 days, and a search over titles ------------------------------


def test_the_list_is_newest_first_and_carries_no_turns(client):
    _ask(client, "alice", "First question", CONV)
    _ask(client, "alice", "Second question", OTHER)
    _age("alice", CONV, days=2)

    items = _list(client, "alice")

    assert [c["title"] for c in items] == ["Second question", "First question"]
    assert all("messages" not in c for c in items)


def test_the_list_shows_the_last_thirty_days_by_default(client):
    _ask(client, "alice", "A recent question", CONV)
    _ask(client, "alice", "An old question", OTHER)
    _age("alice", OTHER, days=31)

    assert [c["title"] for c in _list(client, "alice")] == ["A recent question"]
    assert len(_list(client, "alice", days=0)) == 2, "0 means all of them"
    assert len(_list(client, "alice", days=60)) == 2


def test_an_old_conversation_added_to_again_counts_as_recent(client):
    _ask(client, "alice", "An old question", CONV)
    _age("alice", CONV, days=90)
    assert _list(client, "alice") == []

    _ask(client, "alice", "A follow-up", CONV)

    assert [c["title"] for c in _list(client, "alice")] == ["An old question"]


def test_search_matches_the_title_in_any_case(client):
    _ask(client, "alice", "What did we plant in the Garden?", CONV)
    _ask(client, "alice", "Where did we travel?", OTHER)

    assert [c["id"] for c in _list(client, "alice", q="garden")] == [CONV]
    assert [c["id"] for c in _list(client, "alice", q="  TRAVEL ")] == [OTHER]
    assert _list(client, "alice", q="sailing") == []


def test_search_looks_at_titles_and_never_at_the_turns(make_text_memory, client):
    make_text_memory("alice", "We planted tomatoes in the garden last spring.")
    _ask(client, "alice", "What did we plant?", CONV)
    _ask(client, "alice", "And the garden?", CONV)

    # "tomatoes" is in the answer and "garden" in a later question — neither is
    # the title, so neither finds the conversation.
    assert _list(client, "alice", q="tomatoes") == []
    assert _list(client, "alice", q="garden") == []
    assert len(_list(client, "alice", q="plant")) == 1


def test_search_and_the_period_apply_together(client):
    _ask(client, "alice", "Garden plans", CONV)
    _ask(client, "alice", "Garden last year", OTHER)
    _age("alice", OTHER, days=200)

    assert [c["id"] for c in _list(client, "alice", q="garden")] == [CONV]
    assert len(_list(client, "alice", q="garden", days=0)) == 2


# -- whose it is -------------------------------------------------------------


def test_history_belongs_to_whoever_asked(client):
    _ask(client, "alice", "What did we plant?", CONV)

    assert _list(client, "bob") == []
    assert _open(client, "bob", CONV).status_code == 404
    assert client.delete(f"/recalls/{CONV}", headers=auth("bob")).status_code == 404
    assert _open(client, "alice", CONV).status_code == 200


def test_two_people_can_use_the_same_conversation_id(client):
    """The id is the app's own invention, so it is only unique per account."""
    _ask(client, "alice", "Alice asks", CONV)
    _ask(client, "bob", "Bob asks", CONV)

    assert _open(client, "alice", CONV).json()["title"] == "Alice asks"
    assert _open(client, "bob", CONV).json()["title"] == "Bob asks"


def test_history_never_reaches_the_admin_console(client):
    secret = "the pomegranate tree behind the house"
    _ask(client, "alice", f"What did I say about {secret}?", CONV)

    for path in ("/admin/overview", "/admin/users", "/admin/users/alice"):
        body = client.get(path, headers=admin_auth()).text
        assert "pomegranate" not in body, path


# -- deleting ----------------------------------------------------------------


def test_a_conversation_can_be_deleted(client):
    _ask(client, "alice", "What did we plant?", CONV)
    _ask(client, "alice", "Where did we travel?", OTHER)

    assert client.delete(f"/recalls/{CONV}", headers=auth("alice")).status_code == 204

    assert _open(client, "alice", CONV).status_code == 404
    assert [c["id"] for c in _list(client, "alice")] == [OTHER]
    assert client.delete(f"/recalls/{CONV}", headers=auth("alice")).status_code == 404


def test_deleting_a_conversation_leaves_the_memories_alone(make_text_memory, client):
    rec = make_text_memory("alice", "We planted tomatoes in the garden.")
    _ask(client, "alice", "tomatoes garden", CONV)

    client.delete(f"/recalls/{CONV}", headers=auth("alice"))

    kept = client.get("/recordings", headers=auth("alice")).json()
    assert [r["id"] for r in kept] == [rec["id"]]


def test_deleting_the_account_deletes_its_history(client):
    _ask(client, "alice", "What did we plant?", CONV)

    assert client.delete("/account", headers=auth("alice")).status_code == 204

    assert get_repository().list_recalls("alice") == []


# -- deleting a memory takes it out of history too ----------------------------


def test_deleting_a_memory_removes_the_answers_that_quoted_it(make_text_memory, client):
    garden = make_text_memory("alice", "We planted tomatoes in the garden.")
    make_text_memory("alice", "We flew to Lisbon in October.")
    _ask(client, "alice", "tomatoes garden", CONV)
    _ask(client, "alice", "Lisbon October", CONV)

    client.delete(f"/recordings/{garden['id']}", headers=auth("alice"))

    conversation = _open(client, "alice", CONV).json()
    texts = " ".join(m["text"] for m in conversation["messages"])
    assert "tomatoes" not in texts, "a deleted memory is still readable in recall history"
    # The exchange about the other memory is untouched.
    assert [m["text"] for m in conversation["messages"] if m["role"] == "user"] == [
        "Lisbon October"
    ]
    assert conversation["message_count"] == 2
    # The title was the first question, and that question went with its answer.
    assert conversation["title"] == "Lisbon October"


def test_a_conversation_about_nothing_else_goes_entirely(make_text_memory, client):
    garden = make_text_memory("alice", "We planted tomatoes in the garden.")
    _ask(client, "alice", "tomatoes garden", CONV)

    client.delete(f"/recordings/{garden['id']}", headers=auth("alice"))

    assert _open(client, "alice", CONV).status_code == 404
    assert _list(client, "alice", days=0) == []


def test_other_conversations_are_untouched_by_a_memory_delete(make_text_memory, client):
    garden = make_text_memory("alice", "We planted tomatoes in the garden.")
    make_text_memory("alice", "We flew to Lisbon in October.")
    _ask(client, "alice", "Lisbon October", OTHER)
    before = _open(client, "alice", OTHER).json()

    client.delete(f"/recordings/{garden['id']}", headers=auth("alice"))

    assert _open(client, "alice", OTHER).json() == before


def test_scrubbing_drops_the_answer_and_the_question_that_drew_it():
    from app.models.chat import Citation
    from app.models.recall import RecallMessage

    def cite(rid: str) -> Citation:
        return Citation(recording_id=rid, event_date="2024-01-01", snippet="s", score=1.0)

    turns = [
        RecallMessage(role="user", text="q1"),
        RecallMessage(role="assistant", text="a1", citations=[cite("keep")]),
        RecallMessage(role="user", text="q2"),
        RecallMessage(role="assistant", text="a2", citations=[cite("keep"), cite("gone")]),
        # A spoken answer the transcript caught no question for.
        RecallMessage(role="assistant", text="a3", citations=[cite("gone")]),
    ]

    assert [m.text for m in without_recording(turns, "gone")] == ["q1", "a1"]


# -- voice -------------------------------------------------------------------


def _speak(client, uid: str, text: str, **start) -> None:
    """One spoken exchange. Mock mode drives a turn with text, not a microphone."""
    import json

    with client.websocket_connect(ws_url(uid)) as ws:
        ws.send_json({"type": "audio_start", **start})
        assert ws.receive_json()["type"] == "ready"
        ws.send_json({"type": "text_turn", "text": text})
        while True:
            frame = ws.receive()
            if frame.get("text") and json.loads(frame["text"]).get("type") == "turn_complete":
                break


def test_a_spoken_recall_is_kept_too(make_text_memory, client):
    rec = make_text_memory("alice", "We adopted a golden retriever puppy named Max.")

    _speak(client, "alice", "What did we name the puppy?", conversation_id=CONV)

    conversation = _open(client, "alice", CONV).json()
    asked, answered = conversation["messages"]
    assert conversation["title"] == "What did we name the puppy?"
    assert asked["spoken"] is True and answered["spoken"] is True
    assert "max" in answered["text"].lower()
    assert answered["citations"][0]["recording_id"] == rec["id"]


def test_spoken_and_typed_turns_share_a_conversation(make_text_memory, client):
    make_text_memory("alice", "We adopted a golden retriever puppy named Max.")
    _ask(client, "alice", "Tell me about the puppy", CONV)

    _speak(client, "alice", "What did we name the puppy?", conversation_id=CONV)

    conversation = _open(client, "alice", CONV).json()
    assert [m["spoken"] for m in conversation["messages"]] == [False, False, True, True]
    assert conversation["title"] == "Tell me about the puppy"
    # One conversation, said once: the mock's own use of the chat pipeline to
    # answer a spoken turn must not have filed it a second time.
    assert len(_list(client, "alice")) == 1


def test_a_voice_call_with_no_conversation_gets_one(make_text_memory, client):
    make_text_memory("alice", "We adopted a golden retriever puppy named Max.")

    _speak(client, "alice", "What did we name the puppy?")

    (only,) = _list(client, "alice")
    assert only["title"] == "What did we name the puppy?"
    assert only["message_count"] == 2
