import hashlib
from contextlib import asynccontextmanager
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Annotated

from fastapi import Depends, FastAPI, File, Form, Query, Request, Response, UploadFile
from fastapi.responses import HTMLResponse, JSONResponse
from psycopg import Connection
from psycopg.errors import QueryCanceled
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool, PoolTimeout
from pydantic import BaseModel

import moderation
import signin
import store
import uploads
from attestation import Attestor, create_attestor
from config import Settings
from errors import api_error
from headers import SecurityHeaders, page_policy
from imaging import read_image
from manifest import EARLIEST_CAPTURE, ContractId, Sha256Hex, parse_manifest, verify_signature
from bodylimit import BodyLimiter
from ratelimit import DailyLimiter, RateLimiter

WEB_PAGE = Path(__file__).parent.parent / "web" / "index.html"
STATEMENT_TIMEOUT_S = 30

DISCLAIMER = (
    "Independent civic-tech verification utility. Not an official portal or audit determination of COA, DBM, "
    "DPWH, or any Philippine government agency. Statuses are technical evidence checks, not legal findings."
)

IMAGE_MESSAGES = {
    "CRYPTO_VERIFIED": "This file is identical to the photo in a signed capture. "
                       "Read the capture's other details before relying on it.",
    "DERIVED_MATCH": "This image closely resembles the photo in a signed capture, but is not the same file. "
                     "It may be a resized copy, an edited one, or another photo of a similar view. "
                     "Compare the details before relying on it.",
    "LATER_COPY": "A later signed capture holds this exact file, but the photo closely resembles the earlier capture "
                  "shown here. Compare both before relying on either.",
    "UNLINKED_FORENSIC": "No matching signed capture was found. This does not mean that the photo is false.",
}


class ChallengeRequest(BaseModel):
    device_id_hash: Sha256Hex
    contract_id: ContractId | None = None


FilterText = Annotated[str | None, Query(max_length=200, pattern=r"^[^\x00]*$")]  # PostgreSQL text cannot hold NUL


def project_filters(
    q: Annotated[str, Query(max_length=100, description="Words in either ID, the name or the agency")] = "",
    region: FilterText = None,
    province: FilterText = None,
    city: FilterText = None,
    infra_type: FilterText = None,
    contract_status: FilterText = None,
    has_photos: bool | None = None,
    located: Annotated[bool | None, Query(description="Whether the source gives a usable location")] = None,
) -> store.Filters:
    """Filters shared by the list, the map and the filter counts. The value "none" means not stated."""
    words = tuple(q.replace("\0", " ").split())
    return store.Filters(words, region, province, city, infra_type, contract_status, has_photos, located)


ProjectFilters = Annotated[store.Filters, Depends(project_filters)]


def check_area(west: float, south: float, east: float, north: float) -> None:
    if west >= east or south >= north:
        raise api_error(422, "area_invalid", "West must be less than east, and south less than north.")


def project_not_found():
    return api_error(404, "project_not_found", "No cached project has this contract ID.")


def nonce_invalid():
    return api_error(409, "nonce_invalid", "Nonce is unknown, expired, already used, or for another device or project.")


def resolve_project(conn: Connection, either_id: str) -> str:
    """The project code for a project code or contract ID."""
    codes = store.find_project_codes(conn, either_id)
    if not codes:
        raise project_not_found()
    if len(codes) > 1:
        raise api_error(409, "project_ambiguous", "This contract covers several projects. Use the project code instead.")
    return codes[0]


def create_app(settings: Settings | None = None, attestor: Attestor | None = None,
               fetch: signin.Fetch = signin.fetch_json) -> FastAPI:
    settings = settings or Settings.from_env()
    attestor = attestor or create_attestor(settings)
    https = settings.public_base_url.startswith("https://")
    # FastAPI answers up to 40 requests at once. PostgreSQL allows 100 connections by default.
    pool = ConnectionPool(
        settings.database_url, min_size=4, max_size=20, timeout=10, open=False,
        kwargs={"row_factory": dict_row, "options": f"-c statement_timeout={STATEMENT_TIMEOUT_S}s"},
    )
    page = WEB_PAGE.read_text(encoding="utf-8")  # with \n line endings, as browsers see it
    page_headers = {"Cache-Control": "no-cache", "Content-Security-Policy": page_policy(page)}

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        pool.open(wait=True)
        try:
            with pool.connection() as conn:
                store.set_up(conn, settings.seed_file)
            yield
        finally:
            pool.close()

    app = FastAPI(title="GeoTag Authenticator", description=DISCLAIMER, version="0.1.0", lifespan=lifespan,
                  **({"docs_url": None, "redoc_url": None, "openapi_url": None} if https else {}))
    app.add_middleware(BodyLimiter, files={
        "/v1/captures": settings.max_image_bytes, "/v1/verify/image": settings.max_image_bytes,
        "/v1/uploads": uploads.MAX_FILE_BYTES,
    })
    app.add_middleware(RateLimiter, limits=settings.rate_limits)
    app.add_middleware(SecurityHeaders, https=https)  # added last, so it also covers refusals by the others
    signin.hide_private_in_logs()
    app.include_router(signin.create_router(settings, pool, fetch))
    app.include_router(uploads.create_router(settings, pool))
    app.include_router(moderation.create_router(settings, pool))

    @app.exception_handler(PoolTimeout)
    @app.exception_handler(QueryCanceled)
    def too_busy(_: Request, __: Exception):
        error = api_error(503, "server_busy", "The server is busy. Try again in a minute.")
        return JSONResponse({"detail": error.detail}, error.status_code)

    tokens = DailyLimiter(settings.max_tokens_per_day)

    def find_project(conn: Connection, contract_id: str) -> dict | None:
        return store.get_project(conn, contract_id, settings.consensus_tz, settings.phash_threshold)

    def receipt(capture: dict) -> dict:
        code = capture["verification_code"]
        return {
            "verification_code": code,
            "verification_url": f"{settings.public_base_url}/v/{code}",
            "status": "FLAGGED_DUPLICATE" if capture["duplicate_of"] else None,
            "capture": capture,
        }

    # The page reads the code or project from its own URL and looks it up through the API.
    @app.get("/", include_in_schema=False)
    @app.get("/projects", include_in_schema=False)
    @app.get("/projects/{contract_id}", include_in_schema=False)
    @app.get("/v/{verification_code}", include_in_schema=False)
    @app.get("/account", include_in_schema=False)
    @app.get("/contribute", include_in_schema=False)
    @app.get("/contribute/{upload_id}", include_in_schema=False)
    @app.get("/upload-log", include_in_schema=False)
    @app.get("/upload-log/{upload_id}", include_in_schema=False)
    @app.get("/hidden-photos", include_in_schema=False)
    def web_page():
        return HTMLResponse(page, headers=page_headers)

    @app.get("/healthz")
    def health():
        with pool.connection() as conn:
            conn.execute("SELECT 1")
        return {"status": "ok"}

    @app.get("/v1/projects")
    def search_projects(
        filters: ProjectFilters,
        id: Annotated[ContractId | None, Query(description="A whole project code or contract ID, in any case")] = None,
        lat: Annotated[float | None, Query(ge=-90, le=90, description="Sort by distance; send a rounded value")] = None,
        lon: Annotated[float | None, Query(ge=-180, le=180)] = None,
        west: Annotated[float | None, Query(ge=-180, le=180, description="Only this area; round it outward to 0.01 degrees")] = None,
        south: Annotated[float | None, Query(ge=-90, le=90)] = None,
        east: Annotated[float | None, Query(ge=-180, le=180)] = None,
        north: Annotated[float | None, Query(ge=-90, le=90)] = None,
        limit: Annotated[int, Query(ge=1, le=100)] = 50,
        offset: Annotated[int, Query(ge=0, le=100_000)] = 0,
    ):
        if (lat is None) != (lon is None):
            raise api_error(422, "location_incomplete", "Send both lat and lon, or neither.")
        area = (west, south, east, north)
        if area == (None,) * 4:
            area = None
        elif None in area:
            raise api_error(422, "area_incomplete", "Send west, south, east and north, or none of them.")
        else:
            check_area(*area)
        with pool.connection() as conn:
            return store.search_projects(conn, filters, id, lat, lon, area, limit, offset)

    # Not under /v1/projects/, where it would look like a project's ID.
    @app.get("/v1/project-map")
    def map_projects(
        filters: ProjectFilters,
        west: Annotated[float, Query(ge=-180, le=180, description="Round the area outward to 0.01 degrees")],
        south: Annotated[float, Query(ge=-90, le=90)],
        east: Annotated[float, Query(ge=-180, le=180)],
        north: Annotated[float, Query(ge=-90, le=90)],
        zoom: Annotated[int, Query(ge=0, le=19)],
    ):
        check_area(west, south, east, north)
        with pool.connection() as conn:
            return store.map_projects(conn, filters, west, south, east, north, zoom)

    @app.get("/v1/project-filters")
    def filter_choices(filters: ProjectFilters):
        with pool.connection() as conn:
            return store.filter_choices(conn, filters)

    @app.get("/v1/projects/{contract_id}")
    def get_project(contract_id: str):
        with pool.connection() as conn:
            project = "\0" not in contract_id and find_project(conn, contract_id)
        if not project:
            raise project_not_found()
        return project

    @app.get("/v1/projects/{contract_id}/captures")
    def list_captures(
        contract_id: str,
        limit: Annotated[int, Query(ge=1, le=100)] = 20,
        offset: Annotated[int, Query(ge=0, le=100_000)] = 0,
    ):
        with pool.connection() as conn:
            if "\0" in contract_id or not find_project(conn, contract_id):
                raise project_not_found()
            return store.list_captures(conn, contract_id, settings.consensus_tz, limit, offset)

    @app.post("/v1/captures/challenge", status_code=201)
    def create_challenge(body: ChallengeRequest):
        with pool.connection() as conn:
            project_code = body.contract_id and resolve_project(conn, body.contract_id)
            return store.create_challenge(conn, body.device_id_hash, project_code, settings.nonce_ttl_s)

    @app.post("/v1/captures", status_code=201)
    def submit_capture(
        request: Request,
        response: Response,
        image: Annotated[UploadFile, File()],
        manifest: Annotated[str, Form(description="Canonical JSON, exactly as signed")],
        signature: Annotated[str, Form(description="Base64 DER ECDSA signature")],
        public_key: Annotated[str, Form(description="Base64 DER SubjectPublicKeyInfo, P-256")],
        attestation_token: Annotated[str | None, Form()] = None,
    ):
        parsed = parse_manifest(manifest)
        signature_raw, public_key_raw = verify_signature(manifest, parsed, signature, public_key)
        if parsed.accuracy_m > settings.max_accuracy_m:
            raise api_error(
                422, "accuracy_too_low", f"GPS accuracy must be {settings.max_accuracy_m:g} m or better."
            )
        skew = timedelta(seconds=settings.clock_skew_s)
        if parsed.captured_time > datetime.now(timezone.utc) + skew:
            raise api_error(422, "capture_time_invalid", "Capture time is in the future.")
        if parsed.captured_time < EARLIEST_CAPTURE:
            raise api_error(422, "capture_time_invalid", "Capture time is too long ago. Check the phone's date.")
        image_sha256, phash = read_image(image.file, settings)
        if image_sha256 != parsed.image_sha256:
            raise api_error(422, "image_mismatch", "Image does not match the hash in the manifest.")
        manifest_sha256 = hashlib.sha256(manifest.encode()).hexdigest()
        # Refuse what cannot be stored before asking Google, whose daily number of checks is limited.
        with pool.connection() as conn:
            usable = True
            if parsed.nonce:
                # Before looking for the capture: the other way round, one stored in between would seem refused.
                codes = store.find_project_codes(conn, parsed.contract_id) if parsed.contract_id else []
                usable = any(store.is_nonce_usable(conn, parsed, code) for code in codes or [None])
            if existing := store.get_capture_by_manifest(conn, manifest_sha256, settings.consensus_tz):
                response.status_code = 200
                return receipt(existing)
            if parsed.contract_id:
                resolve_project(conn, parsed.contract_id)
            if not usable:
                raise nonce_invalid()
        if attestation_token and not tokens.allow(request.client.host if request.client else ""):
            raise api_error(429, "too_many_checks", "Too many phone checks from your network today. Try again tomorrow.")
        attestation_status = attestor.verify(attestation_token, manifest_sha256)
        if attestation_status == "FAIL":
            raise api_error(403, "attestation_failed", "Device attestation failed.")

        # Any error below rolls back, so a rejected submission does not use up its nonce.
        with pool.connection() as conn:
            store.lock_captures(conn)
            if existing := store.get_capture_by_manifest(conn, manifest_sha256, settings.consensus_tz):
                response.status_code = 200
                return receipt(existing)
            project_code = parsed.contract_id and resolve_project(conn, parsed.contract_id)
            if parsed.nonce:
                challenge = store.consume_nonce(conn, parsed, project_code)
                if not challenge:
                    raise nonce_invalid()
                if parsed.captured_time < challenge["issued_at"] - skew:
                    raise api_error(422, "capture_time_invalid", "Capture time is before the nonce was issued.")
            duplicate = store.find_exact(conn, image_sha256) or store.find_similar(
                conn, phash, settings.phash_threshold
            )
            code = store.insert_capture(
                conn, parsed, project_code=project_code, raw=manifest, manifest_sha256=manifest_sha256,
                signature=signature_raw, public_key=public_key_raw, attestation_status=attestation_status, phash=phash, duplicate=duplicate,
            )
            return receipt(store.get_capture(conn, code, settings.consensus_tz))

    @app.get("/v1/verify/{verification_code}")
    def verify_code(verification_code: str):
        with pool.connection() as conn:
            capture = "\0" not in verification_code and store.get_capture(
                conn, verification_code.strip().upper(), settings.consensus_tz)
        if not capture:
            raise api_error(404, "capture_not_found", "No capture has this verification code.")
        return receipt(capture)

    @app.post("/v1/verify/image")
    def verify_image(image: Annotated[UploadFile, File()]):
        image_sha256, phash = read_image(image.file, settings)
        with pool.connection() as conn:
            match, exact = store.match_image(conn, image_sha256, phash, settings.phash_threshold)
            status = "UNLINKED_FORENSIC" if not match else "CRYPTO_VERIFIED" if match is exact else "DERIVED_MATCH"
            later_copy = exact["verification_code"] if exact and match is not exact else None
            capture = store.get_capture(conn, match["verification_code"], settings.consensus_tz) if match else None
        return {
            "status": status,
            "message": IMAGE_MESSAGES["LATER_COPY" if later_copy else status],
            "hamming_distance": match["hamming"] if match else None,
            "capture": capture,
            "later_copy": later_copy,  # the code of a later capture of exactly this file
        }

    return app
