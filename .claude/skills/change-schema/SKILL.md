---
name: change-schema
description: Change the PostgreSQL/PostGIS schema safely. Use when adding or altering a table, column, constraint or index in backend/db/schema.sql.
argument-hint: "[change]"
---

# Change Schema

There is no migration tool. `schema.sql` runs at every startup, against both new and existing databases.

1. **Edit the `CREATE TABLE`** so that new databases are right.
2. **For a change to an existing table, also add a repeatable statement below it**, because `CREATE TABLE IF NOT EXISTS` skips tables that exist:

   ```sql
   ALTER TABLE captures ADD COLUMN IF NOT EXISTS example text;
   ```

   For a check constraint, use `DROP CONSTRAINT IF EXISTS` followed by `ADD CONSTRAINT`.
3. **Plan for existing rows.** A new required column needs a default or a backfill.
4. **Never change signed evidence**: `manifest`, `signature`, `public_key` and `image_sha256` stay as received.
5. **Update** `insert_capture`, `CAPTURE_SELECT` and any other affected query in `backend/store.py`.
6. **Test both paths.** Start the API on the existing local database for the upgrade. For a clean install, use a separate project so that local data is kept:

   ```bash
   docker compose up -d --build api
   docker compose -p geotag-clean run --build --rm test
   docker compose -p geotag-clean down -v
   ```

Ask first before dropping a column or table, or deleting rows. If changes become frequent or a shared deployment exists, suggest a real migration tool.
