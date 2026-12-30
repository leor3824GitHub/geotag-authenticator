"""Contributed Project DIME exports: a preview first, then a maintainer's decision. Only approval changes projects."""

import csv
import hashlib
import json
import logging
import threading
import time
import zipfile
import zlib
from datetime import datetime, timedelta, timezone
from functools import cache
from typing import Annotated

from fastapi import APIRouter, Depends, File, Query, Request, Response, UploadFile
from psycopg import Connection
from psycopg_pool import ConnectionPool
from pydantic import BaseModel, Field, TypeAdapter, ValidationError

import store
from config import Settings
from errors import api_error
from manifest import ContractId
from signin import PROVIDERS, current_account, is_maintainer, same_origin
from tools import import_dime as dime

MAX_FILE_BYTES = 10 * 1024 * 1024
MAX_UNPACKED_BYTES = 40 * 1024 * 1024  # an export of 9,000 projects unpacks to about 8 MB
MAX_ROWS = 30_000  # in each table
MAX_PREVIEW_CHARS = 60_000_000  # of all projects together; 9,000 real ones take 8 million
MAX_PENDING = 3  # for each person
MAX_PER_DAY = 10
MAX_TRIES_PER_HOUR = 20  # for each person, including files that are refused
HOUR_S = 3600
KEEP_REJECTED_DAYS = 30

log = logging.getLogger("uvicorn.error")
source_id = TypeAdapter(ContractId)


class Approval(BaseModel):
    revision: Annotated[int, Field(description="The preview's revision, so that only what was reviewed is applied")]


class Rejection(BaseModel):
    reason: Annotated[str, Field(min_length=1, max_length=500, pattern=r"^[^\x00]*\S[^\x00]*$")]


@cache
def wrong_pins() -> frozenset[str]:
    return frozenset(dime.read_wrong_pins(dime.WRONG_PINS))


def read_upload(file, current: list[dict]) -> tuple[list[dict], str]:
    """Projects in an uploaded export, and its date. Contractor names are never read."""
    try:
        tables = dime.read_export(file, max_bytes=MAX_UNPACKED_BYTES, max_rows=MAX_ROWS)
        exported = tables["exported"]
        if not exported:
            raise dime.ExportError("The export has no date. Upload the ZIP as DIME made it, without editing it.")
        if exported > datetime.now(timezone.utc).date() + timedelta(days=1):  # a day of slack for time zones
            raise dime.ExportError("The export's date is in the future.")
        projects, _, _ = dime.convert(
            tables, geofence_m=dime.DEFAULT_GEOFENCE_M, max_geofence_m=dime.DEFAULT_MAX_GEOFENCE_M,
            source_url=dime.DEFAULT_SOURCE_URL, retrieved=exported, wrong_pins=wrong_pins(), known=current,
        )
        for project in projects:
            source_id.validate_python(project["contract_id"])
            if project["source_contract_id"]:
                source_id.validate_python(project["source_contract_id"])
        size = 0
        for project in projects:
            size += len(json.dumps(project, ensure_ascii=False))
            if size > MAX_PREVIEW_CHARS:
                raise dime.ExportError("The export holds too much text.")
        dime.check_ids(projects, current)
    except dime.ExportError as error:
        raise api_error(422, "export_invalid", str(error))
    except ValidationError:
        raise api_error(422, "export_invalid", "A project code or contract ID is too long, or has characters that these IDs never have.")
    except (zipfile.BadZipFile, zlib.error, csv.Error, NotImplementedError, RuntimeError, EOFError, OSError,
            ValueError) as error:
        log.info("Unreadable upload: %s", type(error).__name__)
        raise api_error(422, "export_invalid", "The file could not be read. Upload the ZIP as DIME made it.")
    if not projects:
        raise api_error(422, "export_invalid", "The export holds no usable projects.")
    return projects, exported.isoformat()


def find_changes(current: list[dict], incoming: list[dict], captured: set[str]) -> tuple[list[dict], dict]:
    """One row for each added or changed project, and the counts of the rest.

    `captured` holds the projects with signed photos. What affects which photos count for a project is flagged.
    """
    report = dime.compare(current, incoming)
    before, after = ({p["contract_id"]: p for p in projects} for projects in (current, incoming))
    moved = {c["contract_id"] for c in report["changed"] if c["pin_moved"]}
    older = set(report["older"])
    flagged = {f["contract_id"]: f for f in report["flagged"]}
    contracts = {p["source_contract_id"].upper() for p in current if p["source_contract_id"]}
    rows = []
    for code in [*(c["contract_id"] for c in report["changed"]), *report["added"]]:
        old, new, same = before.get(code), after[code], flagged.get(code, {})
        contract = (new["source_contract_id"] or "").upper()
        area_changed = bool(old) and old["geofence_m"] != new["geofence_m"]
        contract_changed = bool(old) and old["source_contract_id"] != new["source_contract_id"]
        flags = [name for name, applies in {
            "pin_moved": code in moved,
            # A new project has photos only if it was withdrawn before, and they would count again.
            "has_photos": code in captured and (not old or code in moved or area_changed or contract_changed),
            "area_changed": area_changed,
            "contract_changed": contract_changed,
            # Looking up a contract ID that several projects share no longer finds one project.
            "contract_shared": contract in contracts and (not old or contract_changed),
            # A partial export can hide the neighbours that made the pin doubtful.
            "was_doubtful": old and old["location_note"] == "doubtful" and new["latitude"] is not None,
            "older": code in older,
            "same_name": "same_name" in same,
            "same_pin": "same_pin" in same,
        }.items() if applies]
        related = sorted({*same.get("same_name", ()), *same.get("same_pin", ())})[:20]
        rows.append({"contract_id": code, "old": old, "new": new, "flags": flags, "related": related})
    return rows, {"unchanged": report["unchanged"], "not_in_export": len(report["not_in_export"])}


def changed_fields(old: dict | None, new: dict) -> dict:
    return {k: [old[k], new[k]] for k in new if k != "source_retrieved" and old[k] != new[k]} if old else {}


def create_router(settings: Settings, pool: ConnectionPool) -> APIRouter:
    router = APIRouter()
    own_page = Depends(same_origin(settings))
    reading = threading.Lock()  # one export at a time, because each takes seconds and much memory
    tries: dict[int, list[float]] = {}  # recent times by account ID; kept in memory, so for one server process only
    counting = threading.Lock()
    Offset = Annotated[int, Query(ge=0, le=1_000_000)]

    def signed_in(conn: Connection, request: Request) -> dict:
        account = current_account(conn, request)
        if not account:
            raise api_error(401, "sign_in_required", "Sign in first.")
        return account

    def maintainer(conn: Connection, request: Request) -> dict:
        account = signed_in(conn, request)
        if not is_maintainer(settings, account):
            raise api_error(403, "maintainer_required", "Only a maintainer can do this.")
        return account

    def check_limits(conn: Connection, account: dict) -> None:
        if not account["public_name"]:
            raise api_error(409, "name_required", "Choose a public name first. It appears in the public log.")
        pending, today = store.count_uploads(conn, account["id"])
        if pending >= MAX_PENDING:
            raise api_error(429, "too_many_pending", f"You already have {MAX_PENDING} uploads waiting for review.")
        if today >= MAX_PER_DAY:
            raise api_error(429, "too_many_uploads", f"You can upload {MAX_PER_DAY} exports a day. Try again tomorrow.")

    def count_try(account_id: int) -> None:
        """Refused files are not stored, so the limits above miss them, but reading each one is costly."""
        now = time.monotonic()
        with counting:
            for person_id, times in list(tries.items()):
                tries[person_id] = [t for t in times if now - t < HOUR_S]
                if not tries[person_id]:
                    del tries[person_id]
            recent = tries.setdefault(account_id, [])
            if len(recent) >= MAX_TRIES_PER_HOUR:
                raise api_error(429, "too_many_tries", "You have sent many files this hour. Try again later.")
            recent.append(now)

    def person(name: str | None, provider: str, is_username: bool) -> dict:
        return {"name": name, "provider": PROVIDERS[provider].label, "name_is_username": is_username}

    def describe(upload: dict) -> dict:
        shown = {k: upload[k] for k in (
            "id", "state", "revision", "uploaded_at", "source_retrieved", "file_sha256", "added", "changed",
            "pins_moved", "flagged", "unchanged", "not_in_export", "reviewed_at", "review_reason", "undone_at",
        )}
        shown["uploaded_by"] = person(upload["uploader_name"], upload["uploader_provider"], upload["uploader_is_username"])
        for who in ("reviewer", "undoer"):
            shown[{"reviewer": "reviewed_by", "undoer": "undone_by"}[who]] = upload[f"{who}_provider"] and person(
                upload[f"{who}_name"], upload[f"{who}_provider"], upload[f"{who}_is_username"]
            )
        shown["self_reviewed"] = upload["reviewed_by"] == upload["uploaded_by"]
        return shown

    def find(conn: Connection, upload_id: int, *, lock: bool = False) -> dict:
        upload = store.get_upload(conn, upload_id, lock=lock)
        if not upload:
            raise api_error(404, "upload_not_found", "No upload has this number.")
        return upload

    def find_in_state(conn: Connection, upload_id: int, state: str) -> dict:
        upload = find(conn, upload_id, lock=True)
        if upload["state"] != state:
            raise api_error(409, "upload_state", f"This upload is {upload['state'].lower()}, so this cannot be done.")
        return upload

    @router.post("/v1/uploads", status_code=201, dependencies=[own_page])
    def upload_export(request: Request, export: Annotated[UploadFile, File()]):
        with pool.connection() as conn:
            account = signed_in(conn, request)
            check_limits(conn, account)
        count_try(account["id"])
        data = export.file.read(MAX_FILE_BYTES + 1)
        if len(data) > MAX_FILE_BYTES:
            raise api_error(413, "export_too_large", f"The file is larger than {MAX_FILE_BYTES // 1024**2} MB.")
        export.file.seek(0)
        if not reading.acquire(blocking=False):
            raise api_error(503, "server_busy", "Another export is being read. Try again in a minute.")
        try:
            with pool.connection() as conn:
                current, captured = store.get_project_records(conn), store.get_captured_codes(conn)
            projects, exported = read_upload(export.file, current)
            changes, counts = find_changes(current, projects, captured)
        finally:
            reading.release()
        if not changes:
            raise api_error(409, "nothing_new", "Every project in this export is already here, with the same details.")
        with pool.connection() as conn:
            account = signed_in(conn, request)
            store.lock_account(conn, account["id"])
            check_limits(conn, account)  # again, in case another upload finished meanwhile
            store.delete_old_rejections(conn, KEEP_REJECTED_DAYS)
            upload_id = store.insert_upload(conn, account["id"], hashlib.sha256(data).hexdigest(), exported, counts)
            if not upload_id:
                raise api_error(409, "export_repeated", "This same file is already waiting for review or approved.")
            store.save_changes(conn, upload_id, changes)
            return describe(find(conn, upload_id))

    @router.get("/v1/uploads")
    def list_uploads(request: Request, response: Response, offset: Offset = 0):
        """Your own uploads, or everyone's for a maintainer. Those waiting for review come first."""
        response.headers["Cache-Control"] = "no-store"
        with pool.connection() as conn:
            account = signed_in(conn, request)
            owner = None if is_maintainer(settings, account) else account["id"]
            return {"uploads": [describe(u) for u in store.list_uploads(conn, owner=owner, offset=offset)]}

    @router.get("/v1/uploads/{upload_id}")
    def get_upload(upload_id: int, request: Request, response: Response, offset: Offset = 0):
        response.headers["Cache-Control"] = "no-store"
        with pool.connection() as conn:
            account, upload = signed_in(conn, request), find(conn, upload_id)
            if upload["uploaded_by"] != account["id"] and not is_maintainer(settings, account):
                raise api_error(404, "upload_not_found", "No upload has this number.")
            rows = store.get_changes(conn, upload_id, offset)
        return describe(upload) | {"changes": [
            {"contract_id": r["contract_id"], "name": r["new_values"]["name"], "added": r["old_values"] is None,
             "withdrawn": r["withdrawn"],
             "flags": r["flags"], "related": r["related"], "new": r["new_values"],
             "fields": changed_fields(r["old_values"], r["new_values"])}
            for r in rows
        ]}

    @router.post("/v1/uploads/{upload_id}/approve", dependencies=[own_page])
    def approve(upload_id: int, body: Approval, request: Request):
        with pool.connection() as conn:
            account = maintainer(conn, request)
            store.lock_projects(conn)
            upload = find_in_state(conn, upload_id, "PENDING")
            if stale := store.count_differences(conn, upload_id, "old_values"):
                # Commits a new preview, and then refuses: the maintainer has not seen it yet.
                incoming = store.get_new_values(conn, upload_id)
                changes, counts = find_changes(
                    store.get_project_records(conn), incoming, store.get_captured_codes(conn))
                store.replace_changes(conn, upload_id, changes, upload["unchanged"] + counts["unchanged"])
            elif upload["revision"] == body.revision:
                incoming = store.get_new_values(conn, upload_id)
                try:  # again, because another upload may have brought in one of these IDs since
                    dime.check_ids(incoming, store.get_project_records(conn))
                except dime.ExportError:
                    raise api_error(409, "id_conflict", "Another project now uses one of the IDs in this upload, so it cannot be approved.")
                store.save_projects(conn, incoming)
                if store.count_differences(conn, upload_id, "new_values"):  # it could never be undone
                    raise api_error(409, "not_storable", "Some values in this upload cannot be stored exactly, so it cannot be approved.")
                store.set_upload_state(conn, upload_id, "APPROVED", account["id"])
                return describe(find(conn, upload_id))
        if stale:
            raise api_error(409, "preview_outdated", "Projects have changed since this preview. Review the new one.")
        raise api_error(409, "preview_outdated", "This is not the latest preview. Review the new one.")

    @router.post("/v1/uploads/{upload_id}/reject", dependencies=[own_page])
    def reject(upload_id: int, body: Rejection, request: Request):
        with pool.connection() as conn:
            account = maintainer(conn, request)
            find_in_state(conn, upload_id, "PENDING")
            store.set_upload_state(conn, upload_id, "REJECTED", account["id"], body.reason.strip())
            return describe(find(conn, upload_id))

    @router.post("/v1/uploads/{upload_id}/undo", dependencies=[own_page])
    def undo(upload_id: int, request: Request):
        with pool.connection() as conn:
            account = maintainer(conn, request)
            store.lock_projects(conn)
            find_in_state(conn, upload_id, "APPROVED")
            if store.count_differences(conn, upload_id, "new_values"):
                raise api_error(409, "changed_since", "Some of these projects have changed since, so this cannot be undone.")
            kept = store.restore_old_values(conn, upload_id)
            try:  # a later upload may use an ID that this one had replaced
                dime.check_ids([], store.get_project_records(conn))
            except dime.ExportError:
                raise api_error(409, "id_conflict", "Another project now uses one of the old IDs, so this cannot be undone.")
            store.set_upload_state(conn, upload_id, "UNDONE", account["id"])
            # Signed photos refer to these projects, so they stay, but withdrawn.
            return describe(find(conn, upload_id)) | {"kept": kept}

    @router.get("/v1/upload-log")
    def public_log(offset: Offset = 0):
        """Approved and undone uploads, newest first."""
        with pool.connection() as conn:
            uploads = store.list_uploads(conn, states=("APPROVED", "UNDONE"), offset=offset)
        return {"uploads": [describe(u) for u in uploads]}

    @router.get("/v1/upload-log/{upload_id}")
    def public_log_entry(upload_id: int, offset: Offset = 0):
        """Which projects an upload added or changed, and which of their fields."""
        with pool.connection() as conn:
            upload = find(conn, upload_id)
            if upload["state"] not in ("APPROVED", "UNDONE"):
                raise api_error(404, "upload_not_found", "No upload has this number.")
            rows = store.get_changes(conn, upload_id, offset)
        return describe(upload) | {"changes": [
            {"contract_id": r["contract_id"], "added": r["old_values"] is None, "withdrawn": r["withdrawn"],
             "fields": sorted(changed_fields(r["old_values"], r["new_values"]))}
            for r in rows
        ]}

    return router
