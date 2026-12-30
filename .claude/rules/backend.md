---
paths:
  - "backend/**/*.py"
---

# Backend Rules

## Where code goes

| File | Holds |
| --- | --- |
| `main.py` | Routes and the order of checks. No SQL. |
| `store.py` | All SQL. Functions take a `conn`; the caller owns the transaction. |
| `manifest.py` | Manifest format, canonical JSON, signature checks |
| `imaging.py` | Decoding and hashing images |
| `attestation.py` | `Attestor` implementations |
| `signin.py` | Sign-in with GitHub and Google, sessions, and the check that a request came from our own page |
| `uploads.py` | Contributed DIME exports: preview, approval, undo and the public log |
| `moderation.py` | Hiding and showing captures, and its public log |
| `headers.py` | Security headers and the page's content policy |
| `ratelimit.py` | Limits per network address. A new `/v1/` route counts as `other` unless it takes files or captures. |
| `bodylimit.py` | Largest request body per path. A new route that takes a file needs its limit in `main.py` |
| `config.py` | Settings. Add an environment variable only when deployments need to differ. |

## Requests

- Raise `api_error(status, code, message)`. Codes are stable `snake_case`, because clients branch on them. Messages are plain language, because the web page shows them as they are.
- Use plain `def` routes. psycopg and Pillow block, and FastAPI runs `def` routes in a thread pool.
- Do costly work such as hashing and attestation before opening the transaction in `submit_capture`: submissions hold a global lock.
- Raise errors inside `with pool.connection()` so that the transaction rolls back. A rejected capture must not use up its nonce.

## Trust

- Verify the signature over the exact string received, never over re-serialized JSON.
- Re-encode a public key before hashing it. One key has several encodings, which would otherwise count as several devices.
- Consume a nonce with a single conditional `UPDATE`, never a read followed by a write.
- Limit input size before parsing or decoding it.
- An unknown `ATTESTATION_MODE` must stop startup. Never fall back to a weaker mode.
- Never return `device_id_hash`, `phone_id_hash`, `public_key`, the raw manifest, or a capture's exact position or time from a public endpoint. Never log request bodies.
