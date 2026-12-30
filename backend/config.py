import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    database_url: str
    attestation_mode: str = "dev"
    public_base_url: str = "http://localhost:8000"
    nonce_ttl_s: int = 300
    clock_skew_s: int = 120
    max_accuracy_m: float = 50.0
    phash_threshold: int = 8  # provisional; tune on real photos
    consensus_tz: str = "Asia/Manila"
    max_image_bytes: int = 20 * 1024 * 1024
    max_image_pixels: int = 64_000_000
    seed_file: str = "seed_projects.sample.json"  # relative to backend/

    @classmethod
    def from_env(cls) -> "Settings":
        env = os.environ
        return cls(
            database_url=env["DATABASE_URL"],
            attestation_mode=env.get("ATTESTATION_MODE", cls.attestation_mode),
            public_base_url=env.get("PUBLIC_BASE_URL", cls.public_base_url).rstrip("/"),
            max_accuracy_m=float(env.get("MAX_ACCURACY_M", cls.max_accuracy_m)),
            phash_threshold=int(env.get("PHASH_THRESHOLD", cls.phash_threshold)),
            consensus_tz=env.get("CONSENSUS_TZ", cls.consensus_tz),
            seed_file=env.get("SEED_FILE", cls.seed_file),
        )
