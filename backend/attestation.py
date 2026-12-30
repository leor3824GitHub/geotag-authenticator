"""Device attestation: whether a genuine phone and an unchanged app made a capture."""

import logging
from typing import Literal, Protocol

import google.auth
import requests
from google.auth.exceptions import GoogleAuthError
from google.auth.transport.requests import AuthorizedSession

from config import Settings
from errors import api_error

SCOPE = "https://www.googleapis.com/auth/playintegrity"
DECODE_URL = "https://playintegrity.googleapis.com/v1/{package}:decodeIntegrityToken"
MAX_TOKEN_CHARS = 20_000
TIMEOUT_S = 10

Status = Literal["PASS", "FAIL", "UNAVAILABLE", "MOCK_DEV"]

log = logging.getLogger("uvicorn.error")


class Attestor(Protocol):
    def verify(self, token: str | None, manifest_sha256: str) -> Status:
        """Check that the token is genuine and was issued for this manifest."""


class DevAttestor:
    """For development. It can never return PASS."""

    def verify(self, token: str | None, manifest_sha256: str) -> Status:
        return "MOCK_DEV" if token else "UNAVAILABLE"


def judge(payload: dict, package: str, manifest_sha256: str, min_app_version: int = 1) -> Status:
    """The status for a verdict that Google decoded.

    The token's age is not checked: it is bound to one manifest, which is stored only once and has its own
    capture time and nonce, so an old token gives no advantage, and a slow upload must not be refused.
    """
    request = payload.get("requestDetails", {})
    if request.get("requestPackageName") != package or request.get("requestHash") != manifest_sha256:
        return "FAIL"
    if payload.get("testingDetails", {}).get("isTestingResponse"):
        return "MOCK_DEV"  # someone chose this verdict in Play Console
    if "MEETS_DEVICE_INTEGRITY" not in payload.get("deviceIntegrity", {}).get("deviceRecognitionVerdict", []):
        return "FAIL"
    app = payload.get("appIntegrity", {})
    match app.get("appRecognitionVerdict"):
        case "PLAY_RECOGNIZED":
            if app.get("packageName") != package:
                return "FAIL"
            # Not refused: the photo may be honest, and the person may be unable to update. It never counts.
            return "PASS" if int(app.get("versionCode") or 0) >= min_app_version else "UNAVAILABLE"
        case "UNRECOGNIZED_VERSION":
            return "FAIL"
    return "UNAVAILABLE"  # Google did not evaluate the app


class PlayIntegrityAttestor:
    """Asks Google to decode each token. Google receives the token, which holds the manifest's hash, not the photo."""

    def __init__(self, session: requests.Session, package: str, min_app_version: int = 1):
        self.session, self.package, self.min_app_version = session, package, min_app_version

    def verify(self, token: str | None, manifest_sha256: str) -> Status:
        if not token:
            return "UNAVAILABLE"
        if len(token) > MAX_TOKEN_CHARS:
            return "FAIL"
        try:
            reply = self.session.post(
                DECODE_URL.format(package=self.package), json={"integrityToken": token}, timeout=TIMEOUT_S
            )
            if reply.status_code == 400:
                return "FAIL"  # not a token for this app
            reply.raise_for_status()
            payload = reply.json()["tokenPayloadExternal"]
        except (requests.RequestException, GoogleAuthError, ValueError, KeyError) as error:
            # Not the phone's fault, so ask it to try again. Details could hold the token or credentials.
            code = getattr(getattr(error, "response", None), "status_code", "")
            log.error("Play Integrity could not be asked: %s %s", type(error).__name__, code)
            raise api_error(503, "attestation_unavailable", "The phone and app cannot be checked now. Try again later.")
        return judge(payload, self.package, manifest_sha256, self.min_app_version)


def create_attestor(settings: Settings) -> Attestor:
    if settings.attestation_mode == "dev":
        return DevAttestor()
    if settings.attestation_mode == "play_integrity":
        # Raises when there are no credentials, which stops startup.
        credentials, _ = google.auth.default(scopes=[SCOPE])
        return PlayIntegrityAttestor(AuthorizedSession(credentials), settings.android_package, settings.min_app_version)
    # Refuse to start rather than quietly run without real attestation.
    raise RuntimeError(f"ATTESTATION_MODE={settings.attestation_mode!r} is not implemented")
