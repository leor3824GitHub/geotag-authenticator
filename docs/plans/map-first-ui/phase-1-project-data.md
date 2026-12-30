# Phase 1: Project data and IDs

[Back to the plan](README.md)

**Goal:** every exported project is imported and can be found by its project code or contract ID.

Do step A first. It fixes a problem in the current app and does not depend on step B.

## Step A: Contract IDs

### Database and import
- Add `projects.source_contract_id text` (nullable), with an index on `upper(source_contract_id)`. Use the `change-schema` skill.
- `import_dime.py` fills it from the component's `Contract ID`. It stops with an error if a contract ID equals any project code, because lookups accept both.
- Older seed files without the field must still load.

### API
- `GET /v1/projects?id=...` returns every project whose project code or contract ID equals the value, ignoring case. The result may hold none, one or several.
- Text search (`q`) also matches the contract ID.
- Project and capture responses include `source_contract_id`.
- `POST /v1/captures/challenge` and `POST /v1/captures` accept either ID and turn it into the project code:

  | Matches | Result |
  | --- | --- |
  | One | Accepted |
  | None | 404 `project_not_found`, as now |
  | Several | 409 `project_ambiguous`: "This contract covers several projects. Choose one." |

- Convert the ID in both the challenge and the submission, so that a nonce requested with one ID works with the other.
- The stored `captures.contract_id` is the project code. The signed manifest stays exactly as received.

### Web and phone
- Label the two IDs "Project code" and "Contract ID". The web page currently calls the project code "Contract".
- The phone looks up the typed ID with `?id=`, shows a short list if several projects match, and signs the project code.
- When the phone is offline, it signs the ID as typed and the server resolves it on upload.

## Step B: More fields, and projects without a pin

### New columns
All are nullable and come from the export.

| Column | Type | Note |
| --- | --- | --- |
| `region`, `province`, `district` | text | |
| `cities`, `infra_types` | text[] | Some projects have more than one |
| `contract_status`, `status_as_of` | text, date | Always shown together |
| `contract_cost` | numeric | Cost of the whole contract |
| `target_start`, `target_end`, `actual_start`, `actual_end` | date | Dates look like `July 9, 2026`; only 6% have an actual end |
| `location_note` | text | A code: `no_coordinates`, `outside_country`, `spread_out`, `partial`, and later `doubtful` and `from_title` |

### Projects without a pin
- Make `projects.location` nullable, with a repeatable `ALTER COLUMN ... DROP NOT NULL`.
- Import projects with missing, out-of-range or widely spread coordinates without a pin, and set `location_note`. Never guess a pin from the city.
- Captures can be linked to these projects, but `distance_m` and `within_geofence` are null, so they never count toward consensus. Add this to the consensus rules in `CLAUDE.md`, using the `change-status-rule` skill.
- With a location given, list projects without a pin last.

### Handle a missing pin everywhere
These places in `web/index.html` assume that a pin exists: `drawProjects`, `drawProject`, `drawMap`, `captureChecks`, `details`, `showList`, `showProject` and the distance sort in `search`.

`captureChecks` matters most: a null `within_geofence` would read as "outside the project area". Show this caution instead: "This project has no recorded location, so the photo's location could not be compared."

## Files
`backend/db/schema.sql`, `backend/store.py`, `backend/main.py`, `backend/tools/import_dime.py`, both seed files, `web/index.html`, `mobile/lib/api.dart`, `mobile/lib/home_screen.dart`, `mobile/lib/language.dart`

## Tests
- Lookup by each ID, in any case; no match; several matches.
- A nonce requested with one ID and used with the other; a nonce for another project is still refused.
- An offline capture signed with a contract ID links to the right project, and sending it again returns the original receipt.
- An ambiguous ID stores nothing and does not use up the nonce.
- Eligible captures that would corroborate a project with a pin do not corroborate one without a pin.
- Importer: each reason for a missing pin, several cities or types, blank and badly formed dates and costs, and an ID collision.
- An old seed file loads, and the schema can be applied twice.
- The web page never calls an unlocated project's photo "outside".

## Done when
- The local import reports 9,128 projects. This is a manual check, since the export is never in the test image.
- `26HO0056` finds its project on the web and on the phone.
- The API starts on the existing local database, and existing captures still open.

## Risks
- A later export can add, move or remove a pin. Statuses are calculated when read, so they change with it.
- Projects missing from a later export stay in the cache with their old retrieval date. The page already shows that date.
