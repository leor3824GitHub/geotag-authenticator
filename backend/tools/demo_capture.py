"""Submit synthetic captures to a local API, and save photos for the web verifier's photo check.

Runs in the test image, which has the client libraries. See the run-checks skill.
"""

import argparse
import base64
import hashlib
import random
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlsplit

import httpx

sys.path.insert(0, str(Path(__file__).parent.parent))

from manifest import canonical_json  # noqa: E402
from tests.conftest import Device, make_photo, utc  # noqa: E402

LOCAL_HOSTS = {"localhost", "127.0.0.1", "api"}
CONTRACT_ID = "SAMPLE-0001"


def submit(client: httpx.Client, project: dict, photo: bytes, *, offline=False, mock=False) -> str:
    device = Device()
    nonce = None
    if not offline:
        response = client.post(
            "/v1/captures/challenge", json={"device_id_hash": device.id_hash, "contract_id": CONTRACT_ID}
        )
        nonce = response.raise_for_status().json()["nonce"]
    manifest = canonical_json({
        "version": 1,
        "contract_id": CONTRACT_ID,
        "device_id_hash": device.id_hash,
        "phone_id_hash": device.phone_id_hash,
        "nonce": nonce,
        "captured_at": utc(datetime.now(timezone.utc)),
        "lat_e7": round(project["latitude"] * 1e7),
        "lon_e7": round(project["longitude"] * 1e7),
        "accuracy_mm": 10_000,
        "is_mock_location": mock,
        "image_sha256": hashlib.sha256(photo).hexdigest(),
        "report": "matches_claim",
    })
    response = client.post(
        "/v1/captures",
        data={
            "manifest": manifest,
            "signature": device.sign(manifest),
            "public_key": base64.b64encode(device.public_key).decode(),
        },
        files={"image": ("photo.jpg", photo, "image/jpeg")},
    )
    return response.raise_for_status().json()["verification_code"]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--url", default="http://localhost:8000")
    parser.add_argument("--out", type=Path, required=True, help="folder for the sample photos")
    args = parser.parse_args()
    if urlsplit(args.url).hostname not in LOCAL_HOSTS:
        parser.error("this script writes captures, so it only runs against a local API")

    # New seeds each run, so that earlier runs do not flag these photos as duplicates.
    seeds = random.sample(range(1_000_000), 4)
    photo = make_photo(seeds[0])
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "exact.jpg").write_bytes(photo)
    (args.out / "resized.jpg").write_bytes(make_photo(seeds[0], size=(320, 240), quality=60))
    (args.out / "unrelated.jpg").write_bytes(make_photo(seeds[3]))

    with httpx.Client(base_url=args.url, timeout=30) as client:
        project = client.get(f"/v1/projects/{CONTRACT_ID}").raise_for_status().json()
        for label, image, options in (
            ("online", photo, {}),
            ("offline", make_photo(seeds[1]), {"offline": True}),
            ("mock location", make_photo(seeds[2]), {"mock": True}),
            ("duplicate", photo, {}),
        ):
            print(f"{label}: {submit(client, project, image, **options)}")


if __name__ == "__main__":
    main()
