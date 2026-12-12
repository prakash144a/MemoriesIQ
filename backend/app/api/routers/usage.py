"""Usage — what an account has spent this month against its plan, and in total.

Read-only, and one `userStats` read in the common case. The lifetime totals are
counters kept since they were introduced; an account older than them gets a
one-time backfill from what it still has (its memories, its typed recall
history) the first time it asks, and is marked so it never pays for that scan
again.
"""

from __future__ import annotations

from datetime import date

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field

from app.core.activity import track_activity
from app.core.entitlements import (
    max_journals,
    max_recordings_per_month,
    max_text_recalls_per_month,
    max_voice_recall_seconds_per_month,
    max_written_memories_per_month,
)
from app.core.security import CurrentUser, get_current_user
from app.models.user import UserTier
from app.services import stats as stats_ops
from app.services.firestore import get_repository

router = APIRouter(prefix="/usage", tags=["usage"], dependencies=[Depends(track_activity)])


class UsageMeter(BaseModel):
    """One allowance: what is spent this month, the limit, and the lifetime total.

    `unit` is "count" or "seconds"; the app formats seconds as minutes. A meter
    with no monthly limit (journals are a standing ceiling, not a monthly one)
    sends `per_month=False` and its ceiling in `limit`.
    """

    key: str
    label: str
    unit: str = "count"
    used: float = 0
    limit: float = 0
    lifetime: float = 0
    per_month: bool = True


class UsageView(BaseModel):
    """`cycle_start`..`resets_on` is the current billing cycle: monthly from the
    day the account signed up, so it differs from one account to the next."""

    tier: UserTier = UserTier.free
    cycle_start: date | None = None
    resets_on: date | None = None
    meters: list[UsageMeter] = Field(default_factory=list)


def _typed_recall_turns(repo, uid: str) -> int:
    """Typed questions in the recall history: one user message, not spoken, per turn."""
    return sum(
        1
        for conversation in repo.list_recall_conversations(uid)
        for message in conversation.messages
        if message.role == "user" and not message.spoken
    )


@router.get("", response_model=UsageView)
def get_usage(user: CurrentUser = Depends(get_current_user)) -> UsageView:
    repo = get_repository()
    stats, _ = repo.ensure_user_stats(user.uid)
    if not stats.lifetime_backfilled:
        stats_ops.apply_lifetime_backfill(
            stats,
            repo.list_recordings(user.uid),
            _typed_recall_turns(repo, user.uid),
        )
        stats = repo.save_user_stats(stats)

    tier = stats.tier
    month = stats_ops.monthly_usage(stats)
    journals = len(repo.list_journals(user.uid))
    meters = [
        UsageMeter(
            key="voice_memories",
            label="Voice memories recorded",
            used=month.voice_recordings,
            limit=max_recordings_per_month(tier),
            lifetime=stats.voice_recordings_total,
        ),
        UsageMeter(
            key="written_memories",
            label="Written memories",
            used=month.written_memories,
            limit=max_written_memories_per_month(tier),
            lifetime=stats.written_memories_total,
        ),
        UsageMeter(
            key="text_recalls",
            label="Text recall turns",
            used=month.text_recalls,
            limit=max_text_recalls_per_month(tier),
            lifetime=stats.text_recalls_total,
        ),
        UsageMeter(
            key="voice_recall",
            label="Voice recall time",
            unit="seconds",
            used=round(month.voice_recall_seconds),
            limit=max_voice_recall_seconds_per_month(tier),
            lifetime=round(stats.voice_recall_seconds_total),
        ),
        UsageMeter(
            key="journals",
            label="Journals",
            used=journals,
            limit=max_journals(tier),
            lifetime=journals,
            per_month=False,
        ),
    ]
    return UsageView(
        tier=tier,
        cycle_start=month.cycle_start,
        resets_on=month.resets_on,
        meters=meters,
    )
