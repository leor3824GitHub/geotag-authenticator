-- Applied at every startup, so each statement must be safe to repeat.
CREATE EXTENSION IF NOT EXISTS postgis;

-- Read-only cache of external project records.
CREATE TABLE IF NOT EXISTS projects (
    contract_id  text PRIMARY KEY,
    name         text NOT NULL,
    agency       text NOT NULL,
    location     geography(Point, 4326) NOT NULL,
    geofence_m   double precision NOT NULL CHECK (geofence_m > 0),
    source_url   text NOT NULL,
    source_name       text,  -- who published the record, for attribution
    source_retrieved  date   -- when the local copy was exported
);
ALTER TABLE projects ADD COLUMN IF NOT EXISTS source_name text;
ALTER TABLE projects ADD COLUMN IF NOT EXISTS source_retrieved date;

CREATE TABLE IF NOT EXISTS challenges (
    nonce           text PRIMARY KEY,
    device_id_hash  text NOT NULL,
    contract_id     text REFERENCES projects,
    issued_at       timestamptz NOT NULL DEFAULT now(),
    expires_at      timestamptz NOT NULL,
    used_at         timestamptz
);
CREATE INDEX IF NOT EXISTS challenges_expires_at ON challenges (expires_at);

CREATE TABLE IF NOT EXISTS captures (
    id                  bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    verification_code   text NOT NULL UNIQUE,
    contract_id         text REFERENCES projects,
    device_id_hash      text NOT NULL,
    capture_mode        text NOT NULL CHECK (capture_mode IN ('ONLINE', 'OFFLINE')),
    captured_at         timestamptz NOT NULL,
    received_at         timestamptz NOT NULL DEFAULT now(),
    location            geography(Point, 4326) NOT NULL,
    accuracy_m          double precision NOT NULL CHECK (accuracy_m > 0),
    is_mock_location    boolean NOT NULL,
    report              text CHECK (report IN ('matches_claim', 'no_project', 'substandard')),
    attestation_status  text NOT NULL CHECK (attestation_status IN ('PASS', 'UNAVAILABLE', 'MOCK_DEV')),
    image_sha256        text NOT NULL,
    phash               bit(64),  -- NULL when the image has too little detail to compare
    duplicate_of        bigint REFERENCES captures,
    duplicate_hamming   integer,
    -- Kept so that anyone holding the record can re-verify the signature.
    manifest            text NOT NULL,
    manifest_sha256     text NOT NULL UNIQUE,
    signature           bytea NOT NULL,
    public_key          bytea NOT NULL
);
CREATE INDEX IF NOT EXISTS captures_contract_id ON captures (contract_id);
CREATE INDEX IF NOT EXISTS captures_image_sha256 ON captures (image_sha256);
