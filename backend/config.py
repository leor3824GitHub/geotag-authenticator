import os
from dataclasses import dataclass, field

SIGN_IN_PROVIDERS = ("github", "google")


def read_sign_in(env) -> dict[str, tuple[str, str]]:
    """Client ID and secret of each configured provider. Half a pair is a mistake, so it stops startup."""
    found = {}
    for provider in SIGN_IN_PROVIDERS:
        names = [f"{provider.upper()}_CLIENT_{part}" for part in ("ID", "SECRET")]
        client_id, secret = (env.get(name, "").strip() for name in names)
        if bool(client_id) != bool(secret):
            raise ValueError(f"Set both {names[0]} and {names[1]}, or neither.")
        if client_id:
            found[provider] = (client_id, secret)
    return found


def read_maintainers(text: str) -> frozenset[str]:
    accounts = [a.strip() for a in text.split(",") if a.strip()]
    for account in accounts:
        provider, _, account_id = account.partition(":")
        if provider not in SIGN_IN_PROVIDERS or not account_id.isdecimal():
            raise ValueError("MAINTAINERS must list account numbers such as github:12345, not usernames. "
                             "Separate several with commas. The /account page shows yours after you sign in.")
    return frozenset(accounts)


@dataclass(frozen=True)
class Settings:
    database_url: str
    attestation_mode: str = "dev"  # or "play_integrity"
    android_package: str = "io.github.geotagauthenticator.geotag_capture"
    public_base_url: str = "http://localhost:8000"
    nonce_ttl_s: int = 300
    clock_skew_s: int = 120
    max_accuracy_m: float = 50.0
    phash_threshold: int = 8  # provisional; tune on real photos
    consensus_tz: str = "Asia/Manila"
    max_image_bytes: int = 20 * 1024 * 1024
    max_image_pixels: int = 64_000_000
    seed_file: str = "seed_projects.sample.json"  # relative to backend/
    sign_in: dict[str, tuple[str, str]] = field(default_factory=dict, repr=False)  # holds secrets
    maintainers: frozenset[str] = frozenset()  # such as "github:12345"
    # Requests a minute from one network address. Generous, because many phones can share a mobile network's address.
    rate_limits: dict[str, int] = field(
        default_factory=lambda: {"captures": 60, "files": 30, "sign_in": 30, "other": 300})

    # Integrity tokens a day from one network address. Google allows 10,000 a day for the whole app by default.
    max_tokens_per_day: int = 1000
    # Captures from an older app are stored as unchecked. Raise it to retire a release with a security problem.
    min_app_version: int = 1

    @classmethod
    def from_env(cls) -> "Settings":
        env = os.environ
        return cls(
            database_url=env["DATABASE_URL"],
            attestation_mode=env.get("ATTESTATION_MODE", cls.attestation_mode),
            android_package=env.get("ANDROID_PACKAGE", cls.android_package),
            public_base_url=env.get("PUBLIC_BASE_URL", cls.public_base_url).rstrip("/"),
            max_accuracy_m=float(env.get("MAX_ACCURACY_M", cls.max_accuracy_m)),
            phash_threshold=int(env.get("PHASH_THRESHOLD", cls.phash_threshold)),
            consensus_tz=env.get("CONSENSUS_TZ", cls.consensus_tz),
            seed_file=env.get("SEED_FILE", cls.seed_file),
            sign_in=read_sign_in(env),
            maintainers=read_maintainers(env.get("MAINTAINERS", "")),
            min_app_version=int(env.get("MIN_APP_VERSION") or cls.min_app_version),
        )
