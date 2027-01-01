# ProPresenter 22.2 native editing

These are standalone, disposable documents from the local editing trial on
macOS 27.0.1 (26A434), ProPresenter 22.2 (369229837), storage schema 9.
[Trial notes](../../../../Internal/Research/Format/ProPresenter222Editing.md)
record the controls and verification steps. No registry, account data,
workspace database or external media are included.

| File | Source |
| --- | --- |
| blank.loro | New blank presentation saved in ProPresenter |
| duplicate.loro | ProPresenter duplicate of the blank, before deletion |
| mixed.json | Eight operations using the blank, timer overlays and a test macro |
| cli.loro | Presentation immediately after the mixed CLI transaction |
| continued.loro | Same history after opening, changing the CCLI title and saving in ProPresenter |
| catalog.json | Creation, duplication, arrangement, playlist and move operations |
| authored.loro, relocated.loro | CLI-created presentation after the move and again after opening the linked arrangement in ProPresenter |
| copied.loro, copied-continued.loro | CLI duplicate before and after a native edit to the duplicate alone |
| theme.loro | CLI-created Theme document |
| reexported-Theme | Unmodified Theme payload from the app's export of that collection |
| structure.json | 17-step authoring batch against a new Default library |
| master.loro | First Light before first open, with a root-level cue |
| master-continued.loro | First Light after selecting Double, changing the title and saving in 22.2 |
| merged-continued.loro, replaced-continued.loro | Imported and merged 12-slide presentation after choosing Master in the app, then the same document with a six-slide replacement and subsequent CCLI edit |
| media.json, media-continued.loro | CLI background action and flipped fill using the same test PNG, followed by a native CCLI edit. The path is relative to this fixture directory |
| video-continued.loro | New presentation with a foreground video action, 1.5 second in point and a title edited in ProPresenter |
| First Light.pro | Native Presentation export after that save |
| First Light-1.png, First Light-2.png, First Light-6.png | Export → Slide Images, PNG without background, 1920×1080, the three distinct Master images from that same save |

The manifests omit the local workspace ID. They identify the original
test streams and are inputs for fixture tests, not commands for another
user's workspace.

## Studio

The sequential Studio histories use the same 22.2 build and schema. The
three PNGs are untouched exports at 1920×1080 with Avenir Next installed.

| File | Source |
| --- | --- |
| design.json, design.loro | CLI authoring in Default, including all eleven native shape types and a five-step object and paragraph schedule |
| style.json, style.loro | Seven CLI edits to the design, including partial RTF styling, a custom capitalization range and a delayed child |
| style-continued.loro | The same history after creating a continuation slide with Return in the native editor |
| front.json, front.loro | CLI reordering and underlined text on the continuation slide |
| Studio.pro, Studio/1.png through Studio/3.png | File → Export → Presentation and Slide Images from front.loro, PNG without slide background, Include Media Actions on |
| underline.loro | The same document after setting Underline in ProPresenter on slides two and three, with Build From set to the first and third items respectively |

## Text geometry

`typography.loro` and `line-heights.loro` are the two saved CLI presentations
opened in ProPresenter 22.2 (369229837) on macOS 27.0.1. The four 1920×1080
PNG files are untouched **File → Export → Slide Images** results without the
slide background and with Include Media Actions enabled. The file suffix
identifies the one-based slide. `typography-1` and `typography-3` cover Avenir
Next Italic sizes and fractional bounds. `line-heights-1` and `line-heights-2`
compare Helvetica Neue Bold Italic with explicit and fallback Apple Color
Emoji. See the [complete eight-slide comparison](../../../../Internal/Research/Format/RenderingIssues/README.md#native-22-glyph-coverage)
for the other four diagnostic slides and observed edge differences.

## Studio Forms and Studio Verse

| File | Source |
| --- | --- |
| art.json, studio-theme.loro | Four templates authored by CLI from the Studio control in underline.loro. ProPresenter left the Theme history byte-identical after export |
| verse.loro | CLI application of Poem to two canvas sizes and reflow of the first text slot |
| verse-continued.loro | Native title save after reopening the four slides |
| Studio Forms.proTheme, Studio Verse.pro | File → Export → Themes (Studio Forms alone) and Presentation after the native save |
| join.json, verse-joined.loro | Joining three slots on the same history with the CLI |
| link.json, show.json | CLI manifests for a Message and a copy of the disposable Look. Tests reconstruct the source screen, Look and empty Message list using their recorded IDs |

## Playlist and automation controls

The source is the disposable 22.2 copy described in
[the trial notes](../../../../Internal/Research/Format/ProPresenter222Editing.md).
All saved histories were captured with ProPresenter closed.

| Files | Source |
| --- | --- |
| before-plays, plays, input and natives histories | The same library, audio, media and template trees before and after tree.json, clips.json and video-input.json, then native rename, duplicate and continuation trials. The two Messages histories record the previously linked Studio Prompt. |
| Quiet Tone.m4a | Original short generated audio source for the disposable audio playlist |
| controls-before and controls histories, controls.json | CLI batch across ten shared and client streams on the copy |
| controls-native histories | Changed streams after editing devices, shortcuts, macros and repeating events in ProPresenter. shortcuts.json reproduces the assignments preceding the macro rename. split-calendar.json uses the new event UUIDs from the native trial. |
| reassigned-KeyMappings.loro | Old and current macro names with one UUID following native reassignment |
| native-actions.json and native-actions.loro | First Studio Verse cue after adding thirteen actions and hotkey U in ProPresenter. The test recreates the playlist and Look targets using their original UUIDs. |
| second-actions.loro and continued-actions.loro | CLI second cue and timeline actions on that history, followed by native Stage destination and Go to Next Timer edits |
