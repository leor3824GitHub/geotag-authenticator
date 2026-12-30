# TODO

## Limits of a photo match

A match (`CRYPTO_VERIFIED` or `DERIVED_MATCH`) is technical evidence only. These limits are still open.

- [ ] **A match does not prove what the photo shows.** Someone could use the app to photograph a printed picture or a screen.
- [ ] **A code can be shown next to the wrong picture.** Anyone can copy a real code or QR beside another photo. The code's page should ask for the photo and compare it: phase 3 of [the save and share plan](docs/plans/save-and-share/README.md).
- [ ] **The phone check is not proven yet.** Play Integrity is built but has not been tried with real Google credentials, so no real capture has reached `PASS`. Setup: [mobile/README.md](mobile/README.md).
- [ ] **Cropped and printed-and-scanned copies may not match.** pHash is weak against significant cropping and perspective distortion. Test on real samples, and tune `PHASH_THRESHOLD`, before promising this.
- [ ] **A look-alike photo may match.** A separate shot that looks almost identical to a signed photo could show `DERIVED_MATCH`, with the details of the signed capture, not of the uploaded file. The check compares only the file and how the picture looks, not the project, location or date. Test on real photos how often two shots of one scene fall within `PHASH_THRESHOLD`.
