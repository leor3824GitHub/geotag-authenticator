---
paths:
  - "backend/db/**"
  - "backend/store.py"
---

# Database Rules

- `schema.sql` runs at every startup, so every statement must be safe to repeat.
- `CREATE TABLE IF NOT EXISTS` does not change a table that already exists. Use the `change-schema` skill for column and constraint changes.
- Always pass values as query parameters. Never build SQL from input.
- Locations are `geography(Point, 4326)`, so distances are in meters. `ST_Point` takes **longitude first**.
- Use `ST_DWithin` for the geofence test. Calculate distance and geofence results when reading; do not store them, because project pins can change.
- Times are `timestamptz`. Convert to `CONSENSUS_TZ` only to count calendar days.
- Count consensus days by `received_at` (server time), not `captured_at` (the device's claim).
- `projects` is a cache of outside records. Only the seed loader and maintainer-approved uploads (planned in `dime_upload_plan.md`) write to it. The seed loads only when its file differs from the one loaded last.
- pHash comparison scans every capture. This is fine for the MVP; measure before adding an index scheme.
