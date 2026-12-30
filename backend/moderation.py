"""Lets a maintainer hide a capture, such as spam. Nothing is deleted, and every decision is in a public log."""

from typing import Annotated

from fastapi import APIRouter, Depends, Query, Request
from psycopg_pool import ConnectionPool
from pydantic import BaseModel, Field

import store
from config import Settings
from errors import api_error
from signin import person, require_maintainer, same_origin

REVIEWS_PER_PAGE = 20


class Reason(BaseModel):
    reason: Annotated[str, Field(min_length=1, max_length=500, pattern=r"^[^\x00]*[^\x00\s][^\x00]*$",
                                 description="Public. Describe the photo, never a person")]


def create_router(settings: Settings, pool: ConnectionPool) -> APIRouter:
    router = APIRouter()
    own_page = Depends(same_origin(settings))

    def review(verification_code: str, hidden: bool, body: Reason, request: Request) -> dict:
        code = verification_code.strip().upper()
        with pool.connection() as conn:
            account = require_maintainer(settings, conn, request)
            if not account["public_name"]:
                raise api_error(409, "name_required", "Choose a public name first. It appears in the public log.")
            if "\0" in code or not store.get_capture(conn, code, settings.consensus_tz):
                raise api_error(404, "capture_not_found", "No capture has this verification code.")
            if not store.set_hidden(conn, code, hidden, account["id"], body.reason.strip()):
                raise api_error(409, "capture_state", "Someone has already done this. Reload the page.")
        return {"verification_code": code, "hidden": hidden}

    @router.post("/v1/captures/{verification_code}/hide", dependencies=[own_page])
    def hide(verification_code: str, body: Reason, request: Request):
        """Leaves the capture out of lists, counts, photo checks and project statuses. Its code still works."""
        return review(verification_code, True, body, request)

    @router.post("/v1/captures/{verification_code}/show", dependencies=[own_page])
    def show(verification_code: str, body: Reason, request: Request):
        return review(verification_code, False, body, request)

    @router.get("/v1/capture-log")
    def public_log(offset: Annotated[int, Query(ge=0, le=1_000_000)] = 0):
        """Every capture that was hidden or shown again, newest first."""
        with pool.connection() as conn:
            rows = store.list_capture_reviews(conn, REVIEWS_PER_PAGE, offset)
        return {"reviews": [
            {"verification_code": r["verification_code"], "hidden": r["hidden"], "reason": r["reason"],
             "reviewed_at": r["reviewed_at"],
             "reviewed_by": person(r["public_name"], r["provider"], r["name_is_username"])}
            for r in rows
        ]}

    return router
