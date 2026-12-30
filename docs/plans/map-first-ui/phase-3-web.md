# Phase 3: Web map

[Back to the plan](README.md)

**Goal:** `/projects` becomes a full map with filters, and project pages show what the source says next to the photo evidence.

It stays a single `web/index.html` with Leaflet as its only library.

## Layout

| Screen | Wide | Narrow |
| --- | --- | --- |
| Find a project | Results panel beside a full-height map | Full map with a pull-up results list |
| Filters | Row above the results | "Filters" button with a count of active ones |
| Project | Details beside the map | Map on top, details below |

"Check a photo" stays one click away on every screen, and `/` and `/v/{code}` keep working as they do now.

## Find a project
- Clusters show their count, and clicking one zooms in. Projects at the same point open a list.
- Pins differ by **shape and label** as well as color: "has signed photos" or "no signed photos yet".
- The list and the map use the same filters. The list also offers "Search this area" after the map moves.
- Projects without a pin appear in the list under "No recorded location", with a count.
- Filters are saved in the URL so that a view can be shared. **The person's location and the map position are not**, because a shared link could reveal where they were.
- Show loading, empty and error states, with a button that clears the filters.

## Project page
1. Name, type and place
2. **Photo evidence:** public status with its explanation, then signed captures with code, date and cautions
3. **From Project DIME:** contract ID, project code, office, contract status with its date, cost, target and actual dates, source and retrieval date

- Keep the two blocks visually separate, so that a photo status never reads as a judgment of the people behind the contract.
- Label the cost "Cost of the whole contract". If other projects share the contract, say so and link to them.
- A passed target date is shown as a date only, with no "late" label.
- Show no photos. The server hashes and discards them, so there is no gallery.

### New endpoint
`GET /v1/projects/{contract_id}/captures` returns a page of captures, newest first. It gives the capture day only, not the time, position or anything that links captures from one device. The page for each code already shows its details.

## Accessibility and resilience
- Everything on the map can also be reached through the list by keyboard.
- The pull-up list works with buttons as well as dragging.
- Respect the reduced motion setting.
- If the map cannot load, the list and filters still work.

## Tests
- The existing rules still pass: no `innerHTML`, complete Filipino text and no verdict wording.
- The new endpoint is covered by the device privacy test in `test_rules.py`, and its paging is stable.
- Browser check at desktop and phone widths: filters, Back button, shared URL, a project without a pin, a shared contract, blocked map tiles and keyboard only.

## Done when
- A person can go from the national map to a project's page without typing.
- The screenshots in `docs/screenshots/` are replaced, using synthetic projects only.
