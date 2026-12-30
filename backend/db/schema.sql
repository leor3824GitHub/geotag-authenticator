-- Applied at every startup, so each statement must be safe to repeat.
CREATE EXTENSION IF NOT EXISTS postgis;

-- Read-only cache of external project records.
CREATE TABLE IF NOT EXISTS projects (
    contract_id  text PRIMARY KEY,  -- the source's project code; signed manifests refer to it
    name         text NOT NULL,
    agency       text NOT NULL,
    location     geography(Point, 4326),  -- NULL when the source gives no usable location
    geofence_m   double precision NOT NULL CHECK (geofence_m > 0),
    source_url   text NOT NULL,
    source_name       text,  -- who published the record, for attribution
    source_retrieved  date,  -- when the local copy was exported
    source_contract_id  text,  -- the source's contract ID; several projects can share one
    location_note    text,  -- why there is no location, or a caution about it; checked below
    region           text,
    province         text,
    district         text,
    cities           text[] NOT NULL DEFAULT '{}',
    infra_types      text[] NOT NULL DEFAULT '{}',
    contract_status  text,
    status_as_of     date,
    contract_cost    numeric,  -- of the whole contract: never add it up across projects
    target_start     date,
    target_end       date,
    actual_start     date,
    actual_end       date
);
ALTER TABLE projects ADD COLUMN IF NOT EXISTS source_name text;
ALTER TABLE projects ADD COLUMN IF NOT EXISTS source_retrieved date;
ALTER TABLE projects ADD COLUMN IF NOT EXISTS source_contract_id text;
ALTER TABLE projects ALTER COLUMN location DROP NOT NULL;
ALTER TABLE projects
    ADD COLUMN IF NOT EXISTS location_note text,
    ADD COLUMN IF NOT EXISTS region text,
    ADD COLUMN IF NOT EXISTS province text,
    ADD COLUMN IF NOT EXISTS district text,
    ADD COLUMN IF NOT EXISTS cities text[] NOT NULL DEFAULT '{}',
    ADD COLUMN IF NOT EXISTS infra_types text[] NOT NULL DEFAULT '{}',
    ADD COLUMN IF NOT EXISTS contract_status text,
    ADD COLUMN IF NOT EXISTS status_as_of date,
    ADD COLUMN IF NOT EXISTS contract_cost numeric,
    ADD COLUMN IF NOT EXISTS target_start date,
    ADD COLUMN IF NOT EXISTS target_end date,
    ADD COLUMN IF NOT EXISTS actual_start date,
    ADD COLUMN IF NOT EXISTS actual_end date;
ALTER TABLE projects DROP CONSTRAINT IF EXISTS projects_location_note_check;
ALTER TABLE projects ADD CONSTRAINT projects_location_note_check CHECK (location_note IN
    ('no_coordinates', 'outside_country', 'spread_out', 'doubtful', 'partial', 'from_title'));
-- For the map, which asks for rectangles in degrees.
CREATE INDEX IF NOT EXISTS projects_location ON projects USING gist ((location::geometry));
CREATE INDEX IF NOT EXISTS projects_contract_id_upper ON projects (upper(contract_id));
CREATE INDEX IF NOT EXISTS projects_source_contract_id_upper ON projects (upper(source_contract_id));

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
