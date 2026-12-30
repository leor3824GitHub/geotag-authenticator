"""Play Integrity verdicts. Google is replaced by a fake session, because real tokens need a phone and Google Play."""

import copy
import json

import pytest
import requests
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi import HTTPException
from google.auth.exceptions import DefaultCredentialsError, RefreshError

import attestation
from attestation import PlayIntegrityAttestor, create_attestor
from config import Settings

PACKAGE = Settings(database_url="").android_package
HASH = "ab" * 32
GOOD = {
    "requestDetails": {"requestPackageName": PACKAGE, "requestHash": HASH, "timestampMillis": "1767225600000"},
    "appIntegrity": {"appRecognitionVerdict": "PLAY_RECOGNIZED", "packageName": PACKAGE, "versionCode": "1"},
    "deviceIntegrity": {"deviceRecognitionVerdict": ["MEETS_DEVICE_INTEGRITY"]},
    "accountDetails": {"appLicensingVerdict": "LICENSED"},
}


class FakeSession:
    def __init__(self, payload=GOOD, status=200, body=None):
        self.answer, self.calls = requests.Response(), []
        self.answer.status_code = status
        self.answer._content = (body or json.dumps({"tokenPayloadExternal": payload})).encode()

    def post(self, url, *, json, timeout):
        self.calls.append((url, json))
        if isinstance(self.answer, Exception):
            raise self.answer
        return self.answer


def verify(session, token="synthetic-token", **kw):
    return PlayIntegrityAttestor(session, PACKAGE, **kw).verify(token, HASH)


def changed(section, field, value):
    payload = copy.deepcopy(GOOD)
    if value is None:
        del payload[section][field]
    else:
        payload.setdefault(section, {})[field] = value
    return payload


def test_a_genuine_phone_and_app_pass():
    session = FakeSession()
    assert verify(session) == "PASS"
    assert session.calls == [(f"https://playintegrity.googleapis.com/v1/{PACKAGE}:decodeIntegrityToken",
                              {"integrityToken": "synthetic-token"})]


@pytest.mark.parametrize("section,field,value,status", [
    ("requestDetails", "requestHash", "cd" * 32, "FAIL"),  # made for another capture
    ("requestDetails", "requestHash", None, "FAIL"),
    ("requestDetails", "requestPackageName", "org.example.other", "FAIL"),
    ("deviceIntegrity", "deviceRecognitionVerdict", None, "FAIL"),
    ("deviceIntegrity", "deviceRecognitionVerdict", ["MEETS_BASIC_INTEGRITY"], "FAIL"),
    ("deviceIntegrity", "deviceRecognitionVerdict", ["MEETS_VIRTUAL_INTEGRITY"], "FAIL"),
    ("deviceIntegrity", "deviceRecognitionVerdict", ["MEETS_DEVICE_INTEGRITY", "MEETS_STRONG_INTEGRITY"], "PASS"),
    ("appIntegrity", "appRecognitionVerdict", "UNRECOGNIZED_VERSION", "FAIL"),
    ("appIntegrity", "packageName", "org.example.other", "FAIL"),
    ("appIntegrity", "appRecognitionVerdict", "UNEVALUATED", "UNAVAILABLE"),
    ("appIntegrity", "appRecognitionVerdict", "SOMETHING_NEW", "UNAVAILABLE"),
    ("accountDetails", "appLicensingVerdict", "UNLICENSED", "PASS"),  # the genuine app, installed another way
    ("testingDetails", "isTestingResponse", True, "MOCK_DEV"),
])
def test_other_verdicts(section, field, value, status):
    assert verify(FakeSession(changed(section, field, value))) == status


@pytest.mark.parametrize("version,status", [("4", "UNAVAILABLE"), ("5", "PASS"), ("10", "PASS"), (None, "UNAVAILABLE")])
def test_an_app_older_than_the_minimum_is_stored_as_unchecked(version, status):
    assert verify(FakeSession(changed("appIntegrity", "versionCode", version)), min_app_version=5) == status


def test_an_empty_verdict_fails():
    assert verify(FakeSession({})) == "FAIL"


def test_google_is_not_asked_without_a_usable_token(monkeypatch):
    session = FakeSession()
    assert (verify(session, None), verify(session, "")) == ("UNAVAILABLE", "UNAVAILABLE")
    monkeypatch.setattr(attestation, "MAX_TOKEN_CHARS", 5)
    assert verify(session, "x" * 6) == "FAIL"
    assert session.calls == []
    assert verify(session, "x" * 5) == "PASS"


def test_a_token_google_cannot_read_fails():
    assert verify(FakeSession(status=400)) == "FAIL"


@pytest.mark.parametrize("answer", [
    401, 403, 404, 429, 500, "not JSON", "{}", requests.ConnectionError("secret"), RefreshError("secret"),
])
def test_when_google_cannot_be_asked_the_phone_tries_again(answer, caplog):
    session = FakeSession(status=answer) if isinstance(answer, int) else FakeSession(body=str(answer))
    if isinstance(answer, Exception):
        session.answer = answer
    with pytest.raises(HTTPException) as caught:
        verify(session)
    assert (caught.value.status_code, caught.value.detail["code"]) == (503, "attestation_unavailable")
    assert "synthetic-token" not in caplog.text and "secret" not in caplog.text


def test_missing_credentials_stop_startup(monkeypatch, tmp_path):
    monkeypatch.setenv("GOOGLE_APPLICATION_CREDENTIALS", str(tmp_path / "missing.json"))
    with pytest.raises(DefaultCredentialsError):
        create_attestor(Settings(database_url="", attestation_mode="play_integrity"))


def test_credentials_turn_on_real_checks(monkeypatch, tmp_path):
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048).private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()).decode()
    file = tmp_path / "key.json"
    file.write_text(json.dumps({
        "type": "service_account", "project_id": "synthetic", "private_key": key,
        "client_email": "synthetic@example.org", "token_uri": "https://example.org/token",
    }))
    monkeypatch.setenv("GOOGLE_APPLICATION_CREDENTIALS", str(file))
    attestor = create_attestor(Settings(database_url="", attestation_mode="play_integrity"))
    assert isinstance(attestor, PlayIntegrityAttestor) and attestor.package == PACKAGE
