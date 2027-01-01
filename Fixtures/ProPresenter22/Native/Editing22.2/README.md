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
