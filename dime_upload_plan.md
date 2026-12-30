# Plan: contributing Project DIME data through the web page

Status: all five steps are built. Sign-in has been tried with a real GitHub account, but not with Google.

## Goal

Contributors can upload a Project DIME export they downloaded by hand. The server shows what it would change, a maintainer approves or rejects it, and a public log records who uploaded it and what changed.

This tool stays read-only toward DIME: it never contacts the site or writes back to it. Showing DIME data does not make this an official portal or determination of DBM or any agency.

## Decided

- Nothing changes until a maintainer approves.
- Uploads are logged publicly: who uploaded, and what was added or changed.
- Projects are matched by **project code** only.
- Contract Cost is the cost figure to use.

| Uploaded project | Result |
| --- | --- |
| New code | Added |
| Same code, nothing different | Skipped as a duplicate |
| Same code, something different | Changed, with old and new values; moved pins listed first |
| New code, but the same name or pin as another project | Flagged for the maintainer, not rejected |
| The project area, or a contract ID, changed or is shared | Flagged, and listed first if the project has signed photos |
| Export older than the stored record | Flagged, so old data does not silently replace newer data |
| Stored project missing from the upload | Reported, never deleted |

Names and pins cannot decide a match. In the export of 2026-12-30 (9,128 projects), 4 projects share a name with another and 20 share an exact pin.

## How it works

1. **Sign in.** The contributor signs in and is told that their username will appear in the public log.
2. **Upload** the export ZIP. The server checks its size, files and columns, then converts it with the existing importer. Contractor names are dropped here and never stored.
3. **Preview.** The server compares the result with the database and saves it as a pending upload.
4. **Review.** A maintainer sees the summary, moved pins and flags, then approves or rejects with a reason.
5. **Apply.** Approval writes all changes in one transaction. If the database has changed since the preview, the approval is refused and the preview is rebuilt. It is also refused if another project has since taken one of the upload's IDs.
6. **Log.** The upload appears in the public log.
7. **Undo.** A maintainer can restore the old values. This is refused if a later upload changed the same projects, or uses an ID that the undo would bring back. An added project that already has captures is marked as withdrawn: its pin is removed, it leaves the search, map and filters, and it takes no new captures. Its page stays, with a warning, for people who follow a photo to it. A later approved upload can bring it back.

Review cannot prove that a file is genuine. The maintainer should compare it with their own DIME download, above all for moved pins, because pins affect project statuses.

## Work, in order

### 1. Importer safeguards

- Stop when a file lacks a required column.
- Keep the previous seed file when no project converts.
- Compare a new import with the previous seed file, using the table above.

These are written in `backend/tools/import_dime.py`. They work from the command line and do not wait for approval.

### 2. Database and startup

- Add tables for uploads (uploader, export date, file SHA-256, state, reviewer, reason, times) and for their changes (project code, old and new values).
- **Keep approved uploads across restarts.** The server remembers the seed file it loaded last, and loads it again only when the file changes. Loading a different seed file still overwrites approved changes to the projects in it.
- Include `backend/tools/` in the runtime image, so that the server can use the same conversion and comparison code.
- Change the project rule that only the seed loader writes to `projects`: approved uploads may too.

### 3. Sign-in

- GitHub sign-in first, so "who" is a real account and no passwords are stored. Ask GitHub for public identity only.
- Google sign-in is proposed second, for contributors without GitHub. Ask only for the account ID, not for email or contacts.
- Facebook is not planned for now: it adds app review and data deletion duties for little gain.
- Contributors choose the name shown in the public log, so that a real name is never published by default.
- Store the provider's permanent account ID, because names can change.
- List maintainers by account number in the server's settings.
- Keep the client secret in `.env`, never in the repository.
- Protect every sign-in and form against cross-site request forgery.

### 4. Upload, review and undo

| Endpoint | Who | Behavior |
| --- | --- | --- |
| `POST /v1/uploads` | Signed in | Accepts an export and returns its preview |
| `GET /v1/uploads/{id}` | Uploader, maintainers | Shows the preview and flags |
| `POST /v1/uploads/{id}/approve` | Maintainers | Applies the changes |
| `POST /v1/uploads/{id}/reject` | Maintainers | Closes it with a reason |
| `POST /v1/uploads/{id}/undo` | Maintainers | Restores the old values |
| `GET /v1/upload-log` | Everyone | Lists approved and undone uploads |

- Limit upload size, unpacked size, row count and pending uploads per person. Also limit how many files a person can send each hour, counting refused ones, because reading each file is costly.
- Reject a file whose SHA-256 matches one already pending or approved.
- Judge pins against the whole database, not only the upload. The check for pins crowded at an office misses them in a partial export.
- Show uploaded text as text, never as HTML.

### 5. Web pages

An upload page with the preview, a review page for maintainers, and the public log.

## Public log

Shown: uploader's username, approver's username, dates, export date, file SHA-256, counts, and the project codes and fields changed.

Not shown: the raw CSV files (DIME's terms still apply), contractor names, or rejected uploads.

The raw files are discarded after conversion. Usernames are personal data under RA 10173, so the notice comes before upload, and there must be a way to ask for removal.

## Tests

- Each row of the matching table, including identical export dates and one day older.
- A signed-out visitor cannot upload; a contributor cannot approve, reject or undo.
- Nothing changes before approval, after rejection, or when applying fails partway.
- A stale preview is refused, and two approvals at once apply only once.
- Undo restores the old values, and is refused after a later change.
- Approved changes survive a server restart.
- Oversized files, unpacking bombs, missing columns and repeated files are refused.
- Contractor names appear in no table, response or log.
- All files and projects used in tests are synthetic.

## Also decided

| Question | Decision |
| --- | --- |
| Is GitHub sign-in acceptable? | Yes |
| May a maintainer approve their own upload? | Yes while there is only one maintainer, marked in the log |
| Is a partial export (one region, for example) accepted? | Yes, since missing projects are never deleted |
| How long are rejected uploads kept? | 30 days, for the uploader to see the reason |
