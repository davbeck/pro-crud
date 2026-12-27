---
name: pro-crud
description: Design, create, inspect, edit, package, document, and render ProPresenter presentations, themes, playlists, workspaces, and bundles with the pro-crud CLI. Use for audience-slide design and readability guidance, background selection or generation, reusable templates, or any work with .pro, .proTheme, .proPlaylist, .probundle, and related ProPresenter document formats.
---

# ProCRUD

Use `pro-crud` for ProPresenter document work. Run `pro-crud --help` and the
relevant subcommand's `--help` before constructing a command; do not guess flags
or component paths.

## Choose the workspace

Run `pro-crud workspace inspect /exact/root` before using workspace paths.
Choose the root the user intends to change. The installed app version, a
display name, or an old preference alone cannot identify that workspace.

- **`native-loro-sqlite`** — Edit supported ProPresenter 22.x documents
  directly with `workspace` commands. No export or import is needed. Check
  for `nativeStoreError` before proceeding. Never edit leftover files inside
  a native root or substitute a similarly named legacy workspace.
- **`legacy-protobuf`** — This can be the working library of an older
  ProPresenter version or a workspace awaiting migration. Select the actual
  file under `Libraries/`, `Playlists/`, or `Themes/` and use the
  [file workflow](#raw-documents-and-archives). The layout alone says
  nothing about whether the workspace was exported.
- **`legacy-export`** — A Legacy Workspace export manifest is present.
  Select individual files here only when this is the intended target.
  Changes in an export or a retained pre-migration workspace stay separate
  from any other workspace.
- **`expanded-export`** — Use the [file workflow](#raw-documents-and-archives)
  for the extracted document.
- **`unrecognized`** — Verify the root before writing.

For legacy macOS registration hints, use `workspace discover --preferences
PLIST_PATH`. Inspect the chosen root even if a preference marks it active.
For a standalone document or bundle, go to [Raw documents and archives](#raw-documents-and-archives).

## Direct edits in ProPresenter 22.x

1. Find the exact registration. On macOS the usual registry path is shown
   below. Match its `root` and `localID` to the requested root and the
   `workspaceID` from `workspace inspect`. Discovery never selects a workspace.

   ```sh
   REGISTRY="$HOME/Library/Application Support/RenewedVision/ProPresenter/Workspaces/registry-v1.sqlite3"
   pro-crud workspace discover --registry "$REGISTRY"
   ```

2. Use `workspace inventory ROOT` to find the shared stream (`scope: 0`)
   by kind and logical path. Use its `documentID` as the stream UUID.
   `workspace contents ROOT` shows library membership, cue groups,
   arrangements and playlist trees. For one Presentation, Theme or playlist,
   inspect the actual content and UUIDs with
   `pro-crud dump ROOT --native-stream UUID --format json`.
3. Before writing, ask the user to quit ProPresenter if it is running.
   Keep it closed through the edit. The current user's Workspaces service
   and its Snapshots child can stay running. Other ProPresenter writers
   block the edit. For Cloud workspaces follow the sync checks below.
4. Use a dedicated `workspace` command or `workspace apply` for an atomic
   batch. For example, take the slide action's `uuid` from
   `presentation.cues[].actions[]` and the target element's `uuid` from
   its `slide.elements[]`. Substitute those UUIDs and the exact root below.

   ```sh
   pro-crud workspace set-text ROOT --registry "$REGISTRY" --stream STREAM_UUID \
     --action SLIDE_ACTION_UUID --element ELEMENT_UUID --text 'Welcome'
   ```

5. Check `changed` and the receipts. Read the same stream again with
   `dump ROOT --native-stream UUID --format json` or check order and links
   with `workspace contents ROOT`. Preview visual changes with
   `render ROOT --native-stream UUID --output SEPARATE_PATH`.

These operations update existing shared documents in schema-9 workspaces
and preserve their SQLite/Loro history. Use
`workspace --help` and `pro-crud docs format` to check support. If a change
is unsupported, report the specific limitation and use ProPresenter for
that change. Never write the database, MediaStore or diagnostic JSON by hand.

### Cloud sync

Local and Cloud edits use the same commands. Match the authorized root and
local ID from `workspace discover --registry PATH`. The writer reads the
`cloudID` from that registration automatically on each write. Downloaded
Cloud workspaces also report availability `local`. For Cloud workspaces
(registry schema `22.9.0`), only change existing, fully synced shared
documents. Group related changes in one batch and coordinate with other
editors. A Cloud receipt with `cloudSync` set to `pending` records a local
commit. Open that workspace in ProPresenter to sync. Check each receipt with
`workspace sync-status ROOT --operation OPERATION_UUID` using its `operationID`.
`confirmed` means this Mac's last shared history includes the operation.
Verify the final field values separately. For `pending` or `unverified` results,
check sync in ProPresenter before editing the document again.

### Presentations and batches

For a registered native workspace, `workspace set-copyright-title ROOT
--stream UUID --registry PATH --title TEXT` atomically edits the existing
Presentation's CCLI song title. Select the shared Presentation stream UUID. An empty
string clears the title, and a matching title makes no change. This preserves
native history and workspace registration.
Use batch `set-notes` with `text` for plain Presentation Operator Notes.
Use `workspace set-slide-notes ROOT --stream UUID --action SLIDE_ACTION_UUID
--registry PATH --text TEXT` for native Slide Notes, or `--rtf FILE` for rich
text. The action UUID identifies the Presentation slide action, distinct from
the cue and base-slide UUIDs. Matching text is a no-op; empty text clears notes.
The same offline checks apply.
Use `workspace set-text ROOT --stream UUID --action SLIDE_ACTION_UUID
--element ELEMENT_UUID --registry PATH --text TEXT` to replace a static native
slide element's text using its default formatting, or `--rtf FILE` to supply
complete rich text. Matching plain text preserves existing rich formatting.
Replacing content clears old range attributes and updates the first-run font
metadata. Native elements with delivery or element builds are currently rejected.
The same offline checks apply.
Use `workspace move-cue ROOT --stream UUID --cue CUE_UUID --after ANCHOR_CUE_UUID
--registry PATH` to move an existing cue after another in the same group. This
retains the existing cue and placement identities, content and arrangements.
The same offline checks apply; self/already-after moves make no change.
Use `workspace rename-cue-group ROOT --stream UUID --group GROUP_UUID --name TEXT
--registry PATH` to rename an existing group while preserving its identity,
color, hotkey and arrangements.
Use `workspace set-arrangement-groups ROOT --stream UUID --arrangement UUID
--group GROUP_UUID --group GROUP_UUID --registry PATH` to set explicit ordered
group occurrences; repeat `--group` for each occurrence or use `--clear` for an
empty arrangement.

For a batch or an operation without its own command, use
`workspace apply ROOT --file NATIVE_EDITS.json --registry PATH`.
Each entry in the version-1 manifest's `operations` array needs the shared
document `stream` UUID and an `op`. See `pro-crud docs format` for the fields
each operation accepts. All operations prepare before one atomic commit,
with ordered edits within each document, one receipt per changed document
and no changes if any operation fails. RTF paths are relative to the manifest.

Batch `split-cue-group` uses a `cue` UUID after the first cue of its group, a new
`group` UUID, an existing `templateGroup` UUID in the same Presentation and an
explicit `name`. The selected cue and following cues form a new group directly
after the source group, preserving Master order and cue-node identities. Color,
hotkey and application-group link are copied from the template and retained
with the new name. Unmapped template metadata blocks copying. Existing
arrangements stay unchanged; add `set-arrangement-groups` in the same batch when
the new group belongs in an arrangement. Matching stable-ID replay makes no
change. This operation does not create an empty group or split at its first cue.

### Playlists and Themes

Native playlist batches support `rename-playlist-node`, `move-playlist-node`,
`remove-playlist-node`, `add-playlist-group`, `add-playlist`,
`add-playlist-header` and `add-playlist-presentation`. For `node` and `parent`
use the UUID in `id` from `workspace contents`. The `nodeID` field is an
internal Loro identifier. Use explicit names and stable new IDs.
Omitted `after` inserts/moves first.
Removal requires an item or empty non-root container, and checks remaining
references across mapped scopes. Connected/provider structure stays protected.
For connected items, use `set-playlist-item-hidden` with `item` and `hidden`,
`link-planning-center-item` with `item`, local `presentation`, new `linkedItem`
and optional `arrangement`, or `unlink-planning-center-item` with `item`.
Use `set-playlist-item-arrangement` with `item` and an `arrangement` UUID or
explicit null for Master. These edit local overlays only and retain remote data.

Use `workspace planning-center-sequence --help` for the stored-sequence workflow.
Start with `--dry-run` and inspect exact group-name matches, including repeats.
Applying requires explicit local Presentation/arrangement/nested-item IDs and
`--registry`; it publishes the definition and local link/selection atomically.
It does not refresh plans, upload/download attachments or change remote sequences.
CLI playlist exports preserve connected metadata; native Export → Playlist can
flatten the connection into standard local items.

Native Theme batches support `rename-template`, `move-template` and
`set-template-text`. Use the Theme stream and the base-slide UUID from
`theme.documents[].templates[].slide.uuid` as `template`.
Text also requires an `element` UUID and exactly one of `text` or `rtfFile`.
These retain native history and use the same static-text policy as Presentation
text edits. Native template application/duplication and build editing remain gated.

### Arrangements and cue actions

Native batches also accept `rename-arrangement` with `arrangement` UUID and
`name`, and `select-arrangement` with `arrangement` UUID or explicit JSON `null`
for Master. Naming preserves the group sequence; selection preserves all
arrangements. Matching names/selections make no change.
Use batch `add-arrangement` with a new `arrangement` UUID, `name`, explicit
`groups` UUID array and `select` Boolean. Repeat groups or pass an empty array.
Use `duplicate-arrangement` with source `arrangement`, new `newArrangement`
UUID, explicit `name` and `select`. Both append, retain existing content and
accept a matching replay as a no-op; conflicting UUID reuse is rejected.
Duplication rejects unmapped source-arrangement fields. Inspect links with
`workspace arrangement-references ROOT` before batch `remove-arrangement` with
an existing `arrangement` UUID. Deletion selects Master if necessary and rejects
remaining links or uninspected scopes. Batch `clear-document-action-arrangement`
with an `action` UUID clears only a Presentation cue document-action selector;
combine explicit unlinking and deletion in one batch. Remove other links in
ProPresenter first. Document-action targets may remain unresolved; matching
selectors still protect their arrangement definitions.
Batch `remove-media-action` accepts an `action` UUID in a cue with a presentation
slide. It retains the cue/other actions and makes an absent UUID a no-op. A cue's
active after-action completion selector blocks removal of its source action.
This removes the action, preserves media files and lets ProPresenter update its
reference records on reopen. Media-only cue removal and native media replacement
remain gated.
Use `workspace transfer-cue ROOT --stream UUID --cue CUE_UUID --group GROUP_UUID
--registry PATH` to transfer ownership into an existing group. Omit `--after` to
append or name a cue in the destination group. Cue and placement identities are
retained. Moving the last cue removes the emptied group and its arrangement
occurrences, matching native 22 behavior; unmapped content blocks that deletion.
The same offline checks apply. Other native edit families remain unsupported.

## Native inspection and preview

`workspace inventory ROOT --projections` checks mapped Presentation,
Theme, playlist and configuration views, including
independent client streams. Statuses include document ID and scope. Unknown
fields and unavailable content remain explicit; this does not enable
configuration export/editing.

Use `workspace dump ROOT --stream UUID --scope shared` for the underlying
typed Loro values. Keep client and shared streams separate. In a semantic
dump, `compatibility.canWrite` describes interchange files only. A media
packaging error there can still allow a direct text edit.

Preview a supported native Presentation directly with
`render ROOT --native-stream UUID --output SEPARATE_PATH`; this preserves native
history and rejects unsupported active media/features before replacing output.
Native schema-1 local images and video thumbnails resolve their selected source
against the workspace/resource root. A stale URL or same-basename file is not a
fallback. HDR, blur, provider/live/web/HLS sources and other unqualified native
media settings remain gated; preview does not qualify media editing/packaging.
`workspace media ROOT` inspects native occurrence/asset
identities and local file availability, with uninspected streams explicit.
It includes macro/prop collections, stage layouts, playlist templates and
shared/client Workspace graphs alongside Presentations, Themes and playlists.
Use each occurrence's document ID and scope to identify its source.
Add `--asset-store` to inspect native Asset/Reference records and distinguish
declared asset IDs from materialized associations. File availability remains a
separate result; an association difference does not authorize rewriting IDs.
Add `--hash-files` when local content hashes are needed.
Qualified schema-1 video-source HLS actions can be preserved in target-22 raw
edits, exports and bundles. Streams are never downloaded by these workflows;
static rendering reports an unsupported runtime source. Other native media
editing/packaging gates still apply.
`workspace configuration ROOT` lists saved/live Looks, screens and Theme links.
Render screen variations with `render PRESENTATION --workspace ROOT --screen NAME`
to follow attached Looks and recursive Macro actions in cue order. Omit the screen
to use the main (first configured audience) screen; use `--screens NAME NAME` or
`--screens all` for several outputs. `--look NAME_OR_UUID` or `--macro NAME_OR_UUID`
selects a fixed variation. Bundles require the workspace for their configuration
and Theme dependencies. Native inputs with `--native-stream UUID` use their own
workspace unless `--workspace` selects another. Native configuration and selected
Theme file media are read from the captured workspace without an app/API connection.
Output-screen links render the referenced audience screen's static composition;
cycles and unresolved references fail. JSON identifies screens, and
`--template-report` identifies each slide occurrence's Look and Theme resolution.
This previews stored slide composition and reports unavailable runtime layers.
A disabled-screen warning does not enable that output.

## Optional transfers between workspaces

Use these commands when the user needs a separate deliverable. They leave
the source workspace unchanged.

Export a playlist and its portable Presentation/file dependencies with
`workspace export-playlist ROOT --playlist PLAYLIST_NODE_UUID --output PATH`.
Select the tree node UUID from `workspace contents`; repeated links and hidden
items remain intact. Connected wrappers and their local associations are retained.
Target 22 packages supported schema-1 file media from slide/header/cue/playback-marker
actions, preserves separate occurrence/asset identities and copies shared files once.
Missing occurrences and unqualified action dependencies are reported together.
Provider/live/device dependencies remain gated. A playlist cannot install
configuration definitions; use `workspace export-dependencies ROOT --playlist UUID
--output NEW_DIRECTORY` to create a separate target-22 workspace directory with
Presentation/Macro/timer/Look/Theme dependencies and their files. Owning
configuration collections are copied as units; unresolved dependencies block
publication together. Import the directory as a new workspace through Settings →
General → Active Workspace → Manage Workspaces → Add → Import Legacy ProPresenter
Folder. Existing output directories are rejected. Physical outputs, live state
and running timers belong to the receiving workspace; ProPresenter may rebuild
screen dimensions from its local display bindings. Qualified HLS
sources stay remote. This does not enable native media-store writes.
For supported content, export an exact
shared stream with `workspace export ROOT --stream UUID --output PATH`; output
defaults to target 22. For a Theme with media, use `--output Series.proTheme`
to package supported file assets with the named Theme. Raw `.pro` and `Theme`
outputs do not copy assets.

## Raw documents and archives

**Edit a copy of a single-presentation `.probundle` directly** with
`pro-crud edit`. ProCRUD needs the intact archive to verify ProPresenter 22
media identities against embedded files. If an extracted `.pro` reports
`media-asset-identity` or `media-identity-schema`, retry the edit on the
original bundle with a separate output path. Rebuilding from a protobuf JSON
dump can silently discard unknown fields. Never use it to bypass these checks.

To create a named deck from a single-presentation bundle, keep the archive
intact. Run `pro-crud edit rename Example.probundle --path / --name "Sunday Service" --output "Sunday Service.probundle"`
or include `{"command":"rename","path":"/","name":"Sunday Service"}` in
`edit apply`. This sets both the presentation name and the root filename
`Sunday Service.pro`. The outer bundle path comes from `--output`.

For a bundle with several presentations, `render` loads each with shared media
and separate output folders. Expand a copy to inspect a specific `.pro`.
Embedded media verification requires the intact single-presentation bundle
containing that Presentation and its media. For supported
extracted presentations, `bundle DIRECTORY --output FILE.probundle` validates
all root presentations before writing the archive.

New creation and bundle exports default to target 22. Use `--target-version 21`
on `create presentation`, `create theme`, `create playlist`, or `bundle` for a
21 compatibility profile. Inspect `compatibility INPUT --target-version 21`
before a downgrade. Unknown features can block conversion; preserved bytes do
not imply that an older app executes them. Use `--json` on create/bundle for the
selected profile and diagnostics. Plain edits and edit batches preserve the
source representation; `--output` alone does not convert it.

1. Before editing a live ProPresenter library, confirm ProPresenter is not
   running; if it is, ask the user to quit it. Use a copied or disposable
   document for experiments.
2. Inspect the input with `pro-crud dump <input>`. Use `--format json` for the
   structured semantic report and its canonical component paths. Use
   `--format protobuf-json` only for known protobuf fields that the semantic
   report does not expose.
3. Choose a purpose-built command:
   - `create` for presentations, themes, and playlists.
   - `edit` for component and content changes.
   - `expand` and `bundle` for archive conversion.
   - `render` for slide image output.
   - `docs format` and `docs protobuf` for bundled format and schema references.
4. For a separate deliverable, use `--output` to keep the source unchanged.
   To update an existing legacy library document in place, omit `--output`.
   Edit a copied supported archive directly. Expand and rebundle it only
   when the task requires access to its extracted structure.
5. Use `edit apply` for coordinated changes so the document is loaded and
   written once and a failed command leaves it unchanged.
6. Verify the result with `validate` and `dump`; for visual changes, also use
   `render`.

Use the bundled documentation before inferring undocumented format behavior.
Preserve unknown protobuf fields by using `pro-crud` operations instead of
rebuilding messages from incomplete JSON.

## Presentation authoring

When turning notes, an outline, imported text, or an existing presentation into
an ordered multi-cue deck, read
[`references/presentation-authoring.md`](references/presentation-authoring.md).
It covers evidence priority, source interpretation, behavior-preserving cue
construction, effective cue order, atomic editing, visual diagnostics, and
final-artifact verification.

## Cue groups

Cue groups define Master/native cue order and the units expanded by
arrangements. Start with `dump --format json`. It reports each group's UUID,
canonical `/cue_groups[uuid="..."]` path, name, color, hotkey,
application-group metadata, and ordered canonical `/cues[uuid="..."]`
references. Names can be duplicate or empty, so prefer UUID paths.

Create a group with repeated cues in the desired order, or create an explicitly
empty group:

```sh
pro-crud edit add-cue-group INPUT \
  --name NAME \
  --cue CUE_PATH \
  --cue CUE_PATH \
  --color '#RRGGBB' \
  --after GROUP_PATH \
  --output OUTPUT

pro-crud edit add-cue-group INPUT \
  --name NAME \
  --empty \
  --output OUTPUT
```

`--cue` and `--empty` are mutually exclusive; `--color` and `--after` are
optional. Added cues are transferred from every old group occurrence,
maintaining exclusive ownership. Listing the same cue more than once is
rejected. Use
`edit set-cue-group-cues --path GROUP_PATH` with repeated `--cue` or `--empty`
to replace a group's complete membership. Its safe defaults reject incoming
cues owned elsewhere, omitted existing cues, and duplicate cue paths. Add
`--transfer` to take incoming cues from their current groups; add
`--leave-omitted-ungrouped` to retain omissions outside every group. The latter
is required to empty a nonempty group.

Move one cue with:

```sh
pro-crud edit move-cue-to-group INPUT \
  --path CUE_PATH \
  --group DESTINATION_GROUP_PATH \
  --first \
  --output OUTPUT
```

The destination position defaults to the end. Use `--first` or
`--after DESTINATION_CUE_PATH` for another position; they are mutually
exclusive. The cue is removed from all old group occurrences and inserted
exactly once.

Use generic `edit rename --path GROUP_PATH --name NAME` to rename a group and
`edit move --path GROUP_PATH --after SIBLING_GROUP_PATH` to reorder Master.
Use `edit set-cue-group-color --path GROUP_PATH --color '#RRGGBB'` or `--clear`
to change its local color.

Set or clear a local hotkey with:

```sh
pro-crud edit set-cue-group-hotkey INPUT \
  --path GROUP_PATH \
  --code ansi-v \
  --control-identifier CONTROL_ID \
  --output OUTPUT

pro-crud edit set-cue-group-hotkey INPUT \
  --path GROUP_PATH \
  --clear \
  --output OUTPUT
```

Exactly one of `--code VALUE` or `--clear` is required.
`--control-identifier ID` is optional and can accompany only `--code`. Key
spellings are case-insensitive: `ansiV`, `ansi-v`, `ansi_v`,
`KEY_CODE_ANSI_V`, and bare `V` are equivalent. A raw integer such as `22` is
also accepted, including unknown future enum values that must be preserved. Use
`ansi-1` for the digit key; bare `1` means raw enum value 1. Clearing retains a
present empty `rv.data.HotKey` protobuf message rather than removing field
presence.

Changing a linked group's name, or explicitly setting or clearing its color or
hotkey, detaches its stored application-group UUID and name.

`edit duplicate-cue-group --path GROUP_PATH [--name NAME]` deep-copies the
group and its cues, actions, and slide graphs with fresh identities, remapping
copied internal cue-completion targets. Copied cues are named
`<source name> Copy`, or `Slide Copy` when the source name is empty. It inserts
the copy after the source and does not change existing arrangements. With no
name override it preserves the source label and application-group link; a
different name detaches the copy. Generic `edit duplicate` performs the same
copy without a name override.

Use `edit remove-cue-group --path GROUP_PATH` with at most one cue policy:
`--delete-cues`, `--leave-cues-ungrouped`, or
`--move-cues-to DESTINATION_GROUP_PATH`. Without a policy the group must be
empty. Referencing arrangements block removal unless
`--remove-from-arrangements` removes every occurrence. The final group cannot
be removed, and cue deletion is rejected when it would remove all cues or
leave group, completion-target, or timeline references dangling. Generic
`edit remove` only removes an empty, arrangement-unreferenced cue group.

Moving a group changes Master order only; explicit arrangement UUID sequences
stay stable. Changing group membership changes every occurrence of that group.
New and duplicated groups are not added to existing arrangements. Adding
reports only the `Created` group. Renaming, moving, recoloring, changing a
hotkey, or replacing membership reports the `Affected` group; moving a cue
between groups reports the `Affected` cue. Duplication reports the `Affected`
source and `Created` copy, and removal reports the original group as `Removed`.

## Planning Center playlists

For authenticated Planning Center Services discovery and `.pro` attachment
upload/download commands, read
[`references/planning-center-api.md`](references/planning-center-api.md).
Use `planning-center login` for OAuth or `login --personal-access-token` for
church-local credentials.

For attachment placement, ProPresenter's automatic presentation/media transfers,
and `.pro` versus `.probundle` delivery, read
[`references/planning-center-transfers.md`](references/planning-center-transfers.md).
Services attachment commands and ProPresenter's integration are separate from
the local playlist document operations below.

A connected Planning Center playlist owns its outer plan-item wrappers and
order remotely, but each wrapper's nested `linked_data` is a local ProPresenter
association. Start with `dump`; it reports the plan identity, remote item,
link state, linked presentation path, arrangement, and song-sequence groups.
Use the canonical outer item path from that report.

Link an unlinked item to an existing local library presentation:

```sh
pro-crud edit link-planning-center-item INPUT \
  --path PLAYLIST_ITEM_PATH \
  --document PRESENTATION.pro \
  --output OUTPUT
```

Unlink local content while retaining the Planning Center placeholder:

```sh
pro-crud edit unlink-planning-center-item INPUT \
  --path PLAYLIST_ITEM_PATH \
  --output OUTPUT
```

Linking creates a fresh nested playlist-item UUID and preserves the outer UUID,
remote item snapshot, order, tags, and visibility. When both files belong to
the same ProPresenter workspace, it records both the absolute presentation URL
and the observed `ROOT_SHOW`-relative `Libraries/...` path. An already linked
item must be unlinked before it can be linked elsewhere. Unlinking an already
unlinked item is rejected.

Use `edit set-playlist-item-hidden --hidden` or `--visible` for the separate
local visibility overlay. Generic playlist structure edits remain blocked for
connected playlists. Link, unlink, and visibility operations are also
available in `edit apply` under the same command names and option keys.

These operations edit only the local playlist document. They do not refresh a
plan, change Planning Center items, associate Planning Center attachments, or
upload or download content.

## Arrangements

Use arrangements for alternate song or service sequences without changing the
presentation's Master/native cue-group order. Start with `dump`; it reports the
stored selected arrangement, every arrangement's UUID, name, ordered group
references, canonical paths, and playlist-item arrangement UUIDs.

Render Master, the stored selection, or an exact arrangement UUID without
rewriting the source:

```sh
pro-crud render INPUT --arrangement native --output MASTER_PREVIEW
pro-crud render INPUT --arrangement selected --output SELECTED_PREVIEW
pro-crud render INPUT --arrangement ARRANGEMENT_UUID --output PREVIEW
```

With no explicit option, selection precedence is playlist item, stored selected
arrangement, then Master. An explicit `--arrangement` overrides that chain;
`selected` fails when the presentation has no stored selection.

Create an arrangement with `edit add-arrangement --name NAME` and repeat
`--group GROUP_PATH` in the exact desired sequence. Repeating a path repeats
that group's cues. With neither `--group` nor `--empty`, the new arrangement
uses each native cue group once. Use `--empty` for an intentionally empty
arrangement, and add `--select` when the new arrangement should become the
stored selection. Replace a sequence with
`edit set-arrangement-groups --path ARRANGEMENT_PATH`, using repeated `--group`
values or `--empty`.

Use `edit select-arrangement --path ARRANGEMENT_PATH` or
`edit clear-selected-arrangement` to change stored selection. Arrangement paths
also work with generic `rename`, `duplicate`, `remove`, and `move`. Arrangement
names can be ambiguous; prefer canonical UUID paths from `dump`. Arrangement
selection never changes native `/cues[index=N]` component-path semantics.

## Design and templates

For new audience slides, theme creation, or visual restyling, read
[`references/design-guidance.md`](references/design-guidance.md). Before choosing
a style, inspect the existing workspace: configured Screens and Looks, exact
main Audience-screen resolution, Themes, representative library content, Media
Bin, installed and currently used fonts, church branding, and series or event
artwork. Match established conventions unless the user requests a new direction.
In ProPresenter, find output names and pixel dimensions under **Screens ->
Configure Screens** and review routing and alternate Themes under **Screens ->
Edit Looks**.

When selecting, acquiring, assigning, or generating a worship or teaching
background, also read
[`references/background-sourcing.md`](references/background-sourcing.md). Treat
media already available in the local library as usable. Reuse one background
throughout a song, but give every other song in the service a distinct visual
unless it is an intentional reprise or medley.

Use `assets/themes/ProCRUD Design System.proTheme` when the library has no more
appropriate house or series Theme. It contains four Theme documents and all 99
variations in these groups: Classic Worship, Creative Worship, Teaching, and
Streaming. Avenir Next is the bundled Theme's default, not a universal font
recommendation. Adapt the destination presentation to the exact pixel dimensions
of the main Audience screen.

The group documents can contain similarly named templates. Inspect the Theme
with `dump`, then use `--theme-document` with its archive-relative document path
and `--template` with the exact template name. Copy the Theme into the task
workspace before customizing it. Prefer semantic element names with
`edit set-text --text`; plain text retains the element's base style. Use RTF
only for intentional mixed inline styling. Prefer Cocoa-generated RTF. For
hand-authored RTF, use installed PostScript face names and explicit appropriate
charsets in every font-table entry (`\fcharset0` for ANSI faces). See the
[complete mixed-style example](references/presentation-authoring.md#mixed-style-rtf).
After editing, run `validate` and render; investigate unavailable-font warnings
and compare the decoded faces with the intended style.
A successful RTF decode can still substitute a font. Verify the result in
ProPresenter before delivery.

## Theme templates and Looks

Apply a Theme template to an existing cue with `edit apply-template`. Start with
`--dry-run` and review its assignments, scaling, removed content, unfilled slots,
and warnings before writing. Use semantic element names in both the source and
template when possible. The selected cue must contain exactly one
presentation-slide action.

Template actions are explicit: `preserve` keeps existing actions, `append` adds
fresh template-action copies, and `replace` removes existing non-slide actions
while retaining the presentation-slide action. Use `--include-template-actions`
for new slides only when the requested workflow needs them.

Preview a template without writing the source:

```sh
pro-crud render INPUT \
  --theme THEME \
  --theme-document THEME_DOCUMENT \
  --template TEMPLATE \
  --size WIDTHxHEIGHT \
  --template-report REPORT.json
```

Use the exact destination Audience-screen size for `--size`. Omit
`--theme-document` only when the archive contains one Theme document or the
selection is otherwise unambiguous.

Inspect configured Looks before delivery. A Look can preserve full-screen
content and media on the room output while translating the same content through
another template over camera video on a stream or auxiliary screen. Preview
each relevant alternate output:

```sh
pro-crud render INPUT \
  --workspace USER_WORKSPACE \
  --look LOOK_NAME_OR_UUID \
  --screen SCREEN_NAME_OR_UUID
```

Static Look rendering cannot recreate live layers that are absent from the
documents. Treat emitted warnings as material and validate the actual output
when camera, masks, props, messages, or other live state matters.

When a template references media, supply the Theme or workspace context needed
to resolve it. An unresolved-template-media warning means the asset will not be
copied or rendered; do not ignore it.

## Media identity

Supported legacy-style interchange media uses its UUID as the asset identity.
Native 22 separates occurrence UUID and asset UUID. In a single-presentation
`.probundle` export, `edit set-media --source FILE` packages a local file and
updates the export manifest. Duplicated cues share the embedded asset and
receive fresh media occurrence UUIDs. Inspect live workspace identities with
`workspace media`. Never use
`edit patch` to change only `rv.data.Media.url` when replacing content.

- Use `edit set-media --source FILE` for a new local asset. It generates a new
  media UUID by default.
- Use `edit set-media --from-playlist SOURCE --playlist NAME --item NAME` when
  the asset already exists in a media playlist. This copies its canonical media
  object and UUID.
- Use `--preserve-uuid` only when relocating the same asset.
- Use `edit apply` for several replacements in one document.
- Use `edit set-media-batch WORKSPACE --file MANIFEST` for replacements across
  several raw workspace documents.

Choose how media is attached by playback behavior, not packaging. Use a slide
element when the media belongs to that slide's composition. Use a background
media action when it should persist across several cues. A `.probundle` can
include referenced media in either case.

Both raw documents and `.probundle` or `.proTheme` archives are supported.
Verify the media UUID and URL with `dump` after editing. For workspace-aware
integrity checks, run:

```sh
pro-crud validate DOCUMENT --workspace WORKSPACE --strict-media
```

Investigate every missing identity, URL disagreement, dimension mismatch, UUID
conflict, missing asset, registry conflict, or filename-label mismatch.
