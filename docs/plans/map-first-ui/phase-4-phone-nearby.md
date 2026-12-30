# Phase 4: Phone: Nearby and My photos

[Back to the plan](README.md)

**Goal:** find a project on the phone and photograph it without typing an ID.

## Layout
Two tabs with a camera button between them:

| Part | Content |
| --- | --- |
| **Nearby** (opens first) | Map with a pull-up list, search and filters |
| **Camera button** | Opens the current capture screen on top, without a project |
| **My photos** | Today's queue, codes and QR pop-ups |

The camera is a separate screen, not a tab, so that the camera and GPS stop when it closes.

## Try the map package first
Before building the screens, confirm that `flutter_map` works with the app's Flutter version and `material_ui`, and runs smoothly on a real phone. It should also support iOS. If it fails, stop and choose another package with the user.

## Nearby
- Use the phase 2 endpoints. Do not group pins on the phone.
- **Do not ask for location when the app opens.** Show the country map with a "Use my location" button. If permission was already given, use it. If it is refused, search and browsing still work.
- Reuse the capture screen's Android location settings, which avoid Google's extra data prompt.
- Send only rounded locations and areas. Calculate exact distances on the phone.
- Tapping a pin opens a card with the name, place, distance and signed photo count, and a **Take photo** button. The ID is filled in.
- Show the OpenStreetMap credit, and identify the app in tile requests.
- Tile requests show OpenStreetMap roughly which area is being viewed. Mention this in the app's privacy text.

## Offline
- Save the nearest 100 projects whenever Nearby loads them, in private app storage. Replace the previous set, so that no location history builds up.
- Show the saved list with its date. Map backgrounds may be blank; do not download tiles in bulk.
- Typing an ID by hand remains possible, and is checked against the saved projects first.

## My photos
- Keep today's behavior and labels, including the offline caution.
- For a capture refused with `project_ambiguous`, offer **Choose project**. The phone then signs the capture again with the chosen project code and sends it. This is safe because the server stored nothing.
- If its nonce has expired by then, the existing `nonce_invalid` handling turns it into an offline capture.
- Mark the state on the tab when captures are waiting or were refused.

## Files
`mobile/pubspec.yaml`, `mobile/lib/main.dart`, `home_screen.dart` (split into Nearby and My photos), `api.dart`, `capture_queue.dart`, `language.dart`, and a new file for saved projects

## Tests
- Locations and areas are rounded before being sent, including negative numbers and values already on the grid.
- Saved projects are replaced, survive a restart, and are ignored if the file is damaged.
- Permission refused, no connection, empty results and a project without a pin.
- Choosing a project signs again with the right ID and keeps the photo, time and location unchanged.
- The Filipino text and wording tests pass.
- On a device: map scrolling, permission prompts, and that the camera stops after closing.

## Done when
- With a connection, a person can open the app, pick a nearby project and send a photo without typing.
- In airplane mode, the same works from the saved list and the photo is labeled as offline.
