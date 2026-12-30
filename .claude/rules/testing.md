---
paths:
  - "backend/tests/**"
---

# Testing Rules

- Test through HTTP with the `client` and `submit` fixtures. `submit()` sends a valid capture; override only the field under test.
- Assert the error `code`, not only the HTTP status, so that a test cannot pass for the wrong reason.
- Test both sides of every limit.
- Use real PostGIS. The only fakes are for outside services: attestation, which needs a phone and Google Play, and the sign-in sites.
- To test consensus days, update `received_at` in the database. Do not mock the clock.
- Use `make_photo(seed)`. Different seeds give unrelated photos; the same seed at another size or quality gives a derived copy.
- Tests truncate tables, so each run uses its own throwaway `geotag_test_*` database, built from an empty schema. Never point them at the development database.
- Rules that can be checked mechanically belong in `tests/test_rules.py`.
- Synthetic images do not prove that printed or scanned photos match. Never claim that they do.
