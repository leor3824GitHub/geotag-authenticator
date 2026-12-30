# Phase 5: Project suggestion in the camera

[Back to the plan](README.md)

**Goal:** when someone opens the camera without a project, offer the one they are standing at.

## Behavior
- Compare the current position with the projects saved in phase 4, on the phone. This works offline and sends nothing extra.
- Suggest a project when the distance is within its area plus the GPS accuracy, the same test the server uses.
- **One match:** "Are you at {project}?" with **Yes** and **Choose another**.
- **Several matches:** a list, nearest first.
- **None:** no suggestion. The person can search, or continue without a project.
- **Never link a project without a tap.** A wrong link would put evidence on the wrong project.
- Do not suggest anything while the GPS is too inaccurate to take a photo, or when the phone reports a simulated location.
- Do not block the shutter. The person can take the photo first and choose the project in the review step.
- Projects without a pin are never suggested, but can be found by search.

## Nonce rules
A nonce requested for a project works only for that project. A nonce requested without one works for any project. The server also refuses a capture taken more than 2 minutes before its nonce was issued, so **a new nonce cannot rescue a photo that was already taken**.

| Situation | What the app does |
| --- | --- |
| Camera opened without a project | Request the nonce without a project. Any later choice stays online. |
| Project changed before the photo | Discard a nonce tied to the old project and request a new one |
| Project changed after the photo, nonce without a project | Keep the nonce |
| Project changed after the photo, nonce tied to the old project | Offer **Retake**, or continue as an offline capture with the lower-trust notice |

Nothing can be changed after signing.

## Report question
The review step asks "What did you see?" only when a project is set. If the project changes, clear the answer, because it described another project.

## Files
`mobile/lib/capture_screen.dart`, `mobile/lib/language.dart`, and a new file for the matching logic, kept free of Flutter code so that it is easy to test

## Tests
- Just inside and just outside the area, with and without the accuracy margin.
- The phone and the server agree on shared test positions near the edge. The formulas differ slightly, so the server's answer remains the one that counts.
- One match, overlapping matches, none, no saved projects.
- No suggestion for simulated or inaccurate locations.
- Every row of the nonce table.
- Changing the project clears the report.
- On a device with the running backend: a suggested project is confirmed, sent and shown on the right project page.

## Done when
- At a synthetic project's location, a person can go from opening the camera to a signed, correctly linked photo with one extra tap.

## Next
The field test in `CLAUDE.md` should then measure how often the suggestion is right, and whether the 200 m default area is too wide where projects are close together.
