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

## New and duplicated local workspaces

Tested an empty schema-9 store with the two native markers, published
catalog and completed placement cutover. A version-1 registry entry used
the lowercase local UUID, matching directory, local availability, no
Cloud identity and the observed schema string 22.9.0. Selecting it in
active_local_uuid and starting the app created a Default library, three
built-in Themes, 19 shared intrinsic streams and eight client overlays.
The intrinsic IDs matched the independently initialized source profiles.

Next used workspace manage to create a second root with only LibraryData,
rename it and select it. Applied structure.json before opening ProPresenter.
The three streams comprised LibraryData, First Light and Morning/Theme.
Eleven links resolved. The retry returned all original receipts. ProPresenter
retained them, supplied missing defaults and showed six Master slides.
Selecting Double showed Verse, Reprise, Verse and Reprise with two slides
each. The inspector showed Sunrise on the first slide. Set the CCLI title
to First Light continued in 22.2 and saved. The app retained all cue IDs
and the ordered arrangement and grouped the one root cue into a new group
named Recovered. A blank group with an empty name is the native initial
form for a document without a named group. Raw root cues and unnamed group
members are distinct editing choices. A default Stage layout in this new
profile referred to an absent timer before any user Stage edits.

The app's .pro export stored the six cues in a different array order.
The group member lists determine Master order. Export → Slide Images with
PNG without slide background produced the six Master slides even with
Double selected. Images 1 and 3 were byte-identical, as were 2, 4 and 5.
The initial render matched all occupied pixels at 1920×1080, with four
changed alpha values on Sunrise and six each on Daylight and Dusk.
After the [glyph coverage investigation](RenderingIssues/README.md#native-22-glyph-coverage),
the three Master comparisons match all premultiplied RGBA bytes.

Duplicated the initialized local workspace, including its 32 document
histories. Renamed First Light and changed the title in the copy.
The document URLs resolved to its own managed files. A trial including
a copy of MediaStore retained 54 absolute source paths in that index.
Set the copied store aside before launch. With just the document histories
and managed assets in the new root, ProPresenter rebuilt all 54 associations
as matched, all paths under the new root. The independent name and title
appeared, with eight slides in the selected arrangement. Changed the copy's
title again in the native editor. After quitting, that change persisted and
the source presentation remained byte-identical. The production copy
therefore leaves the materialized media index to ProPresenter. It creates
a fresh local registration and receipt history. It does not register
Cloud accounts or copy credentials or active helper sessions.

## Import, merge and in-place replacement

In the independently copied workspace, transferred First Light from the
original root by its local ID and revision. Imported the native Presentation
export into a second stream. Imported the Theme payload and appended the
same template with a fresh namespace. Appended the exported Presentation to
the transfer. This created three new collection members. The only unresolved
reference after publication was the pre-existing default Stage timer.
A separate preflight caught a duplicate stream and a stale source revision.

Both imported arrangements displayed Double with their eight slides. The
transferred document's selector offered Master and two entries named Double.
Selected Master in the app and counted twelve slides. The two halves retained
distinct cue identities. Replaced the contents under the original transferred
document ID using the six-slide export. ProPresenter then showed the selected
Double arrangement and the CLI-authored title Replaced in place. Saved
Native edit after replacement in the inspector. The new history includes the
twelve-slide version. The fixtures preserve both post-save states.

## Resource adoption and relocation

Added a background image action on Sunrise and a horizontally flipped fill
on Daylight. Used the existing MediaIdentity fixture's SharedRectangle.png,
8,051 bytes, SHA-256
`f2ff729c982781c305820664296dbe2f81e847a1108bac5d1d0fbb1c9d83c2ff`.
The CLI reported two available occurrences and no materialized references
before launch. ProPresenter showed the blue rectangle on the right in the
Daylight thumbnail. After editing the CCLI title and quitting, the helper
had matched both occurrences to the declared asset with two distinct
transformation IDs. Batch replay after the native edit made no changes.

Tested three distinct cases while moving the file to a new name, each
followed by launch, native inspection and a read of the closed store.

| Document change | Helper association |
| --- | --- |
| Both paths only | Document locators found the new file, but the asset record still named the old path |
| New shared asset UUID, same occurrences | Both references retained the old asset UUID, resulting in different-asset-association |
| New shared asset UUID and two new occurrence UUIDs | Both matched the new file path and new asset. New transformation IDs remained distinct |

The last result is the basis for remapping both identities on relocation
and content replacement. The enclosing slide, element and action keep
their identities. The older helper rows still existed at inspection time.
No direct MediaStore mutation or claim of immediate garbage collection is
involved. Files removed from active use have a recovery link under the
local operation receipt. The helper also adopted a new foreground action
using the repository's 854×480, 30 fps, 60 second MP4. A 1.5 second in point
and the editable On cue slide survived a title edit and restart.

A final single batch exercised the production relocation command and both
archive types. It mapped one asset and two occurrence IDs automatically,
published First-Light-Final.png and retired the prior path. It also imported
a ZIP containing NativeBundle.pro and the shared image from MediaIdentity,
and the native Theme export. Replay was a no-op. In ProPresenter the new
Media Import document had both slides. A subsequent CCLI edit persisted.
The closed store showed the relocated action and fill matched to their one
new asset and final path, and the imported pair matched to the existing
bundle asset UUID and SharedRectangle.png. Each pair had distinct occurrence
UUIDs. The unrelated video association and transformation ID were unchanged.

## Slides, typography and delivery

Studio was created in Default in the disposable copy via 34 ordered CLI
operations. The two original slides have a 1920×1080 canvas. The first
contains one example of each of the eleven native shape types, including
a hand-authored cubic path and a six-point star. The second uses a panel,
three shapes copied from the first slide with fresh IDs, and three lines
of text. Alignment, distribution, a resize to 1280×720 and a resize back
ran against the same native draft.

Replayed the 34 operations in a fresh local workspace with just LibraryData.
Creation, shape changes and individual transforms now calculate circular
rounded-rectangle corners using the shorter dimension measured in slide
coordinates, as in the canvas resize trial below. The two receipts replayed
without changes. `atlas-drawn.loro` is the updated CLI result for that
comparison. `design.loro` remains the input to the original continuation
tests. The seven text edits also replayed without changes.

The next seven edits used Avenir Next, bold and italic runs, a custom
capitalization range, a replacement within the underlined line and a
half-second child delay. The editor showed the five steps in the requested
order, with Dissolve on the text and a Cut exit. The first object is
frontmost. Placing the panel first obscured the poem. Return in the native
editor created a third slide from the second, with fresh identities,
cleared text, the same geometry and a parent text entrance even with no
paragraphs. The original two cues acquired empty default text submessages
on their graphic elements with null RTF and absent attributes.

Moved each poem to the front, filled the third slide with three underlined
runs, set the title and reopened. Exported Studio.pro and three PNGs from
File → Export → Slide Images with PNG, slide background omitted and Include
Media Actions enabled. The first comparison from the exported presentation
had 24 occupied-pixel differences on slide one. The native stream also lost
fills on the graphic shapes with a disabled line mask, empty text and absent
attributes. Replaying the stored cubic segments, regenerating the circular
corners of rounded rectangles and retaining those graphic fills resolved
the shape differences. The [text controls](RenderingIssues/README.md#native-22-glyph-coverage)
resolved the remaining differences. All three slides now match every
premultiplied RGBA byte, from both `front.loro` and `Studio.pro`.

Switched both text objects to Underline inside ProPresenter. The editor
listed the base text as step one, then Daybreak on slide two or One, two,
three on slide three. Selected Build From 3 (two) on slide three and saved.
The resulting reveal type is 2. A single underlined run retained the old
first child and its 0.5 second delay. Three underlined runs yielded three
children, indexed 0 through 2. With reveal_from_index 2 only the last two
children were scheduled, between the panel entrance and the poem exit.
The fixture tests compare the entire native slide after mapping the two
newly assigned child UUIDs.

## Template application, linked uses and reflow

In the same copy, created Studio Forms/Theme with Opening, two templates
captured from Studio, and Closing. Applied Poem to two new Studio Verse
slides with 1920×1080 and 1280×720 canvases. The first slot matched by
name, the other by reverse-order text fallback. A second application was
semantically unchanged. Formatted the middle line with underlining and
the last line with a custom capitalization range, then split at offsets
5 and 10, trimming the line separators.

22.2 reopened four slides in order with Dawn, underlined Noon, SUNSET
and Starlight. The presentation size warning specified that the test
canvases did not match any configured screen. Changed the CCLI title to
Verse Continuation and saved. All four cues and their group remained
identical. The two file exports retain the template IDs and build order,
and each presentation slot's attributed text. The Theme bytes did not
change. Joined the first three cues into the original slot using line
feeds. The capitalization range now spans offsets 10 through 16 again.

Linked Studio Prompt and a new Studio Preview audience Look to Poem.
Renamed it Verses, moved it to index zero, then moved the Theme to
Studio Designs/Theme. Readback found the updated Message fallback fields
and the Look's root-12 document path in the same transaction. The active
Look was left alone.

## Playlist trees, templates and client expansion

Added a Library group, Matinee and Encore, a colored Session header,
two links to Studio Verse, a placeholder with its own nested link, and
a hidden row. Copied the group, preserving the references and assigning
seven new identities. Saved a Studio Running Order template, applied it
to Encore and expanded both groups in the local stream. In the Media
and Audio playlists added a still, one second of mono AAC and an empty
smart directory. Created a Video Inputs row for an unbound Studio Input
with shared and client definitions. The audio fixture is a generated
440 Hz sine wave. No external input device was used.

In 22.2 both groups were expanded. Matinee and Encore each showed two
Studio Verse rows and one additional hidden item. The Media and Audio
browsers displayed Studio Card and Quiet Tone, Video Inputs showed one
cell, and the smart directory offered Open Folder. Renamed Encore and
the two media lists, duplicated both media lists, exported Encore, saved
it as Studio Native Order and created a playlist from Studio Running Order.
The shared histories named natives-PlaylistLibrary, natives-PlaylistAudio
and natives-PlaylistTemplates include both the original CLI edits and
these native continuations. The earlier plays histories are the controls
before the native session.

The saved template replaced presentation row names with the document
basename and reset visibility, including the linked placeholder name.
The native insertion cleared placeholder content, leaving the resolved
row name and an empty slot. The current template editor follows those
rules. Ordinary subtree duplication retains visibility and linked content.
Native audio duplication retained the asset, changed occurrence, cue,
action and row IDs, populated the mono channel, and wrote duration 1.
AVURLAsset returned 0.975328798 seconds on this export. AVAudioFile
returned 44,100 playable frames at 44.1 kHz.

In the same session, Studio Prompt displayed Starlight with network
access disabled. Changed dismissal to After 10 seconds. The only saved
Message differences were clear_type 0 to 1 and time_to_remove 6 to 10.
The inactive Studio Preview Look showed its alternate template indicator.
Entered 0.75 seconds for transition duration. The saved value was 0.8,
the only changed shared Workspace field. The default Look remained active.


## Playlist adoption and local reconciliation

Imported the new Encore export, the existing PlaylistEditing/CLIInput
portable archive and PlanningCenterEditing/CLIInput into the copy.
The imports added four Presentations. Encore's three references resolved
to a single Studio Verse (2). Two new reusable groups in the import batch
replaced unavailable source definitions by explicit UUID binding. The
portable archive reused the 8,051-byte SharedRectangle.png at its existing
path after checking the content. The reference scan had no gaps and the
same pre-existing stage timer reference as before.

Applied the stored Slides / Chorus 4 / Slides sequence as Stored Order,
set its linked Presentation to A minor and the announcements destination,
then saved a playlist-overrides checkpoint. Simulated loss of the local
override by unlinking and unhiding that row. Applying the checkpoint made
all intrinsic deep values identical to those before unlinking. The retry
returned the original receipt with no change. Separate tests replace and
reorder rows under fresh IDs, change titles, remove an item, repeat a
remote ID and introduce a conflicting local link. This is a local mirror
experiment using the existing synthetic plan. No service requests were made.

## Linked controls, shortcuts and recurring events

Applied controls.json on the copy. Fourteen operations created a prop
with a shape, text and a ten-second clear delay, two macros, a disabled
communication action, a disconnected MIDI device with empty ports and
automatic reconnection off, an inactive calendar, a timer, a clear group,
a label and a menu binding. The ten changed streams matched the ten
receipts on replay. The controls-before and controls histories cover all
ten streams. The controls-native histories capture subsequent app edits
and normalization on the five streams that changed.

After reopening the app, the previously imported playlist showed its
hidden item and Stored Order override. Props showed 10.0s Studio Standby.
Timers showed 00:02:15 Studio Countdown. Studio Clock showed the timer
and the prop with a two-second delay. Studio Reset showed the timer,
Studio Clear and disabled Studio Note. No macro had startup enabled.
Settings → Devices offered Connect for Studio MIDI with Auto Reconnect
off. Renaming it to Studio MIDI Local changed just the shared name.
ProPresenter added a blank text definition to the prop's banner shape
and a default configuration with no selected timer type to the two
timer invocations. It left the timer definition alone.

Key Mappings showed the injected Control-Shift-Command-K on About.
The other sections were Clear Group, Group, Macro and Prop. Assigned
Control-Option-Shift plus J, P and C to the macro, prop and clear group.
The map serialized each target by category, name and UUID, with matching
identification in the value. The stored keyboard equivalents were
lowercase, the modifiers [3, 2, 1] and the MIDI fields zero. Renaming
Studio Clock to Studio Clock Native kept both the shortcut and original
identification. In contrast, the Group editor stored K as code 11 in
Groups. Control-Option-Shift-G stored just G, showed a conflict with
Verse 5 and rejected Backspace with an A through Z hint.

The Devices MIDI Map belongs to this Mac. With the test device
disconnected, changed Reset Timer from note 27 to 71, checked the
midiMapping-v2 preference, restored 27 in the app and verified the
stored value after quit. These mappings are separate from MIDI
shortcuts in KeyMappings. No device was connected.

Calendar Enabled was off. Calendar showed six instances of Studio
Meeting with a macro action at 11 AM Pacific, Mondays and Wednesdays
from April 30 through May 21, 2040, excluding May 7. Changed the April
30 description with Only this Event and the May 14 description with All
Future Events. The first operation added a keyed exclusion and a new
standalone event. The second ended the original series an hour before
the selected start and appended a series with the original end date.
Both created fresh event and action UUIDs, used the macro identification
for the action name and cleared the action label. The split-calendar
manifest reproduces the three native records up to new action UUIDs.
The next CLI batch restored May 7, skipped May 2, detached May 9 as
Studio Single, replaced the renamed macro's shortcut, set both a MIDI
and a keyboard assignment on Studio Reset, removed the menu override
and cleared G. The disabled schedule retained six active occurrences.

## Second calendar and shortcut check

Reopened after the CLI edits. The Calendar window still showed Calendar
Enabled off, with Studio Meeting on April 30, May 7, 14, 16, 21 and
Studio Single on May 9, all at 11 AM. The shortcut table showed C, R
and P with the assigned modifiers, but no W next to Studio Clock Native.
Editing it to Control-Option-Shift-W created a second entry with the
same UUID and new name, leaving the previous name in the map.
The reassigned-KeyMappings history contains both. The CLI now matches
the complete identity, follows a definition rename in the same batch
and migrates a unique stale mapping on explicit assignment. Removing
a binding by UUID removes its old aliases too.

After this keyboard edit the Studio Reset MIDI tuple had returned to
zero. Values in the KeyMappings MIDI fields therefore cannot establish
that a particular note triggers an action. The Devices MIDI Map is a
separate setting.

## Action controls

On the first Studio Verse slide, used Add Action for Studio Preview,
Studio Clear, Stage + Audience, Studio Standby → Trigger, Studio Clock
Native, Stop Capture, Session Audio Native, Photo Bin, Studio Input,
Studio Countdown, Studio Prompt, Studio MIDI Local → MIDI Note Off and
Clear → Announcement. Used Hot Key to set U. The dialog accepted A–Z
and stored code 21. The menu exposed edit and removal entries for the
individual actions. No playback, capture or hardware action was run.
The native-actions history continues verse-joined. The test manifest
uses the native UUIDs so every stored field can be compared directly.

The timer action used Reset and Start with a snapshot of the client
countdown settings. The macro and prop included the parent collection's
name and UUID. Playlist actions recorded both ID and name, left item
selection empty and disabled retrigger. The video input was a media
action with input layer 3, an audio selection and 16 channels. The earlier
playlist live input retained layer 0 and an empty selection. These are
distinct authoring contexts.

The CLI authored the same 13 actions with fresh IDs on slide two,
disabled the communication command and changed Stop Capture to a
disabled Start Capture with a 1.25-second delay. Added a Look to the
timeline at 36.5 seconds, set Y, renamed the macro to Studio Clock
Continued and set a MIDI shortcut on Studio Reset. All three changed
streams replayed unchanged. After reopen the grid displayed U and Y,
matching video input labels and both sets of badges. The menu resolved
the new macro name and exposed all action editors. Key Mappings showed
Control-Option-Shift-W against Studio Clock Continued. Closing without
further keyboard edits retained the MIDI tuple byte-for-byte.

Changed the second slide's destination to Stage and set Go to Next
Timer with Loop to Beginning. The timer field read 8.55 seconds and the
badge displayed 8.6. The only changes between second-actions and
continued-actions were the destination (2 to 1), time (0 to 8.55),
completion action (1 to 3) and target (0 to 4).

## Entry transfer and recovery

Used the Macros checkpoint immediately after the native rename. Inserted
Studio Operations, then moved Studio Clock Continued to it. Preflight
with restrict identified the two slide invocations that named its old
collection. With remap both parent collection references changed while
the invocation IDs, macro UUID and cached parameter names stayed intact.
Copied Studio Reset into Studio Operations as Studio Stop with new IDs
for all three actions. Copied the Look action from the second slide to
the new macro with a two-second delay.

Removed Studio Reset’s note action, changed the macro color, then
restored just that action from the historical checkpoint. The original
three actions compared equal including order and UUIDs, and the new color
survived. The ten-operation batch (including the second cue’s completion
change) wrote two streams. Replay returned both receipts without writing
again. The move-before and move-after Macros histories and move-entries
manifest exercise this sequence with the continued-actions presentation.

On reopening, the Macros panel showed Studio Reset with all three
action badges. Slide two showed 5.2 seconds and its Edit Action menu
resolved Studio Clock Continued under Studio Operations. The next
native save, after configuring outputs, retained the Macros history.

## Output screens, stage assignments and reusable canvases

On the same local copy, created a Stage screen and an Audience screen in
Configure Screens. Renamed Stage Screen 1 to Studio Stage. Set a placeholder
device on Studio Preview Screen, enabled the background and corner pinning,
and incremented its red level. The screen-control manifest reproduces the
shared entries, the two local rows and derived Look membership. The selected
rows in screen-result exclude the Mac's display configuration.

Duplicating Current + Next Text in the Stage Editor gave Studio Stage Native
two different identities. The layout UUID starts FE4FE752 and its slide UUID
starts 4F57C45B. The local mapping uses the **slide** UUID with a null layout
name. Renaming the screen left the cached name Stage Screen 1 in the mapping.
Adding Stage to the second Studio Verse cue recorded the screen UUID and
name, with both layout parameters null until a layout is picked.

The 17 operations in studio-output wrote four streams. Replaying the batch
and the subsequent duplicate, resize, reset and remove batch produced no
further edits. On reopening in ProPresenter the inspector exposed Current
Line and Next Note in Studio Confidence and the Stage control selected it.
The Looks editor showed Studio Layers with a 1.375-second transition and
Messages and Announcements off on the second screen. Studio Break had
15-second auto-clear. The Masks editor listed Studio Bar and its Blanking
bar graphic. Renaming the mask to Studio Footer retained its UUID. The
next save added native empty text defaults to the graphic. Changed the
Studio Local Program Syphon delay from zero to two frames in the app.

Discovered that new virtual source using snap-syphon. A stable frame at
1920 × 1080 after 20 samples showed the Studio shape sheet. A 32-second
recording at 30 fps captured the next slide's panel entering, then the
third slide's initial blanks. These are diagnostic live observations.
The reference slide images are from the separate slide export.

### Output arrangements

Created a two-part Edge Blend in the app. The screen-blend fixture is
just that virtual screen. The equivalent blend-control operation produced
no patch. Applied splits and reopened Configure Screens. The Grouped
screen read two rows and two columns at 3840 × 2160. The mirror listed
two outputs with Main Mirror at 1280 × 720, and the 80-pixel blend
listed two devices with Left Projector and a 2480 × 720 canvas. The
next save retained both shared definitions and local arrangements.
Removed the two trial screens and set the preview blend to 128 pixels
in finish-splits. Replaying each batch returned both prior receipts.

### Test patterns

Selected all ten built-ins in the Test Patterns panel. The pattern
UUIDs appear in the patterns-client operation history. The shared
document remained empty. Pattern-control recreates the client state
from patterns-initial-client, including seven property overrides. The
stored Solid Color key really contains PATTTERN. On a subsequent CLI
edit the app displayed Studio Calibration in Avenir Next Bold 68 for
Studio Program, and read the center line, circle and invert controls.
The app canonicalized the font face and removed default overrides.

The grid-client control records Focus after incrementing spacing from
40 to 41 and hiding the grid. Spacing is an integer child of the Show
Grid boolean even when off. The editor reproduces that row and preserves
it across toggle changes. In the first reopens the panel showed 40 for
externally supplied spacing, even with a nested integer. After a native save of 41 and restart,
turning Show Grid back on also displayed 40. Another save removed
that override. The CLI warns about this native restoration behavior.

## Message definitions, values and actions

Used Add Token to enter four text prompts in Studio Tokens, then the
adjacent menu to select Studio Countdown and System Clock. A literal
prompt named System Clock is a different union member from the clock.
The native shared record uses the token UUID in a dollar-brace marker
in message_text. The client record references those UUIDs in reverse
insertion order on the first save. ProPresenter rewrote those entries
in body order on a later save. Text, timer configuration, timer format
and clock format are per-computer. Web notifications stayed disabled.

Starting from natives-Messages, message-control recreates both
native-msg-Messages records, including Chapel in the Location prompt
and the 15-second dismissal. Adding Studio Tokens to slide two in the
app produced message-action.json. Its values are independent copies
in body order, including Chapel and the 135-second timer configuration.

The messages trial made Studio Arrival and a separate Studio Overflow
copy. ProPresenter showed Door Two, 1:35 without overrun, 24 Hour,
No Date and the selected time format. Overflow showed After Timer
Expires. Arrival showed After 30 seconds. The UI let us edit the
prompts and the app saved new values. The three-stream follow-up
rebuilt the original message text, set Door Four, wrote Entrance A
only to its slide action and removed the copy. After reopening, the
editor showed all three attachments and Door Four. All batches
replayed with no additional writes.

### Unicode near the last token

In 22.2 the final clock reopened as literal marker text after a door
emoji at the start of the message. Pasting the same emoji into the
native editor before an initially working copy reproduced the issue
on re-selection. Continuing the body edit in the app dropped the clock
from the token list while retaining the literal marker. The reference
report detected the missing token.

Isolated cases used the same clock type with a space after the prefix.
A door emoji followed by the clock and zero or one trailing period
failed. Three trailing periods worked. A decomposed acute e before
the clock failed with no suffix, a precomposed é worked and so did
the emoji after the clock. The preflight warning is a risk diagnostic
based on these cases. It never normalizes or silently pads the message.
The tests retain all six strings byte for byte.

## Inputs and copyright defaults

Added an unbound second video input called Studio Auxiliary and the
unbound audio input Studio Mixer. In Auto On, checked Video Input 2
only and set the input audio transition to 1.8 seconds. The saved
array contained [1]. The shared definition has the same UUID as the
local assignment. Native unassigned video uses a platform-1 empty URL,
display color, no alternate audio, audio type 1 and alpha type 1.
Input-result contains only the four input collections and transition.
It omits physical display and audio device identifiers.

In Settings → General, enabled Copyright Display with All Slides.
Inserted the Studio prefix in Edit Layout. The license was empty
throughout and reporting was untouched. Input-control recreates the
selected input fields and the complete Ccli history value from
copyright-before. The layout stores atomic tokens in a movable list.
Adding a prefix is a list insertion, with the following tokens intact.

The ten-operation inputs batch touched five streams. It moved Studio
Rear and Studio Monitor to the front, bound audio behavior, added a
cue action, renamed and duplicated inputs, adjusted color and changed
copyright formatting. The reference report resolved all eight input
positions including three live video consumers. On reopening,
ProPresenter displayed Studio Rear, Studio Input, Studio Aux Left and
Studio Aux Right in sequence. Studio Monitor checked the first two
and Studio Mixer still selected its original source, now third. Checked
the second source on Studio Mixer as well. The next save contained
both indices. First and Last and all seven copyright fields appeared
in the app. The subsequent save preserved the Ccli definition exactly.

Input-remove deleted the copy and explicitly redirected Studio Rear to
Studio Aux Left and Studio Monitor to Studio Mixer. The same manifests
exercise rejection without a reference policy, dual-scope reordering
and independent local source binding in the test suite.

## Capture Settings

Selected the virtual Studio Program screen and a Disk destination in
Movies. Save As created Studio Archive at 720p30 (6 Mbps). Record-seed
and record-result contain the two scoped record_settings values on
either side of this operation. Record-control reproduces them, including
the independent stream IDs in the paired active copies. Auto routing,
Save As Studio Archive Control and a change to 1080p30 (20 Mbps) left
the first preset on its original encoding when reselected.

The record batch saved Studio Backup, crossed its audio channels, copied
it to Studio Annex, selected the backup and added a capture action to a
different document. Replay returned the original three receipts. On
reopening, Capture Settings showed Studio Backup, Studio Program, Disk,
Movies, 720p60 (16 Mbps). The routing window mapped channel 1 to R and
channel 2 to L. Selected Studio Annex and changed its encoding to
720p30 (10 Mbps), then chose No Preset. After quit, only the copy had
changed in shared storage. The unnamed client copies retained the
changed encoding and crossed routing with fresh matching preset and
stream IDs. Native routing rows can be reordered by channel index.
Record-remove removed the copy, selected Studio Archive again and
replayed without another write. These trials did not start capture,
contact a streaming provider or save a key.

## Disconnected communication devices

Used Settings → Devices → Add with Auto Reconnect off for each of
the ten available parsers. Device-control recreates the definitions
and device-result contains the scoped native rows. The serial device
name and interface ID were cleared for portability. All network
interfaces were Any, addresses empty and MIDI ports unassigned.
Checked the alternatives in the Hardware menus. AMP offers TCP, UDP
and Serial, Sony BVS offers Serial and UDP, and VDCP offers TCP and
Serial. The remaining seven have one transport each.

In Art-Net, changed Universe from 0 to 3 and Sub-Net from 0 to 2.
After reopening both were 0. The native ArtnetHardware message is
empty. This trial does not establish persistence for those controls.
The DMX Map base address is a separate preference.

Applied devices, then replayed its three receipts. ProPresenter showed
Studio Keyboard, Studio Port and Studio Other Port. Studio Port showed
Device, Accept On and 19002. Studio Other Port showed Controller,
Connect To and 19003. Auto Reconnect stayed off. Changing the first
port with Tab and leaving the panel showed 19007 but reopened as
19002. Entered 19007 again, pressed Return, reopened the panel and
renamed the device to Studio Port Native. On quit only its shared
name and local port and transport name changed. Device-remove deleted
the duplicate and rebuilt the original assignment with defaults. At
no point was Connect pressed or a communication action triggered.

## Mac MIDI and DMX maps

The Devices popovers write current-user preferences in
com.renewedvision.propresenter. MIDI Map uses JSON Data under
midiMapping-v2. DMX Map uses an integer under dmxBaseAddress. With
all devices disconnected, entered 21 instead of 1. On reopening the
control channel was 37. Return clamped 512 to 495 and 0 to 1.

Starting at 1, Auto Fill assigned numbers using the original command
order, including the logo position. Auto Fill using the first value
in each form instead used the displayed section order. Midi-sections
captures the resulting 33 entries. Audio and Go to Beginning both
had note 7, and the hidden logo entry had note 8. The two forms can
overlap. Rejecting duplicate notes would exclude this native state.

Mapping-check filled from zero, assigned Reset Timer to 71 and set DMX
base 39. Dry run preserved the revision. Applying changed both keys,
replay returned the same receipt, and the app showed 71 and 39 with
control channel 55. The next quit retained the same revision. Restored
the original map (Reset Timer 27) and the original absence of the DMX
override (base 1). No workspace changed in order to publish either
preference.

## Audio setup and route ownership

The shared audio_channel_count changed from 2 to 4, then 6 and then 1.
The local digital_audio_setup gained buses, with Pro Channel names,
false controls and level zero. Muted channel 4, named channel 3 Booth
Left and made a custom Main route. A count increase retained the custom
route and expanded the automatic SDI/NDI map. Reducing the count to one
removed routes to higher buses while keeping all 16 physical output
rows. Capture and input settings were unchanged. The stepper stops at
16. Typing 17 in the text field produced 17 buses in the popover.

Audio-control contains these four native setup values with device
names and render IDs replaced by test strings. The regression compares
by channel_index because native map order varies between saves.

The routing manifest returned two receipts and no writes on replay.
After opening, the audio grid showed Pro Channel 1 routed to physical 2,
Pro Channel 2 to physical 1, Program Left to 3 and Studio Feed to 4.
Physical 3 and Studio Feed were muted. Renamed Program Left to Studio
Bus A. After quit this name was the only setup change when compared by
channel index, including the SDI/NDI routing and delay. SDI/NDI remained
disabled. No playback or tone was started. Routing-remove restored two
buses and automatic maps on both outputs. In the same session Devices
showed the original DMX base of 1 and MIDI Reset Timer of 27.

## Field ownership in the coverage matrix

Use `workspace coverage --fields` with the pinned 22.2 descriptor.
An entry combines the declaring message, field name and number with
a root kind, scope and access context. The first matching path is a
selector pattern. References back to the same type, such as actions
on media markers, do not require infinite paths. Use the concrete
`workspace targets --fields` listing to resolve each occurrence.

* Graphics.Shadow.style has a single defined value, STYLE_DROP (0).
  The object and text editors only offer a drop shadow. The style
  has no alternative setting. Shadow visibility, softness, opacity,
  angle, offset and color are independently editable.
* Option 51301 excludes obsolete storage from the native adapter.
  A legacy protobuf may still use that field. See the
  [schema and storage observations](ProPresenter22Storage.md#native-document-representation).
* The paired playlist histories use fixed document types 1 (Library),
  2 (Media) and 3 (Audio) across both scopes. A mismatched pair fails
  projection. ProPresenter builds the client shell from the shared rows.
  Only node state such as expansion can override this structure. See
  [playlist materialization](ProPresenter22Playlists.md#native-oracle)
  and the tree and expansion trials above.
* Provider records and local links have separate ownership. During the
  [connected playlist checks](ProPresenter22PlaylistTemplateEditing.md#connected-local-overlays-and-stored-sequence-workflow)
  the local link and visibility stayed editable while the stored plan
  and item stayed intact. The access rule applies to the complete
  provider branch, except for the local linked item.
* UUIDs on created objects and the key fields of keyed maps identify
  the row. Moves preserve those identities. Copies allocate fresh
  identities and rewrite internal references. Matching per-computer
  overrides use the identity of their shared owner. See the entry,
  device, input and recording trials and
  [typed map keys](ProPresenter22ConfigurationRoots.md#scoped-projections).
* ProPresenter writes `value_array_migration_version` on document roots,
  `media_identity_schema_version` and `bundled_theme_rollout_sequence`
  on Workspace, and separate version stamps for bundled Theme rollout.
  The local workspace trial contained the suffixes 1, 2 and 3 on
  `bundled_theme_rollout_sequence__version_`. These fields track migrations.
  Preserve them when editing the enclosing document. Media occurrences
  also carry their identity schema version. Adoption uses version 1.
  The Media provider and file download identifiers follow the source.
  A local reuse keeps the source association and allocates a distinct
  occurrence. Provider association tests use constructed local records.
  No provider account or remote item was modified.
* Live Look state and device connection status follow live selection
  and connection events. Edit the saved Look, bindings and reconnect
  preference separately. The device trials used disconnected controls.

Operation evidence identifies a specific observed invocation. Property
evidence applies only to the named owner and property. An implemented
operation without a native trial stays separate from a verified edit.
The status of rendering or interchange never promotes editing status.

The [22.2 trial index](../../../Sources/ProCRUDCore/Resources/edit-trials-22.2.json)
lists the manifest sequence and the canonical paths reviewed for each trial.
Keys under `edited` record deliberate changes or native controls. Keys under
`retained` record values such as initial text settings or file metadata that
survived but were not individually selected. Those paths qualify preservation
only. The first review used the [offline comparison](../../Testing/ProPresenterNativeAcceptance.md#comparing-field-edits)
on 33 three-way trials in the local copies, alongside the original controlled
edits. Use the same comparison when extending the index. Confirm the intended
operation and continued edit against the named fixtures before moving a field
from `retained` to `edited`. Keep the two lists disjoint within each scope.
A change to the canonical path or access policy needs a new review.

## Studio Orbit mixed editing trial

On the duplicated local test workspace, `orbit.json` made 31 changes
across four streams. Created a folder and two libraries, reordered them,
created a Presentation and a second copy, moved the first document behind
the second, and moved the library into Studio Trials. A playlist item
created before the move resolved to the new path and retained Full Set.
Move, split and transfer placed slides 1, 2, 4 and 3 in Master order.
Short selected the first group. Full Set selected Intro, Middle, Intro.
Spare was a duplicate of Full Set. Three linked operations set the
document name, operator notes and slide notes. The other slide annotation
used a nested action path. The CCLI author survived the publisher reset.

The chart manifests registered an original one-page PDF, linked the
Presentation and one slide to a duplicate of it, and consolidated both
references to the registered file. The duplicate disappeared. An
independent unreferenced copy was retired and restored using the original
receipt. The retained and restored bytes matched the source. Both
references remained under Media/Charts through the native saves.

The links and settings batches changed seven and five streams respectively.
They relinked a template row and its sample, updated a local connected
item without a service call, removed a smart folder and a message
template, changed the Closing template text, moved and renamed a playlist,
added a disposable subtree and an inactive document action, replaced
and moved group rows, ended a recurrence, and reset a test pattern.
They also bound a disconnected fictional video source and a disabled
1280 × 720 audience screen to a placeholder. All seven manifests in
this trial were preflighted and applied twice. Each replay returned
the same receipts with no writes.

ProPresenter showed Studio Orbit in Studio Trials and the Full Set
playlist selection. Its menu listed Master, Short, Full Set and Spare.
The slide grid showed five positions with Intro repeated. In the editor
the first notes read “Opening cue”. The third slide in Master was
“After dark” with “Darkness before clouds” in Slide Notes. The fourth was
“Passing clouds”. Screen Configuration showed Studio Monitor at 1280 × 720
on Studio Output A.

Changed the operator notes and labeled the third slide “Sky cue”.
After quit, the Presentation differences were the two intended edits
and the disabled black default background. Library, playlists, other
definitions and Theme data were unchanged. ProPresenter inserted a default
screen row into each saved Look, ordered local screens by the shared
definitions, and added empty automatic audio routing to the disconnected
input. These three adjustments are now reproduced during preparation.
The two pre-existing timer links stayed unresolved. No new dangling
references appeared.

The final eleven-operation batch unlinked the inactive action, removed
Spare, a media action, a build, the empty library, a playlist header
and the expanded subtree, converted the test plan to a local playlist,
unbound the test input, disabled the main audio output and changed the
placeholder to a two-part mirror. The replay returned all five receipts.
After restart, Full Set remained selected with only Short and Master
as alternatives. The edited operator notes and Sky cue label survived.
Studio Monitor showed Mirror. Changed the last slide label in the native
editor and quit again. Compared with the CLI result, that label was the
only Presentation difference. The two placeholder outputs and disabled
main audio state were retained. The trial used no hardware for playback.

## Slide data links and visibility

The `signals` batch on the duplicate workspace changed 74 operations, including
restoring Main audio, registering the local Studio Feed text file and creating
four Stage layouts. Each has eight objects. The 32 link kinds are exactly the
active union members in 22.2. The current slide, timer, video and audio
countdowns, capture and input conditions appeared as six distinct rows in the
Shape inspector under “Any of the following conditions are met”. It showed
Slide Text, Studio Countdown and Input 1: Studio Input. Screens listed all
four layouts. Visiting them in Edit Layouts and moving the rule owner right
one point changed x from 988 to 989 and inserted native text defaults on ten
shapes. Every link in `signals-result.json` matched the pre-launch value.

`signals-next` detached alternate text, changed the image to the next slide,
switched capture elapsed time to status and replaced the rule with “None of
the following conditions are met”. After relaunch the inspector had only
“Slide Text / Has text” and “Studio Countdown / Is running”. The four changed
positions (1, 5, 7 and 13, zero based) and the other 28 lists matched exactly
after quit. Both commits replayed unchanged. The two unresolved default
timer references elsewhere in Stage predated the trial. The projections
retain only these test objects’ data link lists, in layout and element order.
These trials check the saved links, including the local file, reserved
`.invalid` RSS URL and saved provider options. They did not contact a feed
or provider, or activate a Stage output.

## Effect and transition documents

In Motion Control, `transit.json` added Move In from Left (1.25 seconds),
a slide Dissolve (0.55) with a Mask Reveal text animation (1.05), a video
Cut and an inline Color Swap. The presentation transition popover showed
Move In, From Left and 1.25. I starred it there. In the Studio Card media
inspector I added Adjust Color and chose Save As, Studio Grade. On quit
the store grew from 47 to 49 streams. The `fx-` histories include both
native definitions and the consumers. The following identities are distinct.

| Kind | Catalog stream | Definition UUID | Consumer field |
| --- | --- | --- | --- |
| Transition | 6A3D8D8B-7B45-4C80-9703-2D28F617D5CE | 6C67AD35-84FC-431E-8EB3-7037A9A99DF8 | Transition.favorite_uuid |
| Effect | EC7A2380-220E-4B25-A082-C0A20647FE67 | 5E8C39AA-BAB3-4AC6-9C3A-5A6CB4122A73 | Media.DrawingProperties.selected_effect_preset_uuid |

The Transition definition also references its own definition UUID. The
consumer owns its own effect UUID and retains the render ID. Starring
changed only the effect UUID and favorite reference on Motion Control.

`favorites.json` changed the first favorite to Studio Push (1.75), refreshed
linked uses, saved Studio Dissolve and Studio Wash from inline payloads,
created Studio Blue and Studio Lift, and changed references on the video,
slide and media playlist. The 15 edits produced seven receipts. Both this
batch and the subsequent `gallery.json` replayed unchanged. On reopen the
menu listed Studio Dissolve, Studio Lift and Studio Push. The selected
transition showed From Left and 1.75. The Effects inspector showed Studio
Blue with Color Swap (tolerance 0.625) above Adjust Color. It also listed
Studio Wash and Studio Grade. Disabling the second effect there changed
the inline copy, preserved its link and left the definition enabled.
Editing the displayed name during that session left the persisted name
and path unchanged. All six definitions and the Motion Control document
agreed with the pre-launch dump on exit.

On Studio Palette I added each of the 38 effects offered in the media
inspector, disabled each and saved Studio Controls. The `palette-`
histories preserve the native list in menu order. The CLI catalog carries
the renderer IDs and the 76 named parameters (65 float, seven color and
four integer). A test rebuilds every entry and compares the entire payload
with the native definition, including typed values and descriptions.

Copying Motion Control to a second test workspace with a different
Studio Wash left that Blur preset in place and created Studio Wash 2
(Color Swap). Seven receipts replayed, all five favorite links resolved
and the source stayed unchanged. Schema 9 indexes paths by kind, so a
transition and an effect can share a name. The transfer test covers both
the shared name and a case-insensitive collision in just one catalog.

## Media settings and playback markers

In Studio Reel, the app displayed the original Intro marker at 00:08;00.
I added markers at the beginning and midpoint of the minute-long test
video. `palette-PlaylistMedia.loro` shows a movable list in time order
(0, 8, 30 seconds). The unnamed markers have null names, a UUID, a color
and an empty ordered actions list.

`reel.json` removed the zero marker, added a marker at 42, attached a
disabled Clear action, moved that marker to 15.5, renamed it Bridge, and
edited the other two. It changed the clip's video, transport, audio and
drawing settings and the separate Studio Palette image transform.
`replica.json` rebuilt the 38 inline effects by catalog name and saved
Studio Recreated. The batches wrote one and two receipts respectively
and replayed without further changes.

The markers appeared as Warmup 00:06;08, Bridge 00:15;15 and an unnamed
00:31;15. Properties showed Scale to Fill, Top Center, Flip Horizontally,
crop 9/14/7/12 (top/right/bottom/left), 3 plays, Soft Loop 0.75, Fade to
Clear, trim 2 to 48, duration 46, speed 75% and hardware decoding Disabled.
The image inspector showed Flip Vertically. Its Effects menu included both
Studio Controls and Studio Recreated, and Studio Blue retained its original
name after restart. Selecting the matching preset from this menu produced
no persisted change to the image's null preset reference.

I changed Bridge to Bridge Native and flipped the video vertically in the
inspector. `reel-native-PlaylistMedia.loro` differs from the CLI result
only in that name, the flip and the exchanged top and bottom insets. The
action, its disabled flag, the clip's audio gain, fade values and retrigger
choice, and the image's complete transform and effects survived. This
checks persistence only for settings without a visible inspector value.

After relaunch the marker was still Bridge Native. Flipping horizontally
exchanged left and right. With just the vertical flip active, rotating
from 0 to 90 brought the right edge to the top. With neither flip it
brought the left edge to the top. The inspector also offered 180 and 270.
`rotate-native-PlaylistMedia.loro` is the final state with a horizontal
flip and 180 degrees. The test reproduces each intermediate edge position
and compares the complete decoded playlist to both native saves.

## Timeline events and timecode

Motion Control started with one slide, one foreground video and an empty
timeline. In the timeline's Add Media chooser, selected the same frame-test
MP4, then set Duration to 84, Loop and Timecode on and Base Time to
`00:00:12;00`. The app retained the existing managed path
`Media/Assets/First-Light-Video.mp4` and asset UUID
`70BDC99B-8A32-5CA7-96DA-6EEE1C12A103`. It uppercased that UUID on the
timeline and created a new occurrence and media action at 17.64 seconds.
The action has a blank name. Its file source uses platform 1 and the
empty video-local URL uses platform 0. It stores a 60-second duration,
an audio subtype and H.264 metadata. Applying `timeline-control.json`
to `timeline-before-Motion.loro` with those identities reproduces every
decoded field in `timeline-native-Motion.loro`.

Applied nine edits to that control and replayed the batch with one
receipt. The app opened six events on the Slide, Media, Audio and
Action tracks. Two occurrences of Cue 1 at 1.5 and 21.75 seconds
surrounded Cue 2 at 9 seconds. The video moved to 4 seconds, the new
Quiet Tone audio to 14 seconds and a disabled Slide Destination to
24.5 seconds. Duration was 96, both switches were off and Base Time
was `00:00:09;15`. Changing Duration to 111 and turning Loop on
preserved the action event names. The app replaced the test slide
captions with Cue 1, Cue 2 and Cue 1. The checked-in `timing.json`
uses the resulting rule directly.

Replayed `reverse-time.json` on this save (`timing-next-Motion.loro`).
Named the second cue North Star, changed its slide action label to
New direction, moved it to the front and retargeted just the last
slide event to it at 32.75 seconds by its persisted Loro occurrence.
The app showed Cue 2, Cue 1 and Cue 1, independent of the cue and
label names. Timecode was on at `00:01:05;15`, Loop was off, and a
7.5-second slide show displayed 15 seconds total. Changed Duration to
108 and the slide show to 10 seconds (20 total), then quit. The two
intervals and two slide captions were the only differences from the
trial CLI result. With caption maintenance, the manifest followed by
those two edits reproduces the saved `reverse-native-Motion.loro`.


Finally, `interval.json` cleared the slide show and set 8.75 seconds.
Both changes committed in one receipt and replay returned it. The next
launch showed 8.8s, 18 seconds total, and exactly 8.75 in the Custom
dialog. Changing that value to 6.25 and quitting changed only
`/root/SlideShow/slide_show_duration`.

## Canvas size and Presentation properties

Selected Resize → 1024 × 768 on both Motion Control and Studio, each
1920 × 1080. Resized Studio Verse to 1280 × 720, including one slide
already at that size. Changed its display checkbox, artist, author,
album, publisher, year and song number in the Presentation inspector.
After quit, only the larger Studio Verse slide changed size. Both Motion
Control slides kept their timeline, notes, timing and video settings.
Its 42-point text ran at 29.867 inside the RTF and the input font still
read 42. See `resize-before.loro` and `resize-native.loro`.

Applied `poster.json` to the duplicate workspace and replayed both
receipts. The editor showed Leaf with Horizon, Rail and Spire on a
1200 × 1000 canvas. Background and Show On Screen were on. The credits
read Arbor, Rivers, North, The Garden, Cedar House, 2021 and 276547.
Changed Size to 1280 × 720 in the inspector. The app scaled the four
frames and both pairs of slide and template guides on independent axes,
including locked and rotated elements. Font sizes 85 and 11 became
61.2 and 7.92. The kerning in the RTF scaled by the height ratio.
Custom chord ranges, text margins, stroke widths, rotation, builds,
scroller settings, notes, credits, music keys and completion links
survived. The two rounded rectangles retained roundness 0.275. Their
normalized horizontal and vertical radii follow the shorter dimension
in absolute coordinates. The app also populated empty text defaults
on graphic layers, changed the imported paragraph tail indent in the
metadata, and replaced the Presentation-level gradient with black.
The gradient on Rail remained intact. The original trial file records
the rejected background for comparison. Current preflight rejects
that field. See `canvas-before.loro` and
`canvas-native.loro`.

Applied `wide-studio.json`. The editor showed a 1600 × 900 canvas,
a solid blue Presentation background, Spring · Arbor, The Cedars,
A. Chen, In Bloom, Cedar Lane, 2025, 289617 and the supplied Sunrise
image in the Artwork well. The background offers a color swatch
and a system color panel. The element fill inspector also supports
gradients. The library row showed the Presentation destination.

Changed the publisher to Riverside Native. Selected Rail and Spire
together and chose Flip Vertically. Changed the library destination
to Announcements and quit. The differences were exactly the publisher,
destination, and flip modes 2 → 3 and 0 → 1. The encoded image stayed
byte-identical. The three operations in `canvas-control.json` reproduce
this native edit of `wide-studio.loro` as `wide-native.loro`.

The next nine operations in `canvas-arrange.json` unlocked all,
changed properties on two elements, moved them forward and backward,
then to the front and the back, placed Spire first, and resized just
the second slide. The app reopened showing Spire, Horizon, Rail, with
Rail flipped horizontally. Used Unlock All, Hide on Rail and Bring
Forward. Only the two lock flags, Rail's visibility and layer order
changed. The final stack was Spire, Rail, Horizon, and slide two
remained 1920 × 1080. `canvas-follow.json` recreates that final
native edit. Both published batches replayed their original receipts.

## Text fills and typography

Replayed `design.json` and `style.json` in the new Studio Atlas workspace.
The 94 operations of `atlas-layout.json` created a second Presentation
with seven slides, text and shape fills, line masks, chord notation,
alternate text, list, tab and paragraph settings, notes, custom attributes,
shadows, feathering, lettering and delivery steps. The
CLI applied two receipts and replayed them. Studio and Studio Atlas both
opened. The editor showed Watercourse, the notes, 1600 × 900, Demi Bold
Italic, Text down, Replace line returns, Stroke, Shadow and Max Line Width.

The first writer changed only the typing default when selecting a fill
or capitalization for a complete box. On reopening, the inspector still
read Text Color and None. Selected All Caps on the first box, then Text
Gradient, Background Blur, Text Cut Out and Background Invert on boxes
two through five. Used Media Fill on slide seven with the same
SharedRectangle image. Changed the title and quit. See `atlas-control.loro`.
The selected graphic styles occur in both the typing attributes and
a custom range over the full string. ProPresenter removed the foreground
color from the affected RTF. The two media occurrences had independent
IDs and shared one managed asset. A new image fill used the file source
with Scale to Fill, zero initial dimensions and an empty format.

The revised writer produces these ranges directly. `atlas-fills.json`
added seven more slides in Samples and changed the title to Watercourse
and Samples. One receipt replayed. The editor showed All Caps, Text
Gradient, Background Blur, Text Cut Out, Background Invert and Media Fill.
The last two boxes displayed Atlas.png. Changed alignment to Left on
slide thirteen and returned to it after selecting another slide. Its
fill and alignment stayed selected. `atlas-continued.loro` retains both
IDs and the overlapping ranges on the final slide. On the visible ranges
the helper populated the PNG format and 854 × 480 dimensions. The
eleven Studio Atlas occurrence records all resolved to Ready with
matching declared and materialized assets. The default Stage document
added during initial setup had one unresolved timer link, unchanged
by the second batch.

The tests replay the second batch from the native control, compare
the RTF and file-backed occurrence to the native picker result, and
check the saved ranges, alignment, shared file and identities. The
earlier 94-operation manifest now uses the same revised writer.

## List markers and linked groups

Continued from `atlas-continued.loro` in the same 22.2 workspace. Applied
and replayed three batches in order. `atlas-type.json` replaced plain
text with an inverted background and with a media fill. Appended the
second text to the blur example without removing its source, then
split its source at the newline. `atlas-verse.json` added two timers
in both scopes, added two named group definitions with a link between
them, assigned the groups, colors and W and S keys to the placements
and set action duration and a Bible reference. The reference test
covers saved metadata only. It did not fetch a passage.

On the numbered control the default AppKit RTF reader returned 42
UTF-16 units while ProPresenter's capitalization covered 51. The
TextKit 1 option exposes a tab, number and tab for each of the three
paragraphs. Replacing the last four characters through the native
offsets now works. `atlas-boxes.json` also edited the start and delay
of a child build and added three slides. The two lists started at nine
and used parentheses and brackets, respectively. The chord on “High”
moved from offset 17 to 28 after the first two markers were inserted.

On reopening, the Timers module displayed Encore as Elapsed Time at
00:00:09 and Overture as Countdown to Time at 19:44. The editor showed
Watercourse and Samples, Background Invert on the replacement, and
Media Fill with Atlas.png for both First chapter and Second chapter.
Both lists showed their specified markers. The station Build inspector
showed Dissolve, 1.25 seconds, With Slide and 0.55 delay. Changed
alignment on the bracketed list to Right and returned after selecting
the preceding slide. The alignment and list remained. After quitting,
`atlas-next.loro` retained the definitions on both placements, codes
23 and 19, action duration, Bible fields, all three authored marker
strings, the child start and delay, the font annotations and the
foreground preservation flag on the last box. The media inventory
contained fourteen distinct Studio Atlas references, all matched
and Ready. The same built-in Stage timer reference remained unresolved.

## Relay slides across six owners

ProPresenter 22.2 (369229837), macOS 27.0.1 (26A434), arm64, schema 9,
Loro 1.13.3. Started with the Atlas workspace above, including both
continued presentations (`atlas-next.loro` and `relay-studio.loro`).
With ProPresenter closed, preflighted, applied and replayed the nine
`relay-*.json` manifests in order — inputs, data, graphics, media,
stage, theme, props, mask and ccli. The 263 instructions produced
11 scoped receipts. The video and audio inputs were unbound. All
network addresses used the reserved example.invalid domain. The
copyright number is a test value.

The three Studio Relay slides have 33, 38 and 6 objects. Signals
sets each of the 32 data links. Palette combines editable text,
lists, builds, paths and shapes from the two source documents.
Sources has a title, five media fills, six disabled media actions
and marker automation. Made layouts, templates, a single-prop
collection and masks from those slides. Copied the elements and
actions to the copyright template, keeping its original text box.
Assigned the new Theme and Palette mask to the Relay Mix Look.

Reopened the workspace and checked the following controls.

- Show had three slides. The editor showed the managed video,
  website and “Input 2: Camera Stage Right” on the respective tiles.
  Both offline HLS tiles said No File Selected. Neither the inspector
  nor persistence establishes playback support for HLS fills.
- Edit Layouts showed all 77 objects over three layouts. Signals
  used Any with conditions on Slide Text, Overture, Video Countdown,
  Capture Session, Input 2 and Audio Countdown.
- The Props module showed Single Prop Mode and 6.2, 5.2 and 4.2
  seconds. The Props and Mask editors showed 6, 38 and 33 objects
  per item. The CCLI editor showed 78 objects.
- In Looks, Relay Mix had Props, Messages and Announcements off.
  All three masks and the new Relay Graphics Theme were available.
  Remove Alternate Theme was enabled. Kept the live Default Look.
  The separate Theme editor's collection menu was inaccessible.

Moved five objects one point right with the arrow key. After quitting,
checked the saved streams against the applied dumps. The five X values
advanced from 1316 to 1317 on Tile Camera in the presentation, 2882 to
2883 in Stage, 50 to 51 on Palette in Masks, 1002 to 1003 on Alternate
Text in Props and 86 to 87 on Tile Station in CCLI. The presentation
is saved in `relay-saved.loro`. Each owner acquired 15 empty text
defaults on shapes and the video fill's format changed from mp4 to
h264, color format from 2 to 1 and artist from Studio to absent.
Media action metadata persisted. The presentation acquired a disabled
black background. The client audio mapping order changed with the
same assignments. All 188 media occurrences had unique IDs. The 152
file occurrences matched Ready assets, with nine live, nine web and
18 remote occurrences. Only the preexisting built-in Stage timer
reference remained unresolved.


### Video Stream and audio fills

On the same build used `stream.json` to make a five-slide comparison
in the same workspace. Served only the manifest and six one-second
segments from the [loopback test](ProPresenter22HLS.md) on 127.0.0.1,
with separate request paths for each control. Preflight, commit and
replay made no requests. In Show, both actions and both shape fills
had the stream glyph. The warning in the document header identified
the canvas size. Both shape inspectors said No File Selected even with
a working endpoint. The shape menu lists Media, Web and Video Input.
There was no playback trial. The Media Bin's **From Video Stream**
dialog reported On-demand · 0:06 for the same VOD, and created Studio
Network. Only this dialog requested a manifest during this check.

In the third slide's shape inspector, Choose accepted Quiet Tone.m4a
and selected the existing Relay Recording.m4a asset. After switching
slides the inspector still displayed the linked file. On disk it is
an audio occurrence with a file selected under SourceInfo, an empty
FileProperties URL, no reported duration and no channels. The shape
can contain audio even though audio has no visual frame. The other
stream selections remained unchanged. See `stream-saved.loro` and
`stream-playlist.loro`. The latter is the shared Media playlist,
including its one native action. It uses video with SourceInfo.hls
and the audio subtype. Its 16 channels, source selection, label,
transport, frame rate and identity casing are checked against CLI
authorship with supplied duration and frame rate. The CLI does not
probe URLs for these values.

## Tour media and booth controls

Used the same Studio Atlas workspace and 22.2 build 369229837.
Starting after the Studio Stream save, applied tour and tour-shared
to Studio Relay, its Theme, Stage, Props, masks and copyright slide.
Replayed both. The fourth slide showed all seven objects. In the Shape
inspector, Tour Screen showed Relay Station.mp4 from a relative path,
Tour Festival showed Poster.png on the disconnected Studio Archive
volume and Tour Recording showed Relay Recording.m4a from the local
workspace. Moving Tour Screen right changed x from 2540 to 2541.
The app filled in h264 for the relative file and added empty text
defaults to media shapes. The artist, relative URL, volume names,
Windows drive and share flag survived. Across the six owners, file
inspection reported exactly twelve disconnected files, the poster
and network audio in each. The kiosk is a web source. No external
volume was mounted and no file was adopted for an offline locator.

The booth manifests use these additional controls.

- doors. Added Relay Doors with a Theme template, network visibility,
  one clock, Locations and two different timers. Native Messages showed
  System Clock, Locations, Overture and Encore in order, and North
  Entrance. The save reordered the four local rows from reverse insertion
  order to body order. Comparing by token ID gave identical names, tags,
  text, clock options, timer configurations and all timer format fields.
  The action kept its separate South Doors override. During preparation
  a replay in another CLI process exposed unstable dictionary encoding
  of UUID keys. Recreated just the test message with the stable encoding.
  Reversing the input key order replayed both receipts. Changing the
  text with the same batch ID was refused.
- desk and lists. The control deck displayed On Air with Relay Scene,
  Desk and Warmup. The startup macro is empty. Relay Program showed
  both the header and cue. All three playlist trees, the future event
  with fractional timestamps, clear group and macros matched after save.
- devices and stage. Kept auto-reconnect off. MIDI ports with synthetic
  IDs, Art-Net, serial framing, loopback addresses, parser configuration
  and the serial and TCP interface IDs were retained. The app cleared
  an unavailable UDP interface ID to the default interface. Added a
  disabled placeholder Stage screen with a layout assignment. The
  client kept both that assignment and the two audio input modes.
- record. Reopened three saved capture presets, including an interlaced
  encoder, test RTMP and HLS addresses and two synthetic Resi identifiers.
  The active disk preset and its local destination kept Movies, separate
  active stream identity and the crossed audio map. ProPresenter reordered
  some other audio rows without changing the mapping by channel index.
  No broadcast, connection, recording or provider operation was started.
- actions. Studio Conductor opened in Edit with Doors, Capture and
  Marker. Moved Capture down one point, from 130 to 131. The native
  save (booth-conductor) kept all 28 actions in order, the disabled cue
  and the 27 disabled additions including a copied Prop slide. The stop
  action retained its explicit false alert flag. Other than the nudge
  and a native default background the presentation matched. The snapshot
  included the original timer reference in the built-in layout and no
  new unresolved local links.

## Copying actions across owners

On 22.2 build 369229837, applied booth-programs and booth-copies to
Studio Atlas, then replayed them. The 40 and 16 instructions changed
four and five streams respectively. Replay returned the nine original
receipts. No new unresolved reference appeared. Reopened ProPresenter
and used the context menu on Control Program. It showed edit commands
for both Relay Sources invocations, Stage, Overture, Encore, start and
stop capture, Relay Doors, four Input 2 audio actions, Relay MIDI,
Relay Switcher, Slide Destination, Relay Mix, Relay Desk, Relay Reset,
Relay Media, Relay Audio, Relay Recording, Camera Stage Right and
Relay Channel. No action was triggered.

Each of the three playlist types had a disabled cue containing 27
explicitly selected actions and four additional copies of complete
lists from Studio Relay, for 37 actions total. Each header contained
three selected actions in the requested order. Relay Scene and the
future calendar event used the same 37-action construction. The prop,
Theme and copyright template each received the 27 selections and six
source actions. The actions include an explicitly disabled invocation,
a stop without an alert, a zero-velocity MIDI release and a fixed
prop duration with follow disabled. The copies-Calendar control
matches the entire event reconstructed from booth-relay and
booth-conductor, including the nested media and object identities.

Renamed Control Program to Control Booth in the UI. The playlist
item, nested cue and first ordinary media action changed name. In
the three playlist streams and Macros, the app also resolved the
station file into a workspace-relative URL and refreshed metadata
for the two available files, including artist, codec and color format.
The new occurrence IDs, asset bindings and order were retained.
Calendar, Props, Theme and Ccli matched their pre-launch data.

The CLI captured the library playlist as Relay Control Sheet. The
native save kept all the copied header and cue actions in that template.
A playlist action identifies a live playlist and its child node.
Copying to a template makes a new template item ID. That ID cannot be
substituted for the item_uuid of a playlist action. A duplicate playlist
tree, in contrast, has its own valid target nodes.

For comparison, used **Save As Playlist Template** on the same source
in the app. This produced a separate template. Its header had no
actions. Its cue had 37 rows but mask, multi-screen, library playlist,
two foreground media and one background media rows had type zero and
empty payloads. Audio and media playlist actions had no item UUID or
name. The original CLI template remained unchanged. Capture in the
CLI preserves the stored actions and their destinations. Native editing
through this menu can lose those settings.

## Playlist insertion and cue names

In Studio Atlas used **New Playlist from Template** twice with the
two templates above. Both results had the same losses seen in the
native save, including three missing header actions, six empty cue
payloads and two playlist actions without their item target. Both
insertions also turned the individual disabled actions back on.
The cue itself stayed disabled. The two source templates retained
their respective contents. A few occurrences now had URLs with
only a platform value. The same asset occurred with a valid URL
elsewhere in the workspace. The empty occurrences do not identify
a second file. Two different nonempty sources for one asset remain
a conflict.

Used Rename on four more disabled cues (booth-labels) with no
actions, three layer actions, live video followed by ordinary
media, and a stream followed by live and ordinary media. In every
case the row and cue name changed. Only the first ordinary media
action takes the row name, and a live video in that position
suppresses the change. Layer actions keep their names. Repeated
the four edits via the CLI with Field in place of House. After
restart the names in the Library view and in storage agreed on
all four, including the HLS source and the two unchanged names
after it. The earlier Control Booth row became Control Desk.

booth-times, booth-roles and booth-restore added target, time and
action completions, shortcuts, expanded groups, hidden items,
an Instrumental arrangement, destination and music key settings,
sample content for placeholders, and two offline foreground folder
rules. Library, Media, Audio, Templates and Props retained their
changes. Floor Program showed Studio Conductor with Instrumental,
the header and cue samples, and the saved template rows in order.
The CLI applied Relay Control Sheet to this populated list.
Its eight items matched the entire pre-launch value after quit,
including all three disabled header actions, all 37 cue actions
with 33 disabled, and the original playlist links. No action was
triggered. These are separate observations from the losses seen
with the native template creation and insertion menus.


## Audio devices and local interfaces

In Studio Atlas used Devices with Auto Reconnect off. With UDP Listen,
Via showed Any for en0 (Wi-Fi), en3 (Ethernet) and the loopback
interface. Changed the first to Wi-Fi in Settings. The device name
became en0:36755. On returning from the device list, Settings still
showed Wi-Fi and the saved UDP record carried interface_id en0 and
an empty address. Retained this control, added a second identical
listener on en3 and repeated with an address and a matching name
(network-names). On restart, even the native control reverted to
Any. All three interface IDs became empty. The same two adapters
on TCP Accept On retained their interface IDs and labels. A second
parser, Sony BVS, also reset the UDP interface on Listen and Connect
To. On this build Via for UDP is not a durable setting. A bind
request with a specific UDP interface gets a warning. None of the
test devices was connected.

In Audio, changed a master solo and then turned off the second bus
solo. The only new solo persisted on bus 1. The old shared
audio_settings record and selected_library_name were initially
absent. studio-shared-audio set the compatibility record with
separate output and monitor devices, two logical channels, crossed
physical channels and test tones explicitly off. The record and
library selection survived exactly, independently of the devices
used by this Mac. Audio settings on this computer use the client
digital_audio_setup and the shared count.

studio-outputs created four buses and three separate outputs.
The app showed System Setting for Inspector, the offline Studio House
for Main and SDI & NDI enabled. Both popovers showed Relay One and
Off Air muted and Relay Two solo. Renamed Announce to Speech Booth
in the SDI routing popover. The next save retained all the other
bus settings and every channel and route on Main and SDI, comparing
by channel_index. The monitor's automatic stereo routing expanded
from two rows to four. A Main device with disable_main_output_device
set was re-enabled on launch.


## Input sources and disabled Main

Cleared both Main and Inspector device assignments with studio-offline
and disabled SDI & NDI. Audio showed None for Main, Listen On Main
for Inspector and Enable off for SDI. The absent devices, disabled
state, settings and custom routing matched on the next read when
comparing the map by channel_index. The only exceptions were two
temporary test tones. Both reset to false. The logical test was on
a muted bus with no route. The physical test was on a muted channel
of a disabled device. No playback or test output was requested in
the UI. With a named device the earlier trial demonstrates why the
disable flag alone does not survive. The positive disable operation
clears Main and a contradictory request to both assign and disable
Main is now rejected. The earlier studio-outputs manifest records
the negative control.

vision-sources added five inputs with shared thumbnail locations
and two local audio sources. Inputs showed all five names, a
disconnected Dolly0 with Stagebox Program audio, and a disconnected
Dolly1 with Reference video as the alternate audio source.
The two audio inputs both showed Off. One displayed Stagebox Booth,
the other Foldback with the AirCast name Offline monitor. This was
an offline binding with password protection off and a dummy value.
No hardware, live video or network service was required. Shared
thumbnail URLs stayed in the shared document and the device
settings stayed in the local document. Automatic audio maps on
the two video devices were expanded to fan 16 input channels
into four buses. The alternate sources, format index, routing
on the audio-only devices and all other local input settings matched.

## Evening scene transitions

The local 22.2 documents contained nine different transition renderers.
Read their renderer IDs, parameter order, descriptions and kinds. The
catalog offers these configurations by name including the six Reveal
effects. Some are builds in the installed Themes. The parameter samples
are observed values, not a claim that the Reset button chooses these
values for every animation. In particular, the same type of animation
can use a different grouping or direction. The 38 media effects remain
a separate list. Native objects can specify other renderer IDs.

In Studio Atlas created Evening Lyrics (Blur Reveal by word, from
the right, Grow, Dramatic), Evening Scene (Move In from the top
with Evening Lyrics as the text animation) and Evening Wash (Toon
then Color Swap). Each definition, inline effect, animation and
catalog document had a separate identity. The text animation target
in the Scene definition points to the Lyrics definition. Reapply,
unlink and deletion are tested for that nested target separately
from the outer favorite's self-reference.

Added a disabled Encore cue to Studio Conductor with notes, chart,
guide, video player, playback marker time with format, capture
status, countdown and arrangement selection. Used Evening Scene on
the slide and the player build and Evening Wash on the video.
Copied the action list to the three playlist trees, Macros, Calendar,
Props, the Theme and Ccli. Captured the Library list into a template
and copied the three added elements to Stage and the workspace mask.
The Media playlist had the ordinary branch changes and retained
the Video Inputs branch. It also retained the indexed Relay Recording
audio channels from the earlier booth-programs copy.

On launch the second slide was disabled, showed the four objects,
both lines of notes, and a chart with a Remove button. The player
inspector showed Relay Station.mp4 and Scale + Blur. Build In showed
Evening Scene, From Top, 0.45 s. Changed this instance to From
Bottom. The name gained an asterisk. After saving and quitting the
only change to the transition was direction from 2 to 128. Neither
favorite link changed. All three preset definitions matched the
applied state. The app refreshed three metadata fields on the
selected video and populated a default text map on some copies of
the rectangle. Checked the copies by their individual slide, action
and element identities. The ordered effects, grouping, motion,
directions, timer, links, notes, chart and other settings survived.
Only the original built-in Stage timer remained unresolved.

The same restart retained a bound Main device and the separate
monitor device with monitor_on_mains true. Main was enabled and
the monitor setting survived with its device assignment intact.

## Test pattern scopes

On the same 22.2 build in Studio Atlas, `calibration-start.json` wrote
two different choices to the shared and client histories. Each included
the seven built-ins with editable properties. The Test Patterns panel
showed Text, Side Reference, Avenir Next Bold Italic, Screen, Identify
Screens on and Studio One.png. Show remained off. These were the client
values. The shared Radar choice, other screen and Front Reference text
survived unchanged but did not drive the controls.

The ten selections in the native patterns-client history identify
built-ins by UUID. Their saved overrides have an empty pattern name
localization key. The separate property keys identify the individual
controls. Across those ten panels there is no selector property. The
catalog lists the controls for each built-in, including three patterns
without overrides. Neither a pattern name edit nor a selector choice
is available on this build.

After the panel closed, the client history dropped default properties
and the three grid spacing overrides, cleared the separate font face
string and converted the logo from a workspace-relative path to a path
on the local volume. This is why the grid spacing warning remains.
In the next four trials, opening the workspace without opening the
pattern panel kept the entire shared and client pattern documents
unchanged, including the new Radar and Blend Grid spacing overrides.
`calibration-volume.json` changed both an existing color and an existing
font. These need an update to the atomic value, preserving members the
caller did not supply.

`calibration-disks.json`, `calibration-relative.json`,
`calibration-volume.json` and `calibration-share.json` tried a file URL,
relative path, disconnected macOS volume and Windows network share in
that order for the stored logos, with a built-in logo selected. The
same four location types persisted in separate streams of Side Archive.
Selecting it populated the two active records with matching independent
stream IDs. Capture Settings showed Side Archive, Screen, Disk, Studio,
H.264 and 720p60 (16 Mbps). All four saved and active streams survived
closing the dialog and quitting. The other two selections exercised
the interlaced RTMP and HLS streams and the Resi references in the client
copy. These are offline storage and selection checks. No provider was
contacted by the editor and no capture was started. All five batches
replayed from their receipts.

## Panorama and note attributes

Studio Atlas ran `panorama.json`, `panorama-pins.json` and
`panorama-notes.json` in order. Replayed each batch before launching
the same 22.2 build. The first configured a disabled audience screen
with two disconnected card outputs and a separate alpha device. The
devices have synthetic IDs. The two 1920 × 1080 parts overlap by 192
pixels. The local screen had a color of 0.25, 0.125, 0.375 and a custom
output area at 75% of each dimension. The screen inspector showed Edge
Blend, two devices, Disconnected Studio West, two frames of video delay,
the expected screen color and an enabled Corner Pin. The Color tab
displayed 0.13, 0.38, 0.25, 0.25 and 0.13 for RGB, gamma and black.

With that crop the inspector showed 2880 × 810. After closing, the
shared size was still 3648 × 1080. The selected West device's corner
offsets had all been multiplied by 0.75. The East device and all other
workspace settings, including the card and key settings and the Stage
assignment's parent layout ID and name, matched the CLI result.
In the second trial, with full output areas and new offsets, the panel
showed 3648 × 1080. Selected Studio West and inspected Corner Pin again.
Both screens now kept all eight offsets. The CLI warns about the crop
interaction. The saved settings are verified independently of physical
card availability and rendering.

The first batch added another slide clear on the announcements layer to
Relay Reset. The second replaced the first occurrence by its atomic
selector. Compared the same group UUID before and after. Only row zero
changed, from layer 5 and destination 1 to layer 6 and destination 0.
The other four entries and their order, including the original slide
clear, matched. The second trial also removed the client pattern state
and Text override. A third trial recreated both, including a local logo
path, Avenir Next Medium and the Panorama screen selection.

In Studio Conductor the inspector showed both lines of the Encore
notes. The 27-point Avenir Next Medium and solid fill in the separate
notes attributes survived. The CLI copied this action to the three
playlist trees, Macros, Calendar, Props, Ccli and the Relay Graphics
Theme and saved a playlist template. Matched the notes attributes on
each of the nine copies after reopening. Disabled web actions in the
media and audio playlists and the macro kept the relative path
`Slides/Prelude.html`. The Stage layout and workspace mask kept the
inline recording file used in their new shape fills. ProPresenter
populated empty text on the new graphics in those two documents
and in the captured template.

## Catalog links after a native rename

Compared the CLI seed with `default-LibraryData.loro` from the first
launch of an independent empty workspace. Both stored the fixed
`Libraries` folder and its `libraryChildren` tag, one child named
Default with the `libraryItems` tag and an empty item list. The root
can contain libraries and folders. Presentation membership belongs
to the libraries inside it. Library URLs, membership and local
Presentation links in playlists and templates all use a workspace
relative path rooted at 10, with Storage unset. A Presentation link
uses `Libraries/<library>/<title>.pro`. The absolute, legacy relative
and external volume forms available on generic media URLs do not
identify members of this catalog.

In Studio Atlas, `shelves.json` created a folder Venue, the library
Practice and the Presentation Arrival inside it, with entries in
Concert Program, Concert Audio, Concert Media and Concert Plan.
Expanded Venue, selected Practice and opened Arrival from the program.
The one-slide Presentation appeared. The entire LibraryData snapshot
matched byte for byte after quit. In the saved tree, Venue had a
libraryChildren list with one library. Practice had a libraryItems
list with one member. Both new library URLs used platform 1 and
the member URL used platform 0. `shelves-move.json` renamed Practice
to Concert and Arrival to Doors. The CLI rewrote the two collection
paths and four linked paths. Reopened Concert and selected Doors.

Used Rename in the app to change Doors to Doors Open. Concert Program
immediately showed Doors Open in Concert. After quit the Presentation
core path and PlaylistLibrary path had changed. LibraryData, the audio
and media playlists and the playlist template still pointed to Doors.
The old title remained in Audio on a second launch. The pre-repair
snapshot is `before-catalog-repair.loro`.

With the app closed, `shelves-repair.json` selected the existing
Presentation by ID and supplied the former path. Only the four stale
paths changed. Replay returned the same four receipts. ProPresenter
showed Doors Open in both program and audio and retained the Concert
subtitle. After quit all five references resolved to that ID and the
LibraryData snapshot still matched the CLI output byte for byte
(`after-catalog-repair.loro`). The member retained its Loro identity.
The workspace's existing Stage timer reference was unchanged.

## Presentation and text transition pickers

Opened the transferred Studio Motion Lab in the second workspace.
The On cue object was editable and the Presentation inspector displayed
Move In. The chooser showed Studio Dissolve and Studio Push, with Studio
Push selected, From Left and 1.75 seconds. Traversed the entire All
section in the chooser with the arrow keys. Saved Color Burn and quit.
The history in `picker-Transition.loro` contains all 37 distinct scene
renderers. Tests check out the last selection of each and compare every
field of its effect with the CLI output, including the effect UUID,
renderer ID, order and type of the parameters. Cut's description here
has a trailing period. Move In starts at From Top. The value in the
earlier favorite was From Left. The editor stores enabled false for these
transition effects even when the transition is selected.

In the reverse direction `picker.json` created Studio Transitions,
one slide per scene renderer with the renderer name as its text. Studio
Coral and Studio Prism used Color Burn and Color Warp with custom
parameters. Preflight found 76 changes. Four receipts replayed unchanged.
ProPresenter displayed all 37 slides. The Build inspector showed Studio
Coral on the second and Studio Prism on the fourth with Zoom 12.5,
Size 0.28, Color Separation 0.55 and Duration 0.82. Changed Zoom to
14.25 in the inspector, which displayed an asterisk next to the favorite.
After quit this inline parameter and a default black background on the
Presentation were the only changes. Both linked presets were intact.

`letterforms.json` added six Dissolve builds, each with a different
word-grouped Reveal animation. The first object inspector showed On
Click, 0.3 seconds delay, Dissolve and All At Once. Delivery offered
All At Once, By Bullet and Underline. Changed the enclosing build duration
from 0.82 to 0.95 seconds. This was the only change on disk and the
earlier Zoom override survived. The nested effects in all six builds
remained intact. The test reproduces both native edits and compares
all 43 transition payloads against `continued-Transitions.loro`.

The selector named Reveal in the scene picker is a directional wipe.
The six text animation renderers from installed documents have distinct
IDs and grouping parameters. The scene and text controls use float,
color, direction, grouping, motion and motion style. The duration
control uses a double but writes the separate Transition duration
field. No renderer in these two sets uses an integer or double parameter.
The 38 distinct media filters in the [media picker](#effect-and-transition-documents)
use float, integer and color. Their category is empty. They have no
direction, grouping, motion, motion style or double parameters.

## Playlist controls by owner

Compared the three independent navigation trees in the 22.2 window.
Library offered New Playlist, New Playlist from Template, Edit Templates,
New Playlist Folder, Planning Center Service and APlay Playlist. The
context menu on an ordinary Library playlist included Save As Playlist
Template, Export and Print. The Audio add menu offered New Playlist
and New Playlist Folder. Only Media had a Video Inputs row. In the
[playlist controls](#playlist-trees-templates-and-client-expansion)
the Media history contains a separate Video Inputs tree, while the
other two shared streams have empty live video lists. Both the Media
and Audio controls have folder-backed playlists. The Media inspector
offered Choose Folder, foreground/background selection and Open Folder.

A connected service is a Library playlist. Its plan and service data
belong to the provider. The Library wrapper stores local content in
`planning_center.linked_data`. The media bins and saved playlist
templates have no corresponding service selection. In a tree,
`PlaylistNode.Item` represents the outer row, including an empty
placeholder. A nested `PlaylistItem` holds the linked presentation,
header or cue, never an additional empty placeholder. In the separate
template document `PlaylistItem` also represents the outer row, so
that placeholder option is available. See the [linked samples and
template insertion](#playlist-insertion-and-cue-names) and
[provider override trial](#playlist-adoption-and-local-reconciliation).
The inventory checks for unexpected populated branches on disk so
these observed roles can be revisited independently of decoding.
