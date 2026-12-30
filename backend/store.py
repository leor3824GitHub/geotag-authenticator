"""Database access. Callers own the transaction."""

import json
import secrets
from pathlib import Path

from psycopg import Connection

from attestation import Status
from manifest import Manifest

HERE = Path(__file__).parent
CODE_ALPHABET = "23456789ABCDEFGHJKMNPQRSTVWXYZ"  # no look-alikes such as 0/O and 1/I/L
SETUP_LOCK, CAPTURE_LOCK = 7401, 7402

CAPTURE_SELECT = """
    SELECT c.verification_code, c.contract_id, p.source_contract_id, c.capture_mode, c.captured_at, c.received_at,
           ST_Y(c.location::geometry) AS latitude, ST_X(c.location::geometry) AS longitude,
           c.accuracy_m, c.is_mock_location, c.attestation_status, c.report, c.image_sha256,
           d.verification_code AS duplicate_of, c.duplicate_hamming,
           p.name AS project_name, p.source_url, p.source_name, p.source_retrieved,
           ST_Y(p.location::geometry) AS claimed_latitude, ST_X(p.location::geometry) AS claimed_longitude,
           p.geofence_m, ST_Distance(c.location, p.location) AS distance_m,
           ST_DWithin(c.location, p.location, p.geofence_m + c.accuracy_m) AS within_geofence
    FROM captures c
    LEFT JOIN projects p USING (contract_id)
    LEFT JOIN captures d ON d.id = c.duplicate_of
"""

PROJECT_FIELDS = """
    contract_id, source_contract_id, name, agency, ST_Y(location::geometry) AS latitude,
    ST_X(location::geometry) AS longitude, location_note, geofence_m, region, province, district, cities,
    infra_types, source_url, source_name, source_retrieved,
    (SELECT count(*) FROM captures WHERE contract_id = p.contract_id) AS capture_count
"""
# Shown on the project page only, where there is room to explain them.
CONTRACT_FIELDS = """
    contract_status, status_as_of, contract_cost, target_start, target_end, actual_start, actual_end
"""
SEED_DEFAULTS = {
    "source_contract_id": None, "source_name": None, "source_retrieved": None, "location_note": None,
    "region": None, "province": None, "district": None, "cities": [], "infra_types": [],
    "contract_status": None, "status_as_of": None, "contract_cost": None,
    "target_start": None, "target_end": None, "actual_start": None, "actual_end": None,
}

# Either ID of a project, in any case.
HAS_ID = "(upper(contract_id) = upper(%(id)s::text) OR upper(source_contract_id) = upper(%(id)s::text))"


def set_up(conn: Connection, seed_file: str) -> None:
    """Apply the schema and refresh the project cache from the seed file (a path relative to backend/)."""
    conn.execute("SELECT pg_advisory_xact_lock(%s)", (SETUP_LOCK,))
    conn.execute((HERE / "db" / "schema.sql").read_text(encoding="utf-8"))
    projects = [{**SEED_DEFAULTS, **p} for p in json.loads((HERE / seed_file).read_text(encoding="utf-8"))]
    # Column names come from the constant above, never from the seed file.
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
                geofence_m = EXCLUDED.geofence_m, source_url = EXCLUDED.source_url, {updates}
            """,
            projects,
        )


def find_project_codes(conn: Connection, either_id: str) -> list[str]:
    """Projects with this project code or contract ID. An exact project code stands for that project alone."""
    rows = conn.execute(f"SELECT contract_id FROM projects WHERE {HAS_ID} ORDER BY contract_id", {"id": either_id})
    codes = [row["contract_id"] for row in rows]
    return [either_id] if either_id in codes else codes


def get_project(conn: Connection, contract_id: str, tz: str) -> dict | None:
    project = conn.execute(
        f"SELECT {PROJECT_FIELDS}, {CONTRACT_FIELDS} FROM projects p WHERE contract_id = %s", (contract_id,)
    ).fetchone()
    if project:
        project["shares_contract_with"] = conn.execute(
            """
            SELECT contract_id, name FROM projects
            WHERE upper(source_contract_id) = upper(%s::text) AND contract_id <> %s ORDER BY contract_id
            """,
            (project["source_contract_id"], contract_id),
        ).fetchall()
        project["consensus"] = get_consensus(conn, contract_id, tz)
    return project


def search_projects(
    conn: Connection, words: list[str], either_id: str | None, lat: float | None, lon: float | None, limit: int
) -> dict:
    """Projects containing every word, and with the ID if given. Nearest first when a location is given, or by name.

    Projects without a location come last when sorting by distance.
    """
    escaped = [w.replace("\\", r"\\").replace("%", r"\%").replace("_", r"\_") for w in words]
    params = {"patterns": [f"%{w}%" for w in escaped], "id": either_id, "lat": lat, "lon": lon, "limit": limit}
    matches = """
        FROM projects p
        WHERE concat_ws(' ', contract_id, source_contract_id, name, agency) ILIKE ALL(%(patterns)s::text[])
    """
    if either_id is not None:
        matches += f" AND {HAS_ID}"
    total = conn.execute(f"SELECT count(*) AS total {matches}", params).fetchone()["total"]
    projects = conn.execute(
        f"""
        SELECT {PROJECT_FIELDS}
        {matches}
        ORDER BY ST_Distance(location, ST_Point(%(lon)s::float8, %(lat)s::float8, 4326)::geography),
                 name, contract_id
        LIMIT %(limit)s
        """,
        params,
    ).fetchall()
    return {"total": total, "projects": projects}


def get_consensus(conn: Connection, contract_id: str, tz: str) -> dict:
    # Days use the server's receipt time, which a device cannot fake.
    row = conn.execute(
        """
        WITH eligible AS (
            SELECT c.report, c.device_id_hash, (c.received_at AT TIME ZONE %(tz)s)::date AS day
            FROM captures c JOIN projects p USING (contract_id)
            WHERE c.contract_id = %(contract_id)s
              AND c.capture_mode = 'ONLINE'
              AND c.attestation_status = 'PASS'
              AND NOT c.is_mock_location
              AND c.duplicate_of IS NULL
              AND ST_DWithin(c.location, p.location, p.geofence_m + c.accuracy_m)
        )
        SELECT count(DISTINCT device_id_hash) FILTER (WHERE report = 'matches_claim') >= 3
               AND count(DISTINCT day) FILTER (WHERE report = 'matches_claim') >= 2 AS corroborated,
               count(DISTINCT device_id_hash)
                   FILTER (WHERE report IN ('no_project', 'substandard')) >= 2 AS discrepancy_flagged
        FROM eligible
        """,
        {"contract_id": contract_id, "tz": tz},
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


def consume_nonce(conn: Connection, manifest: Manifest, project_code: str | None) -> dict | None:
    """Mark the nonce used, in one statement so that it cannot be used twice."""
    return conn.execute(
        """
        UPDATE challenges SET used_at = now()
        WHERE nonce = %s AND device_id_hash = %s AND used_at IS NULL AND expires_at > now()
          AND (contract_id IS NULL OR contract_id = %s)
        RETURNING issued_at
        """,
        (manifest.nonce, manifest.device_id_hash, project_code),
    ).fetchone()


def lock_captures(conn: Connection) -> None:
    """Handle submissions one at a time, so simultaneous duplicates see each other."""
    conn.execute("SELECT pg_advisory_xact_lock(%s)", (CAPTURE_LOCK,))


def find_similar(conn: Connection, phash: str | None, threshold: int) -> dict | None:
    if phash is None:
        return None
    return conn.execute(
        """
        SELECT id, verification_code, hamming
        FROM (SELECT id, verification_code, bit_count(phash # %s::text::bit(64)) AS hamming
              FROM captures WHERE phash IS NOT NULL) s
        WHERE hamming <= %s ORDER BY hamming, id LIMIT 1
        """,
        (phash, threshold),
    ).fetchone()


def find_exact(conn: Connection, image_sha256: str) -> dict | None:
    return conn.execute(
        "SELECT id, verification_code, 0 AS hamming FROM captures WHERE image_sha256 = %s ORDER BY id LIMIT 1",
        (image_sha256,),
    ).fetchone()


def get_capture(conn: Connection, code: str) -> dict | None:
    return conn.execute(CAPTURE_SELECT + " WHERE c.verification_code = %s", (code,)).fetchone()


def get_capture_by_manifest(conn: Connection, manifest_sha256: str) -> dict | None:
    return conn.execute(CAPTURE_SELECT + " WHERE c.manifest_sha256 = %s", (manifest_sha256,)).fetchone()


def insert_capture(
    conn: Connection, manifest: Manifest, *, project_code: str | None, raw: str, manifest_sha256: str,
    signature: bytes, public_key: bytes, attestation_status: Status, phash: str | None, duplicate: dict | None,
) -> str:
    params = {
        "contract_id": project_code,  # the signed manifest may hold the contract ID instead
        "device_id_hash": manifest.device_id_hash,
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
        chars = "".join(secrets.choice(CODE_ALPHABET) for _ in range(6))
        row = conn.execute(
            """
            INSERT INTO captures (
                verification_code, contract_id, device_id_hash, capture_mode, captured_at, location,
                accuracy_m, is_mock_location, report, attestation_status, image_sha256, phash,
                duplicate_of, duplicate_hamming, manifest, manifest_sha256, signature, public_key)
            VALUES (
                %(code)s, %(contract_id)s, %(device_id_hash)s, %(capture_mode)s, %(captured_at)s,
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
