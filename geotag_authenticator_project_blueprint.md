# GeoTag Authenticator (PH Open-Source Infrastructure Audit) — Project Blueprint

## 1. Overview
An open-source, **zero-trust, read-only verification layer** designed for the Philippine infrastructure context (DPWH, DBM, and LGU projects). Its goal is to combat fake GPS spoofing, recycled billing photos, and unverified print/social-media imagery through cryptographic signing and perceptual hashing rather than relying on easily forged EXIF metadata.

> **Disclaimer:** This software is an independent civic-tech verification utility. It is **not** an official portal or audit determination of COA, DBM, DPWH, or any Philippine government agency. Status labels indicate technical evidence checks—not legal findings of fraud.

---

## 2. System Architecture
A **split-client architecture** that operates strictly **read-only** against public infrastructure registries (Project DIME and Bisto Proyekto / BetterGov.ph) using local caching.

| Component | Technology | Responsibility |
| :--- | :--- | :--- |
| **Mobile Capture App** | Flutter (Android-first) | Live-only camera (gallery disabled), OS mock-location detection, hardware-backed attestation (`Play Integrity` / `App Attest`), SHA-256 hashing, and offline-first capture queue. |
| **Backend & Verification Engine** | Python / FastAPI | Issues short-lived nonces, verifies cryptographic signatures and attestation tokens, computes perceptual hashes (`pHash`), runs PostGIS geofence distance checks, and manages consensus tagging. |
| **Web Verifier Portal** | Leaflet + OpenStreetMap | Zero-install audit interface for scanning QR codes (`/v/{code}`), comparing claimed vs. actual pins on a map, and drag-and-drop auditing of printed/social-media photos. |
| **Spatial Database** | PostgreSQL + PostGIS | Stores cached external project pins, cryptographic capture manifests, and derived audit summaries. |

---

## 3. Core Data Flow
1. **Challenge:** The mobile app requests a 5-minute single-use `nonce` from `POST /v1/captures/challenge` bound to an optional `contract_id` and hashed device ID.
2. **Capture & Sign:** The on-site user snaps a live photo. The app bundles coordinates, accuracy radius, mock-GPS flag, timestamp, and the `SHA-256` image hash into a canonical JSON manifest and signs it.
3. **Verify & Deduplicate:** `POST /v1/captures` validates the nonce, signature, and attestation token, recomputes `SHA-256` and `pHash` (flagging recycled/duplicate shots), and calculates distance to the cached project pin via PostGIS.
4. **Emit Receipt:** Returns a short human-readable `verification_code` (e.g., `VT-8K2M-9P`) and a public QR URL (`/v/VT-8K2M-9P`).
5. **Public Audit:** Auditors, journalists, or citizens scan the QR code or upload any printed/published photo to `POST /v1/verify/image` to receive one of four states:
   * `CRYPTO_VERIFIED` — Exact byte match (`SHA-256`) with a valid signed capture.
   * `DERIVED_MATCH` — Resized, cropped, compressed, or scanned-print match via `pHash`.
   * `FLAGGED_DUPLICATE` — Closely matches an older capture within the Hamming distance threshold.
   * `UNLINKED_FORENSIC` — No matching signed capture found in the registry.

---

## 4. Consensus & Anti-Brigading Rules
To keep public statuses neutral, objective, and resistant to manipulation:
* **`CORROBORATED`:** At least **3** captures with `attestation_status = 'PASS'`, `is_mock_location = false`, inside the geofence (`geofence_m + accuracy_m`), from **3 distinct `device_id_hash` values** across **at least 2 calendar days** reporting `matches_claim`.
* **`DISCREPANCY_FLAGGED`:** **2+ distinct verified devices** across **2+ calendar days** report `no_project` or `substandard` (triggers manual review/evidence pack—never auto-labels a project as fraud).

---

## 5. Data Strategy & Compliance
* **Strictly Read-Only Integration:** Uses a local seed cache (`seed_projects.sample.json`) mapping Contract IDs to claimed coordinates and source URLs linking back to Project DIME or Bisto Proyekto / BetterGov.ph. No live scraping or external write-backs.
* **Licensing Separation:**
  * **Source Code:** GPL-3.0-or-later, with an additional permission for Google's Play Integrity and location libraries (`LICENSE-EXCEPTION.md`).
  * **External Data:** Subject to upstream terms and attribution requirements (e.g., CC BY-NC-ND 4.0 on BetterGov.ph content). Bulk scraped datasets are not committed to the repo.
* **Privacy (RA 10173 Principles):** Contributor identities are anonymized via hashed device IDs; bystander faces and vehicle license plates must be blurred/stripped before public display.
* **Open-Source Security Boundaries:** No signing keys or HMAC secrets are committed to the repo. Local dev runs with `ATTESTATION_MODE=dev` (`UNAVAILABLE` / `MOCK_DEV` labels).

---

## 6. API Endpoints Summary
* `GET /v1/projects/{contract_id}` — Fetch cached project details, coordinates, geofence radius, and capture count.
* `POST /v1/captures/challenge` — Issue a 5-minute single-use `nonce`.
* `POST /v1/captures` — Submit raw image, manifest, signature, nonce, and attestation token.
* `GET /v1/verify/{verification_code}` — Look up a signed capture by QR code / ID.
* `POST /v1/verify/image` — Drag-and-drop audit of a downloaded or scanned photo (`SHA-256` + `pHash`).

---

## 7. Repository Structure
Status as of 2026-12-30. Main files only.

```text
geotag-authenticator/
├── LICENSE                       # GPL-3.0
├── LICENSE-EXCEPTION.md          # Extra permission for two Google libraries
├── README.md                     # Built (disclaimer, quick start, current limits)
├── SECURITY.md                   # Built (reporting, known limitations)
├── TODO.md                       # Open limits of photo matching
├── geotag_authenticator_project_blueprint.md  # This document
├── docker-compose.yml            # Built (PostGIS 16-3.4 + FastAPI)
├── backend/
│   ├── Dockerfile                # Built (Python 3.12-slim + Pillow deps)
│   ├── requirements.txt          # Built (FastAPI, imagehash, psycopg)
│   ├── main.py                   # Built (API on PostgreSQL/PostGIS)
│   ├── attestation.py            # Built (Play Integrity; not yet tried with real credentials)
│   ├── db/schema.sql             # Built (PostGIS tables & indexes)
│   ├── seed_projects.sample.json # Built (synthetic sample, loaded at startup)
│   ├── tests/                    # Built (run against real PostGIS)
│   └── tools/                    # Built (Project DIME export converter)
├── mobile/                       # Built for Android: Flutter capture flow; no iOS version
├── web/index.html                # Built: single-file Leaflet verifier UI
└── e2e/                          # Built: browser and Android end-to-end tests
```

---

## 8. Roadmap / Next Steps
1. **Done — Wire `backend/main.py` to PostgreSQL/PostGIS:** Uses the `schema.sql` tables and loads `seed_projects.sample.json` on startup.
2. **Done — Build `web/index.html`:** Single-file Leaflet + OpenStreetMap verifier page supporting verification code lookups and drag-and-drop `pHash` checking.
3. **Done for Android — Build the Flutter Mobile Capture Flow:** Live-only camera, mock-GPS check, `SHA-256` manifest signing, and offline submission queue.
4. **Pending — Try Play Integrity with real Google credentials:** Until this works, no real capture can reach `PASS`, so no project can become `CORROBORATED` or `DISCREPANCY_FLAGGED`. Setup is in `mobile/README.md`.
5. **Pending — Field Test:** Print a test QR audit card and verify GPS accuracy, geofence drift, and `pHash` scan matching at 1–2 local project sites. Tune the provisional `pHash` threshold on the results.
6. **Not built — Remaining design items:** iOS app with `App Attest`, and the evidence pack for projects marked `DISCREPANCY_FLAGGED`.