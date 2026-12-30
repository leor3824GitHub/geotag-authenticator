"""Database access. Callers own the transaction."""

import hashlib
import json
import math
import secrets
from datetime import date
from decimal import Decimal
from dataclasses import dataclass, replace
from pathlib import Path

from psycopg import Connection
from psycopg.types.json import Jsonb

from attestation import Status
from manifest import Manifest

HERE = Path(__file__).parent
CODE_ALPHABET = "23456789ABCDEFGHJKMNPQRSTVWXYZ"  # no look-alikes such as 0/O and 1/I/L
SETUP_LOCK, CAPTURE_LOCK = 7401, 7402

# Public, so it must not help anyone find the contributor: only days, a position to about 1 km, and a distance to
# 10 m. The geofence test uses the exact values.
CAPTURE_SELECT = """
    SELECT c.verification_code, c.contract_id, p.source_contract_id, c.capture_mode,
           (c.captured_at AT TIME ZONE %(tz)s)::date AS captured_on,
           (c.received_at AT TIME ZONE %(tz)s)::date AS received_on,
           round(ST_Y(c.location::geometry)::numeric, 2)::float8 AS latitude,
           round(ST_X(c.location::geometry)::numeric, 2)::float8 AS longitude,
           ceil(c.accuracy_m) AS accuracy_m, c.is_mock_location, c.attestation_status, c.report, c.image_sha256,
           d.verification_code AS duplicate_of, c.duplicate_hamming,
           p.name AS project_name, p.withdrawn_at IS NOT NULL AS project_withdrawn, p.source_url, p.source_name, p.source_retrieved,
           ST_Y(p.location::geometry) AS claimed_latitude, ST_X(p.location::geometry) AS claimed_longitude,
           p.geofence_m, round(ST_Distance(c.location, p.location) / 10) * 10 AS distance_m,
           ST_DWithin(c.location, p.location, p.geofence_m + c.accuracy_m) AS within_geofence,
           c.hidden_at IS NOT NULL AS hidden,
           CASE WHEN c.hidden_at IS NOT NULL THEN
               (SELECT reason FROM capture_reviews WHERE capture_id = c.id ORDER BY id DESC LIMIT 1) END AS hidden_reason
    FROM captures c
    LEFT JOIN projects p USING (contract_id)
    LEFT JOIN captures d ON d.id = c.duplicate_of
"""

PROJECT_FIELDS = """
    contract_id, source_contract_id, name, agency, ST_Y(location::geometry) AS latitude,
    ST_X(location::geometry) AS longitude, location_note, geofence_m, region, province, district, cities,
    infra_types, source_url, source_name, source_retrieved, withdrawn_at IS NOT NULL AS withdrawn,
    (SELECT count(*) FROM captures WHERE contract_id = p.contract_id AND hidden_at IS NULL) AS capture_count,
    (SELECT count(*) FROM captures WHERE contract_id = p.contract_id AND hidden_at IS NULL
        AND attestation_status = 'PASS') AS checked_count
"""
# Shown on the project page only, where there is room to explain them.
CONTRACT_FIELDS = """
    contract_status, status_as_of, contract_cost, target_start, target_end, actual_start, actual_end
"""
HAS_PHOTOS = "EXISTS (SELECT 1 FROM captures WHERE contract_id = p.contract_id AND hidden_at IS NULL)"
SEED_DEFAULTS = {
    "source_contract_id": None, "source_name": None, "source_retrieved": None, "location_note": None,
    "region": None, "province": None, "district": None, "cities": [], "infra_types": [],
    "contract_status": None, "status_as_of": None, "contract_cost": None,
    "target_start": None, "target_end": None, "actual_start": None, "actual_end": None,
}

NOT_STATED = "none"  # the filter value for projects whose source leaves the field blank
CELLS_PER_TILE = 4  # grid cells are a quarter of a 256-pixel map tile, about 64 pixels
MAX_CELLS_ACROSS = 64  # larger areas use bigger cells, which bounds the size of a response
PIN_ZOOM = 16  # from here on, every project gets its own pin
MAX_PINS = 500

# Withdrawn projects are shown only to someone who follows a photo or link to them.
LISTED = "withdrawn_at IS NULL"
# Either ID of a project, in any case.
HAS_ID = "(upper(contract_id) = upper(%(id)s::text) OR upper(source_contract_id) = upper(%(id)s::text))"


def set_up(conn: Connection, seed_file: str) -> None:
    """Apply the schema, and load the seed file (a path relative to backend/) if it is not the one loaded last."""
    conn.execute("SET LOCAL statement_timeout = 0")  # a large table can take longer than a request may
    conn.execute("SELECT pg_advisory_xact_lock(%s)", (SETUP_LOCK,))
    conn.execute((HERE / "db" / "schema.sql").read_text(encoding="utf-8"))
    seed = (HERE / seed_file).read_bytes()
    # The column names are included so that a version of the server that reads more columns loads it again.
    digest = hashlib.sha256(seed + " ".join(SEED_DEFAULTS).encode()).hexdigest()
    if conn.execute("SELECT 1 FROM seed_state WHERE digest = %s", (digest,)).fetchone():
        return
    projects = [{**SEED_DEFAULTS, **p} for p in json.loads(seed)]
    save_projects(conn, projects)
    conn.execute(
        "INSERT INTO seed_state (digest) VALUES (%s) ON CONFLICT (only_row) DO UPDATE SET digest = EXCLUDED.digest",
        (digest,),
    )


def save_projects(conn: Connection, projects: list[dict]) -> None:
    """Add or replace whole project records. Each needs every field of SEED_DEFAULTS."""
    # Column names come from the constant above, never from the records.
    names = ", ".join(SEED_DEFAULTS)
    values = ", ".join(f"%({name})s" for name in SEED_DEFAULTS)
    updates = ", ".join(f"{name} = EXCLUDED.{name}" for name in SEED_DEFAULTS)
    with conn.cursor() as cur:
        cur.executemany(
            f"""
            INSERT INTO projects (contract_id, name, agency, location, geofence_m, source_url, {names})
            VALUES (%(contract_id)s, %(name)s, %(agency)s,
                    ST_Point(%(longitude)s::float8, %(latitude)s::float8, 4326)::geography, %(geofence_m)s,
                    %(source_url)s, {values})
            ON CONFLICT (contract_id) DO UPDATE SET
                name = EXCLUDED.name, agency = EXCLUDED.agency, location = EXCLUDED.location,
                geofence_m = EXCLUDED.geofence_m, source_url = EXCLUDED.source_url, withdrawn_at = NULL, {updates}
            """,
            projects,
        )


def find_project_codes(conn: Connection, either_id: str) -> list[str]:
    """Projects with this project code or contract ID. An exact project code stands for that project alone."""
    rows = conn.execute(f"SELECT contract_id FROM projects WHERE {HAS_ID} AND {LISTED} ORDER BY contract_id", {"id": either_id})
    codes = [row["contract_id"] for row in rows]
    return [either_id] if either_id in codes else codes


def get_project(conn: Connection, contract_id: str, tz: str, phash_threshold: int) -> dict | None:
    project = conn.execute(
        f"SELECT {PROJECT_FIELDS}, {CONTRACT_FIELDS} FROM projects p WHERE contract_id = %s", (contract_id,)
    ).fetchone()
    if project:
        project["shares_contract_with"] = conn.execute(
            f"""
            SELECT contract_id, name FROM projects
            WHERE upper(source_contract_id) = upper(%s::text) AND contract_id <> %s AND {LISTED} ORDER BY contract_id
            """,
            (project["source_contract_id"], contract_id),
        ).fetchall()
        project["consensus"] = get_consensus(conn, contract_id, tz, phash_threshold)
    return project


@dataclass(frozen=True)
class Filters:
    """Which projects to include. The list, the map and the filter counts share it, so that they agree."""

    words: tuple[str, ...] = ()
    region: str | None = None
    province: str | None = None
    city: str | None = None
    infra_type: str | None = None
    contract_status: str | None = None
    has_photos: bool | None = None
    located: bool | None = None

    def sql(self) -> tuple[str, dict]:
        """A condition on `projects p`, and its parameters. Values never enter the SQL text."""
        escaped = [w.replace("\\", r"\\").replace("%", r"\%").replace("_", r"\_") for w in self.words]
        conditions = [
            LISTED,
            "concat_ws(' ', contract_id, source_contract_id, name, agency) ILIKE ALL(%(patterns)s::text[])"
        ]
        params: dict = {"patterns": [f"%{w}%" for w in escaped]}
        for column in ("region", "province", "contract_status"):
            value = getattr(self, column)
            if value == NOT_STATED:
                conditions.append(f"{column} IS NULL")
            elif value is not None:
                conditions.append(f"{column} = %({column})s")
                params[column] = value
        for name, column in (("city", "cities"), ("infra_type", "infra_types")):
            value = getattr(self, name)
            if value == NOT_STATED:
                conditions.append(f"{column} = '{{}}'")
            elif value is not None:
                conditions.append(f"%({name})s = ANY({column})")
                params[name] = value
        if self.has_photos is not None:
            conditions.append(f"{HAS_PHOTOS} = %(has_photos)s")
            params["has_photos"] = self.has_photos
        if self.located is not None:
            conditions.append("(location IS NOT NULL) = %(located)s")
            params["located"] = self.located
        return " AND ".join(conditions), params


def search_projects(
    conn: Connection, filters: Filters, either_id: str | None, lat: float | None, lon: float | None,
    area: tuple[float, float, float, float] | None, limit: int, offset: int,
) -> dict:
    """Projects that pass the filters, and with the ID or in the area (west, south, east, north) if given.

    Nearest first when a location is given, or by name.

    Projects without a location come last when sorting by distance.
    """
    where, params = filters.sql()
    params |= {"id": either_id, "lat": lat, "lon": lon, "limit": limit, "offset": offset}
    matches = f"FROM projects p WHERE {where}"
    if either_id is not None:
        matches += f" AND {HAS_ID}"
    if area is not None:
        matches += " AND location::geometry && ST_MakeEnvelope(%(west)s, %(south)s, %(east)s, %(north)s, 4326)"
        params |= dict(zip(("west", "south", "east", "north"), area))
    total = conn.execute(f"SELECT count(*) AS total {matches}", params).fetchone()["total"]
    projects = conn.execute(
        f"""
        SELECT {PROJECT_FIELDS}
        {matches}
        ORDER BY ST_Distance(location, ST_Point(%(lon)s::float8, %(lat)s::float8, 4326)::geography),
                 name, contract_id
        LIMIT %(limit)s OFFSET %(offset)s
        """,
        params,
    ).fetchall()
    return {"total": total, "projects": projects}


def map_projects(
    conn: Connection, filters: Filters, west: float, south: float, east: float, north: float, zoom: int
) -> dict:
    """Clusters and pins for an area, widened to whole grid cells.

    The grid depends only on the zoom, so clusters stay put while the map moves, and areas that meet on a
    cell edge count each project once.
    """
    while True:
        cell = 360 / 2**zoom / CELLS_PER_TILE
        x0, x1 = math.floor(west / cell), math.ceil(east / cell)
        y0, y1 = math.floor(south / cell), math.ceil(north / cell)
        if max(x1 - x0, y1 - y0) <= MAX_CELLS_ACROSS or zoom == 0:
            break
        zoom -= 1

    where, params = filters.sql()
    params |= {"cell": cell, "x0": x0, "x1": x1, "y0": y0, "y1": y1}

    def groups(by: str) -> list[dict]:
        # The envelope lets the index narrow the search. It is one cell too wide, and floor() decides.
        return conn.execute(
            f"""
            WITH located AS (
                SELECT contract_id, name, {HAS_PHOTOS} AS has_photos,
                       ST_X(location::geometry) AS lon, ST_Y(location::geometry) AS lat
                FROM projects p
                WHERE location::geometry && ST_MakeEnvelope(
                          (%(x0)s - 1) * %(cell)s::float8, (%(y0)s - 1) * %(cell)s::float8,
                          (%(x1)s + 1) * %(cell)s::float8, (%(y1)s + 1) * %(cell)s::float8, 4326)
                  AND {where}
            ), cells AS (
                SELECT *, floor(lon / %(cell)s::float8) AS x, floor(lat / %(cell)s::float8) AS y FROM located
            )
            SELECT count(*) AS count, round(avg(lat)::numeric, 7)::float8 AS latitude,
                   round(avg(lon)::numeric, 7)::float8 AS longitude,
                   min(lon) AS west, min(lat) AS south, max(lon) AS east, max(lat) AS north,
                   CASE WHEN min(lon) = max(lon) AND min(lat) = max(lat) THEN
                       json_agg(json_build_object('contract_id', contract_id, 'name', name, 'has_photos', has_photos)
                                ORDER BY name, contract_id)
                   END AS projects
            FROM cells
            WHERE x >= %(x0)s AND x < %(x1)s AND y >= %(y0)s AND y < %(y1)s
            GROUP BY {by} ORDER BY {by}
            """,
            params,
        ).fetchall()

    rows = groups("lon, lat") if zoom >= PIN_ZOOM else []
    if zoom < PIN_ZOOM or sum(row["count"] for row in rows) > MAX_PINS:
        rows = groups("x, y")
    unlocated = conn.execute(
        f"SELECT count(*) AS n FROM projects p WHERE location IS NULL AND {where}", params
    ).fetchone()["n"]
    return {
        "total": sum(row["count"] for row in rows),
        "unlocated": unlocated,
        # Projects at one point share a pin, since zooming in could not separate them.
        "pins": [{k: row[k] for k in ("latitude", "longitude", "projects")} for row in rows if row["projects"]],
        "clusters": [
            {k: row[k] for k in ("latitude", "longitude", "count", "west", "south", "east", "north")}
            for row in rows if not row["projects"]
        ],
    }


def filter_choices(conn: Connection, filters: Filters) -> dict:
    """Values to filter by, with project counts. Each list ignores its own filter, so a choice can be changed."""

    def choices(name: str, value_sql: str) -> list[dict]:
        where, params = replace(filters, **{name: None}).sql()
        return conn.execute(
            f"""
            SELECT coalesce(value, '{NOT_STATED}') AS value, count(*) AS count
            FROM (SELECT {value_sql} AS value FROM projects p WHERE {where}) v
            GROUP BY value ORDER BY value NULLS LAST
            """,
            params,
        ).fetchall()

    def each(column: str) -> str:
        return f"unnest(CASE WHEN {column} = '{{}}' THEN ARRAY[NULL::text] ELSE {column} END)"

    return {
        "regions": choices("region", "region"),
        "provinces": choices("province", "province"),
        # There are over a thousand cities, so wait for a province.
        "cities": choices("city", each("cities")) if filters.province else [],
        "infra_types": choices("infra_type", each("infra_types")),
        "contract_statuses": choices("contract_status", "contract_status"),
    }


def get_consensus(conn: Connection, contract_id: str, tz: str, phash_threshold: int) -> dict:
    # Days use the server's receipt time, which a device cannot fake.
    row = conn.execute(
        """
        WITH eligible AS (
            SELECT c.report, c.phone_id_hash, (c.received_at AT TIME ZONE %(tz)s)::date AS day
            FROM captures c JOIN projects p USING (contract_id)
            WHERE c.contract_id = %(contract_id)s
              AND c.capture_mode = 'ONLINE'
              AND c.attestation_status = 'PASS'
              AND NOT c.is_mock_location
              AND c.phone_id_hash IS NOT NULL
              AND c.hidden_at IS NULL
              -- Only an earlier capture from a checked phone stops this one from counting. Otherwise anyone could
              -- sign copies of posted photos, without the app, to keep honest reports out.
              AND (c.duplicate_of IS NULL OR NOT EXISTS (
                  SELECT 1 FROM captures e
                  WHERE e.id < c.id AND e.attestation_status = 'PASS' AND e.hidden_at IS NULL
                    AND bit_count(e.phash # c.phash) <= %(threshold)s))
              AND c.phash IS NOT NULL  -- too little detail to tell whether it is a duplicate
              AND ST_DWithin(c.location, p.location, p.geofence_m + c.accuracy_m)
        )
        SELECT count(DISTINCT phone_id_hash) FILTER (WHERE report = 'matches_claim') >= 3
               AND count(DISTINCT day) FILTER (WHERE report = 'matches_claim') >= 2 AS corroborated,
               count(DISTINCT phone_id_hash) FILTER (WHERE report IN ('no_project', 'substandard')) >= 2
               AND count(DISTINCT day) FILTER (WHERE report IN ('no_project', 'substandard')) >= 2 AS discrepancy_flagged
        FROM eligible
        """,
        {"contract_id": contract_id, "tz": tz, "threshold": phash_threshold},
    ).fetchone()
    # When both hold, lead with the one that asks for human review.
    status = (
        "DISCREPANCY_FLAGGED" if row["discrepancy_flagged"]
        else "CORROBORATED" if row["corroborated"]
        else None
    )
    return {"status": status, **row}


def create_challenge(conn: Connection, device_id_hash: str, contract_id: str | None, ttl_s: int) -> dict:
    conn.execute("DELETE FROM challenges WHERE expires_at < now() - interval '1 day'")
    return conn.execute(
        """
        INSERT INTO challenges (nonce, device_id_hash, contract_id, expires_at)
        VALUES (%s, %s, %s, now() + make_interval(secs => %s))
        RETURNING nonce, expires_at
        """,
        (secrets.token_urlsafe(32), device_id_hash, contract_id, ttl_s),
    ).fetchone()


NONCE_USABLE = """
    nonce = %s AND device_id_hash = %s AND used_at IS NULL AND expires_at > now()
    AND (contract_id IS NULL OR contract_id = %s)
"""


def is_nonce_usable(conn: Connection, manifest: Manifest, project_code: str | None) -> bool:
    """An early look that uses nothing up. Only consume_nonce decides."""
    return conn.execute(f"SELECT 1 FROM challenges WHERE {NONCE_USABLE}",
                        (manifest.nonce, manifest.device_id_hash, project_code)).fetchone() is not None


def consume_nonce(conn: Connection, manifest: Manifest, project_code: str | None) -> dict | None:
    """Mark the nonce used, in one statement so that it cannot be used twice."""
    return conn.execute(
        f"UPDATE challenges SET used_at = now() WHERE {NONCE_USABLE} RETURNING issued_at",
        (manifest.nonce, manifest.device_id_hash, project_code),
    ).fetchone()


def lock_captures(conn: Connection) -> None:
    """Handle submissions one at a time, so simultaneous duplicates see each other."""
    conn.execute("SELECT pg_advisory_xact_lock(%s)", (CAPTURE_LOCK,))


def find_similar(conn: Connection, phash: str | None, threshold: int, *, originals_first: bool = False) -> dict | None:
    """The closest capture. With `originals_first`, one marked as a duplicate comes after any that is not."""
    if phash is None:
        return None
    return conn.execute(
        """
        SELECT id, verification_code, hamming
        FROM (SELECT id, verification_code, duplicate_of, bit_count(phash # %s::text::bit(64)) AS hamming
              FROM captures WHERE phash IS NOT NULL AND hidden_at IS NULL) s
        WHERE hamming <= %s ORDER BY %s AND duplicate_of IS NOT NULL, hamming, id LIMIT 1
        """,
        (phash, threshold, originals_first),
    ).fetchone()


def find_exact(conn: Connection, image_sha256: str) -> dict | None:
    return conn.execute(
        "SELECT id, verification_code, 0 AS hamming, duplicate_of, attestation_status FROM captures "
        "WHERE image_sha256 = %s AND hidden_at IS NULL ORDER BY id LIMIT 1",
        (image_sha256,),
    ).fetchone()


def match_image(conn: Connection, image_sha256: str, phash: str | None, threshold: int) -> tuple[dict | None, dict | None]:
    """The capture to show for a photo, and the capture of exactly this file, if any.

    Anyone can sign a copy of someone's photo with false details. So an unchecked capture that was marked as a
    duplicate gives way to the earlier capture that it resembles.
    """
    exact = find_exact(conn, image_sha256)
    if exact and (exact["duplicate_of"] is None or exact["attestation_status"] == "PASS"):
        return exact, exact
    similar = find_similar(conn, phash, threshold, originals_first=True)
    if exact and similar and similar["id"] >= exact["id"]:
        similar = None  # only an earlier capture can be the original
    return similar or exact, exact


def get_capture(conn: Connection, code: str, tz: str) -> dict | None:
    return conn.execute(CAPTURE_SELECT + " WHERE c.verification_code = %(code)s", {"code": code, "tz": tz}).fetchone()


def list_captures(conn: Connection, contract_id: str, tz: str, limit: int, offset: int) -> dict:
    """A project's captures: those from checked phones first, then newest first.

    Leaves out times, positions and anything that links one device's captures.
    """
    counts = conn.execute(
        """
        SELECT count(*) AS total, count(*) FILTER (WHERE attestation_status = 'PASS') AS checked
        FROM captures WHERE contract_id = %s AND hidden_at IS NULL
        """,
        (contract_id,),
    ).fetchone()
    captures = conn.execute(
        """
        SELECT c.verification_code, (c.captured_at AT TIME ZONE %(tz)s)::date AS captured_on, c.capture_mode,
               c.attestation_status, c.is_mock_location, c.duplicate_of IS NOT NULL AS is_duplicate,
               ST_DWithin(c.location, p.location, p.geofence_m + c.accuracy_m) AS within_geofence
        FROM captures c JOIN projects p USING (contract_id)
        WHERE c.contract_id = %(contract_id)s AND c.hidden_at IS NULL
        ORDER BY c.attestation_status = 'PASS' DESC, captured_on DESC, c.verification_code  -- not by time, which the order would reveal
        LIMIT %(limit)s OFFSET %(offset)s
        """,
        {"contract_id": contract_id, "tz": tz, "limit": limit, "offset": offset},
    ).fetchall()
    return {**counts, "captures": captures}


def get_capture_by_manifest(conn: Connection, manifest_sha256: str, tz: str) -> dict | None:
    return conn.execute(
        CAPTURE_SELECT + " WHERE c.manifest_sha256 = %(sha256)s", {"sha256": manifest_sha256, "tz": tz}
    ).fetchone()


def insert_capture(
    conn: Connection, manifest: Manifest, *, project_code: str | None, raw: str, manifest_sha256: str,
    signature: bytes, public_key: bytes, attestation_status: Status, phash: str | None, duplicate: dict | None,
) -> str:
    params = {
        "contract_id": project_code,  # the signed manifest may hold the contract ID instead
        "device_id_hash": manifest.device_id_hash,
        "phone_id_hash": manifest.phone_id_hash,
        "capture_mode": "ONLINE" if manifest.nonce else "OFFLINE",
        "captured_at": manifest.captured_time,
        "lat": manifest.lat_e7 / 1e7,
        "lon": manifest.lon_e7 / 1e7,
        "accuracy_m": manifest.accuracy_m,
        "is_mock_location": manifest.is_mock_location,
        "report": manifest.report,
        "attestation_status": attestation_status,
        "image_sha256": manifest.image_sha256,
        "phash": phash,
        "duplicate_of": duplicate and duplicate["id"],
        "duplicate_hamming": duplicate and duplicate["hamming"],
        "manifest": raw,
        "manifest_sha256": manifest_sha256,
        "signature": signature,
        "public_key": public_key,
    }
    while True:
        chars = "".join(secrets.choice(CODE_ALPHABET) for _ in range(8))
        row = conn.execute(
            """
            INSERT INTO captures (
                verification_code, contract_id, device_id_hash, phone_id_hash, capture_mode, captured_at, location,
                accuracy_m, is_mock_location, report, attestation_status, image_sha256, phash,
                duplicate_of, duplicate_hamming, manifest, manifest_sha256, signature, public_key)
            VALUES (
                %(code)s, %(contract_id)s, %(device_id_hash)s, %(phone_id_hash)s, %(capture_mode)s, %(captured_at)s,
                ST_Point(%(lon)s, %(lat)s, 4326)::geography,
                %(accuracy_m)s, %(is_mock_location)s, %(report)s, %(attestation_status)s, %(image_sha256)s,
                %(phash)s::text::bit(64), %(duplicate_of)s, %(duplicate_hamming)s, %(manifest)s,
                %(manifest_sha256)s, %(signature)s, %(public_key)s)
            ON CONFLICT (verification_code) DO NOTHING
            RETURNING verification_code
            """,
            {**params, "code": f"VT-{chars[:4]}-{chars[4:]}"},
        ).fetchone()
        if row:
            return row["verification_code"]


def set_hidden(conn: Connection, code: str, hidden: bool, account_id: int, reason: str) -> bool:
    """Hide a capture or show it again, and record who did it. False when it is unknown or already so."""
    return conn.execute(
        """
        WITH changed AS (
            UPDATE captures SET hidden_at = CASE WHEN %(hidden)s THEN now() END
            WHERE verification_code = %(code)s AND (hidden_at IS NOT NULL) <> %(hidden)s RETURNING id
        )
        INSERT INTO capture_reviews (capture_id, hidden, reason, reviewed_by)
        SELECT id, %(hidden)s, %(reason)s, %(account_id)s FROM changed RETURNING id
        """,
        {"code": code, "hidden": hidden, "account_id": account_id, "reason": reason},
    ).fetchone() is not None


def list_capture_reviews(conn: Connection, limit: int, offset: int) -> list[dict]:
    return conn.execute(
        """
        SELECT c.verification_code, r.hidden, r.reason, r.reviewed_at,
               a.public_name, a.provider, a.name_is_username
        FROM capture_reviews r JOIN captures c ON c.id = r.capture_id JOIN accounts a ON a.id = r.reviewed_by
        ORDER BY r.id DESC LIMIT %s OFFSET %s
        """,
        (limit, offset),
    ).fetchall()


def start_session(conn: Connection, provider: str, provider_account_id: str, username: str | None,
                  token_sha256: str, seconds: int) -> None:
    conn.execute("DELETE FROM sessions WHERE expires_at <= now()")
    conn.execute(
        """
        WITH account AS (
            INSERT INTO accounts (provider, provider_account_id) VALUES (%(provider)s, %(id)s)
            ON CONFLICT (provider, provider_account_id) DO UPDATE
                SET name_is_username = COALESCE(accounts.public_name = %(username)s::text, false)
            RETURNING id
        )
        INSERT INTO sessions (token_sha256, account_id, username, expires_at)
        SELECT %(token)s, id, %(username)s, now() + make_interval(secs => %(seconds)s) FROM account
        """,
        {"provider": provider, "id": provider_account_id, "username": username, "token": token_sha256,
         "seconds": seconds},
    )


def get_session_account(conn: Connection, token_sha256: str) -> dict | None:
    return conn.execute(
        """
        SELECT a.id, a.provider, a.provider_account_id, a.public_name, s.username
        FROM sessions s JOIN accounts a ON a.id = s.account_id
        WHERE s.token_sha256 = %s AND s.expires_at > now()
        """,
        (token_sha256,),
    ).fetchone()


def end_session(conn: Connection, token_sha256: str) -> None:
    conn.execute("DELETE FROM sessions WHERE token_sha256 = %s", (token_sha256,))


def set_public_name(conn: Connection, account_id: int, name: str | None, is_username: bool) -> None:
    conn.execute("UPDATE accounts SET public_name = %s, name_is_username = %s WHERE id = %s",
                 (name, is_username, account_id))


# Uploads. A change holds whole records in the seed file's format, so records compare by simple equality.

UPLOADS_PER_PAGE, CHANGES_PER_PAGE = 20, 100

UPLOAD_SELECT = """
    SELECT u.*, c.*,
           up.public_name AS uploader_name, up.provider AS uploader_provider, up.name_is_username AS uploader_is_username,
           re.public_name AS reviewer_name, re.provider AS reviewer_provider, re.name_is_username AS reviewer_is_username,
           un.public_name AS undoer_name, un.provider AS undoer_provider, un.name_is_username AS undoer_is_username
    FROM uploads u
    JOIN accounts up ON up.id = u.uploaded_by
    LEFT JOIN accounts re ON re.id = u.reviewed_by
    LEFT JOIN accounts un ON un.id = u.undone_by
    CROSS JOIN LATERAL (
        SELECT count(*) FILTER (WHERE old_values IS NULL) AS added,
               count(*) FILTER (WHERE old_values IS NOT NULL) AS changed,
               count(*) FILTER (WHERE 'pin_moved' = ANY(flags)) AS pins_moved,
               count(*) FILTER (WHERE flags <> '{}') AS flagged
        FROM upload_changes WHERE upload_id = u.id
    ) c
"""


def plain(value):
    """The value as it reads in a seed file."""
    if isinstance(value, Decimal):
        return float(value)
    return value.isoformat() if isinstance(value, date) else value


def get_project_records(conn: Connection, codes: list[str] | None = None) -> list[dict]:
    """Every project, or those with these codes, in the seed file's format. A withdrawn one counts as absent."""
    rows = conn.execute(
        f"""
        SELECT contract_id, name, agency, ST_Y(location::geometry) AS latitude, ST_X(location::geometry) AS longitude,
               geofence_m, source_url, {", ".join(SEED_DEFAULTS)}
        FROM projects
        WHERE {LISTED} AND (%(codes)s::text[] IS NULL OR contract_id = ANY(%(codes)s::text[])) ORDER BY contract_id
        """,
        {"codes": codes},
    )
    return [{name: plain(value) for name, value in row.items()} for row in rows]


def get_captured_codes(conn: Connection) -> set[str]:
    """Projects that have signed photos."""
    rows = conn.execute("SELECT DISTINCT contract_id FROM captures WHERE contract_id IS NOT NULL")
    return {row["contract_id"] for row in rows}


def lock_projects(conn: Connection) -> None:
    """Only one approval, undo or seed load at a time. Reading and new captures go on."""
    conn.execute("LOCK TABLE projects IN SHARE ROW EXCLUSIVE MODE")


def lock_account(conn: Connection, account_id: int) -> None:
    conn.execute("SELECT 1 FROM accounts WHERE id = %s FOR UPDATE", (account_id,))


def count_uploads(conn: Connection, account_id: int) -> tuple[int, int]:
    """How many uploads of this person wait for review, and how many came in the last day."""
    row = conn.execute(
        """
        SELECT count(*) FILTER (WHERE state = 'PENDING') AS pending,
               count(*) FILTER (WHERE uploaded_at > now() - interval '1 day') AS today
        FROM uploads WHERE uploaded_by = %s
        """,
        (account_id,),
    ).fetchone()
    return row["pending"], row["today"]


def delete_old_rejections(conn: Connection, days: int) -> None:
    conn.execute("DELETE FROM uploads WHERE state = 'REJECTED' AND reviewed_at < now() - make_interval(days => %s)",
                 (days,))


def insert_upload(conn: Connection, account_id: int, file_sha256: str, exported: str, counts: dict) -> int | None:
    """The new upload's number, or None when the same file is pending or approved."""
    row = conn.execute(
        """
        INSERT INTO uploads (uploaded_by, file_sha256, source_retrieved, unchanged, not_in_export)
        VALUES (%s, %s, %s, %s, %s)
        ON CONFLICT (file_sha256) WHERE state IN ('PENDING', 'APPROVED') DO NOTHING RETURNING id
        """,
        (account_id, file_sha256, exported, counts["unchanged"], counts["not_in_export"]),
    ).fetchone()
    return row and row["id"]


def save_changes(conn: Connection, upload_id: int, changes: list[dict]) -> None:
    with conn.cursor() as cur:
        cur.executemany(
            """
            INSERT INTO upload_changes (upload_id, contract_id, old_values, new_values, flags, related)
            VALUES (%s, %s, %s, %s, %s, %s)
            """,
            [(upload_id, c["contract_id"], c["old"] and Jsonb(c["old"]), Jsonb(c["new"]), c["flags"], c["related"])
             for c in changes],
        )


def replace_changes(conn: Connection, upload_id: int, changes: list[dict], unchanged: int) -> None:
    conn.execute("DELETE FROM upload_changes WHERE upload_id = %s", (upload_id,))
    save_changes(conn, upload_id, changes)
    conn.execute("UPDATE uploads SET revision = revision + 1, unchanged = %s WHERE id = %s", (unchanged, upload_id))


def get_upload(conn: Connection, upload_id: int, *, lock: bool = False) -> dict | None:
    if lock:
        conn.execute("SELECT 1 FROM uploads WHERE id = %s FOR UPDATE", (upload_id,))
    return conn.execute(f"{UPLOAD_SELECT} WHERE u.id = %s", (upload_id,)).fetchone()


def list_uploads(conn: Connection, *, owner: int | None = None, states: tuple[str, ...] | None = None,
                 offset: int = 0) -> list[dict]:
    return conn.execute(
        f"""
        {UPLOAD_SELECT}
        WHERE (%(owner)s::bigint IS NULL OR u.uploaded_by = %(owner)s)
          AND (%(states)s::text[] IS NULL OR u.state = ANY(%(states)s::text[]))
        ORDER BY u.state = 'PENDING' DESC, u.id DESC LIMIT %(limit)s OFFSET %(offset)s
        """,
        {"owner": owner, "states": states and list(states), "limit": UPLOADS_PER_PAGE, "offset": offset},
    ).fetchall()


def get_changes(conn: Connection, upload_id: int, offset: int) -> list[dict]:
    """A page of changes. Those that can change a status come first, then moved pins, then other flagged ones."""
    return conn.execute(
        """
        SELECT contract_id, old_values, new_values, flags, related,
               EXISTS (SELECT 1 FROM projects p WHERE p.contract_id = c.contract_id AND withdrawn_at IS NOT NULL) AS withdrawn
        FROM upload_changes c WHERE upload_id = %s
        ORDER BY 'has_photos' = ANY(flags) DESC, 'pin_moved' = ANY(flags) DESC, flags <> '{}' DESC, old_values IS NULL, contract_id LIMIT %s OFFSET %s
        """,
        (upload_id, CHANGES_PER_PAGE, offset),
    ).fetchall()


def get_new_values(conn: Connection, upload_id: int) -> list[dict]:
    rows = conn.execute("SELECT new_values FROM upload_changes WHERE upload_id = %s ORDER BY contract_id", (upload_id,))
    return [row["new_values"] for row in rows]


def count_differences(conn: Connection, upload_id: int, column: str) -> int:
    """How many of the upload's projects no longer equal its `old_values` or `new_values`."""
    rows = conn.execute("SELECT contract_id, old_values, new_values FROM upload_changes WHERE upload_id = %s",
                        (upload_id,)).fetchall()
    now = {p["contract_id"]: p for p in get_project_records(conn, [row["contract_id"] for row in rows])}
    return sum(now.get(row["contract_id"]) != row[column] for row in rows)


def set_upload_state(conn: Connection, upload_id: int, state: str, account_id: int, reason: str | None = None) -> None:
    if state == "UNDONE":
        conn.execute("UPDATE uploads SET state = 'UNDONE', undone_by = %s, undone_at = now() WHERE id = %s",
                     (account_id, upload_id))
    else:
        conn.execute(
            "UPDATE uploads SET state = %s, reviewed_by = %s, reviewed_at = now(), review_reason = %s WHERE id = %s",
            (state, account_id, reason, upload_id),
        )


def restore_old_values(conn: Connection, upload_id: int) -> list[str]:
    """Undo an upload. Returns the added projects that are withdrawn, not deleted, because signed photos refer to them."""
    rows = conn.execute("SELECT contract_id, old_values FROM upload_changes WHERE upload_id = %s",
                        (upload_id,)).fetchall()
    save_projects(conn, [row["old_values"] for row in rows if row["old_values"]])
    added = [row["contract_id"] for row in rows if not row["old_values"]]
    # The lock makes a capture that arrives now wait, so none can appear between the check and the deletion.
    conn.execute("SELECT 1 FROM projects WHERE contract_id = ANY(%s) FOR UPDATE", (added,))
    used = conn.execute("SELECT DISTINCT contract_id FROM captures WHERE contract_id = ANY(%s) ORDER BY 1", (added,))
    kept = [row["contract_id"] for row in used]
    unused = [code for code in added if code not in set(kept)]
    # Without the pin, no photo can count for or against a project that should not have been here.
    conn.execute(
        "UPDATE projects SET withdrawn_at = now(), location = NULL, location_note = NULL WHERE contract_id = ANY(%s)",
        (kept,),
    )
    conn.execute("DELETE FROM challenges WHERE contract_id = ANY(%s)", (added,))  # nonces last only minutes
    conn.execute("DELETE FROM projects WHERE contract_id = ANY(%s)", (unused,))
    return kept
