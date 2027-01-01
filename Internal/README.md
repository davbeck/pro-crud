# Internal Contributor Documentation

This directory holds research evidence, experiment plans, implementation
proposals, progress notes, and fixture provenance. It is contributor context
and is not bundled with the CLI's public documentation.

Published usage and compatibility guidance belongs in [Docs](../Docs/README.md).
State supported behavior there directly, qualify version and scope, and
identify tool policies separately from native ProPresenter behavior. Keep
unresolved hypotheses, experiment procedures, and progress history here.

## Format Research

- [ProPresenter 22 support plan](Plans/ProPresenter22Support.md): staged
  interchange, native workspace, schema, media, rendering and release work.
- [Implementation status](Plans/ProPresenter22ImplementationStatus.md) covers
  completed stages, validation and remaining implementation.
- [Full native workspace editing for 22.x](Plans/ProPresenter22EditingParity.md)
  defines coverage, implementation stages and acceptance criteria for local
  and Cloud workspaces, shared content and per-computer settings.
- [Release compatibility](Research/Format/ProPresenter22Compatibility.md)
  compares 21.x and 22.x document fields, point-release behavior and
  compatible extensions to the native store.
- [Cloud document sync](Research/Format/ProPresenter22CloudSync.md) traces
  the 22.1 protocol, closed-app edits, recovery from an older local copy and
  a divergent Presentation merge. It also records CLI sync acceptance.
- [Native reader evidence](Research/Format/ProPresenter22Reader.md) and
  [versioned native acceptance](Testing/ProPresenterNativeAcceptance.md).
- [Local persistence acceptance](Research/Format/ProPresenter22LocalPersistence.md):
  native update/receipt hashing, atomic local metadata writes, restart, continued
  native editing, re-export and rollback fixtures.
- [External writes while ProPresenter is open](Research/Format/ProPresenter22LiveWrites.md)
  covers stale output and lost slide notes on 22.2. The
  [background helper trials](Research/Format/ProPresenter22BackgroundHelpers.md)
  examine local document writes after normal quit.
- ProPresenter 22 investigation: [storage and migration](Research/Format/ProPresenter22Storage.md),
  [code audit](Research/Format/ProPresenter22CodeAudit.md),
  [public/API/schema audit](Research/Format/ProPresenter22Public.md), and
  [native interchange experiments](Research/Format/ProPresenter22NativeExperiments.md).

[Fixture export workflow](../Fixtures/ProPresenter/README.md) describes native
reference generation and snapshot installation.

[CI checks](Testing/CI.md) describes workflow triggers, local validation, and
the rendering test environment.

- [Experiment backlog](Research/Format/Experiments.md): research procedures,
  completed comparisons, and remaining questions.
- [Theme research](Research/Format/ThemeDocuments.md): controlled input layouts,
  before/after results, Look captures, and unresolved resolver behavior.
- [Build and Delivery research](Research/Format/TextBuilds.md): native samples,
  indexing hypotheses, proposed commands, and the experiment matrix.
- [Planning Center research](Research/Format/PlanningCenterPlaylists.md): local
  workspace inspection, visibility diffs, and service-workflow experiments.
- [Services integration acceptance](Testing/PlanningCenterServicesAcceptance.md):
  CLI upload, native Planning Center download/link, and ProPresenter re-export
  verification.
- [Rendering research](Research/Format/RenderingBehavior.md): fixture evidence,
  renderer validation strategy, and gaps in native comparisons.
- [Presentation evidence](Research/Format/PresentationEvidence.md): element
  paint order and background fixture notes.

The research records migrated on September 5, 2026 preserve their original
context, including historical descriptions of tool support. They are not a
second maintained usage reference. Check current source and public docs before
using a recorded implementation status to plan new work.
