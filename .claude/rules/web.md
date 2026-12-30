---
paths:
  - "web/**"
---

# Web Verifier Rules

- Keep it a single `web/index.html` with no build step. Leaflet is the only library; pin its version and keep the `integrity` hash.
- Insert API data as text, using the `el()` helper or `textContent`. Never use `innerHTML`. Allow only `http(s)` links from data.
- Show every caution that applies: attestation, mock location, offline, geofence, duplicate. A match must never look unconditional.
- Label contributor reports as one person's view, not a finding.
- Keep the disclaimer visible, and keep the OpenStreetMap attribution on the map.
- Keep the referrer policy at `strict-origin-when-cross-origin`: OpenStreetMap needs an origin, but must not receive verification codes.
- Results must still read correctly if the map cannot load.
- Mark map points by shape and label as well as color. Keep keyboard focus visible.
- Only the latest request may update the page (see `run()`).
- Write plain, sentence-case text for the public. Show times in Manila time.
