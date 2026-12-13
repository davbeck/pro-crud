# Local document writes after quitting ProPresenter 22.2

**The two background helpers could stay running during the local document
edits tested here.** All 11 external changes to document histories survived
subsequent native saves. The same slide-notes test with
[ProPresenter open](ProPresenter22LiveWrites.md) lost the notes.

These trials informed the CLI's exception for local document writes.
Cloud synchronization, direct media-store writes and launching the app
during a transaction remain untested.

## What stayed open

On December 12, 2026, ProPresenter 22.2 (369229837) on macOS 27.0.1,
arm64, was signed out. A fresh disposable workspace was registered as
local with no Cloud ID. Its document database used schema 9. Normal quit
left both the launchd Workspaces service and its Snapshots child running.
Before the exception, the writer refused even a request for the current text value
and identified both processes.

For the control, stop the submitted helper job once and run the
[pinned preflight](../../Testing/ProPresenterNativeAcceptance.md) with
a CCLI title edit. Relaunching restored both processes. The same two PIDs
remained throughout the subsequent quit, edit and reopen trials.

| Process | Observed handles for the test workspace |
| --- | --- |
| ProPresenter | DocumentStore SQLite database, registry and their WAL and shared memory files while open. These handles disappeared on quit. |
| Network helper | Exited with the app. |
| Workspaces helper | Held `MediaStore/LOCK` and media-store files even after quit. No observed handle to the document database or registry. |
| Snapshots child | No observed handle to the document database or registry. |

Sampled `ps` and `lsof` about every 750 ms in two windows totaling
roughly six minutes. Of 479 complete samples, 235 showed only Workspaces
and Snapshots among the ProPresenter processes. Workspaces held the
test media lock in all 479. The main app was the only observed owner
of a handle to the test document database. The first sampler stopped
during a relaunch and was restarted. Two further incomplete samples
were excluded. These are observations of open files, not a continuous
trace of I/O.

## Procedure and results

Import four one-slide presentations. Select Loaded, edit its text in
Reflow, verify the native save and quit with it selected. Use a private
Swift probe restricted to the disposable root, local registration and
identified helper pair. Check that both helpers are present and other
ProPresenter writers absent before preparation and again before commit.
Use the existing `NativeLocalWorkspaceWriter.prepare` and `commitPrepared`
with the complete stream read set and generation-zero patch receipts.
Reprepare each batch on a fresh read and require zero additional patches.
The probe left production process checks unchanged during the trials.

| Batch | Changes while the app was closed | Receipts |
| --- | --- | --- |
| 1 | Change only the selected slide's notes. Replace text in two other presentations. Rename a library playlist and one Theme template. | 24 → 29 |
| 2 | Replace the selected slide's text and notes together. Rename a cue group in another presentation and add a playlist header. | 31 → 34 |
| 3 | Set the selected presentation's CCLI title, change the other presentation's notes and rename the playlist again. | 34 → 37 |

**First reopen.** The API returned the changed slide text and notes,
playlist name and template name. Edit only Loaded's text in Reflow.
The native save, API and File → Export → Presentation all retained
`Helper notes ONE` alongside `Loaded NATIVE ONE`. This repeats the
independent-field test that failed with the UI running during the write.

**Second quit.** Start batch 2 as soon as the main app and Network helper
have exited and the database and registry have closed cleanly. The Swift
probe finished about 0.65 seconds after detecting the helper pair alone.
The main database was byte-identical to the post-write copy 48 seconds
later. Apply batch 3 during that same closed interval, about 57 seconds
after batch 2.

**Second reopen.** The new playlist name and header, group name, slide
text, notes and previous template rename were visible through ProPresenter.
Edit Loaded's text again. The native export contained `Loaded NATIVE TWO`,
`Helper notes TWO` and `Helper title THREE`. Both exports passed validation.

Only the intended five, three and three shared rows changed in the
respective transactions. Registry hashes stayed stable across the writes.
The fourth presentation served as an unchanged control. SQLite integrity,
snapshot lengths and SHA-256 checks passed. Compare the final decoded
Loro version vector of each stream to each external receipt with
`includesVv`. Equality is unnecessary when another edit extended the
history. All 11 receipts remained and their vectors matched the original
commits. After a third quit and launch, four final vectors equaled the
corresponding receipt vectors and seven extended them. The external notes
and title were still present with the last native text. The original
workspace, playlist and presentation selection were restored and the
disposable workspace was moved to Trash.

## Production CLI check

After updating the process check, run `workspace set-copyright-title` on a
private copy of the first closed database with a matching test registry.
With 22.2 open, the CLI reported the app and Network helper and left the
receipt count at 24. Quit normally, leaving the same Workspaces and Snapshots
PIDs running. A second test registry with a Cloud ID was rejected. The
local registry allowed the edit, adding one receipt. An identical retry
reported no change. The title appeared in a fresh `workspace export`.
After relaunch, another edit was blocked, the receipt count stayed at 25,
SQLite integrity passed and the export was byte-identical. This check
exercised the local registration check without connecting to Cloud.

## Implications for the writer

The CLI identifies the current user's launchd service by its full path
under `Library/Application Support/RenewedVision/ProPresenter/Helpers/Workspaces`.
macOS reported only the name of the Snapshots child, so the CLI also checks
its user and parent PID. The main app, other writers and Cloud roots still
block document edits. The transaction retains its registration, revision
and pre-commit checks. The pinned contributor preflight continues to require
all helpers to stop.

An idle helper's presence alone did not predict loss here. Sampling cannot
rule out brief file access or guarantee exclusive ownership during startup.
The observed media lock is a separate reason to keep direct MediaStore
writes out of scope.
