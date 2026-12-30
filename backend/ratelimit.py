"""Limits how often one network address can call the API. Refuses before reading the request's body."""

import threading
import time
from collections import Counter
from collections.abc import Mapping
from ipaddress import IPv6Address, ip_address

from starlette.responses import JSONResponse
from starlette.types import ASGIApp, Receive, Scope, Send

from errors import api_error

WINDOW_S = 60
DAY_S = 24 * 3600


def group_of(method: str, path: str) -> str | None:
    """Which limit a request counts toward. Web pages have none."""
    if path.startswith("/auth/"):
        return "sign_in"
    if path == "/healthz":
        return "other"  # it uses a database connection
    if not path.startswith("/v1/"):
        return None
    if method == "POST" and path in ("/v1/captures", "/v1/captures/challenge"):
        return "captures"
    if method == "POST" and path in ("/v1/verify/image", "/v1/uploads"):
        return "files"
    return "other"


def network_of(host: str) -> str:
    """The address, or for IPv6 its /64 network, because one subscriber holds all of that."""
    try:
        address = ip_address(host)
    except ValueError:
        return host
    if isinstance(address, IPv6Address):
        if address.ipv4_mapped:
            return str(address.ipv4_mapped)
        return address.packed[:8].hex()
    return host


class DailyLimiter:
    """Counts one costly action for each network address in fixed windows of a day, in memory only."""

    def __init__(self, limit: int):
        self.limit, self.day, self.counts = limit, 0, Counter()
        self.lock = threading.Lock()  # routes run in several threads

    def allow(self, host: str) -> bool:
        with self.lock:
            day = int(time.monotonic() // DAY_S)
            if day != self.day:
                self.day, self.counts = day, Counter()
            key = network_of(host)
            if self.counts[key] >= self.limit:
                return False
            self.counts[key] += 1
            return True


class RateLimiter:
    """Counts requests in fixed windows of a minute.

    Addresses are personal data: they stay in memory, are never logged, and are dropped when the next
    window's first request comes. Counts are per server process.
    """

    def __init__(self, app: ASGIApp, limits: Mapping[str, int]):
        self.app, self.limits = app, limits
        self.window, self.counts = 0, Counter()

    def wait_s(self, group: str, host: str) -> int:
        """Counts a request. Returns 0 to let it through, or the seconds until the next window."""
        now = time.monotonic()
        window = int(now // WINDOW_S)
        if window != self.window:
            self.window, self.counts = window, Counter()
        key = group, network_of(host)
        if self.counts[key] >= self.limits[group]:
            return int((window + 1) * WINDOW_S - now) + 1
        self.counts[key] += 1
        return 0

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        group = group_of(scope["method"], scope["path"]) if scope["type"] == "http" else None
        if group in self.limits:
            host = scope["client"][0] if scope.get("client") else ""
            if wait := self.wait_s(group, host):
                error = api_error(429, "too_many_requests", "Too many requests from your network. Try again in a minute.")
                headers = {"Retry-After": str(wait), "Cache-Control": "no-store"}
                await JSONResponse({"detail": error.detail}, error.status_code, headers)(scope, receive, send)
                return
        await self.app(scope, receive, send)
