# Native workspace editing

Use `pro-crud workspace` to edit a registered local or downloaded Cloud
workspace directly in **ProPresenter 22.x for macOS**. The same operations
work in both modes. ProPresenter handles synchronization. For a ProPresenter
21.x file workspace, use the [file commands](TopLevelFileFormats.md) on
the individual documents.

You can build a library from scratch, edit slides and Themes, arrange a
service, manage files, and save shared and per-computer settings. Keep
ProPresenter **closed** during writes. Your background Workspaces service
and its Snapshots child can stay running. No UI scripting, HTTP control,
database commands or round trip through an export is required.

## Choose the receiving release

Native editing works across the 22.x family. The installed 22.x application
at `/Applications/ProPresenter.app` supplies the default for local edits.
The registry's schema string describes storage and cannot identify the
receiving editor. Without a local 22.x app, the CLI offers all known 22.x
fields. When preparing changes for another machine, select its release.

Set the top-level manifest property `"targetVersion": "22.1"` or pass
`--target-version 22.1` to both `workspace preflight` and `workspace apply`.
If both are present they must match. A retry must use the same explicit
target. Use the same option with `workspace targets` and `workspace coverage`
to see the available fields. Coverage without a root or a target shows
the full known set.

For native edits, `22` means the initial 22.0 editor. Releases like
`22.0.1` and `22.1` use the earlier playlist expansion layout. From
22.2 onward the editor can also store playlist shell items and HLS
recording destinations. This distinction is specific to recording.
HLS playback uses a separate field. A later point release inherits the
known controls. Preflight reports the path and required release if a
change would add a field the selected editor lacks. Existing later
fields can survive unrelated changes.

For interchange commands such as `workspace export` and `bundle`, the
[output profile](TopLevelFileFormats.md#output-compatibility-profiles)
uses the major family. Both `22` and `22.1` select the 22 profile.

## Choose the workspace and stream

```sh
REGISTRY="$HOME/Library/Application Support/RenewedVision/ProPresenter/Workspaces/registry-v1.sqlite3"
pro-crud workspace discover --registry "$REGISTRY"
```

Set `ROOT` to the exact `root` from the intended registration. Select by
local ID if names repeat. Match `localID` to the `workspaceID` below, even
when the registration has a `cloudID`. Availability must be `local`.

```sh
pro-crud workspace inspect "$ROOT"
pro-crud workspace inventory "$ROOT"
pro-crud workspace contents "$ROOT"
pro-crud workspace coverage "$ROOT"
```

For `native-loro-sqlite`, choose the stream by `documentID`, `kind`,
`corePath` and `scope`. A document can have a shared definition (0) and
a client stream (1) with the same ID. `contents` resolves library, Master,
arrangement and playlist order. Check `observedGaps` in `coverage` and
any `nativeStoreError` before proceeding. For other storage types, follow
[the file format guide](TopLevelFileFormats.md).

### Check the store's capabilities

`inspect` reports the actual SQLite `schemaVersion` and `nativeStore.access`.
The CLI recognizes `sqlite-v1` schema 9 and compatible later layouts. A
higher version number or an extra search table alone leaves edits available.

| Access | What you can do |
| --- | --- |
| `readWrite` | Edit, create and remove documents, subject to preflight. |
| `existingRows` | Edit in place. Additional stream columns prevent creating or deleting rows. |
| `readOnly` | Inspect the documents. Check `nativeStore.restriction` to see why writes are unavailable. |

`nativeStore.canDuplicate` describes whether a fresh store can carry the
document and metadata rows. Registration and content checks still apply.
The writer rechecks the layout under the transaction lock. It preserves
the source schema and leaves migration to ProPresenter.

## Preview and apply a batch

Here is a complete version-1 manifest for a new library, a Presentation and
a change to that Presentation in the same transaction. Save it as
`service.json`. Use the workspace's shared `LibraryData` stream for
`add-library`. Choose a free library name and use fresh UUIDs for the
batch and the new Presentation. Keep the same Presentation UUID in both
of its operations. For a change to existing content, use its current UUID.

```json
{
  "version": 1,
  "batchID": "20791E59-07C8-47FD-A63B-BA004DF834A0",
  "operations": [
    {
      "stream": "304CA2D5-41C6-505D-930D-74D5F4CC4E04",
      "op": "add-library",
      "path": "Rehearsal"
    },
    {
      "stream": "9129D01E-0D90-405F-A454-A39F58B02496",
      "op": "create-presentation",
      "path": "Rehearsal/Opening",
      "text": "Welcome"
    },
    {
      "stream": "9129D01E-0D90-405F-A454-A39F58B02496",
      "op": "set-notes",
      "text": "Hold for the host."
    }
  ]
}
```

```sh
pro-crud workspace preflight "$ROOT" --file service.json --registry "$REGISTRY"
```

`preflight` and `apply --dry-run` use the same preparation as a write.
Preflight leaves workspace files and receipts unchanged. It exits with a
failure status if `canApply` is false. Read `blockers` for the code, path,
message and, when available, zero-based operation index. A later instruction
can depend on an earlier one. Resolve the first failing dependency and
preview again. A malformed file can fail before the report is available.

Check `wouldChange` and `operations`. Each outcome identifies the target,
status, semantic changes, assigned IDs, remapped IDs, reused definitions,
files, template results and warnings. A change outside the target stream
has a `/streams/` prefix. Order changes can include `@order`. A preview
summarizes containers and binary data. Use `targets --fields` for details.

For a guarded edit, include the local `workspaceID` and the `revision`
from `targets` or preflight as top-level strings. These pin the destination
and the complete snapshot, including other scopes and catalog membership.
Preview the final file and keep it unchanged through apply and retry.

```sh
pro-crud workspace apply "$ROOT" --file service.json --registry "$REGISTRY"
pro-crud workspace contents "$ROOT"
pro-crud workspace references "$ROOT"
pro-crud dump "$ROOT" --native-stream 9129D01E-0D90-405F-A454-A39F58B02496 --format json
```

Apply checks registration, writers, input files, source revisions and
dependencies again at commit. Changed document histories, catalog rows
and receipts publish together. One invalid operation prevents the batch
from publishing. Keep the `operationID` on each receipt for readback and
recovery. An operation can affect several streams, and several operations
can share a receipt.

**Safe retries.** Supply a fresh `batchID` for each new intent. To recover
from a lost response, retry the exact same manifest with the same inputs
and ID. A committed retry reports `replayed` and `alreadyApplied` and
leaves later native changes intact. Reusing an ID with changed input,
a missing member or a conflicting file can fail. Inspect the current
state before starting a different batch. Existing version-1 manifests
without a batch ID still work. They lack this receipt-based replay check.

## Discover selectors and values

Set `STREAM` to the selected document UUID. These read-only queries list
available controls and the data they can change.

```sh
pro-crud workspace operations --operation add-slide
pro-crud workspace targets "$ROOT" --stream "$STREAM" --scope shared
pro-crud workspace targets "$ROOT" --stream "$STREAM" --operation set-field --fields
pro-crud workspace targets "$ROOT" --stream "$STREAM" --message Slide
pro-crud workspace coverage --kind Presentation --message Slide.Element --fields
pro-crud workspace references "$ROOT"
```

* `workspace operations` lists every operation. Each document contract
  includes `required`, `optional`, `exactlyOne`, `kinds`, `scopesByKind`
  and `constraints`. Supply exactly one key from a nonempty `exactlyOne`
  group. A type ending in `?` accepts JSON `null`. Omission can have a
  different meaning. Paths to input files are relative to the manifest.
  The separate `management` and `deviceMappings` sets use their own files.
* Every document operation needs `op` and `stream`. `scope` defaults to
  `shared`. Use `"scope": "client"` for machine-specific rows. Numeric
  values 0 and 1 work too. Use the target's own scope even when its
  definition lives in another stream.
* `targets` lists paths, IDs, names, parents, collection positions and
  candidate operations. `--fields` includes absent properties, types,
  scalar values, restrictions and rich-text summaries. Copy the full
  `path` into path-based operations. For UUID-based operations use the
  requested ID. A playlist item ID differs from its internal tree node ID.
* Paths start at `/root`. An `@` component selects an identified entry,
  `=` selects a map key, `!` selects a Loro occurrence and `~` can select
  one occurrence of a value in an atomic list. Selectors disambiguate
  repeated entries. Refresh them after a replacement. Indexes, preview
  positions and file-editor paths such as `/cues[index=0]` are unsuitable
  as native selectors.
* `coverage` shows the supported series, selected target, reference build,
  available roots, ownership, restrictions, enum choices and separate
  editing, rendering and interchange status. The reference build identifies
  where native behavior was verified.
  A `*` in a coverage path stands for an entry. Resolve it with `targets`.
  `fileIntents` maps the file-based `create` and `edit` commands to native
  operations. `compatibility.canWrite` describes an interchange file.
* `references` lists definitions, typed links, destinations and uninspected
  sources. Resolve ambiguity by ID, parent, scope and path. For removals
  and moves, choose the specified remap policy or explicitly unlink,
  replace or remove consumers. The writer checks the final graph and
  rejects unsafe destructive edits when references cannot be inspected.

For an editable property, use `set-field` with its `path` and typed
`value`. For example, `{"op":"set-field","stream":"9129D01E-0D90-405F-A454-A39F58B02496","path":"/root/notes","value":"Stand by"}`
changes Presentation notes. Use JSON booleans, finite numbers, strings,
UUID strings and the listed enum values. A union value selects one member
by name. Use `reset-field` for an optional field or selected union member.
Change an existing object's properties in place. Use the specialized
operation when a field has identity, relationship or storage constraints.

For collections, use `insert-entry`, `move-entry`, `duplicate-entry`,
`copy-entry`, `move-entry-to`, `replace-entry` and `remove-entry` where
listed. `afterPath` identifies a sibling occurrence. Save the document's
`checkpoint` and the full entry path before removal for `restore-entry`.
Check the specific operation for the default insertion position.

## Choose an operation

Run `pro-crud workspace operations --operation NAME` for the exact keys
and choices for any operation below. The inventory lists all operations,
including generic collection edits on reusable definitions.

### Libraries, copies and imports

* Use `add-library-folder` and `add-library` on `LibraryData`. Library
  paths are relative to the library root. A Presentation path is
  `Library/Name` without `.pro`. A Theme path ends in `/Theme`. A preset
  uses its name. Check the destination for equivalent Unicode and
  case-insensitive names.
* Use `move-library` or `move-document` to rename or relocate a catalog
  entry. Choose `references: "restrict"` to reject dependent paths or
  `"remap"` to update them. Reusing a vacated path in the same batch
  cannot redirect an unchanged playlist item to a different document.
  `set-presentation-name` changes the stored name.
  `reorder-library` and `reorder-document` change order. If a rename in
  ProPresenter left stale links, target the current document with
  `repair-presentation-links` and provide its `previousPath`.
* `duplicate-document` uses a fresh destination stream ID in the same
  workspace. `copy-document` reads another registered workspace. Pin
  `sourceRoot`, `sourceWorkspaceID`, `sourceRevision` and the `source`
  stream ID. Inspect both graphs and supply `bindings` for definitions
  with different destination IDs. For audio and video inputs, use the
  input UUIDs in `bindings`. The copy translates input positions to match
  the destination order. Check `remapped` and `reused` before
  committing. The source workspace stays unchanged.
* `import-document` reads a raw Presentation, Theme or preset, a
  `.probundle` or a `.proTheme`. Select an `entry` for an ambiguous archive.
  Use an absolute `resources` directory for relative files in raw documents.
  Both copy and import support `create` with a fresh ID and path, `replace`
  to keep the destination's ID and history, and `merge` with a fresh
  `namespace` to append content. A single transition cannot be merged.
* `remove-document` requires resolved dependencies. Save that stream's
  removal receipt. `restore-document` takes its `operationID` as `receipt`
  and uses the original workspace and document ID. Supply a free path
  if the old one is occupied. Restore any links you explicitly removed.

### Presentations, slides and Themes

* Use `add-cue-group`, `add-slide`, `add-cue`, `place-cue` and
  `move-cue-group` for Master order. `transfer-cue` removes an emptied
  source group and its arrangement occurrences. `split-cue-group` takes
  the selected cue and the following cues into a new group. Include
  `set-arrangement-groups` to use the new group in an arrangement.
  Repeated group UUIDs are valid. `select-arrangement` with `null`
  selects Master.
* `set-song-credits` and `set-copyright-title` change song metadata.
  `set-notes` changes operator notes. For Slide Notes use `set-slide-notes`
  with the slide action UUID, or `set-action-notes` at a nested action path.
  Provide `text` or `rtfFile`. Use `set-timeline` and timeline events,
  `set-slide-show` and `set-cue-completion` for saved playback rules.
* Use `resize-presentation`, `resize-slide`, `set-background`,
  `add-text-element`, `add-shape` and `set-element-properties` on the
  appropriate owner. `transform-elements`, `arrange-elements`,
  `align-elements`, `layer-elements` and `copy-elements` support selections.
  For dynamic sources and conditional visibility, see `workspace data-links`.
* On a base Slide use `set-element-text` for a full replacement.
  `format-text`, `replace-text-range` and `set-text-attribute` target
  rich-text runs and custom attributes. Offsets are in UTF-16 code units.
  Use the text from `targets --fields`, including list markers and tabs.
  `reflow-slide` splits at ordered breaks and takes one fresh cue ID per
  break plus explicit choices for copying actions and notes. Use
  `join-slides` to combine text.
* `set-build` controls timing and transition on an entrance or exit.
  `set-text-delivery` sets `bullet`, `underline` or `allAtOnce` and the
  initial visible count. `set-build-order` takes each scheduled ID once.
  Keep each exit after its entrance and Delivery steps. See
  [Text Builds and Delivery](TextBuilds.md).
* Start a Theme with `create-theme`, add slots with `add-template` or
  capture a slide with `template-from-slide`. To retain existing consumers,
  replace a template under its existing ID. `apply-template` takes a Theme
  stream, template UUID and one or more base Slide `paths`. Select
  `preserve`, `append` or `replace` for actions. Set `discardOverflow` to
  `false` to catch unassigned text. Review template assignments in the
  preview. `set-template-link` and `clear-template-link` edit Look and
  message assignments.

### Playlists, media and files

* Select `PlaylistLibrary`, `PlaylistMedia`, `PlaylistAudio` or
  `PlaylistTemplates`. `add-playlist-group` and `add-playlist` take a
  parent group. Insert headers, cues, placeholders or Presentation links
  under the playlist. Use `duplicate-playlist-node` for a hierarchy and
  `remove-playlist-subtree` for a deliberate recursive removal.
  `set-playlist-expanded` takes the shared node ID in the client scope.
  The Video Inputs branch belongs to Media. `set-playlist-folder` sets a
  directory rule for a Media or Audio playlist.
* Use `save-playlist-template`, `apply-playlist-template` and
  `import-playlist` for reuse. `link-playlist-content` sets local content
  on a placeholder or connected row. `apply-planning-center-sequence`
  uses an already stored song sequence. Capture `workspace playlist-overrides`
  **before** a provider refresh and preview the resulting reconciliation
  manifest afterward. See [Planning Center playlists](PlanningCenterPlaylists.md).
* `workspace media "$ROOT" --hash-files --asset-store` checks file and
  asset associations. An occurrence owns its placement and transformations.
  Several occurrences can share an asset. Use `add-media-action` or
  `set-media` with one source. A `file` can be managed, `from` reuses
  existing media, and `locator` preserves a specified source without
  copying or reading it. Live, web and HLS sources remain references.
  `set-media-properties` edits crop, transforms, audio and transport.
  `set-playback-marker` manages timed actions. `set-text-media` sets a
  text fill.
* `register-resource` publishes a file under `Media/`. `link-resource`
  adopts a non-media file and `set-resource-url` edits its locator.
  `relocate-resource` updates the consumers. `deduplicate-resource`
  requires identical bytes. A new location or new content can require
  new asset and occurrence IDs. Inspect the mapping. `remove-resource`
  requires an unreferenced path. Absolute file URLs inside the workspace
  also count as references. Omit empty and `.` components from local and
  relative locators. Use `restore-resource` with the original
  path and the first transaction receipt's `operationID`.
* ProPresenter maintains the MediaStore index. Its view can lag a document
  edit until ProPresenter opens that workspace. A registered file alone
  creates no occurrence. Keep the workspace's `.pro-crud` recovery data.
  After an interrupted file operation, run
  `pro-crud workspace recover "$ROOT" --registry "$REGISTRY"` with
  ProPresenter closed. A committed receipt completes publication.
  Without one, recovery rolls back staged changes. Inspect conflicts
  before modifying a file that changed during recovery.

### Actions, automation and settings

* `workspace actions` lists action types, payloads and targets. Create
  shared definitions first. Use `add-action`, `replace-action` or
  `copy-actions` at the consuming cue, marker, playlist or Macro.
  Editing one invocation leaves the definition in place. Include all
  affected references when reorganizing a Macro or Prop collection.
* Use the shared `Calendar` for schedules and `workspace schedule` with
  `--from` and `--through` Unix seconds to inspect occurrences. Set
  `--time-zone` explicitly for another time zone. `exclude-occurrence`,
  `restore-occurrence`, `detach-occurrence` and `end-recurrence` edit
  recurring events. These operations do not run the actions.
* Use `workspace effects` for media filters, transition renderers, text
  animations, defaults and named variables. Pass the workspace root for
  presets and applied examples. Use `set-transition` and `set-media-effects`
  for individual uses. `apply-preset` takes a definition UUID and stores
  an inline copy. `reapply-preset` refreshes its consumers, while
  `unlink-preset` separates a use from the definition.
* Use `workspace configuration` to inspect saved Looks, screen assignments
  and local outputs. `add-screen`, `add-look`, `set-look-layers`, `add-mask`,
  `add-stage-layout` and `set-stage-layout` edit composition. Inspect
  both scopes when using `bind-screen`, `set-output-display`,
  `set-screen-arrangement` or `set-screen-rendering`. Select the part
  when routing a combined or blended screen. `workspace test-patterns`
  lists built-in IDs and preferences.
* `add-message` and `set-message` define prompts, clocks and timers.
  Preserve token IDs to retain local values. `set-message-values`
  changes the local values by token UUID. The shared message and an
  action invoking it can have different content.
* Use `add-input` and `bind-input` for input definitions and routes.
  `set-audio-channel-count`, `set-audio-bus`, `set-audio-routing` and
  `set-audio-output` save audio settings. Use `add-recording-preset`,
  `select-recording-preset` and `set-recording-output` for capture.
  Keep manifests and diagnostic output containing connection details
  private.
* `set-key-mapping` takes a menu key or a Macro, Clear Group or Prop
  UUID. `set-hot-key` sets a letter directly on a cue or group.
  `add-device` and `set-device` edit shared definitions. `bind-device`
  and `unbind-device` change this computer's connection. These commands
  save settings without sending hardware commands or triggering outputs.

## Manage local registrations

Use `workspace manage` with a separate JSON file. Supply `version` 1,
a unique `batchID` and an ordered `operations` array. Each operation has
`op` and `workspaceID`. Save the following example as `registry.json` to create a local workspace.

```json
{
  "version": 1,
  "batchID": "72204C1F-31D8-425F-97F5-D7DFBE3C37AF",
  "operations": [
    {
      "op": "create-workspace",
      "workspaceID": "1CCC3F80-582A-4A40-A77C-8C717658D3DA",
      "name": "Service planning"
    }
  ]
}
```

Use fresh UUIDs and a suitable name. The preview's `before` value can
pin the registry state as the manifest's optional `revision`.

```sh
pro-crud workspace manage --registry "$REGISTRY" --file registry.json --dry-run
pro-crud workspace manage --registry "$REGISTRY" --file registry.json
pro-crud workspace discover --registry "$REGISTRY"
```

New roots are siblings of the registry, named with the lowercase workspace
UUID. A new workspace starts with the Default library. You can author
documents immediately. ProPresenter initializes additional built-in
settings when it first opens the workspace.

`duplicate-workspace` takes an existing local `source` UUID and a new
`workspaceID` and `name`. It copies document histories, including client
settings, and files under `Media`, `Libraries` and `Themes`. ProPresenter
builds its own index in the copy. The new registration and receipt
history are independent. `register-workspace` and `restore-workspace`
take an existing absolute `root`, matching ID and display `name`.
`rename-workspace` changes the display name. `select-workspace` chooses
the next launch's workspace. Choose another active workspace before
`remove-workspace`. Removal detaches the registration and keeps its
files. Retry an interrupted registry change with the original manifest.

These commands manage local registrations. Use ProPresenter to administer
Cloud accounts or download a workspace. Once available locally, its
contents use the same document manifests as a local workspace.

## Edit this Mac user's MIDI and DMX mappings

`pro-crud workspace device-mappings` reads the MIDI Map, DMX base
address and revision for the current macOS user. Changes affect **all
workspaces for that user**. Prepare a separate file with `version` 1,
a fresh `batchID`, the exact `revision` and `operations`. For example,
`{"op":"set-midi-note","command":"presentationActions._nextSlide","note":60}` changes a mapping.
Use a command key from `notes`. MIDI notes range from 0 through 127.
`set-dmx-base` accepts an `address` from 1 through 495. Check
`deviceMappings` in `workspace operations` for fill and reset commands.

```sh
pro-crud workspace device-mappings --file mappings.json --dry-run
pro-crud workspace device-mappings --file mappings.json
pro-crud workspace device-mappings
```

## Verify persistence and synchronization

Inspect the same scoped targets after applying. Use `workspace dump` for
typed storage values and `dump --native-stream` for supported semantic
views. `render "$ROOT" --native-stream "$STREAM" --output OUT` can preview
a supported Presentation outside the workspace. Saved edit support is
independent of [static rendering](RenderingBehavior.md) and
[interchange](TopLevelFileFormats.md#optional-transfers).

The writer resolves the registered Cloud identity automatically. It checks
the downloaded catalog, previous shared history and availability of the
affected content. Group related changes in one batch. If ProPresenter has
pending changes to reconcile, open the selected workspace, allow it to
sync and close the app before the next write. Client-only settings stay
in their own scope.

For a shared Cloud change, `cloudSync` on the fresh receipt is `pending`.
Open that workspace in ProPresenter to sync. To check a receipt,
set `OPERATION` to its `operationID`.

```sh
pro-crud workspace sync-status "$ROOT" --operation "$OPERATION"
```

The check reads this Mac’s store and works while the app is open. Documents
in the same local transaction can sync at different times.

| Status | Meaning |
| --- | --- |
| `pending` | The edit is durable locally and confirmation is outstanding. |
| `confirmed` | ProPresenter's last shared history includes the edit, potentially alongside later changes. |
| `unverified` | Available history cannot establish confirmation. This includes catalog moves and removals. Replayed receipts also need a fresh check. |

A history check cannot establish which value won a conflict, prove a
remote file transfer or report what another device displays. Inspect
the current content and use ProPresenter for sync conflict resolution.
