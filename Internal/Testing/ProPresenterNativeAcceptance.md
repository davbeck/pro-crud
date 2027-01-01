# Versioned native acceptance

The existing native-exported 21 corpus, documentation and regression tests are
the baseline for preserving 21 behavior. They remain usable without installing
or launching another app version. Extend that coverage for changed adapters;
use fresh native acceptance where a changed conversion or behavior needs an
additional oracle. Record fixture tests and new native experiments separately.

Use [the release comparison](../Research/Format/ProPresenter22Compatibility.md)
for point releases. Run the compatibility fixtures on each change. Verify
new or changed behavior against a real editor where necessary and retain
the evidence for unaffected features. The contributor harness checks the
exact build in its profile to label an experiment accurately. The product
selects capabilities from the release family and the actual data.

When actually switching between pinned 21.4 and 22 applications, use isolated
macOS test accounts as described in `../Plans/ProPresenter22Support.md`. A renamed
app alone does not isolate the per-user workspace helper. Cross-version helper
isolation is not a prerequisite for local 22 implementation or fixture tests.
The installed 22 instance is an authorized test host. Use disposable local
workspaces and stop actual workspace writers for direct persistence experiments.
Use that editing evidence for local and Cloud workspaces. External edits
already sync through ProPresenter. Test Cloud registration, availability and
sync bookkeeping with fixtures. Do not request a Cloud workspace or a second
client for editing acceptance.

## Installed CLI and clean agent check

The 22.2 editing trial used a universal arm64 and x86_64 release build and
the two SwiftPM resource bundles. The architecture-specific bundles matched
byte for byte. The installation was ad-hoc signed for local validation.
Only the arm64 slice ran on the test Mac. No installer was distributed.

Repeat these checks after changes to the installed interface.

1. Stage the executable beside `ProCRUD_ProCRUDCore.bundle` and
   `ProCRUD_ProCRUDCLI.bundle`. Verify both slices and the commit reported
   by `--version`. Run `Scripts/cli-acceptance.sh` with `PRO_CRUD_BIN_PATH`
   set to the installed executable.
2. From outside the checkout, start with a clean environment, a new
   `CODEX_HOME`, and the installed bin directory first on `PATH`. Keep
   the test account's `HOME` so it can access its authorized registry.
   Use `skill install --agent codex`. Verify both installed skill links
   resolve inside the CLI bundle and compare the skill files and the
   output of `docs format --document native-editing` with their sources.
3. With the editor closed, use `workspace discover` and `workspace
   operations`. Follow both manifests in the installed guide. Choose
   unused IDs and names. Check that the registration preview creates
   no root, then create and replay the registration. Read the catalog
   ID from inventory. Compare `preflight` and `apply --dry-run` and
   verify unchanged inventory before applying the service manifest.
4. Inspect receipts, `contents`, `references` and the Presentation dump.
   In the trial the catalog and Presentation each had a receipt. Retrying
   reported both as already applied. The new Presentation retained
   “Hold for the host.” as its notes.
5. Select the slide with `targets --fields --operation apply-template`.
   A second batch created a Theme, changed the template text, applied it
   to the discovered slide, added a second slide in the existing group
   and set song credits. The two slides rendered, the three references
   resolved, coverage reported no observed gaps and replay made no change.
6. Return to the original registration, detach disposable test roots with
   `workspace manage` and verify the initial registrations and selection.
   The registration operation preserves the workspace directories.

## Offline preflight harness

`swift run NativeTestHarness --profile /path/profile.json --output /path/run.json`
is a contributor-only preflight for the initial offline persistence experiments.
It is not embedded in the document CLI or its installed skills. Preflight alone never launches applications, stops processes, changes helper
installations, edits document rows, or substitutes for native acceptance. The
explicit metadata experiment described below is a separate write action.

Create a private profile in the isolated account. Pin the actual app path,
version/build and signing team; use the registered workspace identity and exact
root, not a display name. When API/output checks are relevant, obtain the API endpoint from that
instance's Network settings and the Syphon source UUID with `snap-syphon list
--json` before stopping the app/helper. Omit `apiBaseURL` when no endpoint check
is selected; omit both Syphon fields when no Syphon output is configured. The
manifest records these checks as not applicable. Metadata-only experiments do
not require configuring an API server or screen output. A 22 profile has these fields (replace placeholders):

```json
{
  "accountName": "propresenter22-test",
  "applicationPath": "/Applications/ProPresenter 22.app",
  "applicationVersion": "22.0",
  "applicationBuild": "369098875",
  "teamIdentifier": "VERIFIED_SIGNING_TEAM",
  "workspaceRoot": "/Users/propresenter22-test/Library/Application Support/RenewedVision/ProPresenter/Workspaces/WORKSPACE_UUID",
  "workspaceID": "WORKSPACE_UUID",
  "storage": "native-loro-sqlite",
  "registryPath": "/Users/propresenter22-test/Library/Application Support/RenewedVision/ProPresenter/Workspaces/registry-v1.sqlite3",
  "helperRoot": "/Users/propresenter22-test/Library/Application Support/RenewedVision/ProPresenter/Helpers/Workspaces",
  "helperExecutable": "/Users/propresenter22-test/Library/Application Support/RenewedVision/ProPresenter/Helpers/Workspaces/PATH_TO_QUALIFIED_EXECUTABLE",
  "helperSHA256": "SHA256_OF_QUALIFIED_HELPER_EXECUTABLE",
  "apiBaseURL": "http://127.0.0.1:PORT_FROM_NETWORK_SETTINGS",
  "snapSyphonExecutable": "/absolute/path/to/snap-syphon",
  "syphonSourceUUID": "SOURCE_UUID"
}
```

For 21.4 use its exact pinned build and account/app paths,
`"storage": "legacy-protobuf"`, and omit `workspaceID` and `registryPath`
when the legacy workspace has neither. Do not infer originating version from
that folder layout. Disable automatic updates in both test accounts during
qualification without changing signed app bundles.

The harness verifies the account, app signature/team/version/build, account-local
helper installation, executable ownership and pinned helper SHA-256, and absence of ProPresenter/helper writers
in all test sessions. After those checks pass it verifies the API endpoint and
configured Syphon source are stopped, then inspects the explicitly selected
workspace and checks native registration/identity/local status. Mismatches write
a failure manifest without inspecting workspace storage. Invalid/unreadable
profiles remain command errors. Never automate helper deletion as a retry.

The rejection path leaves sentinel workspace bytes unchanged and never queries
an API or inspects the workspace after account/application mismatches. A passing
local 22 profile has now been exercised in the authorized account against the
new disposable **ProCRUD Local Persistence Test** workspace, with exact app
build/signature and helper hash, every native writer stopped, and a local registry
entry. No new macOS account or Cloud connection was needed. This does not qualify
cross-version helper isolation.

## Comparing field edits

Use `pro-crud workspace dump` to capture the disposable workspace before
authoring, after successful CLI application, and after reopening, continuing
the native edit and quitting. Compare the three frozen dumps offline with
`swift run NativeTestHarness --compare-edits trials.json --output results.json`.
Paths in each comparison are relative to the request file. Name each trial,
list the affected document and scope pairs, and explicitly list any newly
created streams in both `targets` and `created`.

```json
[
  {
    "name": "wide-studio",
    "before": "before.json",
    "applied": "cli.json",
    "saved": "native.json",
    "targets": [{"documentID": "587693C0-6F41-51D9-AF22-D2D0880C8188", "scope": 0}]
  }
]
```

The report groups canonical schema paths by root and scope. A `retained`
candidate changed from its initial typed value and matched the native save at
the same occurrence. Review `changedAgain` for subsequent deliberate edits,
normalization and lost values. Both lists may contain a path when different
occurrences have different outcomes. `unchangedStreams` lists root scopes
with no candidate edits. The comparison excludes untouched properties,
empty defaults on new rows and ambiguous moves of anonymous children.
Review the intended change, the native control and the selected occurrence
before recording acceptance. This comparison alone cannot certify a user
edit, deletion, appearance, playback behavior or synchronization. Keep source
dumps private. Trial names and reviewed schema paths can be published without
workspace values or device identifiers.

## Local metadata experiment

After the pinned process/account/build checks, this contributor-only command
applies targeted Loro operations and commits the new snapshot/vector/integrity
columns with an operation receipt in one SQLite transaction:

```sh
swift run NativeTestHarness --profile /private/local-test-profile.json \
  --output /private/local-test-run.json \
  --document-id DISPOSABLE_PRESENTATION_UUID \
  --set-copyright-title 'Local persistence acceptance'
```

Use only an explicitly disposable local Presentation. The production
`workspace set-copyright-title` command uses this same writer. The harness
requires every helper to stop for the pinned preflight. The production writer
allows the [per-user Workspaces service and its Snapshots child](../Research/Format/ProPresenter22BackgroundHelpers.md)
to remain running. It checks workspace registration and blocking processes again
before commit, rejects changed source revisions, and
preserves client streams, logical location, shared-version bookkeeping and all
unrelated fields/history. Retries recognize their existing operation receipt;
a matching value creates no patch or receipt. This harness remains
local-only. For the separate, explicitly authorized Cloud CLI trial, see
[Cloud document sync](../Research/Format/ProPresenter22CloudSync.md).

Explicit writer setup may initialize SQLite's normal WAL sidecars while holding
ordinary SQLite handles; it does not bypass locks or run a migration/repair.
Ordinary inspection supports a verified stable sidecar-free main image in private
memory, so a cleanly closed WAL database needs no writable setup for preflight.
An incomplete WAL/shared-memory pair still requires a
coherent SQLite backup or native open; inspection does not repair it.
No helper installation is deleted or replaced. The tested launchd-managed helper
restarted after SIGTERM; a controlled `launchctl bootout` stopped the submitted
job, and opening the pinned app restored the service automatically.

See `../Research/Format/ProPresenter22LocalPersistence.md` for the actual native
restart, continued edit, re-export, exact affected-row comparison and fixtures.
This evidence qualifies the tested metadata operation. Structure, membership,
media and other native edit families remain separate implementation work.

## Native experiment record

Associate the preflight manifest with the copied source workspace, input bundle,
before/after inventories and hashes, native re-export, and any Slide Images or
Syphon captures. Record the executable build, macOS/fonts, helper ownership and
whether the app/helper was stopped. Initial direct persistence experiments must
use disposable local workspaces with every writer stopped. They must prove
operation receipts, CRDT history/version vectors, generation/notifications,
multi-stream rollback and subsequent native editing before exposing writes.

For receiving-app acceptance, launch only the registered absolute app path in
the correct account. Verify the actual selected native workspace in the UI.
Import the corresponding CLI-generated artifact; reopen, edit, trigger/capture
where needed, restart, and export again. Compare identities/order/dependencies
and native output against the version-specific fixture set. Check the sibling
workspace hashes after alternating-version runs. A successful file decode or
offline preflight cannot substitute for these checks.

Store 22 reference images separately from 21.4 references, with pinned app/OS,
fonts and export settings. Follow `../../Fixtures/ProPresenter/README.md`;
Syphon frames remain diagnostics, not replacements for native Slide Images.
