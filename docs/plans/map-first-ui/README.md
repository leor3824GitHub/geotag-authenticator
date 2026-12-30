# Map-first UI plan

**Status:** proposed on 2026-12-30. All five phases are built. The field test is next.

People should start from "what is being built near me?", not from an ID they have to type. This plan makes the web verifier and the phone app open on a map of projects, using the locally imported Project DIME export.

The hard rules in [CLAUDE.md](../../../CLAUDE.md) apply to every phase.

## Phases

Each phase can be used and tested on its own. Build them in order.

| Phase | Result | Depends on |
| --- | --- | --- |
| [1. Project data and IDs](phase-1-project-data.md) | Every exported project is searchable, by project code or contract ID | None |
| [2. Map and filter API](phase-2-map-api.md) | Clusters, pins and filters served by the backend | 1 |
| [3. Web map](phase-3-web.md) | Full map, filters and richer project pages | 2 |
| [4. Phone: Nearby and My photos](phase-4-phone-nearby.md) | Find a project on the phone and photograph it without typing | 2 |
| [5. Project suggestion in the camera](phase-5-camera-suggestion.md) | The camera offers the project you are standing at | 4 |

## What the data shows

Measured on the DIME export of 2026-12-30.

| Finding | Effect |
| --- | --- |
| We store the DIME **project code** (`P01000091VS`) in `contract_id`. The app asks for the **contract ID** (`26HO0056`), so no imported project can be found by it. | Store both, and look up by either |
| 9,128 projects are exported and 3,878 imported. 5,198 have no coordinates; 52 have components more than 1 km from their center. | Allow projects without a pin |
| Each project has one contract, but 18 contract IDs cover 70 projects. | One contract ID can return several projects |
| Project codes and contract IDs never overlap, even ignoring case. | One lookup can safely accept both |
| For shared contracts, the contract cost is the same on every project. | Label it as the cost of the whole contract, and never add it up |
| 23 projects have more than one city, and 11 more than one type. 437 have no region and 456 no city. | Store cities and types as lists, and offer "Not stated" as a filter |
| Allotment, obligation and disbursement are always 0.00. | Do not import or show them |

## Decisions (2026-12-30)

| Question | Decision | Affects |
| --- | --- | --- |
| Where may contractor names appear? | Nowhere for now, and they are not imported. Some can identify a person. Reconsider after a legal check. | Phases 1–3 |
| Show projects that have no pin? | Yes, labeled "No recorded location". | All phases |

## Fixed choices

- **`contract_id` keeps holding the project code.** It is part of the signed manifest and the key of existing captures. The real contract ID goes in a new column, `source_contract_id`. The manifest format does not change.
- **The server groups pins.** Web and phone then share one implementation, and Leaflet stays the web page's only library.
- **Pins show only "has signed photos" or "none yet".** `CORROBORATED` cannot occur until Play Integrity is set up. `DISCREPANCY_FLAGGED` stays on the project page, next to its explanation, and never colors a pin.
- **No scores or "red flags"** are derived from cost, dates or contractor.

## Check before relying on this

- **Billboards.** Confirm on one or two real billboards that the printed ID is the export's contract ID. The plan assumes so.
- **DIME's terms.** Nobody has checked yet whether they allow public display of these fields. Settle this before any public deployment.
- **Rate limiting.** Built in `backend/ratelimit.py`, per network address. Check the limits against real use, since many phones can share a mobile network's address.
- **OpenStreetMap tiles.** The public tile servers are for light use. Choose a tile provider before a wide release.

## For every phase

1. Use synthetic projects and photos in tests, seed samples and screenshots.
2. Add English and Filipino text together.
3. Run the `run-checks` skill, then the `code-reviewer` agent. Phases 1, 2, 4 and 5 also get the `security-reviewer` agent.
4. Update `CLAUDE.md`: current state, API table and any rule that changed.

## Changes made during review

The first version of this plan was checked against the code. These points changed:

- **Missing pins would have shown a false caution.** For a project without a pin, the web page would have said the photo was "outside the project area", or failed to draw. Phase 1 now fixes this together with the data change.
- **Changing the project after taking a photo cannot always stay online.** A new nonce is issued after the photo was taken, so the server can refuse the capture time. Phase 5 has the corrected rule.
- **The phone has two tabs and a camera button, not three tabs.** A camera tab would keep the camera and GPS running in the background.
- **Offline photos with a shared contract ID need a way out.** The server cannot pick a project, so the person chooses one and the phone signs again (phase 4).
- **Contractor names were dropped** from the first version, for privacy.
