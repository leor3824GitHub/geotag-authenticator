---
name: change-manifest
description: Change the signed capture manifest shared by the backend and mobile app. Use when adding, removing or redefining a manifest field, or changing canonical JSON, signing or device identity.
argument-hint: "[field or change]"
---

# Change Manifest

The phone and the server must produce exactly the same bytes, and phones in the field update slowly.

1. **Decide whether it belongs in the manifest.** Include only what the phone must vouch for. The server should calculate everything else.
2. **Choose the version.** Before any app release, version 1 can change in place. After a release, add a version 2 and keep accepting version 1, including captures waiting in offline queues.
3. **Edit `Manifest` in `backend/manifest.py`.** Use integers with a unit suffix (`_e7`, `_mm`), never floats. Restrict strings to a plain ASCII pattern, to avoid differences in escaping. Unknown fields must stay rejected.
4. **Update storage** if the field needs its own column, using the `change-schema` skill.
5. **Regenerate `backend/tests/manifest_v1.json`** (or add `manifest_v2.json`) with `fields`, `canonical`, `signature` and `public_key`. Use a throwaway key and do not save the private key.
6. **Update the mobile app:** `toManifest` and `canonicalJson` in `mobile/lib/manifest.dart`, then run `flutter test` (`mobile/test/manifest_test.dart` reads the same file). For signing or device identity, also check `mobile/lib/capture_queue.dart` and `DeviceKey.kt`.
7. **Update** the `submit` fixture, the rules in `CLAUDE.md` and `.claude/rules/mobile.md`, then use the `run-checks` skill.
