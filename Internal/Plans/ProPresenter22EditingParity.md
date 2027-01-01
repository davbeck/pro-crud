# Full native workspace editing for ProPresenter 22.x

## Goal

A user or agent can use pro-crud to make **every persistent edit ProPresenter
22 supports in a native workspace**, from changing one property to creating,
reorganizing and maintaining an entire library. The CLI must work directly on
the selected workspace, preserve its history and relationships, and leave the
result usable for continued editing and synchronization in ProPresenter.
Ordinary editing must require zero UI automation, manual database work or
export/edit/reimport cycles.

This plan expands [work package 6 of the 22 support plan](ProPresenter22Support.md#6-add-native-edits-only-after-persistence-semantics-are-proven).
It covers local and Cloud-backed workspaces, shared documents and persistent
per-computer settings. The [implementation status](ProPresenter22ImplementationStatus.md)
records the reference build and coverage counts. Use `workspace coverage --fields`
to inspect the evidence by root, property and operation.

Maintain 21.x file workflows and the entire 22.x family, including later
point releases. Use the [compatibility comparison](../Research/Format/ProPresenter22Compatibility.md)
to distinguish a new field from a change to the document or storage layout.
Keep existing edits available when those contracts remain compatible.

## What counts as complete

1. **Native authoring.** Cover every user-editable object, property, relationship
   and operation across 22.x releases. Existing file-based `create` and
   `edit` capabilities are a minimum. Include native-only features and objects
   that have no interchange representation.
2. **Full lifecycle.** For each applicable object support list, inspect, create,
   update, rename, copy, duplicate, move, reorder, link, unlink, replace and
   delete. Include enable/disable, reset, restore, import and bulk operations
   wherever ProPresenter provides them. For intrinsic documents with a fixed
   root, apply the lifecycle to the entries they contain.
3. **Equal access.** Expose every operation in the core library and through a
   documented CLI batch contract. Agents must be able to discover targets and
   constraints, preview the result, commit, verify and safely retry. Support
   individual edits and coordinated changes across object types.
4. **Native behavior.** Preserve identity on updates and moves. Create fresh
   identities for copies according to native rules. Preserve unrelated content,
   shared dependencies, scope, ordering and history. Reopening, syncing and
   making the next native edit must retain the intended result.
5. **Explicit boundaries.** Include saved configuration for playback, devices,
   outputs, connections and automation. Triggering live output, running timers,
   controlling hardware, administering accounts and changing remote provider
   records are separate activities. Keep the HTTP API separate from document
   editing. An editable field still counts even when its effect requires live
   playback to verify.

Direct writes currently require ProPresenter to be closed because
[concurrent writes lost data on 22.2](../Research/Format/ProPresenter22LiveWrites.md).
Keep this rule while qualifying the full offline editor. Evaluate coordinated
editing with the app open separately. Require evidence of cache invalidation,
conflict handling and durable agreement before enabling that mode.

## Coverage inventory

Start with the [native kinds and scopes](../Research/Format/ProPresenter22Storage.md#native-kinds-and-scopes)
and [configuration adapters](../Research/Format/ProPresenter22ConfigurationRoots.md).
The observed baseline has 21 kinds, including eight with both shared and client
streams. Extend it for changed capabilities using native editor controls,
populated documents, descriptors, storage changes and every existing CLI edit.
A successful projection of an empty collection proves very little about editing
its entries.

Maintain a versioned coverage matrix keyed by editor capabilities, storage
schema, kind, scope, field path, operation and local/Cloud mode. For each entry
record ownership, prerequisites, affected references, core implementation,
CLI operation, fixture and native acceptance evidence. Track inspection,
preservation, editing, rendering and interchange independently. Distinguish
untested, blocked, implemented and native-verified edits. Require evidence for
an inapplicable operation or a derived, runtime-only or provider-owned field.
Every missing user edit remains an open item, including ones without a CLI
equivalent today.

| Area and native roots | Required editing coverage |
| --- | --- |
| Workspace and catalog · `Workspace`, `LibraryData` | Workspace properties, library and folder trees, collection membership, logical paths, ordering, tags and defaults. Create and import documents, move or copy between libraries and workspaces, merge, replace in place, remove and restore with dependent references intact. |
| Presentations · `Presentation` | Document metadata, CCLI, canvas, notes, cue and slide lifecycle, group membership and attributes, ungrouped cues, Master order, arrangements with repeated groups, selections, transitions, timelines, completion rules and linked presentations. |
| Slide and element editing across all owners | Text and RTF runs, styles, custom ranges, data links, placeholders, shapes and paths, images, backgrounds, fills, strokes, effects, geometry, transforms, alignment, layering, groups, visibility, builds, text delivery, animations and stickers. Cover multi-select, reflow and formatting changes that preserve content. |
| Themes · `Theme` | Collections, folders, documents, templates, editable slots, styles, actions and resources. Create from slides, apply and reapply to individual or multiple targets, resolve assignments and scaling, and update template dependencies and Look links. |
| Playlists · `PlaylistLibrary`, `PlaylistMedia`, `PlaylistAudio`, `PlaylistTemplates` | Nested trees, live-video branches, headers, item types, ordering, repetitions, visibility, arrangements, playback settings, templates, smart rules and persisted client preferences. Include connected playlist links, local overrides, stored sequences and reconciliation after a provider refresh. |
| Media and other resources across all owners | Import, register, reuse, duplicate, replace, relink, relocate, deduplicate and remove. Cover file, managed, external, remote, live and provider sources, occurrences, containers, transformations, crop, transport, audio, markers and dependencies. Include non-media file references. |
| Actions and automation · `Macros`, `ClearGroups`, `Timers`, `Calendar` | Every typed action in cues, templates, playlists, markers and macros, parameters, ordering, delays, triggers, nested references, timers, schedules, recurrence and exceptions. Edit a definition independently from an invocation. |
| Output and composition · `Workspace`, `Stage`, `Props`, `Messages`, `TestPatterns` | Audience and stage screens, enabled state, routing, Looks, layer assignments, masks, layouts, props, messages, tokens, test patterns, transition presets and saved audio/video settings. Separate shared definitions from machine-specific bindings. |
| Reusable settings · `Groups`, `Labels`, `Ccli`, `KeyMappings`, `CommunicationDevices` | Group definitions, colors, labels, reporting defaults, hotkeys, keyboard and MIDI mappings, target categories, device definitions, connection settings and local assignments. Preserve references when definitions move or change. |

Inventory every client stream independently for `Workspace`, `CommunicationDevices`,
`Messages`, `PlaylistAudio`, `PlaylistLibrary`, `PlaylistMedia`, `TestPatterns`
and `Timers`. Identify which values are user settings, generated projections
or transient state. Include persistent resources held outside document streams.
Keep new kinds, union cases, storage layouts and newly observed editor operations
visible as coverage gaps until classified.

## Implementation sequence

Deliver each phase through the same inspect, plan, apply and verify workflow.
Use local acceptance for both workspace modes from the first operation in each
family. External edits already sync through ProPresenter. No separate Cloud
workspace or second client is needed for editing acceptance.
The phases describe dependencies. They do not limit which edits count.

### 1. Establish the native editing contract

- Inventory existing operations in [create](../../Sources/ProCRUDCLI/CreateCommand.swift),
  [edit](../../Sources/ProCRUDCLI/EditCommand.swift) and
  [workspace apply](../../Sources/ProCRUDCLI/WorkspaceApply.swift). Map each
  user intent to native targets, semantics and gaps. Generate CLI help, a
  machine-readable operation list and manifest validation from one contract.
  Keep existing manifests working.
- Resolve the exact registered workspace and local identity. Expose stable
  selectors for stream, scope, nested object and occurrence. Show names, paths,
  parent relationships and effective order so ambiguous names can be resolved.
  Support selections across multiple documents and references to objects
  created earlier in a batch.
- Report native editability independently from interchange `compatibility.canWrite`.
  Distinguish a missing implementation from an invalid target, an unavailable
  dependency, a running writer, an unknown schema or pending sync. Provide
  read-only preflight and semantic diffs using the same preparation as apply.

**Exit check.** An agent can discover and preflight every existing native
operation without opening ProPresenter. Preflight reports all independently
detectable blockers and leaves workspace bytes and receipts unchanged.

### 2. Generalize the writer and dependency model

- Extend [patch preparation](../../Sources/ProCRUDCore/NativeLocalPatch.swift)
  and [transactions](../../Sources/ProCRUDCore/NativeLocalTransaction.swift)
  beyond existing shared documents. Key operations and receipts by workspace,
  document and scope. Model creation, mutation, movement and deletion explicitly.
  Keep the native Loro containers, history, atomic values and placement trees.
  Never rebuild a stream from a lossy diagnostic or interchange projection.
- Build a workspace-wide reference index with typed inbound and outbound links,
  including paths, scoped IDs, asset references and nested actions. Track which
  sources are complete. Validate the proposed final graph. Require an explicit
  policy for remapping, unlinking or cascading when a target changes or disappears.
  Preserve unknown fields and block destructive operations when their references
  cannot be established.
- Prepare ordered changes from a consistent snapshot. Recheck registration,
  writers, input revisions, catalog membership, dependency reads and external
  files at commit. Include new or removed streams that could change the result.
  Publish database changes and receipts atomically. Stage external file and
  store changes with durable recovery across crashes. Make retries idempotent
  and report the outcome of each operation.

**Exit check.** A mixed batch can create, edit, reference, move and delete
objects without dangling links. Conflicts, cancellation, interrupted publication
and retries leave either the original state or the complete intended result
after recovery. Unaffected streams and files remain unchanged.

### 3. Implement workspace and document lifecycle

- Qualify native creation, registration, opening, duplication, renaming, import,
  transfer, removal and recovery of workspaces and their contents. Establish
  which steps belong to the app, registry, catalog, helper or document store
  using controlled native comparisons. Keep local and Cloud identities distinct.
- Implement library, folder, Presentation and Theme lifecycle together with
  collection metadata, path normalization, collision handling, stream history,
  tombstones and dependent links. Distinguish changing a display name from
  moving a document or replacing its contents.
- Implement dependency-aware copy and import. Preview which definitions and
  files will be reused, created or remapped. Preserve intentional sharing and
  return the source-to-destination identity map. Keep cross-workspace copies
  isolated from their source.

**Exit check.** Start from an empty workspace, create and organize content,
copy it into a second workspace with name and ID collisions, update originals
in place, then remove and restore selected objects. Verify both catalogs,
all references, native reopen and continued editing.

### 4. Complete authoring and resource editing

Implement the coverage table in coordinated workstreams using shared editors
for slides, text, actions, media, trees and references. Reuse semantic rules
from interchange editing wherever native behavior agrees. Add typed native
operations for the remaining editable properties, including those without
protobuf equivalents. Compare the resulting state with native controls.

- **Content and design.** Complete Presentations, Themes and all other slide
  owners. Exercise creation from scratch, structural changes, rich formatting,
  template resolution, builds and reusable content across documents.
- **Assets and files.** Qualify reference adoption, transformation ownership,
  file publication, replacement and cleanup through the native helper lifecycle.
  Check shared consumers, missing sources, offline assets and interrupted copies.
- **Organization and automation.** Complete all playlist kinds, connected local
  data, actions, definitions, mappings, timers and schedules. Preserve remote
  ownership. Keep Planning Center service calls in `PlanningCenterKit`.
- **Configuration.** Complete shared and client settings, output compositions,
  device assignments and reusable definitions. Verify that saving a local
  change cannot overwrite another client's settings or shared content.

**Exit check.** Each applicable operation in the inventory has a tested CLI
path. Exercise cross-family batches, such as creating definitions and consumers
together, duplicating a linked hierarchy, and restructuring a library while
updating its playlists and automation. Verify effects on every consumer.

### 5. Preserve Cloud and client behavior

Qualify shared and client edits in a disposable local workspace. Apply that
evidence to both local and Cloud modes, following the
[confirmed external edit and sync experiment](../Research/Format/ProPresenter22CloudSync.md).
Keep the source of that evidence visible in the coverage matrix.

Use fixtures to exercise registration, pending, confirmed, conflicted and
unavailable states. Preserve synchronization metadata and shared history
when creating, moving, deleting and restoring documents or changing assets.
ProPresenter owns remote delivery, offline recovery and conflict reconciliation.

**Exit check.** Shared changes are durable locally or report a specific
recoverable conflict. Client-only changes stay in their own scope. Receipts
and inspection distinguish local persistence from confirmed synchronization.

## Verification and release

- Use [versioned native acceptance](../Testing/ProPresenterNativeAcceptance.md)
  on disposable workspaces. Record exact app, helper, OS and schema versions.
  Compare native-authored controls with CLI results, then reopen, continue
  editing, restart and independently inspect the result. Use native exports
  where they retain the relevant information.
- Test unknown fields, absent values, empty and populated collections, duplicate
  names, repeated references, disabled content, stale reads and corrupt or
  unavailable inputs. Inject failures before and during commit and recovery.
  Verify replay, receipt integrity, scope isolation and preservation of history.
- Verify visual behavior with native slide exports and time-dependent effects
  with live captures. Keep existing 21 behavior, fixtures and tolerances intact.
  Run fixture tests in CI and keep native application evidence separate.
- Exercise the installed CLI, bundled documentation and matching skills from
  a clean agent session. Verify discovery, preview, commit and readback across
  object families without editor automation. Clearly report the scope of
  partial releases and any unsupported layout, operation or sync condition.
- Check the matrix against the CLI registry, native roots, descriptors and
  fixture coverage on every relevant change. Compare new 22.x releases
  with the reference. Reuse evidence for unchanged behavior, and verify
  changed features with focused native trials. The parity goal remains
  **zero unclassified persistent fields and zero missing or unverified
  user edits**. Track new gaps explicitly while preserving access to
  compatible operations. Preserving an opaque field cannot close an editing gap.
