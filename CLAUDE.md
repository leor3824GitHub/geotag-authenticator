# GeoTag Authenticator

Open-source, read-only verification layer for Philippine public infrastructure photos (DPWH, DBM, LGU projects). It detects spoofed GPS, recycled billing photos, and unverified imagery using signed captures and perceptual hashing, not EXIF.

Full design: [geotag_authenticator_project_blueprint.md](geotag_authenticator_project_blueprint.md). Read it before design work. This file holds the rules to follow while building.

## Current state

As of 2026-12-30 the backend MVP (`backend/`), web verifier (`web/index.html`, served by the backend at `/`, `/v/{code}`, `/projects` and `/projects/{contract_id}`), Android capture app (`mobile/`, see its README), `SECURITY.md` and narrated tutorial videos (`tutorials/`, see its README; sample data only) exist. There is no iOS build. Real project data comes only from a hand-downloaded Project DIME export, converted by `backend/tools/import_dime.py` into the git-ignored `data/` folder; contractor names are left out on purpose, because some can identify a person, and contract cost is for the whole contract, so never add it up; each project carries `source_name` and `source_retrieved` for attribution. Check the disk before relying on a file, and update this section as code lands.

Backend gaps: Play Integrity is built in `backend/attestation.py` (`ATTESTATION_MODE=play_integrity`) and the app (`PLAY_CLOUD_PROJECT`), but has not been tried with real Google credentials, so no real capture has reached `PASS` yet; setup is in `mobile/README.md`. App Attest is not built. Rate limits are counted in memory, so they assume one server process: per network address in `backend/ratelimit.py`, and per account for `POST /v1/uploads`. People can contribute DIME exports, which a maintainer reviews (`dime_upload_plan.md`): sign-in is `backend/signin.py` and `/account`, uploads are `backend/uploads.py`, `/contribute` and the public `/upload-log`. Maintainers can hide spam captures (`backend/moderation.py`, public log at `/hidden-photos`). GitHub sign-in has been tried with a real account; Google has not.

## Stack

| Path | Technology | Role |
| --- | --- | --- |
| `backend/` | Python 3.12, FastAPI, psycopg, imagehash, Pillow | Nonces, signature and attestation checks, hashing, geofence, consensus |
| `backend/db/schema.sql` | PostgreSQL 16 + PostGIS 3.4 | Cached project pins, capture manifests, audit summaries |
| `web/index.html` | Single file, Leaflet + OpenStreetMap | QR lookup, claimed vs. actual pin map, drag-and-drop photo check |
| `mobile/` | Flutter, Android first | Live capture, signing, offline queue |

Source code is licensed under GPL-3.0-or-later, with an additional permission for Google's Play Integrity and location libraries (`LICENSE-EXCEPTION.md`). This project is separate from AMIS101. Do not apply its .NET/CQRS conventions here.

## Hard rules

1. **Never declare fraud.** Statuses describe technical evidence only. Never use wording such as "fraud", "fake project" or "guilty" as a finding in UI, API output or docs.
2. **Never imply government affiliation.** Public pages and the README carry the blueprint's disclaimer (not an official portal or determination of COA, DBM, DPWH or any agency).
3. **Read-only toward external sources.** No live scraping and no write-backs to Project DIME or Bisto Proyekto / BetterGov.ph. Use the local seed cache and keep source URLs for attribution.
4. **Do not commit bulk external datasets.** Upstream terms apply (e.g. CC BY-NC-ND 4.0 on BetterGov.ph content). Seed samples must be synthetic.
5. **Never commit secrets**: signing keys, HMAC secrets, attestation credentials, `.env`.
6. **Do not trust the client.** The server recomputes SHA-256, pHash and distance, and validates the nonce, signature and attestation. EXIF is never proof.
7. **Protect privacy (RA 10173).** Store only hashed device IDs. Blur faces and license plates, and strip image metadata, before public display. Do not log raw device IDs or contributors' precise locations.
8. **Dev attestation must be visible.** `ATTESTATION_MODE=dev` yields `UNAVAILABLE` or `MOCK_DEV`, never `PASS`, and such captures never count toward consensus.

## Functional requirements

### API

| Endpoint | Behavior |
| --- | --- |
| `GET /v1/projects` | Searches cached projects by words in either ID, name or agency; `id` finds a whole project code or contract ID, in any case, and can match several projects; optional `lat`/`lon` sorts by distance (the web page sends them rounded to about 1 km); optional `west`, `south`, `east`, `north` limit it to an area, rounded outward like the map's |
| `GET /v1/project-map` | Clusters and pins for an area (`west`, `south`, `east`, `north`, `zoom`), plus the count of matching projects without a location. Clients round the area outward to 0.01°, because access logs record query strings |
| `GET /v1/project-filters` | Filter values with project counts; cities only once a province is chosen |
| `GET /v1/projects/{contract_id}` | Cached project details, coordinates, geofence radius, `capture_count`, and `checked_count` for those with `PASS` |
| `GET /v1/projects/{contract_id}/captures` | A page of the project's captures, those with `PASS` first, then newest day first: code, capture day and cautions only. No time, position or order within a day, which could help link one device's captures |
| `POST /v1/captures/challenge` | Single-use nonce, 5-minute expiry, bound to hashed device ID and optional `contract_id` |
| `POST /v1/captures/{code}/hide`, `/show` | Maintainers with a public name only, with a public `reason`. A hidden capture leaves lists, counts, photo checks, duplicate checks and consensus, but its code still works and says why |
| `GET /v1/capture-log` | Public: every capture hidden or shown again, with the reason and who did it |
| `POST /v1/captures` | Accepts image, manifest, signature, nonce, attestation token; returns `verification_code` and `/v/{code}` URL |
| `GET /v1/verify/{verification_code}` | Looks up a signed capture. Public captures give only days in Manila time, a position rounded to 0.01° and a distance rounded to 10 m; the geofence test uses exact values |
| `POST /v1/verify/image` | Checks an uploaded photo by SHA-256, then pHash |
| `GET /v1/me` | Ways to sign in, and the signed-in account |
| `PUT /v1/me/name` | Sets or removes the account's public name |
| `GET /auth/{provider}/login`, `GET /auth/{provider}/callback`, `POST /auth/logout` | Sign-in with `github` or `google`, only for uploading or reviewing project data. Routes that change something must use `same_origin` |
| `POST /v1/uploads` | Takes a DIME export ZIP from a signed-in person with a public name, and stores a preview. Changes no project |
| `GET /v1/uploads`, `GET /v1/uploads/{id}` | The person's own uploads with their changes; everyone's for a maintainer |
| `POST /v1/uploads/{id}/approve`, `/reject`, `/undo` | Maintainers only. Approval names the preview's `revision`; if projects changed since, it makes a new preview and answers `preview_outdated` |
| `GET /v1/upload-log`, `GET /v1/upload-log/{id}` | Public: who uploaded and approved, and which projects and fields changed. Never account IDs, rejected uploads or the file |

- The manifest is canonical JSON containing coordinates, accuracy radius, mock-GPS flag, timestamp and image SHA-256. Client and server must serialize it identically; cover this with shared test vectors.
- The project list, map and filter counts share the filters `q`, `region`, `province`, `city`, `infra_type`, `contract_status`, `has_photos` and `located` (`store.Filters`). The value `none` means the source leaves the field blank. The web page keeps filters in its URL, but never the map position or the person's location.
- `contract_id` holds the source's **project code** (e.g. DIME `P01000091VS`), also in the manifest. The contract ID is `source_contract_id`, and several projects can share one. Challenges and captures accept either; the server stores the project code, keeps the signed text unchanged, and refuses a shared contract ID with `project_ambiguous`.
- Manifest numbers are integers (`lat_e7`, `lon_e7`, `accuracy_mm`) because floats serialize differently across languages. Format and example: `backend/manifest.py`, `backend/tests/manifest_v1.json`.
- Signatures are ECDSA P-256 over SHA-256. `device_id_hash` is the SHA-256 of the device's public key, so the server can check it instead of trusting a claimed ID. `phone_id_hash` is a hash of Android's ID for this app, which outlives the key; it may be null or missing, and only attestation makes it believable.
- A failed attestation is rejected: a token for another manifest or app, a phone without `MEETS_DEVICE_INTEGRITY`, or an app Google Play does not recognize. No token, an app Google did not evaluate, or one older than `MIN_APP_VERSION`, is `UNAVAILABLE`. A Play Console test verdict is `MOCK_DEV`. If Google cannot be asked, the server answers 503 and the phone tries again. A mock location is stored and labeled, but never counts toward consensus.
- Resubmitting an identical manifest returns the original receipt, so the mobile queue can retry safely.
- Uploaded images are hashed and discarded, not stored.
- Verification codes look like `VT-8K2M-9PXR`. Older ones have only two characters at the end, such as `VT-8K2M-9P`, and must keep working.
- API docs (`/docs`) are off when `PUBLIC_BASE_URL` is https. The page's content policy allows its inline scripts and styles by hash (`backend/headers.py`), so never add inline `style=` or `on…=` attributes.
- The API uses the database role `geotag_app`, which owns only the app's tables. Compose creates it at each start (`backend/db/app_role.sql`).

### Offline captures

- A manifest with a null `nonce` is an offline capture and is stored with `capture_mode = 'OFFLINE'`. All others are `ONLINE` and need a valid nonce.
- Refuse capture times before 2026 (`EARLIEST_CAPTURE`), and look for the nonce and an identical capture before asking Google. Each network address gets 1,000 token checks a day.
- Offline captures are lower trust: their capture time is only the device's claim. Always show the label, and never count them toward `CORROBORATED` or `DISCREPANCY_FLAGGED`.

### GPS accuracy

- Reject captures whose accuracy is worse than `MAX_ACCURACY_M` (default 50 m). Revisit after the field test.

### Image verification results

| Status | Meaning |
| --- | --- |
| `CRYPTO_VERIFIED` | Exact SHA-256 match to a valid signed capture |
| `DERIVED_MATCH` | Photo check only: pHash match to a resized, compressed, cropped or scanned copy |
| `FLAGGED_DUPLICATE` | Capture submission only, never returned by a photo check: closely matches an older capture within the Hamming threshold |
| `UNLINKED_FORENSIC` | No matching signed capture; this does not mean the photo is fake |

Anyone can sign a copy of someone's photo. So when the exact match is an unchecked capture that is itself a duplicate, a photo check shows the earlier capture it resembles as `DERIVED_MATCH`, and gives the other's code in `later_copy`.

### Consensus

- `CORROBORATED`: at least 3 captures reporting `matches_claim`, from 3 distinct phones (`phone_id_hash`; captures without one never count), across at least 2 calendar days. Each must be `ONLINE`, have `attestation_status = 'PASS'`, `is_mock_location = false`, not be hidden, not resemble an earlier capture that has `PASS`, have a pHash (near-blank photos have none), and be within `geofence_m + accuracy_m` of the pin. Calendar days are in Manila time (`CONSENSUS_TZ=Asia/Manila`).
- A copy from an unchecked phone earns the later capture the public `FLAGGED_DUPLICATE` label, but does not stop it from counting. Otherwise anyone could sign copies of posted photos to keep honest reports out.
- DIME pins can be wrong. `import_dime.py` drops doubtful ones (`doubtful`) and fills missing ones from the title (`from_title`); its docstring gives the rules. People report wrong pins in `backend/tools/wrong_pins.csv`. Never guess a pin from an address.
- A project with `withdrawn_at` set came from an upload that was undone, and stays only because captures refer to it. Leave it out of every list, search and lookup by ID (`store.LISTED`).
- A project without a usable location (`location` is null, with the reason in `location_note`) can receive captures, but they never count toward a status, because there is no location to compare. Say so; never call such a photo "outside" the project area.
- `DISCREPANCY_FLAGGED`: at least 2 distinct phones, across at least 2 calendar days, with captures meeting the same per-capture conditions, report `no_project` or `substandard`. This triggers manual review only.

### Mobile

- Live camera only, with no gallery import.
- Detect and report mock location; hash and sign on the device with hardware-backed keys.
- Attest with Play Integrity (Android) or App Attest (iOS).
- Queue captures offline and submit them when connected.
- Before signing, remove the photo's hidden details, such as its exact time (`photo_file.dart`); nothing may change the file afterwards. A sent photo stays in private app storage until the person deletes it, because the server keeps none.
- Only a sent photo can be shared or saved, always as the exact signed file and named after its code (`photo_export.dart`). Sharing earlier would let someone else sign a copy first. Plan: `docs/plans/save-and-share/`.
- Opens on Nearby, a map and list of projects. Do not ask for location at launch, and send only places rounded to about 1 km. The nearest 100 projects are kept for offline use, and each set replaces the last.
- The camera suggests saved projects whose area holds the current position (`project_match.dart`), but never links one without a tap. A nonce requested for one project works only for it, so changing the project after the photo makes it an offline capture unless it is retaken.
- A capture refused with `project_ambiguous` can be signed again for a chosen project, because the server stored nothing. The report is cleared, because it was not about that project in particular.

## Open decisions

The blueprint does not settle these. Ask the user before implementing the affected part; do not choose silently.

- **Hamming threshold.** `PHASH_THRESHOLD=8` is a provisional default; tune it on real photos.
- **Cropped and scanned prints.** pHash tolerates resizing and compression but is weak against significant cropping or perspective distortion. Test on real samples before promising this.

## Build order

1. Backend on PostgreSQL/PostGIS, with the seed file loaded at startup
2. `web/index.html` verifier
3. Flutter capture flow
4. Field test at 1–2 sites: GPS accuracy, geofence drift, printed-photo matching

## Testing expectations

- Every status and consensus rule needs tests at its boundaries (2 vs. 3 devices, 1 vs. 2 days, just inside vs. outside the geofence).
- Test rejection paths: expired, reused or wrong-device nonce; bad signature; altered image; failed attestation; mock location.
- Test geofence queries against real PostGIS, not a mock.
- Use synthetic projects, coordinates and photos.

## Claude setup

- **Rules** (`.claude/rules/`) load when you work on matching files: `backend`, `database`, `web`, `mobile`, `testing`.
- **Skills** (`.claude/skills/`): `/run-checks`, `/add-endpoint`, `/change-schema`, `/change-manifest`, `/change-status-rule`.
- **Agents** (`.claude/agents/`): `code-reviewer` and `security-reviewer`, both read-only.

## Commands

```bash
docker compose up --build api            # Verifier on http://localhost:8000 (API docs at /docs)
docker compose run --build --rm test     # Tests against real PostGIS, in a separate database
docker compose down                      # Stop; add -v to also delete local data
python backend/tools/import_dime.py data/<export>.zip data/dime_seed.json   # Local seed from a DIME export (data/ is git-ignored)
docker compose -f docker-compose.yml -f docker-compose.dime.yml up --build api   # Serve that seed instead of the sample
```
