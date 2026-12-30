# GeoTag Authenticator

An open-source, read-only tool for checking photos of Philippine public infrastructure projects. It uses signed captures and perceptual hashing rather than easily forged EXIF metadata.

> **Disclaimer:** This software is an independent civic-tech verification utility. It is **not** an official portal or audit determination of COA, DBM, DPWH, or any Philippine government agency. Status labels indicate technical evidence checks, not legal findings of fraud.

## How it works

1. **Take a photo in the app.** It uses the live camera only; there is no way to pick a photo from the gallery.
2. **The phone signs it.** The app fingerprints the photo (SHA-256) and signs that fingerprint together with the location, GPS accuracy, time and project. The signing key is made on the phone and cannot be copied out of it.
3. **The server checks it** and gives the photo a code such as `VT-8K2M-9PXR`, with a link and QR code.
4. **Anyone can look it up.** Enter the code or scan the QR code to see the record, and compare the photo you have with it, or drop a photo on the web page to search for a matching signed one.

### What the server checks

The server does not take the phone's word for anything it can work out itself, and it never uses a photo's EXIF data as proof.

| Check | What it shows |
| --- | --- |
| Signature (ECDSA P-256) | The photo, location, time and project have not changed since the phone signed them |
| Photo fingerprint | The photo received is the one that was signed |
| One-time number from the server, valid for 5 minutes | An online capture was signed within minutes of the server's request and is not an old one sent again |
| GPS accuracy | Readings worse than 50 m are refused |
| Distance to the project | Whether the reported location is within the project's area, allowing for GPS accuracy |
| Simulated location | Whether the phone reported a simulated GPS location. The capture is kept, but labeled |
| Similar earlier photos | Whether the photo closely resembles one already submitted |

Photos taken without a connection are signed and sent later. They are labeled as offline, because their time is only the phone's own claim.

### What the results mean

| Result | Meaning |
| --- | --- |
| Exact copy of a signed photo (`CRYPTO_VERIFIED`) | The file is identical to a signed photo |
| Looks like a signed photo (`DERIVED_MATCH`) | It may be a resized copy, an edited one, or another photo of a similar view. Compare the details yourself |
| No matching signed photo (`UNLINKED_FORENSIC`) | Nothing similar was found. This does **not** mean that the photo is false |
| Signed, but resembles an earlier photo (`FLAGGED_DUPLICATE`) | The capture may reuse an earlier photo, or show the same view |

A project can also get a status from several people's reports. It is `CORROBORATED` when at least 3 phones, over 2 or more days, report that it matches its record. It is `DISCREPANCY_FLAGGED` when at least 2 phones, over 2 or more days, report no project or substandard work, which only asks for a manual review. Only online captures within the project's area count, and never simulated locations, near-blank photos, or photos that resemble an earlier one from a checked phone. The phone must also pass an integrity check that has **not been tried with Google's real service yet**, so no project has either status today.

A maintainer can hide spam. The photo then leaves lists and counts, but its code still works and gives the reason, and `/hidden-photos` lists every such decision.

## What it can and cannot do

| It can | It cannot |
| --- | --- |
| Show that a signed photo and its details were not changed afterward | Prove that the scene is real. Someone could photograph a screen or a print |
| Recognize an exact copy of a signed photo, and usually a resized or compressed one | Reliably match photos that were heavily cropped, or printed and then photographed at an angle |
| Point out reused photos, if the earlier one was also submitted here | Say anything about photos that were never captured with the app, including where or when they were taken |
| Label simulated locations that the phone reports | Detect every false location. A modified phone can hide one, or run a changed copy of the app |
| Compare a photo's location with the project's recorded location | Know that the recorded location is right, or compare anything when a project has none |
| Work offline and send photos later | Confirm when an offline photo was taken |
| Count each phone once when several people report on a project | Say who took a photo |
| Collect evidence for people to review | Decide whether a project is complete, well built or lawful |

**Current limits.** The phone integrity check (Play Integrity) is built but not yet tried with Google's real service. Until a server and app are [set up for it](mobile/README.md#play-integrity), every capture is labeled as coming from an unchecked phone, and its photo and location could have been faked. The app has not been field-tested, and there is no iPhone version. Treat it as a working prototype, not as proof. [SECURITY.md](SECURITY.md) lists the known limitations.

### Privacy

- The server compares photos and then discards them. It keeps only their fingerprints, so a lookup shows a capture's details but not the photo.
- The app removes hidden details, such as the exact time and phone model, from a photo before signing it. The photo stays in the app until you delete it, and you can share or save it. The app does not blur faces or license plates.
- Phones are identified by a hash of their signing key. No name, account or phone number is asked for, and the phone's identifier is never shown publicly.
- **Anyone with a capture's code can see the day it was taken and its position to about 1 km**, and how far it was from the project, to about 10 m. The server keeps the exact place and time, but never shows them. A project's public list shows its captures' codes, so do not capture a place you want to keep private.
- So that one phone counts once, the app also sends a hash of an ID that Android gives to this app alone. It stays the same if you clear the app's data or install it again, until a factory reset. It is never shown publicly.
- Where the phone integrity check is on, the app asks Google Play for a token and the server has Google decode it. The token carries a fingerprint of the capture's details, not the photo or location.
- The app asks for your location only when you use it. Searching nearby sends a position rounded to about 1 km.

## Quick start

Requires Docker.

```bash
docker compose up --build api            # http://localhost:8000 (API docs at /docs, on local servers only)
docker compose run --build --rm test     # run the tests
```

The bundled projects are synthetic. Local development runs with `ATTESTATION_MODE=dev`, so captures are labeled `MOCK_DEV` or `UNAVAILABLE` and never count toward a project's public status.

The backend and web verifier work. The Android [capture app](mobile/README.md) is built but not yet field-tested, and its device attestation has not been tried with real credentials. See the [project blueprint](geotag_authenticator_project_blueprint.md) for the design.

## Project data

The repository ships only synthetic projects. To work with real records, load a local copy of a source's public export. It stays on your machine under `data/`, which git ignores.

### Project DIME

Project records can come from [Project DIME](https://www.dime.gov.ph/) (Digital Information for Monitoring and Evaluation) of the Department of Budget and Management. Its dashboard exports projects, contracts and components as CSV files in a ZIP.

```bash
python backend/tools/import_dime.py data/DIME-public-export-....zip data/dime_seed.json
docker compose -f docker-compose.yml -f docker-compose.dime.yml up --build api
```

- The server loads the seed file at startup only when it differs from the one loaded last.
- Each imported project credits Project DIME and the export date, and links back to the source. The web verifier shows this on every project and capture page.
- Names, implementing offices and coordinates are copied as published. A cached copy can fall behind the source.
- Projects that DIME publishes without usable coordinates are listed under "No usable location" and are not on the map, unless their title gives coordinates.
- Some published pins are wrong, often at a district office instead of the site. The importer drops pins that clearly disagree with the title or crowd together, and those listed in [wrong_pins.csv](backend/tools/wrong_pins.csv). Other wrong pins remain. To report one, add its project code and the reason to that file.
- The importer stops, without writing, if a file lacks a column it needs or no project converts, so the previous seed file is kept.
- Importing again compares by project code and reports what was added, changed or left out, with moved pins first. The full list is written beside the seed file as `.changes.json`. It does not hold the import for approval.
- This tool reads exports downloaded by hand. It does not scrape DIME or write anything back.
- DIME data stays under DBM's terms. Do not commit exports or seed files built from them.
- Using DIME data does not make this tool an official DBM service. See the disclaimer above.

## Sign-in (optional)

Checking and taking photos never needs an account. Sign-in is for people who upload a Project DIME export at `/contribute`, or review one. Nothing changes until a maintainer approves it, and `/upload-log` shows everyone who uploaded and approved what. [How it works](dime_upload_plan.md). Sign-in is off until you set it up:

1. Register an OAuth app with [GitHub](https://github.com/settings/developers), [Google](https://console.cloud.google.com/auth/clients) or both. For local use, the callback URLs are `http://localhost:8000/auth/github/callback` and `http://localhost:8000/auth/google/callback`.
2. Add the credentials to a file named `.env` in this folder. Git ignores it. Never commit it.

   ```bash
   GITHUB_CLIENT_ID=...
   GITHUB_CLIENT_SECRET=...
   GOOGLE_CLIENT_ID=...
   GOOGLE_CLIENT_SECRET=...
   MAINTAINERS=github:12345
   ```

3. Restart the server and open `http://localhost:8000/account`. After you sign in, it shows the account ID to list in `MAINTAINERS`.

The server stores the provider's account ID, the public name the person chooses and, while they are signed in, their GitHub username. It asks for no email address.

## Before putting a server online

- In `.env`, set `POSTGRES_PASSWORD` and `APP_DB_PASSWORD` to long, different, random values of letters and numbers. The first is the database administrator's, and is fixed when the database is first created. The second is for the API's own role, which has few rights, and can be changed at any restart.
- Serve it over HTTPS, and set `PUBLIC_BASE_URL` in `.env` to that address. This turns on secure cookies and strict HTTPS, and turns off the API docs.
- Set `FORWARDED_ALLOW_IPS` to your reverse proxy, as below.

## Rate limits

Each network address has a limit per minute: 60 captures and capture challenges, 30 photo checks and project data uploads, 30 sign-in requests, and 300 other API requests. It can also send 1,000 phone integrity checks a day. After that the API answers `429` with a `Retry-After` header, and the phone app keeps its photos and tries again later. Addresses are kept in memory only, and are left out of the server's access log. A reverse proxy keeps its own log, so check its settings.

Behind a reverse proxy, set `FORWARDED_ALLOW_IPS` in `.env` to the proxy's address. Otherwise all visitors share one limit. Set it only to a proxy you run, because anyone listed there can claim any address. The counts assume one server process.

## Screenshots

The web verifier with the synthetic seed projects (no real project data):

| Find a project | Project page |
| --- | --- |
| ![Project search on a map of the Philippines](docs/screenshots/web-projects.png) | ![A synthetic project with its pin and project area](docs/screenshots/web-project.png) |

The Android capture app, at a simulated location:

| Projects nearby | Project card | Dark mode |
| --- | --- | --- |
| ![A map and list of nearby synthetic projects](docs/screenshots/app-nearby.png) | ![A synthetic project's record, with a Take photo button](docs/screenshots/app-project.png) | ![The same map and list in dark colors](docs/screenshots/app-dark.png) |

## License

Source code: [GPL-3.0-or-later](LICENSE), with an [additional permission](LICENSE-EXCEPTION.md) to combine it with Google's Play Integrity and location libraries. External project data stays under its publishers' terms: project records imported from Project DIME, Department of Budget and Management. Map data © OpenStreetMap contributors.
