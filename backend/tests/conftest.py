import base64
import contextlib
import hashlib
import io
import os
import random
import sys
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

import psycopg
import pytest
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient
from PIL import Image

sys.path.insert(0, str(Path(__file__).parent.parent))

from config import Settings  # noqa: E402
from main import create_app  # noqa: E402
from manifest import canonical_json, public_key_bytes  # noqa: E402

LEFTOVER_AGE_S = 3600
TEST_SEED = "tests/seed_projects.test.json"  # fixed two projects, so search tests stay exact


class FakeAttestor:
    status = "PASS"

    def verify(self, token, manifest_sha256):
        return self.status


class Device:
    def __init__(self):
        self.key = ec.generate_private_key(ec.SECP256R1())
        self.public_key = public_key_bytes(self.key.public_key())
        self.id_hash = hashlib.sha256(self.public_key).hexdigest()
        self.phone_id_hash = uuid.uuid4().hex * 2

    def sign(self, raw: str) -> str:
        return base64.b64encode(self.key.sign(raw.encode(), ec.ECDSA(hashes.SHA256()))).decode()


def make_photo(seed: int, size=(640, 480), **save) -> bytes:
    """Smooth random pattern: distinct per seed, and stable under resizing like a real photo."""
    rng = random.Random(seed)
    small = Image.new("RGB", (8, 6))
    small.putdata([tuple(rng.randrange(256) for _ in range(3)) for _ in range(48)])
    out = io.BytesIO()
    small.resize((640, 480), Image.Resampling.BICUBIC).resize(size).save(out, "JPEG", **{"quality": 92, **save})
    return out.getvalue()


def utc(moment: datetime) -> str:
    return moment.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def drop_leftovers(conn):
    """Remove databases that interrupted runs left behind, sparing any run that may still be going."""
    names = conn.execute(r"SELECT datname FROM pg_database WHERE datname ~ '^geotag_test_\d+_[0-9a-f]+$'")
    for (name,) in names.fetchall():
        if time.time() - int(name.split("_")[2]) > LEFTOVER_AGE_S:
            # Without FORCE, a database that is in use stays. Another run may also have dropped it first.
            with contextlib.suppress(psycopg.Error):
                conn.execute(f"DROP DATABASE IF EXISTS {name}")


@pytest.fixture(scope="session")
def database_url():
    """A new, empty database for this run: runs cannot disturb each other or see an old schema."""
    admin_url = os.environ["DATABASE_URL"]
    name = f"geotag_test_{int(time.time())}_{uuid.uuid4().hex[:8]}"
    with psycopg.connect(admin_url, autocommit=True) as conn:
        drop_leftovers(conn)
        conn.execute(f"CREATE DATABASE {name}")
    yield admin_url.rsplit("/", 1)[0] + "/" + name
    with psycopg.connect(admin_url, autocommit=True) as conn:
        conn.execute(f"DROP DATABASE {name} WITH (FORCE)")


@pytest.fixture(scope="session")
def attestor():
    return FakeAttestor()


@pytest.fixture(scope="session")
def app_client(database_url, attestor):
    with TestClient(create_app(Settings(database_url=database_url, seed_file=TEST_SEED, rate_limits={}), attestor)) as client:
        yield client


@pytest.fixture
def db(database_url):
    with psycopg.connect(database_url, autocommit=True) as conn:
        yield conn


@pytest.fixture
def client(app_client, attestor, db):
    db.execute("TRUNCATE captures, challenges CASCADE")
    attestor.status = "PASS"
    return app_client


@pytest.fixture
def submit(client):
    """Submit a capture that is valid unless overridden. `raw`/`signature` replace the wire values."""
    seeds = iter(range(1000, 100000))

    def _submit(device=None, *, photo=None, offline=False, raw=None, signature=None, public_key=None,
                upload=None, token="token", **fields):
        device = device or Device()
        photo = photo or make_photo(next(seeds))
        data = {
            "version": 1,
            "contract_id": "SAMPLE-0001",
            "device_id_hash": device.id_hash,
            "phone_id_hash": device.phone_id_hash,
            "nonce": None,
            "captured_at": utc(datetime.now(timezone.utc)),
            "lat_e7": 145_000_000,
            "lon_e7": 1_208_000_000,
            "accuracy_mm": 10_000,
            "is_mock_location": False,
            "image_sha256": hashlib.sha256(photo).hexdigest(),
            "report": "matches_claim",
            **fields,
        }
        if not offline and "nonce" not in fields:
            data["nonce"] = client.post(
                "/v1/captures/challenge", json={"device_id_hash": device.id_hash}
            ).json()["nonce"]
        data = {k: v for k, v in data.items() if v is not ...}  # `...` leaves a field out
        raw = raw(data) if raw else canonical_json(data)
        form = {
            "manifest": raw,
            "signature": signature or device.sign(raw),
            "public_key": base64.b64encode(public_key or device.public_key).decode(),
        }
        if token:
            form["attestation_token"] = token
        return client.post("/v1/captures", data=form, files={"image": ("p.jpg", upload or photo, "image/jpeg")})

    return _submit


# Signing in

BASE = "http://localhost:8000"
ORIGIN = {"Origin": BASE}


class FakeSites:
    """Answers as the sign-in providers do, and remembers what it was asked."""

    def __init__(self):
        self.calls = []
        self.token = {"access_token": "synthetic-token"}
        self.profile = {"id": 101, "login": "synthetic-user", "email": "person@example.org"}

    def __call__(self, url, *, form=None, token=None):
        self.calls.append((url, form, token))
        answer = self.token if form else self.profile
        if isinstance(answer, Exception):
            raise answer
        return answer


@pytest.fixture
def sites():
    return FakeSites()


@pytest.fixture
def make_browser(database_url, attestor, sites, client, db):
    db.execute("TRUNCATE accounts CASCADE")
    settings = Settings(
        database_url=database_url, seed_file=TEST_SEED, public_base_url=BASE, rate_limits={},
        sign_in={"github": ("gh-id", "gh-secret"), "google": ("go-id", "go-secret")},
        maintainers=frozenset({"github:101"}),
    )
    with TestClient(create_app(settings, attestor, sites), base_url=BASE, follow_redirects=False) as first:
        yield lambda: TestClient(first.app, base_url=BASE, follow_redirects=False)


def start(browser, provider="github"):
    response = browser.get(f"/auth/{provider}/login")
    assert response.status_code == 303
    url = urlsplit(response.headers["location"])
    return url, {k: v[0] for k, v in parse_qs(url.query).items()}


def sign_in(browser, provider="github"):
    _, query = start(browser, provider)
    return browser.get(f"/auth/{provider}/callback", params={"code": "synthetic-code", "state": query["state"]})
