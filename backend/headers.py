"""Security headers for every response, and the page's content policy."""

import base64
import hashlib
import re

from starlette.datastructures import MutableHeaders
from starlette.types import ASGIApp, Message, Receive, Scope, Send

LEAFLET = "https://unpkg.com/leaflet@1.9.4/"


def inline_hashes(page: str, tag: str) -> str:
    """The page's own scripts or styles, by hash, so that the browser runs nothing that was slipped in."""
    blocks = re.findall(rf"<{tag}>(.*?)</{tag}>", page, re.DOTALL)
    return " ".join(f"'sha256-{base64.b64encode(hashlib.sha256(b.encode()).digest()).decode()}'" for b in blocks)


def page_policy(page: str) -> str:
    """`page` must have the line endings that a browser sees: \\n only."""
    return "; ".join([
        "default-src 'none'",
        f"script-src {inline_hashes(page, 'script')} {LEAFLET}",
        f"style-src {inline_hashes(page, 'style')} {LEAFLET}",
        f"img-src 'self' data: blob: https://tile.openstreetmap.org {LEAFLET}",
        "connect-src 'self'",
        "base-uri 'none'",
        "form-action 'self'",
        "frame-ancestors 'none'",  # no other site can show our buttons as its own
    ])


class SecurityHeaders:
    def __init__(self, app: ASGIApp, https: bool):
        self.app = app
        self.headers = {"X-Content-Type-Options": "nosniff", "Referrer-Policy": "strict-origin-when-cross-origin"}
        if https:
            self.headers["Strict-Transport-Security"] = "max-age=31536000"

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        async def send_with_headers(message: Message) -> None:
            if message["type"] == "http.response.start":
                headers = MutableHeaders(scope=message)
                for name, value in self.headers.items():
                    headers.setdefault(name, value)
            await send(message)

        await self.app(scope, receive, send_with_headers if scope["type"] == "http" else send)
