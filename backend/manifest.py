"""Capture manifest: parsing, canonical form and signature checks.

Canonical form is JSON with sorted keys, no whitespace, and integers instead of
floats. The client signs those exact bytes with ECDSA P-256 / SHA-256.
"""

import base64
import hashlib
import json
from datetime import datetime, timezone
from typing import Annotated, Literal

from cryptography.exceptions import InvalidSignature, UnsupportedAlgorithm
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from pydantic import BaseModel, ConfigDict, Field, ValidationError

from errors import api_error

MAX_MANIFEST_CHARS = 4096
# Before the app existed. Dates near year 1 also cannot be read back once converted to Manila time.
EARLIEST_CAPTURE = datetime(2026, 1, 1, tzinfo=timezone.utc)

Sha256Hex = Annotated[str, Field(pattern=r"^[0-9a-f]{64}$")]
ContractId = Annotated[str, Field(pattern=r"^[A-Za-z0-9._-]{1,64}$")]


class Manifest(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)

    version: Literal[1]
    contract_id: ContractId | None
    device_id_hash: Sha256Hex
    nonce: Annotated[str, Field(pattern=r"^[A-Za-z0-9_-]{16,128}$")] | None  # null = offline capture
    captured_at: Annotated[str, Field(pattern=r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")]
    lat_e7: Annotated[int, Field(ge=-900_000_000, le=900_000_000)]
    lon_e7: Annotated[int, Field(ge=-1_800_000_000, le=1_800_000_000)]
    accuracy_mm: Annotated[int, Field(gt=0, le=1_000_000_000)]
    is_mock_location: bool
    image_sha256: Sha256Hex
    report: Literal["matches_claim", "no_project", "substandard"] | None
    # Stays the same when the app is installed again, unlike the signing key. Null or missing: the phone gave
    # none, or an older app signed this. Only attestation makes it believable.
    phone_id_hash: Sha256Hex | None = None

    @property
    def captured_time(self) -> datetime:
        return datetime.strptime(self.captured_at, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)

    @property
    def accuracy_m(self) -> float:
        return self.accuracy_mm / 1000


def canonical_json(data: dict) -> str:
    return json.dumps(data, sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def parse_manifest(raw: str) -> Manifest:
    if len(raw) > MAX_MANIFEST_CHARS:
        raise api_error(422, "manifest_invalid", "Manifest is too long.")
    try:
        data = json.loads(raw)
        manifest = Manifest.model_validate(data)
        manifest.captured_time  # rejects impossible dates such as month 13
    except ValidationError as exc:
        fields = sorted({".".join(map(str, e["loc"])) or "manifest" for e in exc.errors()})
        raise api_error(422, "manifest_invalid", f"Invalid or missing fields: {', '.join(fields)}.")
    except (ValueError, RecursionError):
        raise api_error(422, "manifest_invalid", "Manifest is not valid JSON or has an invalid date.")
    # Also catches repeated keys, which parsers resolve differently.
    if canonical_json(data) != raw:
        raise api_error(422, "manifest_not_canonical", "Manifest is not in canonical JSON form.")
    if manifest.report and not manifest.contract_id:
        raise api_error(422, "manifest_invalid", "A report needs a contract_id.")
    return manifest


def public_key_bytes(key: ec.EllipticCurvePublicKey) -> bytes:
    return key.public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)


def verify_signature(raw: str, manifest: Manifest, signature_b64: str, public_key_b64: str) -> tuple[bytes, bytes]:
    """Return (signature, public key) as bytes, or raise."""
    try:
        signature = base64.b64decode(signature_b64, validate=True)
        key = serialization.load_der_public_key(base64.b64decode(public_key_b64, validate=True))
    except (ValueError, UnsupportedAlgorithm):
        raise api_error(422, "signature_malformed", "Signature or public key could not be decoded.")
    if not isinstance(key, ec.EllipticCurvePublicKey) or not isinstance(key.curve, ec.SECP256R1):
        raise api_error(422, "signature_malformed", "Public key must be ECDSA P-256.")
    # Re-encode first: one key has several encodings, which would otherwise count as several devices.
    encoded = public_key_bytes(key)
    if hashlib.sha256(encoded).hexdigest() != manifest.device_id_hash:
        raise api_error(403, "device_mismatch", "device_id_hash does not match the public key.")
    try:
        key.verify(signature, raw.encode(), ec.ECDSA(hashes.SHA256()))
    except InvalidSignature:
        raise api_error(403, "signature_invalid", "Signature does not match the manifest.")
    return signature, encoded
