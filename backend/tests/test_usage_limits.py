"""The monthly allowances added with the Basic/Premium plans, and the usage view.

Three meters join the voice-memory one: typed memories, typed Recall turns, and
seconds of spoken Recall. Each is refused before the work that would spend it,
counted only once that work is done, and shown on `GET /usage` beside its limit
and a lifetime total that is never given back.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

from app.core.config import get_settings
from app.services import stats as stats_ops
from app.services.firestore import get_repository
from tests.conftest import auth, set_tier, ws_url


def _resets_on() -> str:
    """When a cycle for an account that signed up today ends."""
    return stats_ops.cycle_resets_on(datetime.now(timezone.utc).date()).isoformat()


def _write(client, uid: str, text: str = "A quiet evening."):
    return client.post("/recordings/text", json={"text": text}, headers=auth(uid))


def _ask(client, uid: str, question: str = "what happened?"):
    return client.post("/chat", json={"question": question}, headers=auth(uid))


def _usage(client, uid: str) -> dict:
    body = client.get("/usage", headers=auth(uid)).json()
    return {m["key"]: m for m in body["meters"]} | {"_": body}


# -- written memories -----------------------------------------------------------


def test_written_memories_stop_at_the_monthly_allowance(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "written_memories_per_month_free", 2)
    assert _write(client, "alice").status_code == 201
    assert _write(client, "alice").status_code == 201

    refused = _write(client, "alice")

    assert refused.status_code == 429
    detail = refused.json()["detail"]
    assert detail["error"] == "written_quota"
    assert detail["limit"] == 2
    assert detail["used"] == 2
    assert detail["resets_on"] == _resets_on()


def test_a_typed_memory_does_not_spend_a_voice_slot(client):
    _write(client, "alice")
    stats = get_repository().get_user_stats("alice")
    assert stats.written_memories_this_month == 1
    assert stats.voice_recordings_this_month == 0


# -- typed recall ---------------------------------------------------------------


def test_text_recall_stops_at_the_monthly_allowance(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "text_recalls_per_month_free", 2)
    assert _ask(client, "alice").status_code == 200
    assert _ask(client, "alice").status_code == 200

    refused = _ask(client, "alice")

    assert refused.status_code == 429
    assert refused.json()["detail"]["error"] == "text_recall_quota"
    assert refused.json()["detail"]["limit"] == 2


def test_a_refused_question_is_not_counted(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "text_recalls_per_month_free", 1)
    _ask(client, "alice")
    _ask(client, "alice")
    _ask(client, "alice")
    assert get_repository().get_user_stats("alice").text_recalls_this_month == 1


def test_premium_asks_more(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "text_recalls_per_month_free", 1)
    set_tier("alice", "premium")
    for _ in range(3):
        assert _ask(client, "alice").status_code == 200


def test_the_typed_protocol_on_the_socket_is_metered_too(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "text_recalls_per_month_free", 1)
    get_repository().ensure_user_stats("alice")
    with client.websocket_connect(ws_url("alice")) as ws:
        ws.send_json({"question": "first?"})
        assert "answer" in ws.receive_json()
        ws.send_json({"question": "second?"})
        assert ws.receive_json()["error"] == "text_recall_quota"


# -- spoken recall --------------------------------------------------------------


def test_a_call_is_refused_when_the_month_is_spent(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "voice_recall_seconds_per_month_free", 60)
    get_repository().ensure_user_stats("alice")
    get_repository().record_voice_recall("alice", 60)

    with client.websocket_connect(ws_url("alice")) as ws:
        ws.send_json({"type": "audio_start"})
        frame = ws.receive_json()

    assert frame["type"] == "limit_reached"
    assert frame["scope"] == "month"
    assert frame["error"] == "voice_recall_quota"


def test_a_call_gets_only_what_is_left_of_the_month(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "voice_recall_seconds_per_month_free", 120)
    get_repository().ensure_user_stats("alice")
    get_repository().record_voice_recall("alice", 30)

    with client.websocket_connect(ws_url("alice")) as ws:
        ws.send_json({"type": "audio_start"})
        assert ws.receive_json()["limit_sec"] == 90


def test_the_call_is_ended_saying_the_month_ran_out(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "voice_recall_seconds_per_month_free", 1)
    with client.websocket_connect(ws_url("alice")) as ws:
        ws.send_json({"type": "audio_start"})
        ws.receive_json()
        ended = ws.receive_json()
    assert ended["type"] == "limit_reached"
    assert ended["scope"] == "month"


def test_a_finished_call_is_counted_against_the_month(client, monkeypatch):
    import app.services.live as live

    ticks = iter([1000.0, 1012.5])

    class _Clock:
        @staticmethod
        def monotonic() -> float:
            return next(ticks)

    monkeypatch.setattr(live, "time", _Clock)
    get_repository().ensure_user_stats("alice")
    with client.websocket_connect(ws_url("alice")) as ws:
        ws.send_json({"type": "audio_start"})
        ws.receive_json()
        ws.send_json({"type": "audio_end"})
        ws.send_json({"question": "still there?"})
        ws.receive_json()
    stats = get_repository().get_user_stats("alice")
    assert stats.voice_recall_seconds_this_month == 12.5
    assert stats.voice_recall_seconds_total == 12.5


# -- the month rolls over ---------------------------------------------------------


def test_every_monthly_meter_rolls_over_together():
    stats = stats_ops.new_stats("alice", datetime.now(timezone.utc) - timedelta(days=100))
    last_month = datetime.now(timezone.utc) - timedelta(days=40)
    stats_ops.apply_text_recall(stats, last_month)
    stats_ops.apply_voice_recall(stats, 300, last_month)
    stats.written_memories_this_month = 7

    now = stats_ops.monthly_usage(stats)
    assert (now.voice_recordings, now.written_memories, now.text_recalls) == (0, 0, 0)
    assert now.voice_recall_seconds == 0

    stats_ops.apply_text_recall(stats)
    assert stats.text_recalls_this_month == 1
    assert stats.written_memories_this_month == 0
    assert stats.voice_recall_seconds_this_month == 0
    assert stats.text_recalls_total == 2, "lifetime totals never roll over"


# -- the usage view ----------------------------------------------------------------


def test_usage_reports_this_month_the_limit_and_lifetime(client, make_recording):
    make_recording("alice", "We walked by the lake.")
    _write(client, "alice")
    _write(client, "alice")
    _ask(client, "alice")

    usage = _usage(client, "alice")

    assert usage["voice_memories"]["used"] == 1
    assert usage["voice_memories"]["limit"] == 25
    assert usage["written_memories"]["used"] == 2
    assert usage["written_memories"]["limit"] == 50
    assert usage["text_recalls"]["used"] == 1
    assert usage["text_recalls"]["limit"] == 50
    assert usage["voice_recall"]["unit"] == "seconds"
    assert usage["voice_recall"]["limit"] == 900
    assert usage["journals"]["per_month"] is False
    assert usage["journals"]["limit"] == 3
    assert usage["written_memories"]["lifetime"] == 2
    assert usage["_"]["resets_on"] == _resets_on()


def test_premium_usage_shows_premium_limits(client):
    set_tier("alice", "premium")
    usage = _usage(client, "alice")
    assert usage["voice_memories"]["limit"] == 50
    assert usage["written_memories"]["limit"] == 100
    assert usage["text_recalls"]["limit"] == 150
    assert usage["voice_recall"]["limit"] == 1800
    assert usage["_"]["tier"] == "premium"


def test_lifetime_is_backfilled_once_for_an_older_account(client, make_text_memory):
    """An account from before the lifetime counters starts from what it still has,
    rather than from zero, the first time it looks — and only that once."""
    make_text_memory("alice", "Before the counters existed.")
    make_text_memory("alice", "Also before.")
    repo = get_repository()
    stats = repo.get_user_stats("alice")
    stats.written_memories_total = 0
    stats.lifetime_backfilled = False
    repo.save_user_stats(stats)

    assert _usage(client, "alice")["written_memories"]["lifetime"] == 2
    assert repo.get_user_stats("alice").lifetime_backfilled is True


def test_lifetime_survives_deleting_a_memory(client):
    made = _write(client, "alice").json()
    client.delete(f"/recordings/{made['id']}", headers=auth("alice"))
    assert _usage(client, "alice")["written_memories"]["lifetime"] == 1


def test_the_profile_carries_every_monthly_allowance(client):
    _write(client, "alice")
    body = client.get("/profile", headers=auth("alice")).json()
    assert body["written_memories_per_month"] == 50
    assert body["written_memories_used_this_month"] == 1
    assert body["text_recalls_per_month"] == 50
    assert body["voice_recall_sec_per_month"] == 900


# -- the billing cycle follows the signup day -----------------------------------

def _utc(y: int, m: int, d: int) -> datetime:
    return datetime(y, m, d, 12, tzinfo=timezone.utc)


def test_the_cycle_starts_on_the_signup_day_of_the_month():
    from datetime import date

    signup = date(2026, 3, 12)
    assert stats_ops.cycle_start(signup, _utc(2026, 12, 11)) == date(2026, 11, 12)
    assert stats_ops.cycle_start(signup, _utc(2026, 12, 12)) == date(2026, 12, 12)
    assert stats_ops.cycle_resets_on(signup, _utc(2026, 12, 11)) == date(2026, 12, 12)
    assert stats_ops.cycle_resets_on(signup, _utc(2026, 12, 20)) == date(2027, 1, 12)


def test_a_late_signup_day_uses_the_last_day_of_a_short_month():
    from datetime import date

    signup = date(2026, 1, 31)
    assert stats_ops.cycle_start(signup, _utc(2026, 2, 28)) == date(2026, 2, 28)
    assert stats_ops.cycle_start(signup, _utc(2026, 3, 15)) == date(2026, 2, 28)
    assert stats_ops.cycle_resets_on(signup, _utc(2026, 3, 15)) == date(2026, 3, 31)
    assert stats_ops.cycle_start(signup, _utc(2027, 1, 5)) == date(2026, 12, 31)


def test_meters_reset_on_the_accounts_own_day_not_the_first():
    from datetime import date

    stats = stats_ops.new_stats("alice", _utc(2026, 3, 12))
    stats_ops.apply_text_recall(stats, _utc(2026, 12, 1))
    # Still the cycle that began on 12 November.
    assert stats_ops.monthly_usage(stats, _utc(2026, 12, 11)).text_recalls == 1
    # The 12th starts a new one.
    fresh = stats_ops.monthly_usage(stats, _utc(2026, 12, 12))
    assert fresh.text_recalls == 0
    assert fresh.resets_on == date(2027, 1, 12)


def test_usage_names_the_current_cycle(client):
    from datetime import date

    body = client.get("/usage", headers=auth("alice")).json()
    today = datetime.now(timezone.utc).date()
    assert body["cycle_start"] == stats_ops.cycle_start(today).isoformat()
    assert date.fromisoformat(body["resets_on"]) > today
