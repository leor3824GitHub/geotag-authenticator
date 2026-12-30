import base64
import hashlib
import re

import pytest
from fastapi.testclient import TestClient

from config import Settings
from conftest import TEST_SEED
from main import create_app


@pytest.mark.parametrize("path", ["/", "/v/VT-8K2M-9P", "/projects", "/projects/SAMPLE-0001", "/account",
                                  "/contribute", "/contribute/1", "/upload-log", "/upload-log/1", "/hidden-photos"])
def test_serves_verifier_with_disclaimer(client, path):
    response = client.get(path)
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/html")
    assert "not an official portal" in response.text


def test_the_page_allows_its_own_scripts_and_styles_only(client):
    response = client.get("/")
    policy = dict(part.split(" ", 1) for part in response.headers["content-security-policy"].split("; "))
    for tag, directive in (("script", "script-src"), ("style", "style-src")):
        blocks = re.findall(rf"<{tag}>(.*?)</{tag}>", response.text, re.DOTALL)
        assert blocks
        for block in blocks:
            assert base64.b64encode(hashlib.sha256(block.encode()).digest()).decode() in policy[directive]
        assert "unsafe" not in policy[directive]
    assert "\r" not in response.text  # browsers hash the text with \n line endings
    assert policy["default-src"] == "'none'"


@pytest.mark.parametrize("path", ["/", "/v1/projects", "/v1/verify/VT-0000-00"])
def test_every_response_has_security_headers(client, path):
    headers = client.get(path).headers
    assert headers["x-content-type-options"] == "nosniff"
    assert headers["referrer-policy"] == "strict-origin-when-cross-origin"
    assert "strict-transport-security" not in headers  # not over plain HTTP


@pytest.mark.parametrize("url,status,secure", [("http://localhost:8000", 200, False), ("https://example.org", 404, True)])
def test_a_public_server_hides_its_api_console_and_asks_for_https(database_url, client, url, status, secure):
    app = create_app(Settings(database_url=database_url, seed_file=TEST_SEED, public_base_url=url, rate_limits={}))
    with TestClient(app) as visitor:
        for path in ("/docs", "/redoc", "/openapi.json"):
            assert visitor.get(path).status_code == status
        assert ("strict-transport-security" in visitor.get("/").headers) is secure
