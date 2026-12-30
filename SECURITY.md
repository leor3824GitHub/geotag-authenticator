# Security Policy

GeoTag Authenticator checks whether photos of public infrastructure come from signed, located captures. A flaw that lets someone forge that evidence, or that exposes the people who contribute it, matters more here than in most projects. Thank you for reporting one responsibly.

## Reporting a vulnerability

**Please do not open a public issue, pull request or discussion for a security problem.**

Report it privately through GitHub: on the repository's **Security** tab, choose **Report a vulnerability**. Include:

- what an attacker can do, and what they need first (an account, a device, network position);
- steps or a proof of concept that reproduce it;
- the commit you tested, and whether you tested a local build or a deployment.

This is a volunteer project with no paid security team and no bug bounty. We aim to acknowledge a report within 7 days and to agree a fix and disclosure date with you. Please give us 90 days before disclosing publicly, or tell us if you need a different timeline. We will credit you in the fix unless you would rather stay anonymous.

## Supported versions

Only the latest commit on `main` is supported. There are no releases yet.

## What we most want to hear about

- **Forged or replayed captures**: getting a capture accepted with a reused, expired or other-device nonce; a signature that verifies over content other than what was received; an image whose recorded hash does not match the photo.
- **Status manipulation**: making a project reach `CORROBORATED` or `DISCREPANCY_FLAGGED`, or a photo reach `CRYPTO_VERIFIED` or `DERIVED_MATCH`, without meeting the rules in the README and `CLAUDE.md`. That includes counting one device as several, or getting mock-location, offline, duplicate or dev-attestation captures counted.
- **Contributor privacy (RA 10173)**: any public endpoint, page or log that reveals a device's public key, its `device_id_hash` or `phone_id_hash`, a raw manifest, or a contributor's precise location or identity.
- **Mobile app**: ways to import gallery photos, hide mock location, or extract or misuse the device signing key.
- **Classic web issues** in the API or verifier page: injection, XSS, path traversal, request smuggling, unsafe image decoding.

## Known limitations (not vulnerabilities)

These are documented gaps, not secrets. Reports that only restate them are not needed, but ideas for closing them are welcome as ordinary issues:

- Play Integrity has not been tried with real credentials yet, and App Attest is not built. With `ATTESTATION_MODE=dev`, no capture can reach `PASS` or count toward consensus.
- Play Integrity shows that Google trusts the phone and app, not that the scene is real. A phone can leave out its token: its capture is then stored as unchecked, and never counts.
- Google allows 10,000 token checks a day by default. When they run out, captures with a token wait on the phone until the server can check them.
- Rate limits are per network address and counted in memory. They slow down one source, not a distributed attack, and people behind one mobile network's address share a limit. Behind a reverse proxy, `FORWARDED_ALLOW_IPS` must name the proxy.
- Offline captures carry only the device's claimed capture time, and are labelled as lower trust for that reason.
- Perceptual hashing is weak against heavy cropping and perspective distortion, so printed or scanned copies may come back `UNLINKED_FORENSIC`.
- Maintainers are trusted to hide only spam and private content. Each decision and its reason is public at `/hidden-photos`.
- Someone who signs a copy of a photo before the real photographer submits it is recorded as the earlier capture.
- A factory reset, or another user on the same phone, gives a phone a new ID, so it can count again.
- GPS can be spoofed on rooted devices in ways the app cannot see. This is why consensus needs several devices across several days.

## Testing rules

- Test against your own local instance (`docker compose up --build api`). Do not test against a deployment you do not run.
- Use synthetic photos, coordinates and projects. Do not submit real people's photos or locations.
- Do not run denial-of-service tests, or access or change data that is not yours.

Good-faith research that follows these rules is welcome, and we will not pursue it.

This project is independent. It is not an official portal or determination of COA, DBM, DPWH or any Philippine government agency, and reports sent here do not reach any of them.
