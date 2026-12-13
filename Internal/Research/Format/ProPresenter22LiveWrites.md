# External writes while ProPresenter is open

**Keep direct workspace writes offline.** On a local ProPresenter 22.2
workspace, the running app showed different revisions of different documents.
Editing slide text in ProPresenter discarded an externally committed change
to the same slide's notes. The notes were still missing after relaunch.
An atomic SQLite commit, a readable snapshot and an operation receipt all
passed before the loss.

## Scope and controls

Tested December 12, 2026 on macOS 27.0.1, arm64. The UI created a disposable
local workspace and imported four one-slide, media-free presentations on
22.1 (369164326). A pending app update installed on quit. **All external
writes and comparisons ran on 22.2 (369229837)**, verified in About ProPresenter.
The native store was schema 9, with SQLite and Loro. No Cloud workspace,
retained legacy folder or exported workspace was edited.

1. Quit the app, stop its submitted workspace helper and run the
   [native preflight](../../Testing/ProPresenterNativeAcceptance.md) with
   the updated build and helper pinned. It passed. Use the production
   `workspace set-text` writer to set the Loaded slide to `Loaded OFFLINE`.
   Relaunch with that presentation selected. The helper returned. The app,
   API and disk agreed on the control text.
2. Trigger the Loaded cue. With the UI, Network and Workspaces helpers
   running, use a one-off Swift probe confined to the disposable local
   registration. It used `NativeLocalWorkspaceWriter.prepare` and
   `commitPrepared` with the source streams checked, registration rechecked
   before commit, and normal generation-zero patch receipts. Only the
   stopped-writer requirement was omitted for the experiment. No production
   switch was added. The probe sent no notification to the app.
3. In one transaction change the slide text of Loaded, FirstOpen and
   Untouched, add `EXTERNAL NOTES` to Loaded, and rename the library playlist
   to `EXTERNAL PLAYLIST`. Consistent SQLite backups showed changes to exactly
   those four shared snapshots. Receipt count rose from 25 to 29.
   `workspace export` and `dump` confirmed all three new texts and the notes.
   `workspace contents` confirmed the new playlist name.

## What the running app read

| Case | Observation |
| --- | --- |
| Already loaded and live | The API presentation detail, current slide and in-app audience preview kept showing `Loaded OFFLINE` while disk held `Loaded EXTERNAL`. The API thumbnail was byte-identical to the control. File → Export → Presentation produced the old text and empty notes. |
| Clear, retrigger and reselect | After 72 seconds the API was still stale. Clearing the slide layer and triggering the same cue again produced the old text. Switching away and back and entering Reflow also showed the old text. |
| FirstOpen | First selected in this app session after the transaction. The thumbnail, presentation detail, triggered slide status and audience preview all showed `FirstOpen EXTERNAL`. |
| Playlist | The sidebar and API still said `Playlist` more than three minutes later, immediately before quit. Both showed `EXTERNAL PLAYLIST` on relaunch. |
| Untouched | Left unselected until relaunch. Its snapshot survived byte-for-byte and the app showed `Untouched EXTERNAL`. |

Visual checks used ProPresenter's Show thumbnails and audience preview,
plus the API thumbnail and slide status. No Syphon source was available
for an independent output capture. A slide already on screen remaining
unchanged would be inconclusive by itself. The fresh trigger, editor and
native export independently demonstrated the stale read.

## Independent fields and lost history

On Loaded, Reflow initially showed the offline control. The next native
snapshot already lacked the external notes and still had the old text.
After the text edit settled, both disk and native export contained
`Loaded NATIVE` with no notes. The first observation did not isolate which
UI action published the earlier snapshot.

To separate an actual text conflict from loss of a different field, select
FirstOpen again and let native writes settle. Change **only** its slide
notes externally to `ONLY NOTES CHANGED`. Read them back from disk.
The running API still returned empty notes. Opening Reflow, waiting and
selecting the text left the committed snapshot intact. Replace only the
slide text with `FirstOpen NATIVE`. The next native write removed the
external notes. The change persisted through normal quit and relaunch.
The API, disk and a fresh native Presentation export all confirmed the
new text and absent notes.

| Shared presentation | After external write | After native edit and relaunch |
| --- | --- | --- |
| Loaded | `476108e256` | `786e60a56d` |
| FirstOpen, notes-only repeat | `67936d760d` | `ef8a851f5e` |

Values are snapshot SHA-256 prefixes. The SQLite integrity check passed
and stored snapshot hashes and byte counts matched. Both external patch
receipts remained, but the final Loro version vectors excluded the
corresponding external operations. FirstOpen retained its earlier external
text history from before selection. Compare decoded vectors with
`includesVv` or `eq` because peer ordering in the encoded bytes can change
on reopen. A persisted receipt alone cannot establish that a later save
kept that edit.

## UI closed with the helper still running

Normal quit left the same Workspaces helper process running across relaunch.
No open handle to this workspace's document database was visible in
`lsof` at the check. A separate direct text change to the fourth,
previously unselected presentation survived and appeared on relaunch.
The [follow-up helper trials](ProPresenter22BackgroundHelpers.md) repeat
the notes and native save sequence with the app closed during the write.
The production CLI requires the app to stay closed during document edits.
Use native import for changes while the app is open.
The original workspace and selection were restored and the test workspace
was moved to Trash.
