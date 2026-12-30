# Save and share a signed photo: plan

**Status:** proposed on 2026-12-30. Phases 1 to 3 are built. Decide on phase 4 after the field test.

**Goal:** the person who took a signed photo can keep it, and give it to others who can then check it.

Before this plan, the app deleted the photo from the phone once the server has it, and the server hashed and discarded its copy. The app had no way to save or share a photo. No copy survived, so nobody had a file that could return `CRYPTO_VERIFIED` or `DERIVED_MATCH` later.

The hard rules in [CLAUDE.md](../../../CLAUDE.md) apply to every phase.

## Phases

Build them in order. Each can be released on its own.

| Phase | Result | Changes the server? |
| --- | --- | --- |
| 1. Clean the photo before signing | A shared original carries no hidden details | No |
| 2. Keep, save and share | People can pass on the exact signed file | No |
| 3. Compare a photo with a code | Someone with a photo and a code can tell whether they belong together | No, web page only |
| 4. Printable card | Photo, code and QR on one image | Yes. Decide after the field test |

## Fixed choices

- **Share only after the server has accepted the capture.** Whoever submits a photo first is recorded as the earlier capture. Sharing sooner would let someone else sign a copy first. The code also exists only then.
- **Share the exact signed file.** Never resize, rotate or re-save it.
- **Export only.** There is still no gallery import, file picker or way to share a photo into the app.
- **The server still stores no photos.**
- **The signed manifest does not change.**

## Phase 1: Clean the photo before signing

Camera files can hold EXIF details such as the exact time and the phone model. The public record shows only the day, on purpose, so a shared original could reveal more than the record does. Cleaning after signing would change the file and break the exact match, so it must happen first.

- Remove metadata from the JPEG before it is hashed, without compressing the picture again. Keep only what is needed to show it correctly: the rotation and the color profile.
- Drop anything stored after the end of the image.
- Do this in shared Dart code, in a new file `mobile/lib/photo_file.dart`, called from `CaptureQueue.add`.
- If a file cannot be read as a JPEG, refuse to sign it and ask for another photo. Never sign it uncleaned.

**Measured on an Android 16 emulator:** the camera writes the exact time and the phone model. Files from a real phone have not been inspected.

**Tests:** time, model, GPS, comments and embedded thumbnails are gone; all rotations still display correctly; the picture data is unchanged byte for byte; broken and cut-off files are refused; the hash in the manifest is that of the cleaned file.

## Phase 2: Keep, save and share

### Keeping the photo
- After sending, keep the photo in the app's private storage until the person deletes it. It stays out of backups, as now.
- My photos shows a small picture of each one.
- Add **Delete photo, keep code**, for one capture and for all sent ones. Someone reporting a problem may not want the photos on their phone.
- Say that removing the app deletes the photos kept in it.
- Captures sent before this update have no photo. They keep their code, without the new buttons.

### Buttons on a sent capture
| Button | What it does |
| --- | --- |
| **Share photo** | Opens the phone's share sheet with the original file, and a caption with the code and link |
| **Save photo** | Opens the system's save screen, so the person chooses the place. Needs no storage permission |

- Name the file after the code, such as `VT-8K2M-9PXR.jpg`. The app's internal file name holds the exact time, so never use it.
- Keep the caption neutral: "Signed photo VT-8K2M-9PXR. Check it at {link}". It makes no claim about the project.
- Do not save to the gallery automatically. Many phones upload the gallery to a cloud account.

### Before the first share or save
Show this once, and keep it available from the menu:
- Look for faces, license plates and house numbers. The app does not blur them, and a blurred or edited copy is no longer an exact match.
- Whoever receives the photo can look up its day and approximate place, and may connect them with the person who sent it.
- Many chat apps compress photos. Send it as a file or document to keep an exact match.

### Files
`capture_queue.dart`, `my_photos_screen.dart`, `language.dart`, `main.dart`, `pubspec.yaml`, and a small interface for sharing and saving, so that tests can use a fake.

Use plugins that support Android and iOS; `share_plus` is the likely choice for sharing. Check that they add no permissions, do not alter the file, and that their temporary copies are deleted at the next start.

### Tests
- The photo stays after sending and after a restart, and is deleted on request while the code remains.
- The shared and saved files are byte for byte the signed one, named after the code.
- Waiting and refused captures offer neither button.
- A missing photo or full storage gives a clear message and never loses the code.
- On a device: take, send and save a photo, check that file on the web page, and get `CRYPTO_VERIFIED`.

## Phase 3: Compare a photo with a code

A code or QR can be copied next to any picture. Someone who scans it sees a valid record, and may take it as proof of the wrong photo. Sharing makes this more likely.

- On `/v/{code}`, say that the record belongs to one photo, and ask "Is this the photo you have?" with the usual drop area.
- A hidden capture offers no comparison, because hidden photos are left out of photo checks.
- Send the file to `POST /v1/verify/image`, and compare the returned code with the one on the page.

| Result | What the page says |
| --- | --- |
| Same code, exact | This file is the signed photo, with the record's most serious caution |
| Same file signed under an earlier code too | It is this code's photo, but an earlier capture holds the same file, with a link |
| Same code, similar | It looks like the signed photo, but may be resized, edited or another photo of a similar view |
| Another code | It matches a different capture, with a link. Similar views can cause this |
| This exact file was also signed later | Any answer above also links to that later capture |
| No match | No match with this code. It may be cropped or edited, so this does not mean the photo is false |

**Tests:** each row, a hidden capture, an exact copy signed later (`later_copy`), a failed check, and both languages.

## Phase 4: Printable card

Decide after the field test shows how well printed photos match. A border and QR change the picture, so a photo check of the whole card would probably find nothing. The server would need to find the photo inside the card, and must compare the picture itself, never trust the QR alone.

Until then, the app's share caption and QR screen cover the need.

## Documents to update

- `CLAUDE.md`: current state and the Mobile section.
- `.claude/rules/mobile.md`: it says to delete photos once the receipt is saved.
- `README.md` and `mobile/README.md`: privacy, and how to send an exact copy.
- `TODO.md`: a code shown next to an unrelated picture.

## For every phase

1. Use synthetic projects and photos.
2. Add English and Filipino text together.
3. Run the `run-checks` skill, then the `code-reviewer` and `security-reviewer` agents.

## Decision (2026-12-30)

A sent photo stays on the phone until the person deletes it. Deleting it automatically after a set time would be more private, but could lose the only original.
