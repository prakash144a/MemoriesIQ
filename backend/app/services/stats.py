"""Pure transformations on a [UserStats] document.

No I/O here on purpose. Both repository implementations read a document, apply
one of these, and write it back — the in-memory one under its lock, the
Firestore one inside a transaction. Keeping the arithmetic in one place is what
stops the mock and the real path from drifting into different answers, which is
the failure mode that would make the admin console quietly lie.
"""

from __future__ import annotations

import calendar
from dataclasses import dataclass
from datetime import date, datetime, timezone

from app.models.recording import Recording, RecordingSource
from app.models.user import UserStats, UserTier


@dataclass(frozen=True)
class MonthlyUsage:
    """What an account has spent in its current billing cycle, as the meters read it.

    A cycle is a month long and starts on the day of the month the account
    signed up (see `cycle_start`), so `resets_on` differs from one account to
    the next.
    """

    voice_recordings: int = 0
    written_memories: int = 0
    text_recalls: int = 0
    voice_recall_seconds: float = 0.0
    cycle_start: date | None = None
    resets_on: date | None = None


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


def month_key(at: datetime | None = None) -> str:
    """The calendar month a usage counter belongs to, as "YYYY-MM", in UTC.

    UTC rather than the user's local month, because the server has no reliable
    idea what the user's timezone is and a quota that rolls over at a different
    instant per request is a quota nobody can reason about.
    """
    return (at or _utcnow()).strftime("%Y-%m")


def _anniversary(signup: date, year: int, month: int) -> date:
    """The signup day-of-month in a given month, or that month's last day if shorter."""
    return date(year, month, min(signup.day, calendar.monthrange(year, month)[1]))


def cycle_start(signup: date, at: datetime | None = None) -> date:
    """The first day of the billing cycle containing `at`.

    Cycles run monthly from the day the account signed up: someone who joined on
    the 12th is reset on the 12th of every month. A signup on the 29th–31st is
    reset on the last day of a shorter month, then back on its own day after.
    UTC throughout, like every other date the server keeps.
    """
    today = (at or _utcnow()).date()
    start = _anniversary(signup, today.year, today.month)
    if start > today:
        year, month = (today.year - 1, 12) if today.month == 1 else (today.year, today.month - 1)
        start = _anniversary(signup, year, month)
    return start


def cycle_resets_on(signup: date, at: datetime | None = None) -> date:
    """The day the billing cycle containing `at` ends and the meters go back to zero."""
    start = cycle_start(signup, at)
    year, month = (start.year + 1, 1) if start.month == 12 else (start.year, start.month + 1)
    return _anniversary(signup, year, month)


def cycle_key(signup: date, at: datetime | None = None) -> str:
    """The billing cycle a usage counter belongs to, as its start date "YYYY-MM-DD"."""
    return cycle_start(signup, at).isoformat()


def empty_usage(signup: date | None = None, at: datetime | None = None) -> MonthlyUsage:
    """Nothing spent, in the cycle an account that signed up on `signup` is in."""
    day = signup or (at or _utcnow()).date()
    return MonthlyUsage(cycle_start=cycle_start(day, at), resets_on=cycle_resets_on(day, at))


def monthly_usage(stats: UserStats, at: datetime | None = None) -> MonthlyUsage:
    """Every monthly meter for the billing cycle containing `at`.

    Counters stored against an earlier cycle read as zero rather than being
    reset here: this is the read path, and rewriting the document on a read
    would turn every profile fetch into a write.
    """
    empty = empty_usage(stats.signup_day, at)
    if stats.usage_month != cycle_key(stats.signup_day, at):
        return empty
    return MonthlyUsage(
        voice_recordings=stats.voice_recordings_this_month,
        written_memories=stats.written_memories_this_month,
        text_recalls=stats.text_recalls_this_month,
        voice_recall_seconds=stats.voice_recall_seconds_this_month,
        cycle_start=empty.cycle_start,
        resets_on=empty.resets_on,
    )


def voice_recordings_in_month(stats: UserStats, at: datetime | None = None) -> int:
    """How many voice memories this account has made in the month containing `at`."""
    return monthly_usage(stats, at).voice_recordings


def _roll_month(stats: UserStats, at: datetime | None = None) -> None:
    """Point the monthly meters at the current cycle, zeroing them all if it changed."""
    key = cycle_key(stats.signup_day, at)
    if stats.usage_month != key:
        stats.usage_month = key
        stats.voice_recordings_this_month = 0
        stats.written_memories_this_month = 0
        stats.text_recalls_this_month = 0
        stats.voice_recall_seconds_this_month = 0.0


def new_stats(uid: str, now: datetime | None = None) -> UserStats:
    at = now or _utcnow()
    return UserStats(
        uid=uid,
        created_at=at,
        signup_day=at.date(),
        last_active_at=at,
        last_active_day=at.date(),
    )


def apply_activity(
    stats: UserStats,
    install_id: str,
    platform: str,
    app_version: str,
    now: datetime | None = None,
) -> bool:
    """Record a sign of life. Returns True if this is the user's first activity today.

    The caller uses that return to increment the daily active-user counter
    exactly once per user per day — the check is against the *stored* day, not
    an in-process cache, so it stays exact across however many instances are
    running.
    """
    at = now or _utcnow()
    is_new_day = stats.last_active_day != at.date()
    stats.last_active_at = at
    stats.last_active_day = at.date()
    if install_id:
        stats.touch_trail(install_id)
    if platform:
        stats.platform = platform
    if app_version:
        stats.app_version = app_version
    return is_new_day


def apply_recording_created(
    stats: UserStats,
    duration_sec: float,
    recorded_at: datetime | None = None,
    *,
    is_voice: bool = True,
) -> UserStats:
    at = recorded_at or _utcnow()
    stats.recordings_count += 1
    # Metered against the month this ran in, never against `recorded_at`: a
    # back-dated memory is created now and costs now, so letting the event date
    # pick the bucket would hand out a fresh quota per past month.
    _roll_month(stats)
    if is_voice:
        stats.voice_recordings_this_month += 1
        stats.voice_recordings_total += 1
    else:
        stats.written_memories_this_month += 1
        stats.written_memories_total += 1
    stats.total_duration_sec = round(stats.total_duration_sec + duration_sec, 3)
    stats.max_duration_sec = max(stats.max_duration_sec, duration_sec)
    if stats.first_recorded_at is None or at < stats.first_recorded_at:
        stats.first_recorded_at = at
    if stats.last_recording_at is None or at > stats.last_recording_at:
        stats.last_recording_at = at
    return stats


def apply_text_recall(stats: UserStats, at: datetime | None = None) -> UserStats:
    """Count one typed Recall question — one turn — against this month."""
    _roll_month(stats, at)
    stats.text_recalls_this_month += 1
    stats.text_recalls_total += 1
    return stats


def apply_voice_recall(
    stats: UserStats, seconds: float, at: datetime | None = None
) -> UserStats:
    """Add the length of one spoken Recall conversation to this month."""
    seconds = max(0.0, float(seconds))
    _roll_month(stats, at)
    stats.voice_recall_seconds_this_month = round(
        stats.voice_recall_seconds_this_month + seconds, 3
    )
    stats.voice_recall_seconds_total = round(stats.voice_recall_seconds_total + seconds, 3)
    return stats


def apply_lifetime_backfill(
    stats: UserStats, recordings: list[Recording], typed_recalls: int
) -> UserStats:
    """Seed the lifetime totals of an account older than them, once.

    Counted from what is still there, so memories deleted before the totals
    existed are not in them, and spoken recall time before then is unknown and
    starts at zero. Never lowers a total that is already higher.
    """
    voice = sum(1 for r in recordings if r.source is not RecordingSource.text)
    written = len(recordings) - voice
    stats.voice_recordings_total = max(stats.voice_recordings_total, voice)
    stats.written_memories_total = max(stats.written_memories_total, written)
    stats.text_recalls_total = max(stats.text_recalls_total, typed_recalls)
    stats.lifetime_backfilled = True
    return stats


def apply_recording_deleted(stats: UserStats, duration_sec: float) -> UserStats:
    """Reverse a create — except for the maximum, which is a high-water mark.

    The monthly voice meter is deliberately *not* reversed either. It measures
    what the account has spent this month, and the transcription was already paid
    for by the time anyone can delete the memory — refunding the slot would make
    the quota bypassable by recording, keeping the transcript, and deleting.

    A max cannot be decremented without rescanning every remaining recording,
    which is exactly the per-delete O(N) cost this design exists to avoid. So
    `max_duration_sec` means "the longest recording this account has ever made",
    and `total_duration_sec` can legitimately end up below it. `recompute` is
    the escape hatch when an exact figure is wanted.
    """
    stats.recordings_count = max(0, stats.recordings_count - 1)
    stats.total_duration_sec = max(0.0, round(stats.total_duration_sec - duration_sec, 3))
    return stats


def apply_identity(
    stats: UserStats, preferred_name: str, email: str, email_verified: bool
) -> UserStats:
    stats.preferred_name = preferred_name
    stats.preferred_name_lower = preferred_name.strip().lower()
    stats.email = email
    stats.email_verified = email_verified
    return stats


def apply_tier(
    stats: UserStats,
    tier: UserTier | None,
    note: str | None,
    admin_uid: str,
    now: datetime | None = None,
) -> UserStats:
    if tier is not None and tier != stats.tier:
        stats.tier = tier
        stats.tier_updated_at = now or _utcnow()
        stats.tier_updated_by = admin_uid
    if note is not None:
        stats.note = note
    return stats


def recompute(stats: UserStats, recordings: list[Recording], feedback_count: int) -> UserStats:
    """Rebuild the derived counters from the source of truth.

    Unlike the incremental path this *does* recompute the maximum, so it is also
    the way to correct a high-water mark left behind by deletions.
    """
    stats.recordings_count = len(recordings)
    # Rebuilt from `created_at`, the same clock the incremental path meters
    # against — see `apply_recording_created`.
    key = cycle_key(stats.signup_day)
    if stats.usage_month != key:
        # Recall meters cannot be rebuilt from recordings; a new cycle starts them at zero.
        stats.text_recalls_this_month = 0
        stats.voice_recall_seconds_this_month = 0.0
    stats.usage_month = key
    this_month = [r for r in recordings if cycle_key(stats.signup_day, r.created_at) == key]
    stats.voice_recordings_this_month = sum(
        1 for r in this_month if r.source is not RecordingSource.text
    )
    stats.written_memories_this_month = sum(
        1 for r in this_month if r.source is RecordingSource.text
    )
    voice_kept = sum(1 for r in recordings if r.source is not RecordingSource.text)
    stats.voice_recordings_total = max(stats.voice_recordings_total, voice_kept)
    stats.written_memories_total = max(
        stats.written_memories_total, len(recordings) - voice_kept
    )
    stats.total_duration_sec = round(sum(r.duration_sec for r in recordings), 3)
    stats.max_duration_sec = max((r.duration_sec for r in recordings), default=0.0)
    stats.feedback_count = feedback_count
    times = sorted(r.recorded_at for r in recordings)
    stats.first_recorded_at = times[0] if times else None
    stats.last_recording_at = times[-1] if times else None
    return stats
