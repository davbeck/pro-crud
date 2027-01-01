# ProPresenter 21.x and 22.x release compatibility

The supported unit is a file format or editing capability. An app build
identifies the source of an observation. A known operation continues to
work on a later point release when the relevant layout is compatible.

- Keep the 21.x file editor and both interchange profiles. Dotted output
  targets use their major family. A plain edit retains the source metadata.
- For 22.x native editing select fields using the receiving editor release.
  Use the workspace markers and table layout to determine storage support.
  The registry's `schema_version`, the SQLite `user_version` and the app
  version have independent meanings.
- Limit a failure to the affected operation or store. Preserve unknown
  fields on unrelated edits. Leave unsupported layouts intact and report
  what could still be inspected.

## Sources and scope

The comparisons below use Mac archives listed in
[Renewed Vision's release history](https://www.renewedvision.com/propresenter/download).
Read `Contents/Info.plist` and `Contents/Frameworks/ProCore.framework/Versions/A/ProCore`
from each ZIP in memory. The archive path is
`https://renewedvision.com/downloads/propresenter/mac/ProPresenter_{release}_{build}.zip`.
The marketing version 22.0 appears as `22` in the bundle and URL. The
tables include the first 16 hex digits of the SHA-256 of the entire
universal ProCore binary.

These observations compare embedded document descriptors. They do not
establish that every version displays, renders, imports or persists each
field identically. The [editor trials](ProPresenter222Editing.md) used
22.2 build 369229837. The [Cloud experiment](ProPresenter22CloudSync.md)
recorded a 22.1 edit. Use a disposable local workspace for native editing
trials. ProPresenter owns synchronization.

## Native 22.x fields

| Mac release | Build | Fields | Change from preceding row | ProCore SHA-256 prefix |
| --- | ---: | ---: | --- | --- |
| 22 | 369098928 | 1680 | Released 22.0 baseline | `c3eeae84031f328d` |
| 22.0.1 | 369099010 | 1680 | Unchanged | `37f4bb5bf1a987fc` |
| 22.1 | 369164326 | 1683 | Effect fields | `c1895d85fb00b86c` |
| 22.2 | 369229861 | 1687 | Playlist state, recording and triggers | `7b356a1dc5ec97be` |

For each archive, locate all embedded copies of the 58 FileDescriptorProto
records in the [native document closure](../../../Vendor/ProPresenter22Proto/README.md).
Validate the wire records from the filename through the syntax field.
Compare copies by message, field, enum, oneof and storage options, excluding
source locations and computed JSON names. All copies agreed on the logical
definitions. All 58 reference descriptors had a byte-identical match in
369229861. The original 369098875 beta interchange descriptor predates the
released 22.0 editor and cannot stand in for it.

No existing field in that closure was removed or retyped. The additions
relative to the preceding release were as follows.

| First editor | Owner | Field numbers and names |
| --- | --- | --- |
| 22.1 | `rv.data.Effect` | 8 `hidden`, 9 `hidden_parameters`, 10 `duration_control` and its enum |
| 22.2 | `rv.data.PlaylistNodeLocal` | 3 `shell_items` |
| 22.2 | `rv.data.Recording.Stream.Destination` | 4 `hls` |
| 22.2 | `rv.data.Recording.Stream.HLSDestination` | 1 `address` |
| 22.2 | `rv.data.TriggerSource` | 5 `direct_trigger` |

The earlier playlist node can store expansion without a shell map.
HLS playback and recording destinations have separate owners. A descriptor
addition does not itself authorize a new operation. Existing ownership,
runtime and storage exclusions still apply.

The [release fixture](../../../Fixtures/ProPresenter22/Native/release-fields.json)
contains independent measurements from these binaries. For every field
of every top-level and nested message, join the following values with a
single space, retaining empty fields. Use the full message and field name
without a leading dot, decimal field number, numeric label, numeric type,
descriptor type name (including its leading dot when present), zero-based
oneof index or -1, then the lowercase hex of the FieldOptions payload.
Sort the UTF-8 rows, join with LF without a trailing newline, and take
SHA-256. [ProPresenterReleaseTests](../../../Tests/ProCRUDCoreTests/ProPresenterReleaseTests.swift)
recomputes the rows from the bundled reference after applying the selected
release's field rules. The product never reads those fingerprints.

## File-based 21.x workflows

| Mac release | Build | Common files | Observed document fields | ProCore SHA-256 prefix |
| --- | ---: | ---: | ---: | --- |
| 21 | 352321578 | 52 | 1465 | `cf735c2b0439ad89` |
| 21.0.1 | 352321797 | 52 | 1465 | `34232303c608f2f4` |
| 21.1 | 352387082 | 52 | 1465 | `8a424ae2e1c1e321` |
| 21.2 | 352452646 | 57 | 1551 | `4af1140adb8f40d8` |
| 21.3 | 352518178 | 57 | 1555 | `54960d96e221ffe3` |
| 21.4 | 352583705 | 57 | 1576 | `2702cf8368567062` |

Compare `rv.data` message fields in descriptor files present in ProCore,
the [21.4 baseline](../../../Vendor/ProPresenter21Proto/README.md) and the
58-file comparison set. The counts therefore differ with the set of files
present. A missing embedded descriptor alone says nothing about whether
the app supports a feature. Across matching owner and field names, the
numbers, labels, wire types, referenced types and oneof indices agreed
with 21.4. The 21.4 source set omits some native options, which were
excluded from this comparison.

The differences include screen arrangements, hardware decoding, PowerPoint
import metadata, local messages, timers, communication devices and workspace
settings. Retain the established legacy constructor and source-preserving
file editor. The [file tests](../../../Tests/ProCRUDCoreTests/VersionedCompatibilityTests.swift)
exercise the exported 21 and 22 controls, then repeat edits with simulated
point-release metadata and opaque bytes on a presentation and a child cue.

## Store compatibility

Compare `sqlite_schema` on read-only copies with the
[schema-9 control](../../../Fixtures/ProPresenter22/Native/schema-9.sql).
The earlier captured store and a CLI-created store matched its nine objects
after whitespace normalization. A 22.2 store opened in the editor kept
those objects and added nine auxiliary objects for presentation search,
text animation inventory, creation indexes and repair bookkeeping. Those
additions require no changes to the document and receipt statements.

The [layout check](../../../Sources/ProCRUDCore/NativeStoreLayout.swift)
uses the same bundled SQL as workspace creation. It checks the storage
marker, application ID, schema floor, key columns and field types, then
separately checks write constraints for the stream and receipt tables.
The writer repeats the check under `BEGIN IMMEDIATE`. A foreign schema or
an incompatible document identity stops decoding. A receipt mismatch
still permits inspection. Extra stream columns permit in-place updates
while blocking inserts and deletes. Extra metadata columns prevent a
lossy copy into a new store. The source remains at its original version.

The [store tests](../../../Tests/ProCRUDCoreTests/NativeStoreCompatibilityTests.swift)
simulate SQLite revisions 10 and 99, extra tables, columns and triggers,
a schema change after preparation, unfamiliar stream kinds and a later
22.x editor. Those versions are test inputs, not observations of released
SQLite layouts.

## Checking another update

1. Compare the affected release descriptors and storage objects with the
   nearest reference. Keep the independent 21 and 22 interchange assets.
2. Add a rule for a changed owner or field, with a fixture for its earlier
   form, the new behavior and a later compatible point release. Verify an
   existing edit preserves unfamiliar content. Inspect feature-specific
   behavior in the editor when the descriptor cannot resolve it.
3. Run `swift test --filter 'ProPresenterReleaseTests|NativeStoreCompatibilityTests|ProPresenter21CompatibilityTests|ProPresenter22CompatibilityTests'`
   and the [installed checks](../../Testing/ProPresenterNativeAcceptance.md).
   Preserve the build provenance of earlier trials. A point release with
   unchanged behavior needs no new product allowlist entry.
