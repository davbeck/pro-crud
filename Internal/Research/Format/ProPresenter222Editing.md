# ProPresenter 22.2 editing trials

The authorized local persistence workspace was selected in ProPresenter,
then checked against its registry entry. The offline harness verified
ProPresenter 22.2 (369229837), team 97GAAZ6CPX, macOS 27.0.1 (26A434) on
arm64, and the installed Workspaces executable with SHA-256
8bf69e14f6aa0616a6c73f4b550d9eb3cbf68042f0e303bf06874682d9227bce.
Document storage used sqlite-v1 schema 9, with Loro Swift 1.13.3 in the
CLI. Later production writes allowed the qualified background Workspaces
service and its Snapshots child. ProPresenter was closed for writes.
The [recorded histories and manifests](../../../Fixtures/ProPresenter22/Native/Editing22.2)
contain only test documents. Use these local trials for both workspace
modes under the [editing plan](../../Plans/ProPresenter22EditingParity.md).
[External edits already sync](ProPresenter22CloudSync.md). The native
application owns remote delivery and reconciliation.

## Native controls

Created a library and a 1920 by 1080 presentation in the app. Duplicated,
renamed and removed the duplicate. The stored Presentation name stayed
empty. Its catalog name lived in the collection path and LibraryData URL.
The display path used decomposed Unicode. The unique key composed accented
characters and folded Straße to strasse. The document path omitted the
extension. The LibraryData member used a local root 10 URL with a Libraries/
prefix and .pro suffix. The duplicate received new document, group, cue,
action, slide and text-element IDs. Cue-map keys and placements agreed.
Creation added a ready document with a missing shared vector and reason 2.
Removal dropped the collection row, left prior receipts, and changed the
library list. The CLI retains a separate recovery image for its own removals.

The 22.2 schema adds client playlist shell items. Using the pinned 22.2
descriptor set removed the six previously unmapped client entries in this
workspace. A traversal of all 89 streams with the native control present
reported no uninspected sources. Keyboard modifiers, clear targets, mapped
audio indices and provider group names used atomic arrays. UUID order
collections with the explicit container annotation used movable lists.
The storage forms were checked directly on imported histories.

## Shared and client transaction

The mixed manifest creates a shared timer and its client configuration,
inserts a timer action into a native macro, duplicates that macro, renames
the copy, changes a slide element's position and name, and sets its text.
Preflight accepted eight operations. Comparing the database to the prior
backup showed four changed rows and four new receipts. Retrying the same
batch returned all eight operations as replayed. Attempting to delete the
timer alone failed preflight on a macro reference.

The reopened app showed both macro actions targeting Parity Countdown,
00:03:10 and Allows Overrun enabled. The slide editor displayed Native
workspace editing, the Parity Text element at X 193 and Y 100, and the
original 1620 by 880 size. Disabled Allows Overrun and entered Parity
Native Follow-up in the native CCLI inspector. After quitting, readback
retained the duration, updated flag, element position, text and title.
ProPresenter also materialized a disabled black background when editing
the title. A second CLI replay preserved the native continuation.

## Catalog and placement transaction

The catalog manifest added a second library, authored a presentation,
named its group, added a repeated arrangement, changed its CCLI title,
duplicated it and the native control, created a Theme, created a playlist
with a linked arrangement, changed the client expansion state, moved
the original to the other library, and exercised a no-op reorder. The
move rewrote its LibraryData member and playlist URL. A subsequent move
with the restrictive reference policy was rejected with the exact consumer.
Removed the additional copy of the native control before launching the app.

The native library showed the relocated original and no removed copy. The
playlist showed First Relocated with the Repeat arrangement in the correct
library. Selecting the item displayed two Opening slide thumbnails with
the authored text. The new library contained Second. Its editor showed the
Opening group, Published by pro-crud and the prior CCLI title. Changed only
that duplicate's title to Native continued duplicate and saved. After quit,
the original retained its original semantic content and the copy retained
the native change and the default disabled background. The Theme history
was unchanged. The CLI restored the removed document from the recorded
removal receipt. After another restart, Third appeared under the original
library and opened as a presentation. Selected only ProCRUD Parity Theme
in Export Themes. ProPresenter reported a reopened 961-byte Theme with
no compatibility warnings, media or media references. The fixture keeps
the unmodified document payload without the machine-specific manifest.
