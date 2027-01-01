# ProPresenter 22 document descriptors

`schema.pb` is a versioned FileDescriptorSet from ProPresenter 22 beta build
369098875's `Contents/Frameworks/ProCore.framework/ProCore`, inspected on macOS
27.0.1. It contains 58 document/configuration descriptor files and their captured
dependencies. It contains no workspace content, credentials, artwork or fonts.
The standard `google/protobuf/descriptor.proto` dependency of custom options is
provided by SwiftProtobuf/protoc rather than extracted from the application.

`provenance.json` records the source binary SHA-256, descriptor-set SHA-256, and
each captured descriptor's binary offset/length/hash. Extraction located embedded
FileDescriptorProto records from their name through the syntax field, validated
protobuf boundaries, and compared the repeated descriptor copies in ProCore.
The original investigation found 5,634 copies of 165 descriptors with no
structural variants. See `Internal/Research/Format/ProPresenter22CodeAudit.md`.
This subset starts at presentation, Theme, playlist, Workspace, library,
calendar, key mapping, timeline, CCLI, clear-group, label, recording, macro, prop,
playlist-template, communications, test-pattern and preference
documents, then includes their captured import closure.

These descriptors are separate from `Vendor/ProPresenter7Proto` and its generated
Swift types. Native materialization uses a descriptor-driven binary adapter;
it does not replace the 21 decoder or deserialize native diagnostic JSON as a
protobuf message. Changed nested layouts, cardinality, keyed maps, atomic values
and trees remain explicit. A decoded field is not a promise of editable or
renderable behavior.

`Scripts/sync-protobuf-assets.sh` copies this pinned descriptor into the Core
resource bundle; `--check` verifies freshness alongside the retained legacy
schema. Never replace this file with descriptors from a different app build
without updating provenance, versioned adapters, and native acceptance evidence.

## ProPresenter 22.2

`schema-22.2.pb` pins the same 58-file document closure from build
369229837. `provenance-22.2.json` records offsets in the universal macOS
ProCore binary. This build contains multiple encodings of its descriptors.
The captured arm64 set includes JSON field names and native storage options.
It omits source-location information. The native reader and editor use this
set. The original beta descriptor remains the interchange baseline.

The [release comparison](../../Internal/Research/Format/ProPresenter22Compatibility.md)
tracks differences between the released 22.0, 22.0.1, 22.1 and 22.2
descriptors. Reuse the same native descriptor for compatible point releases
and check the receiving editor's fields before authoring. The reference
build supplies provenance only.

Compared with the beta, the document closure adds client playlist shell
items, MIDI port descriptions, effect controls, transition text animations,
an HLS recording destination and a direct trigger source. Some effect fields
and the Planning Center last-check time also change storage annotations.
The descriptors describe types and storage. They do not establish ownership
or authorize changes to provider data, runtime state or helper-managed files.
