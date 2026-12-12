"""The monthly allowances, checked before the work that spends them.

Each check returns the refusal (a machine-readable detail the app turns into a
sentence) or None. They return rather than raise so the HTTP routes and the
WebSocket can each refuse in their own way: a 429 on one, a JSON frame on the
other.

As with voice memories, the read and the increment that follows it are not one
transaction, so two requests racing can both pass and take an account one over.
That is accepted: one extra answer costs a fraction of a cent, and a transaction
would put a write barrier on every question.
"""

from __future__ import annotations

from app.core.entitlements import (
    max_text_recalls_per_month,
    max_voice_recall_seconds_per_month,
    max_voice_session_seconds,
    max_written_memories_per_month,
    tier_and_usage,
)
from app.services.stats import MonthlyUsage


def _refusal(error: str, limit: int, used: float, tier, usage: MonthlyUsage) -> dict:
    return {
        "error": error,
        "limit": limit,
        "used": round(used) if isinstance(used, float) else used,
        "resets_on": usage.resets_on.isoformat() if usage.resets_on else None,
        "tier": tier.value,
    }


def written_memory_refusal(repo, uid: str) -> dict | None:
    """Why this account may not save another typed memory this month, if it may not."""
    tier, usage = tier_and_usage(repo, uid)
    limit = max_written_memories_per_month(tier)
    if usage.written_memories >= limit:
        return _refusal("written_quota", limit, usage.written_memories, tier, usage)
    return None


def text_recall_refusal(repo, uid: str) -> dict | None:
    """Why this account may not ask another typed Recall question this month, if it may not."""
    tier, usage = tier_and_usage(repo, uid)
    limit = max_text_recalls_per_month(tier)
    if usage.text_recalls >= limit:
        return _refusal("text_recall_quota", limit, usage.text_recalls, tier, usage)
    return None


def voice_recall_budget(repo, uid: str) -> tuple[int, str, dict | None]:
    """How long the next spoken conversation may run, and what would end it.

    Returns `(seconds, scope, refusal)`: the smaller of the per-conversation cap
    and what is left of the month, "conversation" or "month" for whichever of
    the two that is, and a refusal when nothing is left this month.
    """
    tier, usage = tier_and_usage(repo, uid)
    monthly = max_voice_recall_seconds_per_month(tier)
    left = max(0, int(monthly - usage.voice_recall_seconds))
    if left <= 0:
        return 0, "month", _refusal(
            "voice_recall_quota", monthly, usage.voice_recall_seconds, tier, usage
        )
    per_call = max_voice_session_seconds(tier)
    if per_call and per_call <= left:
        return per_call, "conversation", None
    return left, "month", None


def record_text_recall_quietly(repo, uid: str) -> None:
    """Count one answered question. A failure to count never fails the answer."""
    try:
        repo.record_text_recall(uid)
    except Exception:  # pragma: no cover - defensive: the answer already exists
        pass


def record_voice_recall_quietly(repo, uid: str, seconds: float) -> None:
    """Add one conversation's length. A failure to count never surfaces to the caller."""
    if seconds <= 0:
        return
    try:
        repo.record_voice_recall(uid, seconds)
    except Exception:  # pragma: no cover - defensive: the call is already over
        pass
