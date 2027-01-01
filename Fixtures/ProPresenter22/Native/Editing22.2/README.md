# ProPresenter 22.2 native editing

These are standalone, disposable documents from the local editing trial on
macOS 27.0.1 (26A434), ProPresenter 22.2 (369229837), storage schema 9.
[Trial notes](../../../../Internal/Research/Format/ProPresenter222Editing.md)
record the controls and verification steps. No registry, account data,
workspace database, media or renderer references are included.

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

The manifests omit the local workspace ID. They identify the original
test streams and are inputs for fixture tests, not commands for another
user's workspace.
