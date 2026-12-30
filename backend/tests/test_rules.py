"""Hard rules from CLAUDE.md that can be checked mechanically."""

import base64
import re
from pathlib import Path

from conftest import Device, make_photo
from main import DISCLAIMER, IMAGE_MESSAGES, WEB_PAGE

VERDICTS = re.compile(r"fraud|fake project|guilty|ghost project", re.IGNORECASE)
PRIVATE_KEYS = {"device_id_hash", "public_key", "signature", "manifest"}


def test_web_page_inserts_no_html():
    page = WEB_PAGE.read_text(encoding="utf-8")
    assert not re.findall(r"innerHTML|outerHTML|insertAdjacentHTML|document\.write", page)


def test_public_text_declares_no_verdict():
    # The disclaimer may name what the tool does not decide.
    sources = [WEB_PAGE, *Path(WEB_PAGE.parent.parent / "backend").glob("*.py")]
    for source in sources:
        text = source.read_text(encoding="utf-8").replace(DISCLAIMER, "")
        assert not VERDICTS.findall(text), source.name
    assert not VERDICTS.findall(" ".join(IMAGE_MESSAGES.values()))


def keys_of(value) -> set[str]:
    if isinstance(value, dict):
        return set(value).union(*map(keys_of, value.values()))
    if isinstance(value, list):
        return set().union(*map(keys_of, value))
    return set()


def test_no_public_response_exposes_the_device(client, submit):
    device, photo = Device(), make_photo(1)
    submitted = submit(device, photo=photo)
    code = submitted.json()["verification_code"]
    responses = [
        submitted,
        client.get(f"/v1/verify/{code}"),
        client.post("/v1/verify/image", files={"image": ("p.jpg", photo, "image/jpeg")}),
        client.get("/v1/projects/SAMPLE-0001"),
    ]
    for response in responses:
        assert response.is_success
        assert not keys_of(response.json()) & PRIVATE_KEYS
        assert device.id_hash not in response.text
        assert base64.b64encode(device.public_key).decode() not in response.text
