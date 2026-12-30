"""Device attestation. Only dev mode exists; it can never return PASS."""

from typing import Literal, Protocol

Status = Literal["PASS", "FAIL", "UNAVAILABLE", "MOCK_DEV"]


class Attestor(Protocol):
    def verify(self, token: str | None, manifest_sha256: str) -> Status:
        """Check that the token is genuine and was issued for this manifest."""


class DevAttestor:
    def verify(self, token: str | None, manifest_sha256: str) -> Status:
        return "MOCK_DEV" if token else "UNAVAILABLE"


def create_attestor(mode: str) -> Attestor:
    if mode == "dev":
        return DevAttestor()
    # Refuse to start rather than quietly run without real attestation.
    raise RuntimeError(f"ATTESTATION_MODE={mode!r} is not implemented")
