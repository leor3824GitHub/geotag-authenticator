"""Bodies are cut off while they arrive, before a route can read them."""

import asyncio

import pytest

import bodylimit
import uploads

PATHS = [("/v1/uploads", uploads.MAX_FILE_BYTES + bodylimit.FORM_BYTES), ("/v1/verify/image", 21 * 1024**2),
         ("/v1/captures", 21 * 1024**2), ("/v1/captures/challenge", bodylimit.OTHER_BYTES)]


def post(app, path, chunks, headers=()):
    """Sends a body in pieces. Returns the status, the reply and how many pieces were taken."""
    taken, sent = [], []

    async def receive():
        if len(taken) == len(chunks):
            return {"type": "http.disconnect"}
        taken.append(1)
        return {"type": "http.request", "body": chunks[len(taken) - 1], "more_body": len(taken) < len(chunks)}

    async def send(message):
        sent.append(message)

    scope = {"type": "http", "asgi": {"version": "3.0"}, "http_version": "1.1", "method": "POST", "scheme": "http",
             "path": path, "raw_path": path.encode(), "query_string": b"", "root_path": "", "client": ("192.0.2.9", 1),
             "server": ("localhost", 8000), "headers": [(b"host", b"localhost"), *headers]}
    asyncio.run(app(scope, receive, send))
    return sent[0]["status"], b"".join(m.get("body", b"") for m in sent), len(taken)


FORM = (b"content-type", b"multipart/form-data; boundary=x")
START = b'--x\r\nContent-Disposition: form-data; name="export"; filename="e.zip"\r\n\r\n'


@pytest.mark.parametrize("path,limit", PATHS)
def test_a_stated_size_over_the_limit_is_refused_unread(client, path, limit):
    status, body, taken = post(client.app, path, [b"x"], [FORM, (b"content-length", str(limit + 1).encode())])
    assert (status, taken) == (413, 0) and b"body_too_large" in body
    assert post(client.app, path, [b"x"], [FORM, (b"content-length", str(limit).encode())])[0] != 413


@pytest.mark.parametrize("path,limit", PATHS)
def test_an_unstated_size_is_counted(client, path, limit):
    piece = 1024**2 if limit > 1024**2 else 1024
    chunks = [START, *[b"a" * piece] * (limit // piece * 3)]
    kind = (b"content-type", b"application/json") if path.endswith("challenge") else FORM
    status, body, taken = post(client.app, path, chunks, [kind])
    assert status == 413 and b"body_too_large" in body
    assert taken <= limit // piece + 2


@pytest.mark.parametrize("value", [b"-1", b"abc", b""])
def test_an_unreadable_size_is_refused(client, value):
    assert post(client.app, "/v1/captures", [b"x"], [FORM, (b"content-length", value)])[0] == 413
