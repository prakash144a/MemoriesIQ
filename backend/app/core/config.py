"""Application settings.

Loaded from environment (prefix ``MEMORIESIQ_``) and, in real mode, Secret Manager. When no GCP
project is configured, ``mock`` defaults to True so the whole service runs in-memory.

Two config files, one per profile, in ``backend/config``:

``local.env``
    Local development, the Android emulator, and the test suite. Committed, and
    holds nothing secret.
``production.env``
    Real GCP, real Gemini, and the Azure credential. **Gitignored** — this
    repository is public — with ``production.env.example`` committed in its place.

``local.env`` always loads first as the base and the profile layers on top, so a
profile only states what genuinely differs. The profile is chosen by
``MEMORIESIQ_ENV``, which is *unset* by default: an unconfigured process gets the
offline, credential-free profile rather than reaching for real infrastructure.

Neither file reaches Cloud Run — the Dockerfile copies only ``pyproject.toml``
and ``app/``. Production is configured by the env vars Terraform sets on the
service, and Terraform reads the model ids out of ``production.env`` so that the
file a developer edits is the one production runs.
"""

from __future__ import annotations

import os
from functools import lru_cache
from pathlib import Path

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict

_CONFIG_DIR = Path(__file__).resolve().parents[2] / "config"
_DEFAULT_PROFILE = "local"


def _env_files() -> tuple[Path, Path]:
    """The base profile and the selected one, in the order pydantic applies them."""
    profile = (os.getenv("MEMORIESIQ_ENV") or _DEFAULT_PROFILE).strip() or _DEFAULT_PROFILE
    return (_CONFIG_DIR / f"{_DEFAULT_PROFILE}.env", _CONFIG_DIR / f"{profile}.env")


def _split(value: str) -> list[str]:
    """Parse a comma-separated setting, dropping blanks and surrounding space."""
    return [part.strip() for part in value.split(",") if part.strip()]


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_prefix="MEMORIESIQ_", env_file=_env_files(), extra="ignore"
    )

    # Mode ------------------------------------------------------------------
    mock: bool = Field(default=True, description="Run with in-memory fakes for all cloud services.")

    # Google Cloud / Firebase ----------------------------------------------
    gcp_project: str = ""
    gcp_region: str = "us-central1"
    firebase_project: str = ""
    audio_bucket: str = "memoriesiq-audio"
    kms_key: str = ""
    pubsub_ingest_topic: str = "memoriesiq-ingest"

    # Model slots (independently swappable) --------------------------------
    # Concrete Vertex ids, not "-latest" aliases: those exist on the Gemini
    # Developer API but are **not published on Vertex** — the publisher list for
    # this project in us-central1 has 128 models and not one ends in "latest",
    # so an alias here fails the call outright. Override per environment with
    # MEMORIESIQ_MODEL_* (backend/.env locally, Cloud Run env in production); these
    # defaults are what the app runs on when nothing overrides them.
    #
    # Not gemini-2.5-*: Google does not grant the 2.5 family to projects created
    # after it was superseded, and memoriesiq-prod (created 2026-12-08) gets a 404
    # for every 2.5 model in every location. The 3.x models it can call are not
    # published in us-central1 at all, only on the "us" multi-region and "global"
    # endpoints — hence the separate reasoning_location below.
    model_reasoning: str = "gemini-3.5-flash"
    # Where model_reasoning is called. "us" (the US multi-region endpoint,
    # aiplatform.us.rep.googleapis.com) keeps processing inside the United
    # States, which the privacy policy promises; "global" would not. The Live
    # and embedding models are still served in gcp_region and stay there.
    reasoning_location: str = "us"
    # Native-audio dialog: the model generates the waveform itself, with its own
    # prosody, rather than producing text for a synthesizer to read.
    model_live: str = "gemini-live-2.5-flash-native-audio"
    model_embedding: str = "text-multilingual-embedding-002"
    embedding_dim: int = 256

    # Email (Azure Communication Services) ----------------------------------
    # Connection string looks like "endpoint=https://x.communication.azure.com/;accesskey=..."
    # Keep it out of git: backend/.env locally, Secret Manager on Cloud Run.
    acs_connection_string: str = ""
    acs_sender: str = ""
    # Mock mode normally suppresses sending. Set this to send for real anyway —
    # the only way to prove delivery works without switching the whole service
    # over to real GCP. Never enable it in tests.
    acs_force_send: bool = False

    # Sign-in codes ---------------------------------------------------------
    otp_ttl_seconds: int = 600
    otp_max_attempts: int = 5
    otp_resend_cooldown_seconds: int = 60
    otp_code_length: int = 6

    # Mock mode only: pin every code to this value instead of a random one.
    # Local dev sends no email, so without it signing in means reading a code
    # out of a second window on every attempt.
    #
    # Ignored unless `effective_mock` — see `OtpService.request_code`, which is
    # where that is enforced. It cannot take effect in a deployment that has a
    # GCP project configured, and a deployment without one is running entirely
    # on in-memory fakes with no real account to let anyone into. Empty means
    # random, which is what the test suite runs with so that a "wrong code" in a
    # test is genuinely wrong.
    mock_otp_code: str = ""

    # Admin console ---------------------------------------------------------
    # Comma-separated, NOT list[str]: pydantic-settings parses a list-typed env
    # var as JSON, so `MEMORIESIQ_ADMIN_UIDS=a,b` would fail validation and the
    # Terraform env block would have to spell it `["a","b"]`.
    admin_uids: str = ""
    admin_emails: str = ""

    # How long an instance may skip re-writing a user's activity record. Day
    # granularity in practice; this only bounds the in-process cache.
    activity_throttle_seconds: int = 900

    # CORS. "*" is the dev default; production names the console's origin.
    cors_origins: str = "*"

    # Entitlements ----------------------------------------------------------
    # The plans the pricing page sells (site/index.html, #pricing): Basic is the
    # `free` tier here, Premium is `premium`. Settings rather than constants so a
    # cap can be retuned from the Cloud Run env without a code deploy. Keep these
    # and the pricing table in step — the README in site/ says the same.

    # How long a typed memory may be, by tier.
    text_max_chars_free: int = 2000
    text_max_chars_premium: int = 10000

    # How many journals a tier may keep. Free is a ceiling rather than a wall so
    # people learn what journals are for before they hit it; going over the free
    # limit (by lapsing from premium) never deletes anything, it only blocks
    # creating more.
    journals_max_free: int = 3
    journals_max_premium: int = 20

    # Every "per month" allowance below is per billing cycle: a month long,
    # starting on the day of the month the account signed up (UTC), so each
    # account resets on its own day — see `services.stats.cycle_start`.

    # How many *voice* memories a tier may create per month.
    # Transcribing and enriching audio is the most expensive thing one memory
    # can cost.
    recordings_per_month_free: int = 25
    recordings_per_month_premium: int = 50

    # How many *typed* memories a tier may create per calendar month. Cheaper
    # than voice — no transcription — but every one is still an enrichment call
    # and an embedding, so it is metered too.
    written_memories_per_month_free: int = 50
    written_memories_per_month_premium: int = 100

    # How long one recording may be. The app stops the recorder at this number;
    # the API rejects anything over it, which is the backstop for a client that
    # did not.
    recording_max_seconds_free: int = 180
    recording_max_seconds_premium: int = 600

    # Spoken recall (Gemini Live), in seconds of conversation per month. Each
    # conversation is also capped on its own (below): the Live API re-bills the
    # whole conversation so far on every turn, so one long call costs far more
    # than the same minutes spread over several short ones.
    voice_recall_seconds_per_month_free: int = 900
    voice_recall_seconds_per_month_premium: int = 1800

    # How long one spoken conversation may last before the server hangs up, on
    # top of the monthly allowance — whichever runs out first ends the call.
    voice_session_max_seconds_free: int = 600
    voice_session_max_seconds_premium: int = 600

    # Typed recall: questions asked on the Recall screen, one turn being one
    # question and its answer, per month.
    text_recalls_per_month_free: int = 50
    text_recalls_per_month_premium: int = 150

    # How long after it is saved a memory's title and words can still be changed.
    # The same for every tier: it is not something to sell, it is what keeps a
    # journal a record of what was captured rather than a document under
    # permanent revision. Starring and filing are organising, not editing, and
    # are never closed by this.
    memory_edit_window_days: int = 7

    # Behavior --------------------------------------------------------------
    signed_url_ttl_seconds: int = 900
    rag_top_k: int = 6
    default_answer_language: str = "auto"

    @property
    def effective_mock(self) -> bool:
        """Force mock when no project is configured, regardless of the flag."""
        return self.mock or not self.gcp_project

    @property
    def admin_uid_set(self) -> frozenset[str]:
        return frozenset(_split(self.admin_uids))

    @property
    def admin_email_set(self) -> frozenset[str]:
        """Lowercased, so the allowlist matches however the address is typed."""
        return frozenset(e.lower() for e in _split(self.admin_emails))

    @property
    def admin_configured(self) -> bool:
        return bool(self.admin_uid_set or self.admin_email_set)

    @property
    def cors_origin_list(self) -> list[str]:
        return _split(self.cors_origins) or ["*"]

    @property
    def email_configured(self) -> bool:
        return bool(self.acs_connection_string and self.acs_sender)


@lru_cache
def get_settings() -> Settings:
    return Settings()
