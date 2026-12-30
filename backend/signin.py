"""Sign-in with GitHub or Google, for people who upload or review project data. Capturing never needs it."""

import base64
import hashlib
import http.client
import json
import logging
import re
import secrets
import urllib.request
from collections.abc import Callable
from dataclasses import dataclass
from typing import Annotated
from urllib.parse import urlencode, urlsplit

from fastapi import APIRouter, Depends, Request, Response
from fastapi.responses import RedirectResponse
from psycopg import Connection
from psycopg_pool import ConnectionPool
from pydantic import BaseModel

import store
from config import Settings
from errors import api_error

SESSION_COOKIE, ATTEMPT_COOKIE = "session", "signin"
SESSION_S, ATTEMPT_S = 7 * 24 * 3600, 600
MAX_NAME = 40
MAX_REPLY_BYTES = 100_000

log = logging.getLogger("uvicorn.error")


@dataclass(frozen=True)
class Provider:
    label: str
    authorize_url: str
    token_url: str
    account_url: str
    id_field: str  # the permanent account ID, never a name or email, because those can change hands
    username_field: str | None
    scope: str


PROVIDERS = {
    "github": Provider(
        "GitHub", "https://github.com/login/oauth/authorize", "https://github.com/login/oauth/access_token",
        "https://api.github.com/user", "id", "login", "",  # no scope: public profile only
    ),
    "google": Provider(
        "Google", "https://accounts.google.com/o/oauth2/v2/auth", "https://oauth2.googleapis.com/token",
        "https://openidconnect.googleapis.com/v1/userinfo", "sub", None, "openid",  # not email or profile
    ),
}

Fetch = Callable[..., dict]


def fetch_json(url: str, *, form: dict | None = None, token: str | None = None) -> dict:
    headers = {"Accept": "application/json", "User-Agent": "geotag-authenticator"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(url, data=urlencode(form).encode() if form else None, headers=headers)
    with urllib.request.urlopen(request, timeout=10) as reply:
        return json.loads(reply.read(MAX_REPLY_BYTES))


class HidePrivate(logging.Filter):
    """Drops visitors' addresses from the access log, and the query of sign-in requests, which holds a one-time code."""

    def filter(self, record: logging.LogRecord) -> bool:
        # uvicorn logs (client, method, path with query, HTTP version, status).
        if isinstance(record.args, tuple) and len(record.args) == 5:
            _, method, path, *rest = record.args
            if str(path).startswith("/auth/"):
                path = path.split("?")[0]
            record.args = ("-", method, path, *rest)
        return True


def hide_private_in_logs() -> None:
    access = logging.getLogger("uvicorn.access")
    if not any(isinstance(f, HidePrivate) for f in access.filters):
        access.addFilter(HidePrivate())


def sha256_hex(text: str) -> str:
    return hashlib.sha256(text.encode()).hexdigest()


def current_account(conn: Connection, request: Request) -> dict | None:
    token = request.cookies.get(SESSION_COOKIE)
    return store.get_session_account(conn, sha256_hex(token)) if token else None


def is_maintainer(settings: Settings, account: dict) -> bool:
    return f"{account['provider']}:{account['provider_account_id']}" in settings.maintainers


def require_account(conn: Connection, request: Request) -> dict:
    account = current_account(conn, request)
    if not account:
        raise api_error(401, "sign_in_required", "Sign in first.")
    return account


def require_maintainer(settings: Settings, conn: Connection, request: Request) -> dict:
    account = require_account(conn, request)
    if not is_maintainer(settings, account):
        raise api_error(403, "maintainer_required", "Only a maintainer can do this.")
    return account


def person(name: str | None, provider: str, is_username: bool) -> dict:
    """Someone as the public logs show them. Never their account ID."""
    return {"name": name, "provider": PROVIDERS[provider].label, "name_is_username": is_username}


def same_origin(settings: Settings) -> Callable[[Request], None]:
    """A dependency for every route that changes something, so that other sites cannot act for the visitor."""
    base = urlsplit(settings.public_base_url)
    origin = f"{base.scheme}://{base.netloc}"

    def check(request: Request) -> None:
        if request.headers.get("origin") != origin:
            raise api_error(403, "origin_invalid", f"Open this page at {origin} and try again.")

    return check


class PublicName(BaseModel):
    public_name: str | None


def tidy_name(name: str | None) -> str | None:
    """A name to show publicly, or None to remove it."""
    if name is None:
        return None
    name = " ".join(name.split())
    # isprintable() also refuses invisible characters that can disguise a name.
    if not 1 <= len(name) <= MAX_NAME or not name.isprintable() or not re.search(r"\w", name):
        raise api_error(422, "name_invalid", f"Use a name of 1 to {MAX_NAME} letters, numbers or symbols.")
    return name


def create_router(settings: Settings, pool: ConnectionPool, fetch: Fetch = fetch_json) -> APIRouter:
    router = APIRouter()
    secure = settings.public_base_url.startswith("https://")
    own_page = Depends(same_origin(settings))

    def set_cookie(response: Response, name: str, value: str, seconds: int, path: str) -> None:
        response.set_cookie(name, value, max_age=seconds, path=path, httponly=True, secure=secure, samesite="lax")

    def find_provider(provider: str) -> tuple[Provider, str, str]:
        if provider not in settings.sign_in:
            raise api_error(404, "provider_unknown", "This way to sign in is not available.")
        return PROVIDERS[provider], *settings.sign_in[provider]

    def callback_url(provider: str) -> str:
        return f"{settings.public_base_url}/auth/{provider}/callback"

    def to_account_page(problem: str = "") -> RedirectResponse:
        query = f"?problem={problem}" if problem else ""
        response = RedirectResponse(f"{settings.public_base_url}/account{query}", 303)
        response.headers["Cache-Control"] = "no-store"
        response.delete_cookie(ATTEMPT_COOKIE, path="/auth")
        return response

    @router.get("/auth/{provider}/login", include_in_schema=False)
    def start(provider: str):
        site, client_id, _ = find_provider(provider)
        state, verifier = secrets.token_urlsafe(32), secrets.token_urlsafe(48)
        challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
        query = {
            "client_id": client_id, "redirect_uri": callback_url(provider), "response_type": "code", "state": state,
            "code_challenge": challenge, "code_challenge_method": "S256",
        } | ({"scope": site.scope} if site.scope else {})
        response = RedirectResponse(f"{site.authorize_url}?{urlencode(query)}", 303)
        response.headers["Cache-Control"] = "no-store"
        set_cookie(response, ATTEMPT_COOKIE, f"{provider}.{state}.{verifier}", ATTEMPT_S, "/auth")
        return response

    @router.get("/auth/{provider}/callback", include_in_schema=False)
    def finish(provider: str, request: Request, code: str = "", state: str = "", error: str = ""):
        site, client_id, client_secret = find_provider(provider)
        # The cookie ties the answer to the browser that asked, so nobody can sign a visitor in as someone else.
        attempt = request.cookies.get(ATTEMPT_COOKIE, "").split(".")
        if len(attempt) != 3 or attempt[0] != provider or not secrets.compare_digest(
            attempt[1].encode(), state.encode()
        ):
            return to_account_page("failed")
        if error or not code:
            return to_account_page("cancelled" if error == "access_denied" else "failed")
        try:
            reply = fetch(site.token_url, form={
                "client_id": client_id, "client_secret": client_secret, "code": code,
                "redirect_uri": callback_url(provider), "grant_type": "authorization_code",
                "code_verifier": attempt[2],
            })
            profile = fetch(site.account_url, token=reply["access_token"])  # used once, and never stored
            account_id = str(profile[site.id_field] or "")
            username = profile[site.username_field] if site.username_field else None
            if not account_id:
                raise ValueError("empty account ID")
        except (OSError, http.client.HTTPException, ValueError, KeyError, TypeError) as problem:
            log.warning("Sign-in with %s failed: %s", provider, type(problem).__name__)  # details can hold secrets
            return to_account_page("failed")

        token = secrets.token_urlsafe(32)
        with pool.connection() as conn:
            if old := request.cookies.get(SESSION_COOKIE):
                store.end_session(conn, sha256_hex(old))
            store.start_session(conn, provider, account_id, username, sha256_hex(token), SESSION_S)
        response = to_account_page()
        set_cookie(response, SESSION_COOKIE, token, SESSION_S, "/")
        return response

    @router.post("/auth/logout", dependencies=[own_page], include_in_schema=False)
    def sign_out(request: Request, response: Response):
        if token := request.cookies.get(SESSION_COOKIE):
            with pool.connection() as conn:
                store.end_session(conn, sha256_hex(token))
        response.delete_cookie(SESSION_COOKIE, path="/")
        return {"signed_in": False}

    def describe(account: dict | None) -> dict:
        return {
            "sign_in": [
                {"label": PROVIDERS[p].label, "url": f"{settings.public_base_url}/auth/{p}/login"}
                for p in settings.sign_in
            ],
            "account": account and {
                "id": f"{account['provider']}:{account['provider_account_id']}",
                "provider": PROVIDERS[account["provider"]].label,
                "username": account["username"],
                "public_name": account["public_name"],
                "is_maintainer": is_maintainer(settings, account),
            },
        }

    @router.get("/v1/me")
    def me(request: Request, response: Response):
        response.headers["Cache-Control"] = "no-store"
        with pool.connection() as conn:
            return describe(current_account(conn, request))

    @router.put("/v1/me/name", dependencies=[own_page])
    def set_name(body: PublicName, request: Request):
        name = tidy_name(body.public_name)
        with pool.connection() as conn:
            account = require_account(conn, request)
            store.set_public_name(conn, account["id"], name, name is not None and name == account["username"])
            return describe(current_account(conn, request))

    return router
