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
    actual_end       date,
    withdrawn_at     timestamptz  -- its upload was undone; kept only because signed photos refer to it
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
ALTER TABLE projects ADD COLUMN IF NOT EXISTS withdrawn_at timestamptz;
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
    phone_id_hash       text,  -- NULL when the phone gave none; such captures never count toward a status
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
    public_key          bytea NOT NULL,
    hidden_at           timestamptz  -- a maintainer hid it; the reason is in capture_reviews
);
ALTER TABLE captures ADD COLUMN IF NOT EXISTS phone_id_hash text;
ALTER TABLE captures ADD COLUMN IF NOT EXISTS hidden_at timestamptz;
CREATE INDEX IF NOT EXISTS captures_contract_id ON captures (contract_id);
CREATE INDEX IF NOT EXISTS captures_image_sha256 ON captures (image_sha256);

-- The seed file loaded last. A restart with the same file must not overwrite approved uploads.
CREATE TABLE IF NOT EXISTS seed_state (
    only_row  boolean PRIMARY KEY DEFAULT true CHECK (only_row),
    digest    text NOT NULL
);

-- People who sign in to upload or review project data. Capturing never needs an account.
CREATE TABLE IF NOT EXISTS accounts (
    id                   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    provider             text NOT NULL,
    provider_account_id  text NOT NULL,  -- the provider's permanent ID, because names can change; never public
    public_name          text,  -- shown in the public log; NULL once removed on request
    name_is_username     boolean NOT NULL DEFAULT false,  -- the provider confirmed the name, so nobody else can claim it
    created_at           timestamptz NOT NULL DEFAULT now(),
    UNIQUE (provider, provider_account_id)
);

CREATE TABLE IF NOT EXISTS sessions (
    token_sha256  text PRIMARY KEY,  -- never the token itself, which would let a reader of this table sign in
    account_id    bigint NOT NULL REFERENCES accounts ON DELETE CASCADE,
    username      text,  -- at the provider, to suggest as the public name
    expires_at    timestamptz NOT NULL
);

CREATE TABLE IF NOT EXISTS uploads (
    id                bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    uploaded_by       bigint NOT NULL REFERENCES accounts,
    uploaded_at       timestamptz NOT NULL DEFAULT now(),
    file_sha256       text NOT NULL,
    source_retrieved  date,  -- the export date
    state             text NOT NULL DEFAULT 'PENDING' CHECK (state IN ('PENDING', 'APPROVED', 'REJECTED', 'UNDONE')),
    reviewed_by       bigint REFERENCES accounts,
    reviewed_at       timestamptz,
    review_reason     text,
    undone_by         bigint REFERENCES accounts,
    undone_at         timestamptz,
    revision          integer NOT NULL DEFAULT 1,  -- grows when the preview is made again
    unchanged         integer NOT NULL DEFAULT 0,  -- projects in the export that are already here, just the same
    not_in_export     integer NOT NULL DEFAULT 0,
    CONSTRAINT uploads_reviewed CHECK (
        (state <> 'PENDING') = (reviewed_by IS NOT NULL) AND (reviewed_by IS NULL) = (reviewed_at IS NULL)),
    CONSTRAINT uploads_undone CHECK (
        (state = 'UNDONE') = (undone_by IS NOT NULL) AND (undone_by IS NULL) = (undone_at IS NULL)),
    CONSTRAINT uploads_rejected_with_reason CHECK (state <> 'REJECTED' OR review_reason IS NOT NULL)
);
ALTER TABLE uploads
    ADD COLUMN IF NOT EXISTS revision integer NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS unchanged integer NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS not_in_export integer NOT NULL DEFAULT 0;
-- The same file can be tried again only after it was rejected or undone.
CREATE UNIQUE INDEX IF NOT EXISTS uploads_active_file ON uploads (file_sha256) WHERE state IN ('PENDING', 'APPROVED');

CREATE TABLE IF NOT EXISTS upload_changes (
    upload_id    bigint NOT NULL REFERENCES uploads ON DELETE CASCADE,
    contract_id  text NOT NULL,  -- no reference: an added project does not exist until approval
    old_values   jsonb,  -- NULL for an added project
    new_values   jsonb NOT NULL,
    flags        text[] NOT NULL DEFAULT '{}',
    related      text[] NOT NULL DEFAULT '{}',  -- other projects with the same name or pin
    PRIMARY KEY (upload_id, contract_id)
);
ALTER TABLE upload_changes ADD COLUMN IF NOT EXISTS related text[] NOT NULL DEFAULT '{}';
CREATE INDEX IF NOT EXISTS upload_changes_contract_id ON upload_changes (contract_id);

-- Every time a maintainer hid a capture or showed it again. Public, and never edited.
CREATE TABLE IF NOT EXISTS capture_reviews (
    id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    capture_id   bigint NOT NULL REFERENCES captures,
    hidden       boolean NOT NULL,  -- false when it was shown again
    reason       text NOT NULL,
    reviewed_by  bigint NOT NULL REFERENCES accounts,
    reviewed_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS capture_reviews_capture_id ON capture_reviews (capture_id);
