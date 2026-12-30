# TODO

## Limits of a photo match

A match (`CRYPTO_VERIFIED` or `DERIVED_MATCH`) is technical evidence only. These limits are still open.

- [ ] **A match does not prove what the photo shows.** Someone could use the app to photograph a printed picture or a screen.
- [ ] **The phone check is not proven yet.** Play Integrity is built but has not been tried with real Google credentials, so no real capture has reached `PASS`. Setup: [mobile/README.md](mobile/README.md).
- [ ] **Cropped and printed-and-scanned copies may not match.** pHash is weak against significant cropping and perspective distortion. Test on real samples, and tune `PHASH_THRESHOLD`, before promising this.
- [ ] **A look-alike or edited photo may match.** A separate shot that looks almost identical to a signed photo, or a copy with a small edit such as changed sign text or a painted-out crack, could show `DERIVED_MATCH`, with the details of the signed capture, not of the uploaded file. The check compares only the file and how the picture looks, not the project, location or date. Test on real photos how often two shots of one scene, and small edits, fall within `PHASH_THRESHOLD`.
