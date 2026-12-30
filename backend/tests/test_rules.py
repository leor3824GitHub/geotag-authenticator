"""Hard rules from CLAUDE.md that can be checked mechanically."""

import base64
import re

import pytest
from conftest import Device, make_photo
from main import WEB_PAGE

ROOT = WEB_PAGE.parent.parent
VERDICTS = re.compile(
    r"fraud|fake project|guilty|ghost project|\b(?:peke|pineke|pandaraya|dinaya|korap|kurakot|katiwalian|magnanakaw)",
    re.IGNORECASE,
)
PRIVATE_KEYS = {"device_id_hash", "phone_id_hash", "captured_at", "received_at", "public_key", "signature", "manifest"}


def test_web_page_inserts_no_html():
    page = WEB_PAGE.read_text(encoding="utf-8")
    assert not re.findall(r"innerHTML|outerHTML|insertAdjacentHTML|document\.write", page)


def test_public_text_declares_no_verdict():
    for source in [WEB_PAGE, *(ROOT / "backend").glob("*.py")]:
        assert not VERDICTS.findall(source.read_text(encoding="utf-8")), source.name


def test_readme_declares_no_verdict():
    lines = (ROOT / "README.md").read_text(encoding="utf-8").splitlines()
    # The disclaimer has to name what the tool does not decide.
    others = [line for line in lines if not line.startswith("> **Disclaimer:**")]
    assert len(others) == len(lines) - 1
    assert not VERDICTS.findall("\n".join(others))


def keys_of(value) -> set[str]:
    if isinstance(value, dict):
        return set(value).union(*map(keys_of, value.values()))
    if isinstance(value, list):
        return set().union(*map(keys_of, value))
    return set()


def assert_hides(response, device):
    assert not keys_of(response.json()) & PRIVATE_KEYS
    assert device.id_hash not in response.text
    assert device.phone_id_hash not in response.text
    assert base64.b64encode(device.public_key).decode() not in response.text


def test_no_public_response_exposes_the_device(client, submit):
    device, photo = Device(), make_photo(1)
    submitted = submit(device, photo=photo)
    code = submitted.json()["verification_code"]
    responses = [
        client.post("/v1/captures/challenge", json={"device_id_hash": device.id_hash}),
        submitted,
        client.get(f"/v1/verify/{code}"),
        client.post("/v1/verify/image", files={"image": ("p.jpg", photo, "image/jpeg")}),
        client.get("/v1/projects/SAMPLE-0001"),
        client.get("/v1/projects/SAMPLE-0001/captures"),
        client.get("/v1/projects"),
        client.get("/v1/project-map?west=120&south=14&east=121&north=15&zoom=8"),
        client.get("/v1/project-filters"),
        client.get("/v1/capture-log"),
    ]
    for response in responses:
        assert response.is_success
        assert_hides(response, device)


@pytest.mark.parametrize("code, fields", [
    ("manifest_invalid", {"accuracy_mm": -1}),
    ("accuracy_too_low", {"accuracy_mm": 50_001}),
    ("signature_invalid", {"signature": base64.b64encode(b"wrong").decode()}),
    ("device_mismatch", {"public_key": Device().public_key}),
    ("image_mismatch", {"upload": make_photo(2)}),
    ("nonce_invalid", {"nonce": "unknown-nonce-0000"}),
    ("project_not_found", {"contract_id": "UNKNOWN"}),
])
def test_no_refusal_exposes_the_device(submit, code, fields):
    device = Device()
    response = submit(device, **fields)
    assert response.json()["detail"]["code"] == code
    assert_hides(response, device)
