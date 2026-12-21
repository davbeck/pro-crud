# ProPresenter 22.1 Cloud document sync

**An offline edit can reach Cloud through ProPresenter's own sync engine.**
With the app closed and both background helpers running, the sample edits
persisted locally. They remained unconfirmed through launch into a different
workspace. Opening the edited Cloud workspace confirmed them. Starting again
with an older database recovered the changes, including two independent
edits to the same Presentation.

The CLI reads the Cloud ID from the workspace registration for each offline
edit to existing, synced documents. See the [user workflow](../../../Docs/Format/TopLevelFileFormats.md#offline-native-edits).
This experiment covers one Mac, one Cloud registration, existing shared
documents and a working connection. Multi-device conflicts remain untested.
The [running-app data loss](ProPresenter22LiveWrites.md) still rules out
direct edits with ProPresenter open.

## Scope and evidence

December 20, 2026, macOS 27.3 arm64, ProPresenter **22.1 (369164326)**,
signed team `97GAAZ6CPX`. Both registrations reported `22.9.0`, SQLite
`user_version = 9`, application ID `1381390163` and storage marker
`sqlite-v1`. These are distinct version numbers. Earlier
[local helper trials](ProPresenter22BackgroundHelpers.md) used 22.2.

- The only authorized roots were two disposable samples. The local
  sample was active at the start and end. The production
  workspace was never selected or targeted. No direct registry, account,
  helper configuration, media-store or imprint edits were made.
- **Static evidence** comes from the installed arm64 ProCore framework and
  Workspaces helper. Extracted architecture slices with `lipo`, demangled
  symbols with LLVM, inspected ARM64 call sites and literals with
  `llvm-objdump` and Capstone, and decompiled selected functions with angr.
  Cross-checked the Rust control flow against calls and data references.
  Optimized async functions, merged symbols and inferred types limit the
  decompilation. The protocol below describes this client build.
- **Live evidence** comes from normal native UI operations, SQLite snapshots,
  Loro comparisons, an independent native export and a short TCP Viewer
  capture during activation. TLS Client Hello records named
  `docs-api-cf.renewedvision.com` on port 443. TCP Viewer attributed one
  connection to the main ProPresenter process. Other flows had Proxyman or
  no process attribution. Proxyman's MCP connection was unavailable.
  No request bodies were decrypted, no credentials were inspected and no
  requests were replayed. Paths, verbs and field names below are static
  findings. Packet counts cannot identify individual requests.

## What is durable

| Evidence | Interpretation |
| --- | --- |
| Registry `local_uuid`, `root_path`, `cloud_uuid`, `availability` | Both samples were `local` in the availability column. Only the Cloud sample had a Cloud UUID, distinct from the local UUID. A local download can still be Cloud-backed. |
| `workspace_streams` key `(document_id, scope)` | Both started with 34 shared streams (0) and eight client streams (1). Even the two workspaces' default playlist and Theme UUIDs coincided. A document UUID alone cannot authorize a target. |
| `snapshot`, `version_vector`, `sha256`, `byte_count`, `updated_at_ms` | Local materialized Loro history, its integrity information and timestamp. An offline patch changes these five columns. Native confirmation can update the timestamp and re-encode vectors or snapshots without changing content. |
| `last_shared_version_vector` | Durable evidence of operations ProCore considers shared. All 34 Cloud shared rows initially matched their current vectors. The local sample and both samples' client streams had NULL with absence reason 2. A newly created Cloud Presentation also briefly lacked a confirmed vector. |
| `workspace_operation_receipts` | Evidence of a local transaction. The fresh-copy trials below recovered operations with no corresponding local patch receipts. Receipt presence alone proves neither upload nor remote visibility. |
| `imprint.cloud` | JSON with a millisecond-scale `timestamp` and `documents` maps for `presentations`, `themes`, `effects` and `transitions`. The sample had 15 Theme entries with UUID, logical path and `uploaded` flag. The intrinsic playlist had no entry. The timestamp advanced before both per-document confirmations. |

### How ProCore uses the vectors

On open, `DocumentStore::restore_shared_boundaries` decodes persisted shared
vectors. ProCore checks that the reopened document contains the proposed
boundary. There are explicit paths for undecodable and uncontained values.
The repository has separate handling for missing or unusable boundaries,
cutover and locally rebuilt documents. Never infer permission to publish
from a NULL vector or manufacture a replacement.

The sync code distinguishes the local Loro history, the persisted confirmed
history and the server vector available to the current exchange. It skips
generating a delta when the server vector is unknown or already covers the
local state. A fetch can establish the peer's state. The response path
decodes the server vector, imports returned operations and checks coverage.
`advance_confirmed_shared_vv` joins evidence and checks containment.
There are also paths to lower the boundary during recovery, including when
the server lacks previously confirmed operations. A confirmed vector
describes what the client knew at a particular time.

Compare **decoded** vectors. The first two offline receipt vectors differed
byte-for-byte from their native confirmations and were equal under Loro
`eq`. For the divergent merge, the resulting history strictly included
each input. The two recovered Presentation snapshots had different bytes
but identical deep values, state vectors and oplog vectors. Continue using
the existing [fresh-import state-vector encoding](../../../Sources/ProCRUDCore/NativeLocalPatch.swift)
when writing a row.

For a receipt already tied to the exact workspace, document and shared
scope, check a fresh consistent read with the pinned Swift Loro binding.
For these tests `target` is the entire post-commit vector, including
dependencies. `local` and `shared` are decoded from the current row.

```swift
let target = try VersionVector.decode(bytes: receipt.versionVector)
let local = try VersionVector.decode(bytes: currentVector)
let shared = try VersionVector.decode(bytes: confirmedVector)
let retained = local.includesVv(other: target)
let confirmed = local.includesVv(other: shared) && shared.includesVv(other: target)
```

Treat an absent or invalid boundary as unverified. Check the actual edited
fields separately. A later writer can supersede an operation while retaining
its history. For stronger evidence, read back through a client that lacked
the edit.

## Protocol recovered from the client

ProCore contains Rust document, workspace, persistence and WebSocket
services plus a generated `rvwebapi::document` client. The document origin
is `https://docs-api-cf.renewedvision.com`. The following paths are relative
to `/api/v1/workspaces/{workspace}/`. The workspace parameter identifies
the remote workspace. No live URL containing an ID was captured. Keep the
Cloud ID distinct from the local folder identity.

| Method and path | Client behavior and decoded model fields |
| --- | --- |
| GET `documents/checkout` | Builds `limit` and `include` queries. Reads `current_timestamp` and `documents` grouped by `intrinsics`, `presentations`, `themes`, `effects` and `transitions`. |
| POST `documents/publish` | Initial catalog publication. Intrinsics carry ID and type. Collection requests carry ID and path. Distinct from subsequent content patches. |
| POST `documents/reconcile` | Sends `since` (signed 64-bit) and optional `feed`. Entries have `id`, `action`, `type` and optional `metadata` with path/name. Create, rename and delete actions are represented. Response data has `timestamp`, `feed` and `conflicts`. Conflict fields include `conflictType`, `id`, `type`, `path`, `uploaded` and `message`. |
| POST `documents/uploads/urls`, `documents/downloads/urls` | Requests URLs for `documents`. Separate blob upload/download clients handle the transfer. |
| POST `documents/uploads/confirm/initial`, `documents/uploads/confirm` | Initial and later upload confirmations. The `uploads` records contain `id`, `vv` and `size`. The confirmation response has `current_timestamp`. |
| POST `documents/batch-patches` | Sends `patches`. Each contains UUID `document_id`, string `vv` and optional string `patch`. The conversion code Base64-encodes binary data. The per-document result visitor recognizes `document_id`, `success`, `vv`, `patch`, `error` and `resync`. |
| GET `documents/{document}/snapshot` | Snapshot response has `snapshot` and `vv`. The client can read a stored copy for recovery. |

The client builds bearer-authenticated requests, serializes JSON models and
checks response types. The generated response handling also recognizes
octet-stream content. Call sites set `x-workspace-schema-version` for
publish, reconcile, upload confirmation and patch requests. Reconcile and
confirmation also have explicit `x-instance-id` setters. The binary contains
`x-client-build-version`. Actual header values, optional fields on a given
request, transfer encoding and timing have not been verified on the wire.

### Catalog, data and notifications

1. **Admission and opening.** Workspace and seat checks, a sync admission
   gate and migration state control traffic. A workspace can be held or a
   document limited to fetching while compatibility or rebuild work is
   pending. Opening a downloaded workspace restores its store and shared
   boundaries. Authoritative local content and eligibility to publish are
   separate checks.
2. **Catalog.** The reconciler diffs local placements against the imprint,
   sorts feed entries by timestamp, processes creations, moves and deletions,
   and schedules full uploads. It handles conflict renames and echoes of
   local actions. An imprint entry marked uploaded admits an existing
   collection document to ordinary sync. New documents require upload and
   confirmation. The client has separate paths for intrinsics. The imprint
   is insufficient to decide whether document content is current.
3. **Changes.** For an eligible loaded document, the remote outlet compares
   vectors and exports a Loro patch when needed. It can send a vector alone
   to learn what it lacks. The batch builder flushes at 500 records or
   before adding a record that takes a nonempty batch past a 16 MiB
   estimate. It adds `4 * ceil((vectorBytes + optionalPatchBytes) / 3)`
   per record. The server's actual limits remain unverified.
   The code tracks in-flight work by document, checks for
   missing or extra results, and can reschedule edits made in flight.
   A single SQLite batch may receive several distinct confirmations.
4. **Notifications.** The document event source constructs
   `wss://docs-api-cf.renewedvision.com/api/v1/workspaces/{workspace}/ws`.
   Its message visitor recognizes `patch_applied`, `document_created`,
   `document_updated`, `document_deleted`, `workspace_presence` and
   workspace migration start, progress, completion and failure events.
   The patch change fields are `document_id`, `version_vector`, `patch`,
   `device_id` and `timestamp`. Catalog events use `id`, `event_id`,
   `device_id`, `instance_id` and `timestamp`. Creation and update also
   expose `type` and `metadata`, with `url` on creation. The ingester can
   skip a covered advertisement or import a relayed patch directly. A gap,
   pending dependencies or a failed import can trigger a fetch. Socket
   connection, sync resumption and periodic ticks trigger catch-up.
5. **Confirmation and recovery.** After applying responses, ProCore records
   confirmed boundaries through its persistence layer. It can retry a
   failed boundary save. A batch failure can requeue individual documents.
   `RESYNC_REQUIRED` can cause a stored-copy read and recovery. The refusal
   decoder recognizes `op_gap`, `relay_cap`, `patch_too_large`,
   `DOCUMENT_NOT_FOUND`, `DOCUMENT_DELETED`, `DOCUMENT_NOT_UPLOADED`,
   `STORAGE_TEMPORARILY_UNAVAILABLE` and `INTERNAL_ERROR`. Paths exist for
   throttled retry with jitter, suppressing repeat refusals until another
   edit, and withholding an oversized delta even after a stored-copy read.
   No failure was deliberately induced against the service.

The workspace migration client has separate status, claim, heartbeat,
manifest, upload URL, confirmation, completion and abort calls under
`migration`. The client can hold reconciliation, writes and confirmations
during migration or stop for a required upgrade. Static models include
`CLIENT_UPGRADE_REQUIRED`, `VERSION_FLOOR_UNAVAILABLE` and
`WORKSPACE_SCHEMA_UNSUPPORTED`. A local editor should leave these flows to
ProPresenter.

### Background services

The installed launchd Workspaces executable matched the bundled copy.
The same Workspaces service and Snapshots child stayed running throughout.
At the initial and final handle checks the service held both samples'
`MediaStore/LOCK` and RocksDB files. Neither helper had a sampled handle to
the document database or registry. Short-lived access cannot be excluded.

The helper has a separate media syncer, gate, WebSocket channel, resolver,
uploader and downloader. Its client contains
`https://media-api-cf.renewedvision.com` and `/api/v1/media/` routes for
`changes`, `downloads/urls`, `uploads/urls`, `uploads/confirm` and multipart
init, signed URL, completion and abort. Seeing the helper alive or a media
transfer says little about document delivery. No media changes were tested.

### Static evidence anchors

These are unslid virtual addresses in the arm64 ProCore slice, SHA-256
`763eb5d8f684ecc421357393a84f229d0b40e5b494f143d706ab2f09014fc646`.
Use demangled symbols when comparing builds. A symbol's presence alone
does not show that the path ran during a test.

| Address | What to inspect |
| --- | --- |
| `0x5363bc0`, `0x53e325c`, `0x53e30ec` | Store boundary restore, CRDT reset/restore and joined-vector advancement |
| `0x51d6cec`, `0x536dfd0`, `0x53f02f0` | Reconcile task, catalog diff and imprint uploads due |
| `0x53f1a7c`, `0x59cf17c`, `0x536f1e4` | Loaded document conversion, Loro patch export and batch sizing |
| `0x5350eac`, `0x5355be8`, `0x63a5cc4` | Patch and reconcile request builders, HTTP method display dispatch (1 GET, 2 POST) |
| `0x553b6a0`, `0x545e808`, `0x567dadc`, `0x5680ff4` | Batch and patch serializers, Base64 conversions in both directions |
| `0x52a606c`, `0x52b6fb8`, `0x52e250c` | Patch result, reconcile data and refusal decoding |
| `0x5419064`, `0x53124f8`, `0x5313ae4` | Workspace socket URL, event tags and change visitor |
| `0x53f3ebc`, `0x53f4be8`, `0x54fa584` | Change application, resync-required handling and recovery from a server copy |

## Experiments

### Controls

The [contributor preflight](../../Testing/ProPresenterNativeAcceptance.md)
passed the account, build, signature, owner and helper hash checks. It
failed its all-writers-stopped check as expected because the two helpers
were running. The helper-running trials below used a separate probe.
The Workspaces executable SHA-256 was
`64ac59af7bd8ac8b0a8520b859f78b69aee15a21412f0d30ff59b39a3dadfaad`.

The local sample used the ordinary `workspace apply` command. For the Cloud sample,
a private Swift probe linked the existing core and used
[`prepare` and `commitPrepared`](../../../Sources/ProCRUDCore/NativeLocalTransaction.swift)
with the full stream read set. At that point the public writer rejected a
non-NULL Cloud ID. The probe pinned a single canonical root, marker, local UUID,
Cloud UUID, name, schema and registration. It checked the normal process
guard before writing and again before commit, required fully confirmed
starting shared histories, and checked the imprint had not changed under
it. Only the two known helpers remained during offline writes. Each changed
document got a generation-zero patch receipt in the SQLite transaction.
No sync process was stopped or restarted manually.

Read the database including committed WAL state while the app is open.
For recovery trials, only after normal quit and with the main file clean
and sidecars absent, a private copy of an earlier **same-workspace**
database was exchanged with the disposable sample database. Retain the
newer image separately, verify the baseline and catalog membership, and
keep the current imprint. The earlier image lacks both the edits and
their receipts. This deliberately simulates an out-of-date client with
unchanged membership. **Never use a database rollback as an edit, undo or
production recovery strategy.** No test rolled back a catalog creation or
deletion. The ongoing app state, account, device and server were shared
between runs. This cannot exclude every other on-device cache.

### 1. Activation and recovery

Both samples started without Presentations. In each, rename the default
library playlist and the first template inside the White Theme. These
exercise an intrinsic shared stream and an already uploaded collection
document. Neither edit changes a catalog path. Use distinct marker names
per sample. Repreparing the same edits produced no further changes.
Initial receipt counts rose from 17 to 19 in each database. Only the two
intended shared rows changed. Registry and imprint hashes stayed constant
across the external writes.

| Local time (PST) | Observation in the Cloud sample |
| --- | --- |
| 14:44:09 | Both patches committed. Local vectors advanced. The previous shared vectors remained intact. 32 of 34 shared rows matched. |
| 14:45:14 | After about 65 seconds with helpers only, both remained pending. Launched ProPresenter into the local sample. |
| 14:49:46 | Still pending in the inactive workspace. No confirmation was sampled before switching. |
| 14:52:11–13 | Selected the Cloud sample. Document-service TLS traffic and imprint advancement preceded confirmation. The Theme row updated at 14:52:12.693 and the playlist at 14:52:13.091. Both snapshot hashes stayed unchanged. The UI displayed the renamed playlist. |
| 14:54:59 | With the app closed, substituted the original 17-receipt image. Verified both markers absent and both original names present. |
| 14:55:09 | After reopening the Cloud sample, both edited snapshots returned byte-for-byte. The local and confirmed vectors equaled the two external receipt vectors semantically. Neither external receipt was in this database. |

Read-only sampling ran at roughly 450 ms intervals during activation. The
398 ms separation comes from the row timestamps. It
demonstrates why confirmation must be checked per stream. The observations
bound the tested intervals only. They do not establish a background polling
interval or exclude all inactive-workspace sync.

### 2. Independent Presentation edits

Created one temporary Presentation using the native UI, in Default with
no playlist link. Its row initially had no confirmed vector. About 2.3
seconds later it had a matching vector and the imprint showed its UUID,
path and `uploaded: true`. Waited for all 35 shared rows to match and
retained this baseline. The blank document had a logical path but an empty
stored Presentation name. The CLI's raw export rejected that initial
projection. The final export below used the native app.

| Run | Starting state and operation | Result |
| --- | --- | --- |
| A | From the uploaded baseline, set the CCLI song title offline. | The local vector contained the receipt while the shared vector did not. On reopen ProCore confirmed the title. |
| B | From the same baseline without A, add slide notes by slide-action UUID. In that transaction also restore the playlist and template names. | Before launch the Presentation had the notes and lacked A's title and operations. On reopen it acquired the title, retained the notes and confirmed both histories. All three edited documents reached confirmed state. |
| C | Reopen the same baseline again, with neither A nor B, no external receipts and the newer imprint. | Recovered both fields and both restored names. All 35 shared histories matched their confirmed vectors. Both Presentation receipt vectors were contained in local and confirmed history. Neither input vector alone equaled the result. |

In C the sampler first saw the Presentation snapshot from A's offline
write with a different shared vector. About 450 ms later it saw the merged
history and matching vectors. A first read after launch can be premature,
even after the catalog timestamp has advanced.

The merged Presentation snapshot SHA-256 prefixes were `775a6759` in B
and `e34247d6` in C. Compared decoded Loro deep values, state vectors and
oplog vectors directly between these two images. All three comparisons
passed. The native **File → Export → Presentation** output passed
`pro-crud validate`. Its protobuf contained the exact CCLI title from A
and the 372-byte slide-notes RTF with the exact text from B. This is
evidence of convergence for disjoint edits made from the same ancestor.
It does not determine a winner for two edits to the same field.

### Cleanup

Removed only the trial Presentation via the native UI. Its stream and imprint
entry disappeared. Restored the local sample as active and quit normally. Each
sample again had 34 shared and eight client streams. All shared deep values
matched their own baselines. Only the client Workspace value differed in
each sample. All Cloud shared vectors matched. SQLite integrity, snapshot
lengths, checksums and Loro decoding passed. Normal histories, receipts,
timestamps, caches and client state can differ after these tests. No
sample data, captures or application binaries are fixtures.

Before implementing Cloud support, ran the ordinary CLI again with the restored
names and the app closed. The local sample returned no change and no receipts.
The Cloud sample failed the registration check even for matching values.
The 12 `NativeLocalTransactionTests` passed, including helper identity checks
and rollback on an app launch detected before commit.

### 3. End-to-end CLI acceptance

Ran the new `workspace apply` on isolated copies of each sample with separate
registries. The playlist and template batch changed only the two intended
shared streams. Repeating it made no changes. This initial build required
a caller-supplied Cloud ID. It rejected missing or wrong IDs and a second
change to the still-pending Theme. The local receipt format, client streams,
shared boundaries and Cloud imprint were unchanged. SQLite integrity passed.

Then used the built CLI with the real sample registration and both helpers
running. Made two separate `rename-playlist-node` edits. No database swaps
or changes to sync bookkeeping were involved in this trial.

| Step | Observation |
| --- | --- |
| Quit, rename the library playlist, run `workspace sync-status` with the receipt's operation UUID | New name visible on disk, status `pending`. |
| Launch into the local sample | Cloud receipt still `pending`. |
| Select the Cloud sample | Status became `confirmed` and a fresh dump showed the edited name. The CLI blocked a write while ProPresenter was running, even with a matching value. |
| Request quit, then retry before accepting the quit dialog | The process guard still blocked the edit. |
| Finish quitting, restore the original name with another CLI edit | The second receipt started `pending`. |
| Launch directly into the Cloud sample | Both receipts were `confirmed`. The original name was visible on a fresh read. |

Reselected the local sample and quit. The same two helper processes remained.
Both stores passed SQLite integrity and Loro decoding for all 34 shared and
eight client streams. The first receipt still being confirmed after the name
was restored illustrates why field verification matters.

### 4. Automatic registration lookup

With the revised CLI, ran the same `workspace apply` command on a disposable
local copy before and after simulating a completed Cloud conversion. Only the
copy's registry, catalog and shared boundaries were used for the simulation.
The local write returned ordinary receipts. After conversion, the next edit
returned the registered Cloud ID and pending status for both documents.
A separate copy of the Cloud sample produced the same result. Both copies
rejected further changes to a pending document and a malformed registry ID.
This checks automatic detection separately from the native sync trial above.

## Implementation boundary

- [Registration and confirmation](../../../Sources/ProCRUDCore/NativeCloudWorkspace.swift)
  require the selected root, local identity and local availability. The writer
  now infers the Cloud UUID from the registry, then checks both identities and
  the catalog again before commit. The
  [transaction](../../../Sources/ProCRUDCore/NativeLocalTransaction.swift)
  checks each changed document's confirmed history under the SQLite write
  lock, preserves sync metadata and repeats the process check. An existing
  receipt can be replayed without writing the patch again.
- The CLI observes the local database. Native sync owns network requests,
  reconciliation, conflict handling and acknowledgement. If confirmation
  stalls, investigate in ProPresenter and preserve pending history. Never
  replay an older snapshot to force delivery.
- Qualification remains open for independently registered devices, same-field
  and structural conflicts, deletion versus offline edits, paused or
  disconnected sync, rejected updates, unavailable content, restarts during
  catch-up and other builds. Check remote readback and continued native
  edits separately. Creation, library moves, media transfers and migration
  also need separate coverage.
