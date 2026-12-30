import pytest


@pytest.mark.parametrize("path", ["/", "/v/VT-8K2M-9P", "/projects", "/projects/SAMPLE-0001", "/account",
                                  "/contribute", "/contribute/1", "/upload-log", "/upload-log/1"])
def test_serves_verifier_with_disclaimer(client, path):
    response = client.get(path)
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/html")
    assert "not an official portal" in response.text
