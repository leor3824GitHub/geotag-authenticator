"""Limits the size of request bodies while they arrive.

FastAPI reads a whole body before a route can check who sent it, so the routes' own limits come too late.
"""

from collections.abc import Mapping

from starlette.responses import JSONResponse
from starlette.types import ASGIApp, Message, Receive, Scope, Send

from errors import api_error

FORM_BYTES = 1024 * 1024  # room for the other fields and the framing around a file
OTHER_BYTES = 64 * 1024


def too_large():
    return api_error(413, "body_too_large", "The request is too large.")


class BodyLimiter:
    """`files` maps the paths that take a file to the largest file allowed."""

    def __init__(self, app: ASGIApp, files: Mapping[str, int]):
        self.app, self.files = app, files

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        file_bytes = self.files.get(scope["path"])
        limit = OTHER_BYTES if file_bytes is None else file_bytes + FORM_BYTES

        stated = dict(scope["headers"]).get(b"content-length", b"0")
        if not stated.isdigit() or int(stated) > limit:
            error = too_large()
            return await JSONResponse({"detail": error.detail}, error.status_code)(scope, receive, send)

        seen = 0

        async def counted() -> Message:  # a chunked body states no size
            nonlocal seen
            message = await receive()
            seen += len(message.get("body", b""))
            if seen > limit:
                raise too_large()  # FastAPI passes it on as the response
            return message

        await self.app(scope, counted, send)
