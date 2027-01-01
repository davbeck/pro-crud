import Foundation

/// Manifest syntax and native target ownership are independent of interchange
/// compatibility. Every operation describes its own allowed and required keys.
public enum NativeEditCommand: String, CaseIterable, Codable, Sendable {
	case addLibrary = "add-library"
	case addLibraryFolder = "add-library-folder"
	case moveLibrary = "move-library"
	case reorderLibrary = "reorder-library"
	case removeLibrary = "remove-library"
	case createPresentation = "create-presentation"
	case createTheme = "create-theme"
	case duplicateDocument = "duplicate-document"
	case moveDocument = "move-document"
	case reorderDocument = "reorder-document"
	case removeDocument = "remove-document"
	case restoreDocument = "restore-document"
	case addCueGroup = "add-cue-group"
	case addCue = "add-cue"
	case addSlide = "add-slide"
	case duplicateCue = "duplicate-cue"
	case duplicateCueGroup = "duplicate-cue-group"
	case placeCue = "place-cue"
	case moveCueGroup = "move-cue-group"
	case removeCue = "remove-cue"
	case removeCueGroup = "remove-cue-group"
	case importDocument = "import-document"
	case copyDocument = "copy-document"
	case addMediaAction = "add-media-action"
	case setMedia = "set-media"
	case registerResource = "register-resource"
	case linkResource = "link-resource"
	case relocateResource = "relocate-resource"
	case deduplicateResource = "deduplicate-resource"
	case removeResource = "remove-resource"
	case restoreResource = "restore-resource"
	case addTextElement = "add-text-element"
	case addShape = "add-shape"
	case setShape = "set-shape"
	case setElementText = "set-element-text"
	case setBackground = "set-background"
	case resizeSlide = "resize-slide"
	case transformElements = "transform-elements"
	case alignElements = "align-elements"
	case layerElements = "layer-elements"
	case copyElements = "copy-elements"
	case removeElements = "remove-elements"
	case setTextDelivery = "set-text-delivery"
	case setBuild = "set-build"
	case removeBuild = "remove-build"
	case setBuildOrder = "set-build-order"
	case formatText = "format-text"
	case replaceTextRange = "replace-text-range"
	case setTextAttribute = "set-text-attribute"
	case reflowSlide = "reflow-slide"
	case joinSlides = "join-slides"
	case addTemplate = "add-template"
	case templateFromSlide = "template-from-slide"
	case applyTemplate = "apply-template"
	case setTemplateLink = "set-template-link"
	case clearTemplateLink = "clear-template-link"
	case addPlaylistCue = "add-playlist-cue"
	case addPlaylistPlaceholder = "add-playlist-placeholder"
	case duplicatePlaylistNode = "duplicate-playlist-node"
	case removePlaylistSubtree = "remove-playlist-subtree"
	case setPlaylistFolder = "set-playlist-folder"
	case clearPlaylistFolder = "clear-playlist-folder"
	case setPlaylistPresentation = "set-playlist-presentation"
	case linkPlaylistContent = "link-playlist-content"
	case unlinkPlaylistContent = "unlink-playlist-content"
	case savePlaylistTemplate = "save-playlist-template"
	case applyPlaylistTemplate = "apply-playlist-template"
	case convertPlaylist = "convert-playlist"
	case applyPlanningCenterSequence = "apply-planning-center-sequence"
	case reconcilePlaylist = "reconcile-playlist"
	case importPlaylist = "import-playlist"
	case setKeyMapping = "set-key-mapping"
	case removeKeyMapping = "remove-key-mapping"
	case setHotKey = "set-hot-key"
	case excludeOccurrence = "exclude-occurrence"
	case restoreOccurrence = "restore-occurrence"
	case endRecurrence = "end-recurrence"
	case detachOccurrence = "detach-occurrence"
	case addAction = "add-action"
	case replaceAction = "replace-action"
	case addTimelineAction = "add-timeline-action"
	case setCueCompletion = "set-cue-completion"
	case copyEntry = "copy-entry"
	case moveEntryTo = "move-entry-to"
	case restoreEntry = "restore-entry"
	case replaceEntry = "replace-entry"
	case addScreen = "add-screen"
	case duplicateScreen = "duplicate-screen"
	case renameScreen = "rename-screen"
	case resizeScreen = "resize-screen"
	case removeScreen = "remove-screen"
	case bindScreen = "bind-screen"
	case setOutputDisplay = "set-output-display"
	case setScreenRendering = "set-screen-rendering"
	case setScreenArrangement = "set-screen-arrangement"
	case setStageLayout = "set-stage-layout"
	case addLook = "add-look"
	case setLookLayers = "set-look-layers"
	case addStageLayout = "add-stage-layout"
	case addMask = "add-mask"
	case addProp = "add-prop"
	case setTestPattern = "set-test-pattern"
	case resetTestPattern = "reset-test-pattern"
	case arrangeScreen = "arrange-screen"
	case addMessage = "add-message"
	case setMessage = "set-message"
	case duplicateMessage = "duplicate-message"
	case removeMessage = "remove-message"
	case setMessageValues = "set-message-values"
	case addInput = "add-input"
	case renameInput = "rename-input"
	case duplicateInput = "duplicate-input"
	case removeInput = "remove-input"
	case moveInput = "move-input"
	case setAudioInputMode = "set-audio-input-mode"
	case setVideoInput = "set-video-input"
	case bindInput = "bind-input"
	case setCopyrightDisplay = "set-copyright-display"
	case addRecordingPreset = "add-recording-preset"
	case setRecordingPreset = "set-recording-preset"
	case duplicateRecordingPreset = "duplicate-recording-preset"
	case removeRecordingPreset = "remove-recording-preset"
	case selectRecordingPreset = "select-recording-preset"
	case setRecordingOutput = "set-recording-output"
	case addDevice = "add-device"
	case setDevice = "set-device"
	case duplicateDevice = "duplicate-device"
	case removeDevice = "remove-device"
	case bindDevice = "bind-device"
	case unbindDevice = "unbind-device"
	case setAudioChannelCount = "set-audio-channel-count"
	case setAudioBus = "set-audio-bus"
	case setAudioOutput = "set-audio-output"
	case setAudioRouting = "set-audio-routing"
	case setAudioChannel = "set-audio-channel"
	case setActionNotes = "set-action-notes"
	case setResourceUrl = "set-resource-url"
	case setDataLink = "set-data-link"
	case removeDataLink = "remove-data-link"
	case createPreset = "create-preset"
	case savePreset = "save-preset"
	case applyPreset = "apply-preset"
	case unlinkPreset = "unlink-preset"
	case reapplyPreset = "reapply-preset"
	case setTransition = "set-transition"
	case setMediaEffects = "set-media-effects"
	case setMediaProperties = "set-media-properties"
	case setPlaybackMarker = "set-playback-marker"
	case removePlaybackMarker = "remove-playback-marker"
	case setTimeline = "set-timeline"
	case addTimelineCue = "add-timeline-cue"
	case setTimelineEvent = "set-timeline-event"
	case addTimelineMedia = "add-timeline-media"
	case setSlideShow = "set-slide-show"
	case resizePresentation = "resize-presentation"
	case setPresentationBackground = "set-presentation-background"
	case setPresentationDestination = "set-presentation-destination"
	case setSongCredits = "set-song-credits"
	case setElementProperties = "set-element-properties"
	case arrangeElements = "arrange-elements"
	case setTextMedia = "set-text-media"
	case copyActions = "copy-actions"
	case repairPresentationLinks = "repair-presentation-links"
	case setField = "set-field"
	case resetField = "reset-field"
	case insertEntry = "insert-entry"
	case moveEntry = "move-entry"
	case removeEntry = "remove-entry"
	case duplicateEntry = "duplicate-entry"
	case renamePlaylistNode = "rename-playlist-node"
	case setPlaylistItemHidden = "set-playlist-item-hidden"
	case movePlaylistNode = "move-playlist-node"
	case removePlaylistNode = "remove-playlist-node"
	case addPlaylistGroup = "add-playlist-group"
	case addPlaylist = "add-playlist"
	case addPlaylistHeader = "add-playlist-header"
	case addPlaylistPresentation = "add-playlist-presentation"
	case linkPlanningCenterItem = "link-planning-center-item"
	case unlinkPlanningCenterItem = "unlink-planning-center-item"
	case setPlaylistItemArrangement = "set-playlist-item-arrangement"
	case renameTemplate = "rename-template"
	case moveTemplate = "move-template"
	case setTemplateText = "set-template-text"
	case setPresentationName = "set-presentation-name"
	case setCopyrightTitle = "set-copyright-title"
	case setNotes = "set-notes"
	case setSlideNotes = "set-slide-notes"
	case setText = "set-text"
	case moveCue = "move-cue"
	case transferCue = "transfer-cue"
	case renameCueGroup = "rename-cue-group"
	case splitCueGroup = "split-cue-group"
	case setArrangementGroups = "set-arrangement-groups"
	case renameArrangement = "rename-arrangement"
	case selectArrangement = "select-arrangement"
	case addArrangement = "add-arrangement"
	case duplicateArrangement = "duplicate-arrangement"
	case removeArrangement = "remove-arrangement"
	case clearDocumentActionArrangement = "clear-document-action-arrangement"
	case removeMediaAction = "remove-media-action"
	case setPlaylistExpanded = "set-playlist-expanded"

	public struct Contract: Encodable, Sendable {
		public let op: NativeEditCommand
		public let kinds: [String]
		public let scopes: [NativeWorkspaceStream.Scope]
		public let scopesByKind: [String: [NativeWorkspaceStream.Scope]]
		public let required: [String: String]
		public let optional: [String: String]
		public let exactlyOne: [String: String]
		public let constraints: String

		public var usage: String {
			func fields(_ values: [String: String], separator: String = " ") -> String {
				values.keys.sorted().map { "\($0)<\(values[$0] ?? "")>" }.joined(separator: separator)
			}
			var parts = [op.rawValue, fields(required.filter { $0.key != "stream" && $0.key != "op" })]
			if !exactlyOne.isEmpty {
				parts.append("(\(fields(exactlyOne, separator: " | ")))")
			}
			if !optional.isEmpty {
				parts.append("[\(fields(optional))]")
			}
			return parts.filter { !$0.isEmpty }.joined(separator: " ")
		}
	}

	public var contract: Contract {
		let presentation = ["Presentation"], theme = ["Theme"]
		let documents = NativeDocumentTransfer.Kind.allCases.map(\.rawValue)
		let playlists = ["PlaylistLibrary", "PlaylistMedia", "PlaylistAudio"]
		func operation(_ kinds: [String], _ fields: [String: String], optional: [String: String] = [:], content: Bool = false, oneOf: [String: String] = [:],
		               scopes: [NativeWorkspaceStream.Scope] = [.shared], _ constraints: String) -> Contract
		{
			let targets = targetMessages
			let roots = targets.isEmpty ? NativeEditSchema.roots.filter { kinds.contains($0.kind) && scopes.contains($0.scope) } : NativeEditSchema.owners(targets, in: kinds, scopes: scopes)
			let byKind = Dictionary(grouping: roots, by: \.kind).mapValues { $0.map(\.scope) }
			let kinds = kinds.filter { byKind[$0] != nil }
			let scopes = scopes.filter { scope in roots.contains { $0.scope == scope }}
			let requireScope = !scopes.contains(.shared)
			var required = fields, extra = optional
			required["stream"] = "uuid"
			required["op"] = rawValue
			if requireScope {
				required["scope"] = "scope"
			} else {
				extra["scope"] = "scope"
			}
			return .init(op: self, kinds: kinds, scopes: scopes, scopesByKind: byKind, required: required, optional: extra,
			             exactlyOne: content ? ["text": "string", "rtfFile": "file"] : oneOf, constraints: constraints)
		}
		let after = ["after": "uuid?"]
		let anchor = ["afterPath": "string"]
		let locatorHelp = " For offline or external files, supply locator with kind (image, audio, video or web) and location as in set-resource-url. A locator neither opens nor copies the source."
		let sources = ["locator": "value", "file": "resource", "hls": "string", "hlsStream": "string", "web": "string", "liveVideo": "nonnegative", "from": "value"]
		let slide = ["path": "string", "element": "uuid"]
		let selection = ["path": "string", "elements": "uuid[]"]
		let frame = ["path": "string", "element": "uuid", "name": "string", "x": "number", "y": "number", "width": "number", "height": "number"]
		let both: [NativeWorkspaceStream.Scope] = [.shared, .client]
		switch self {
		case .addLibrary, .addLibraryFolder: return operation(["LibraryData"], ["path": "string"], optional: anchor, "Exact relative library path under an existing folder.")
		case .moveLibrary: return operation(["LibraryData"], ["path": "string", "to": "string", "references": "references"], optional: anchor, "Move or rename a library subtree. Use restrict or remap for dependent paths.")
		case .reorderLibrary: return operation(["LibraryData"], ["path": "string"], optional: anchor, "Order within a folder. Omit afterPath for first.")
		case .removeLibrary: return operation(["LibraryData"], ["path": "string"], "Remove one empty non-root library or folder.")
		case .createPresentation: return operation(presentation, ["path": "string"], optional: ["width": "positive", "height": "positive", "text": "string", "group": "uuid", "cue": "uuid", "action": "uuid", "slide": "uuid", "element": "uuid", "after": "uuid"], "Fresh stream UUID. Supply Library/Name without the .pro extension. Default canvas 1920 by 1080.")
		case .createTheme: return operation(theme, ["path": "string", "name": "string"], optional: ["width": "positive", "height": "positive", "text": "string", "slide": "uuid", "element": "uuid"], "Fresh stream UUID, Collection/Theme path and initial template name.")
		case .duplicateDocument: return operation(documents, ["source": "uuid", "path": "string"], optional: ["after": "uuid"], "Copy the source document to a fresh stream UUID and path. Returns owned identity mappings.")
		case .moveDocument: return operation(documents, ["path": "string", "references": "references"], optional: ["after": "uuid"], "Move or rename the selected catalog entry. Use restrict or remap for dependent paths. Use just a name for an Effect or Transition.")
		case .reorderDocument: return operation(presentation, [:], optional: after, "Reorder within the library. Omit after for first.")
		case .removeDocument: return operation(documents, [:], "Remove a document after unlinking consumers. Retain its original history for restore-document.")
		case .restoreDocument: return operation(documents, ["receipt": "uuid"], optional: ["path": "string", "after": "uuid"], "Restore a removed stream from its own workspace and removal receipt.")
		case .addCueGroup: return operation(presentation, ["group": "uuid", "name": "string"], optional: after, "Insert a group in Master order. Omit after for first.")
		case .addCue: return operation(presentation, ["cue": "uuid", "group": "uuid?"], optional: after, "Create a cue without actions. Null group selects a root cue, which 22.2 saves in Recovered.")
		case .addSlide: return operation(presentation, ["cue": "uuid", "group": "uuid?"], optional: ["after": "uuid?", "text": "string", "width": "positive", "height": "positive", "slide": "uuid", "action": "uuid", "element": "uuid"], "Insert a slide with an optional text element. Null group selects a root cue, which 22.2 saves in Recovered. Child IDs default to stable IDs derived from cue.")
		case .duplicateCue: return operation(presentation, ["source": "uuid", "cue": "uuid", "group": "uuid?"], optional: after, "Copy a cue and its owned actions and slide content.")
		case .duplicateCueGroup: return operation(presentation, ["source": "uuid", "group": "uuid", "name": "string", "includeInArrangements": "boolean"], optional: after, "Copy a group with its cues. Optionally follow every source occurrence in arrangements.")
		case .placeCue: return operation(presentation, ["cue": "uuid", "group": "uuid?"], optional: after, "Move or place a cue. Null group selects a root cue, which 22.2 saves in Recovered. Omit after for first.")
		case .moveCueGroup: return operation(presentation, ["group": "uuid"], optional: after, "Reorder a group in Master without changing arrangements.")
		case .removeCue: return operation(presentation, ["cue": "uuid", "unlinkTimeline": "boolean"], "Remove one cue and optionally its timeline events. Other consumers must be unlinked.")
		case .removeCueGroup: return operation(presentation, ["group": "uuid", "deleteCues": "boolean", "unlinkArrangements": "boolean", "unlinkTimeline": "boolean"], "Retain children in Master order or explicitly delete them. Unlink all repeated arrangement occurrences when requested.")
		case .importDocument: return operation(documents, ["file": "resource", "kind": "kind", "mode": "mode"], optional: ["path": "string", "after": "uuid", "namespace": "uuid", "bindings": "bindings", "entry": "string", "resources": "root"], "Raw Presentation, Theme, Effect or Transition preset, .probundle or .proTheme. Select one archive entry when ambiguous. A raw document may specify an absolute resources directory. Use create with a new stream and path, replace to retain the destination ID and history, or merge with a fresh namespace to append slides or effects. A transition has one value and cannot merge.")
		case .copyDocument: return operation(documents, ["sourceRoot": "root", "sourceWorkspaceID": "uuid", "sourceRevision": "revision", "source": "uuid", "mode": "mode"], optional: ["path": "string", "after": "uuid", "namespace": "uuid", "bindings": "bindings"], "Copy a native document from another registered workspace by revision. Supply external dependency UUID bindings when the destination uses different definitions.")
		case .addMediaAction, .setMedia, .setTextMedia:
			let options = ["asset": "uuid", "destination": "string", "managed": "boolean"]
			if self == .setTextMedia {
				return operation(NativeRoot.kinds, ["path": "string", "element": "uuid", "occurrence": "uuid"], optional: options.merging(["start": "nonnegative", "end": "nonnegative"]) { a, _ in a }, oneOf: sources, scopes: both, "Set the media fill on a text element of the selected base slide. Supply one source, a fresh occurrence and optionally a half-open UTF-16 range in targets --fields text, including list markers and tabs. Omit both offsets to replace the entire text fill." + locatorHelp)
			}
			if self == .addMediaAction {
				return operation(NativeRoot.kinds, ["path": "string", "action": "uuid", "occurrence": "uuid", "role": "role", "name": "string"], optional: options.merging(anchor) { a, _ in a }, oneOf: sources, scopes: both, "Append to an actions list or insert afterPath. Use role media, foreground or background. Provide one source. Use hls for Video Stream and hlsStream for the separate hls_stream media variant. Files are managed unless managed is false. Use from with stream, optional scope and path to share a media asset and its existing provider association." + locatorHelp)
			}
			return operation(NativeRoot.kinds, ["path": "string"], optional: options.merging(["occurrence": "uuid", "keepSettings": "boolean"]) { a, _ in a }, oneOf: sources, scopes: both, "Set a Media or Fill from one source. Supply occurrence for new media. Use from to reuse an asset, including its provider association. Existing settings are retained by default, except source size and trim points." + locatorHelp)
		case .registerResource: return operation(NativeRoot.kinds, ["file": "resource", "path": "string"], scopes: both, "Publish or reuse a file under Media/. No occurrence is created.")
		case .linkResource: return operation(NativeRoot.kinds, ["file": "resource", "path": "string"], optional: ["destination": "string"], scopes: both, "Link a non-media URL to a file. Supply destination to manage a copy under Media/.")
		case .relocateResource: return operation(NativeRoot.kinds, ["path": "string", "to": "string"], scopes: both, "Relocate a managed file and update all workspace consumers. Retain a recoverable backup.")
		case .deduplicateResource: return operation(NativeRoot.kinds, ["path": "string", "to": "string"], scopes: both, "Consolidate byte-identical managed files and their consumers at the retained path.")
		case .removeResource: return operation(NativeRoot.kinds, ["path": "string"], scopes: both, "Retire one unreferenced file under Media/ after inspecting all consumers.")
		case .restoreResource: return operation(NativeRoot.kinds, ["path": "string", "receipt": "uuid"], scopes: both, "Restore a retired file by its original managed path and first transaction receipt.")
		case .addTextElement: return operation(NativeRoot.kinds, frame, optional: after, content: true, scopes: both, "Target a base Slide. Append an editable text box or insert after a sibling. Bounds are in slide points.")
		case .addShape: return operation(NativeRoot.kinds, frame.merging(["shape": "shape"]) { a, _ in a }, optional: ["color": "value", "options": "value", "after": "uuid"], scopes: both, "Append a shape or insert after a sibling. Use rectangle, roundedRectangle, ellipse, triangle, rightTriangle, diamond, star, polygon, arrow, doubleArrow or custom. Optional RGBA color.")
		case .setShape: return operation(NativeRoot.kinds, selection.merging(["shape": "shape"]) { a, _ in a }, optional: ["options": "value"], scopes: both, "Replace geometry and preserve style. Options include roundness, count, innerRadius, arrow x/y or custom points with x/y and optional q0/q1 pairs.")
		case .setElementText: return operation(NativeRoot.kinds, slide, content: true, scopes: both, "Replace the full text in any base Slide. Refresh By Bullet delivery.")
		case .setBackground: return operation(NativeRoot.kinds, ["path": "string", "color": "value"], scopes: both, "Set a base Slide background to red/green/blue with optional alpha, or null to clear.")
		case .resizeSlide: return operation(NativeRoot.kinds, ["path": "string", "width": "number", "height": "number", "scale": "boolean"], optional: ["content": "boolean"], scopes: both, "Resize a canvas. With scale, resize and reposition element frames and guides. Add content=true to scale rich text, template guides and corner curves too.")
		case .transformElements: return operation(NativeRoot.kinds, selection, optional: ["dx": "number", "dy": "number", "scaleX": "number", "scaleY": "number"], scopes: both, "Scale about the selection origin, then translate by dx and dy.")
		case .alignElements: return operation(NativeRoot.kinds, selection.merging(["alignment": "alignment", "canvas": "boolean"]) { a, _ in a }, scopes: both, "Align left, right, top, bottom, center or middle, distributeHorizontally or distributeVertically relative to the canvas or selection.")
		case .layerElements: return operation(NativeRoot.kinds, selection, optional: after, scopes: both, "Place in the requested front-to-back order after an unselected sibling or at the front.")
		case .copyElements: return operation(NativeRoot.kinds, ["path": "string", "elements": "uuid[]", "source": "uuid", "sourcePath": "string", "namespace": "uuid"], optional: ["after": "uuid", "sourceScope": "scope"], scopes: both, "Copy selected elements and their builds in source order with new IDs from a fresh namespace. Append unless after is supplied.")
		case .removeElements: return operation(NativeRoot.kinds, selection, scopes: both, "Remove selected elements and their builds after unlinking other consumers.")
		case .setTextDelivery: return operation(NativeRoot.kinds, slide.merging(["initiallyVisible": "nonnegative?"]) { a, _ in a }, optional: ["mode": "delivery"], scopes: both, "Use bullet (default), underline or allAtOnce. Initially visible counts text units, including the base text for underline. Null clears the entrance and delivery.")
		case .setBuild: return operation(NativeRoot.kinds, slide.merging(["side": "side", "build": "uuid", "start": "start", "delay": "seconds"]) { a, _ in a }, optional: ["transition": "value"], scopes: both, "Set an in or out build. Start onClick, withPrevious, afterPrevious or withSlide. Omit transition to retain it or use Cut for a new build.")
		case .removeBuild: return operation(NativeRoot.kinds, slide.merging(["side": "side"]) { a, _ in a }, scopes: both, "Remove a build and its scheduled steps. Side is in or out.")
		case .setBuildOrder: return operation(NativeRoot.kinds, ["path": "string", "builds": "uuid[]"], scopes: both, "Supply every scheduled build once, with each exit following its element's entrance and delivery.")
		case .formatText: return operation(NativeRoot.kinds, ["path": "string", "element": "uuid", "style": "value"], optional: ["start": "nonnegative", "end": "nonnegative"], scopes: both, "Use native font, paragraph_style, decoration fields and at most one of text_solid_fill, text_gradient_fill, cut_out_fill or background_effect. For media use set-text-media. Omit both offsets for the whole text or supply a half-open UTF-16 range in targets --fields text, including list markers and tabs.")
		case .replaceTextRange: return operation(NativeRoot.kinds, ["path": "string", "element": "uuid", "start": "nonnegative", "end": "nonnegative"], content: true, scopes: both, "Replace or insert text at a half-open UTF-16 range in targets --fields text, including list markers and tabs. Retain unaffected runs and adjust custom attributes.")
		case .setTextAttribute: return operation(NativeRoot.kinds, ["path": "string", "element": "uuid", "start": "nonnegative", "end": "nonnegative", "attribute": "string", "value": "value"], scopes: both, "Set a native custom attribute such as chord, capitalization or should_preserve_foreground_color over a half-open UTF-16 range in targets --fields text, including list markers and tabs. Use null to remove that attribute.")
		case .reflowSlide: return operation(presentation, ["cue": "uuid", "action": "uuid", "element": "uuid", "breaks": "offsets", "nextCues": "uuid[]", "trimBreaks": "boolean", "copyActions": "boolean", "copyNotes": "boolean"], "Split a rich text box at sorted UTF-16 offsets in targets --fields text, including list markers and tabs, with one new cue ID per break. Each continuation follows its source in Master. Optionally drop line breaks immediately before splits.")
		case .joinSlides: return operation(presentation, ["cue": "uuid", "action": "uuid", "element": "uuid", "additional": "value", "separator": "string", "removeCues": "boolean", "unlinkTimeline": "boolean"], "Append text slots in the supplied order with custom attributes. Each additional slot has cue, action and element UUIDs. removeCues deletes the entire contributing cues including their other actions.")
		case .addTemplate: return operation(theme, ["template": "uuid", "name": "string"], optional: ["width": "positive", "height": "positive", "text": "string", "element": "uuid", "after": "uuid"], "Append a template, optionally with an editable slot, or insert after another template.")
		case .templateFromSlide: return operation(theme, ["template": "uuid", "name": "string", "source": "uuid", "sourcePath": "string", "includeActions": "boolean", "replace": "boolean"], optional: ["after": "uuid", "sourceScope": "scope"], "Copy a base Slide as a template with fresh children. Use replace to keep an existing template ID and its consumers. Actions come from the owning cue or template.")
		case .applyTemplate: return operation(NativeRoot.kinds, ["theme": "uuid", "template": "uuid", "paths": "paths", "actions": "actions", "discardOverflow": "boolean"], scopes: both, "Apply or reapply a template to one or more base Slide paths. Preserve, append or replace non-slide actions using preserve, append or replace. Reject text overflow unless explicitly discarded.")
		case .setTemplateLink: return operation(["Workspace", "Messages"], ["theme": "uuid", "template": "uuid", "path": "string"], "Set a screen Look or message template, including the document reference and fallback metadata.")
		case .clearTemplateLink: return operation(["Workspace", "Messages"], ["path": "string"], "Remove a screen Look or message template link.")
		case .addPlaylistCue:
			return operation(playlists, ["node": "uuid", "parent": "uuid", "name": "string", "cue": "uuid"], optional: after, "Create a cue item with an empty action list. Select its actions at Kind/item/ItemType/cue/actions.")
		case .addPlaylistPlaceholder: return operation(playlists, ["node": "uuid", "parent": "uuid", "name": "string"], optional: after, "Create an unlinked placeholder item.")
		case .duplicatePlaylistNode: return operation(playlists, ["source": "uuid", "node": "uuid", "parent": "uuid", "name": "string", "copyExpansion": "boolean"], optional: after, "Copy a local item, playlist or group and all descendants. Return all new identities, retaining shared assets and external references.")
		case .removePlaylistSubtree: return operation(playlists, ["node": "uuid", "removeExpansion": "boolean"], "Remove a whole local branch, optionally including its client expansion preferences. Unlink consumers in the batch.")
		case .setPlaylistFolder: return operation(["PlaylistMedia", "PlaylistAudio"], ["node": "uuid", "directory": "root", "foreground": "boolean"], "Set a smart directory on an empty playlist or update an existing rule. ProPresenter owns generated items.")
		case .clearPlaylistFolder: return operation(["PlaylistMedia", "PlaylistAudio"], ["node": "uuid"], "Disconnect the smart directory, keeping existing items.")
		case .setPlaylistPresentation: return operation(playlists + ["PlaylistTemplates"], ["item": "uuid", "presentation": "uuid", "arrangement": "uuid?"], "Replace a local Presentation reference in a playlist or playlist template. Preserve user key and playback destination.")
		case .linkPlaylistContent: return operation(playlists + ["PlaylistTemplates"], ["item": "uuid", "source": "uuid", "linkedItem": "uuid"], optional: ["sourceStream": "uuid"], "Copy a local header, Presentation or cue into an unlinked placeholder or connected item. For templates, select a playlist in sourceStream.")
		case .unlinkPlaylistContent: return operation(playlists + ["PlaylistTemplates"], ["item": "uuid"], "Remove a local link from a placeholder or connected item, keeping the outer item.")
		case .savePlaylistTemplate: return operation(["PlaylistTemplates"], ["source": "uuid", "playlist": "uuid", "name": "string", "namespace": "uuid"], optional: ["path": "string"], "Capture a standard playlist as a named reusable template. Supply an existing template path to replace it.")
		case .applyPlaylistTemplate: return operation(playlists, ["source": "uuid", "playlist": "uuid", "namespace": "uuid", "replace": "boolean"], optional: after, oneOf: ["path": "string", "name": "string"], "Insert the selected playlist template with fresh identities or explicitly replace all items.")
		case .convertPlaylist: return operation(["PlaylistLibrary"], ["playlist": "uuid"], "Convert a local Planning Center mirror to a standard playlist. Retain visible and hidden rows in order, using placeholders for unlinked items.")
		case .applyPlanningCenterSequence: return operation(["PlaylistLibrary"], ["item": "uuid", "presentation": "uuid", "arrangement": "uuid", "name": "string", "linkedItem": "uuid"], "Create or update an arrangement from the stored song sequence and select it on this local link.")
		case .reconcilePlaylist: return operation(["PlaylistLibrary"], ["playlist": "uuid", "sourcePlaylist": "uuid", "checkpoint": "string", "skipMissing": "boolean", "replaceExisting": "boolean"], "Restore local links and visibility by stored plan and item IDs. Use workspace playlist-overrides before refreshing the plan.")
		case .importPlaylist: return operation(playlists, ["file": "file", "parent": "uuid", "namespace": "uuid", "reusePresentations": "boolean"], optional: ["after": "uuid?", "library": "string", "bindings": "bindings"], "Insert a .proPlaylist or raw playlist under a group. Import bundled presentations once into the selected library or explicitly reuse matching catalog paths. Keep connected data local.")
		case .setKeyMapping, .removeKeyMapping:
			let options = self == .setKeyMapping ? ["keyboard": "value", "midi": "value"] : [:]
			return operation(["KeyMappings"], [:], optional: options, oneOf: ["menu": "string", "macro": "uuid", "clearGroup": "uuid", "prop": "uuid"], "Address a menu by command key or a macro, clear group or prop by UUID. On set supply keyboard and/or midi. Null clears a binding. Removal restores the default.")
		case .setHotKey: return operation(NativeRoot.kinds, ["path": "string", "letter": "letter?"], "Assign a letter A through Z directly to a cue, local group or reusable group. Null clears the hotkey.")
		case .excludeOccurrence, .restoreOccurrence, .endRecurrence, .detachOccurrence:
			var fields = ["event": "uuid", "seconds": "timestamp", "timeZone": "string"]
			if self == .detachOccurrence {
				fields["newEvent"] = "uuid"; fields["includeFuture"] = "boolean"
			}
			return operation(["Calendar"], fields, "Select a recurring event occurrence by Unix seconds and time zone from workspace schedule. Detach to edit just this occurrence or this and future ones using newEvent. End stops the series before this occurrence.")
		case .addAction, .replaceAction, .addTimelineAction:
			let owners = NativeRoot.kinds
			var required = ["kind": "actionKind"]
			if self != .replaceAction {
				required["action"] = "uuid"
			}
			if self == .addTimelineAction {
				required["time"] = "seconds"
			} else {
				required["path"] = "string"
			}
			var extra = ["target": "uuid", "screen": "uuid", "item": "uuid", "values": "tokenValues", "name": "string", "label": "value", "payload": "value", "enabled": "boolean", "delay": "seconds", "duration": "seconds"]
			if self != .replaceAction {
				extra["afterPath"] = "string"
			}
			if self == .addTimelineAction {
				extra["timelineName"] = "string"
			}
			return operation(self == .addTimelineAction ? presentation : owners, required, optional: extra, "Use workspace actions for kind and payload. Target a definition by UUID, a playlist and optional item, or a stage layout and screen. A Message target copies the local prompts into the shared action. Override them by token UUID with values or supply explicit payload.content. Add to an actions list or replace one action in place. Use add-media-action for media.")
		case .setCueCompletion:
			return operation(["Presentation", "Props", "PlaylistTemplates"] + playlists, ["path": "string", "destination": "completionDestination", "trigger": "completionTrigger"], optional: ["cue": "uuid", "action": "uuid", "time": "seconds"], "Set a cue's completion rule. Use next, first, random, cue with a cue UUID or none. Trigger on first, last, action with an action UUID or time with nonnegative seconds.")
		case .copyEntry, .moveEntryTo:
			var required = ["path": "string", "to": "string"]
			var extra = ["source": "uuid", "afterPath": "string"]
			if self == .copyEntry {
				required["id"] = "uuid"; extra["bindings"] = "bindings"
			} else {
				required["references"] = "references"
			}
			return operation(NativeRoot.kinds, required, optional: extra, scopes: both, "Select a source list entry at path, optionally from a different stream in the same scope. Append to a compatible collection at to or insert afterPath. Copies use id for the fresh root or namespace. Moves retain IDs. Use remap to update parent collection references or restrict to reject linked moves.")
		case .restoreEntry:
			return operation(NativeRoot.kinds, ["path": "string", "checkpoint": "string"], optional: anchor, scopes: both, "Restore a removed native entry at a historical path from the matching stream checkpoint in workspace targets. Uses its original position unless afterPath is supplied.")
		case .replaceEntry:
			return operation(NativeRoot.kinds, ["path": "string", "value": "value"], scopes: both, "Replace one typed entry while keeping its native identity. Use set-field to edit individual properties.")
		case .addScreen, .bindScreen, .setOutputDisplay:
			var required = ["screen": "uuid", "output": "value"]
			var extra = ["device": "uuid", "outputName": "string", "refreshRate": "number"]
			if self == .addScreen {
				required.merge(["name": "string", "role": "screenRole", "width": "positive", "height": "positive"]) { a, _ in a }
			}
			if self == .setOutputDisplay {
				required["part"] = "uuid"
			} else {
				extra["enabled"] = "boolean"; extra["part"] = "uuid"
			}
			return operation(["Workspace"], required, optional: extra, scopes: self == .addScreen ? [.shared] : [.client], "Add an audience or stage screen with a local binding, bind a shared screen on this client, or route an existing part. Use output placeholder, syphon or ndi with outputName (defaults to name) and optional device UUID and refreshRate. A full OutputDisplay object selects a saved hardware route. Null leaves a part unassigned.")
		case .duplicateScreen: return operation(["Workspace"], ["screen": "uuid", "id": "uuid", "name": "string"], "Copy a screen, its layers and stage assignment with fresh part IDs and rendering disabled. The copy has no device bindings.")
		case .renameScreen: return operation(["Workspace"], ["screen": "uuid", "name": "string"], "Rename the shared screen and its binding on this client.")
		case .resizeScreen: return operation(["Workspace"], ["screen": "uuid", "width": "positive", "height": "positive"], "Resize a shared screen and its single local canvas. The device format remains independent.")
		case .removeScreen: return operation(["Workspace"], ["screen": "uuid", "references": "references"], "Remove the screen and local binding. Use remap to remove its Look memberships and local layout assignment. Unlink all other consumers explicitly.")
		case .setScreenRendering: return operation(["Workspace"], ["screen": "uuid", "enabled": "boolean?"], scopes: [.client], "Set rendering on this client. Null resets the saved override.")
		case .setScreenArrangement: return operation(["Workspace"], ["screen": "uuid", "arrangement": "value"], scopes: [.client], "Set one arrangement_single, arrangement_combined or arrangement_edge_blend with typed screens and edge_blends. Stage uses single.")
		case .setStageLayout: return operation(["Workspace"], ["screen": "uuid", "layout": "uuid?"], scopes: [.client], "Assign a Stage layout by its layout UUID to a Stage screen on this client. Null clears the mapping.")
		case .addLook: return operation(["Workspace"], ["look": "uuid", "name": "string"], optional: ["duration": "seconds"], "Create an audience Look with all layers enabled for each audience screen.")
		case .setLookLayers: return operation(["Workspace"], ["look": "uuid", "screen": "uuid", "settings": "value"], "Set any layer switches or mask_uuid for one audience screen. Use set-template-link for Theme overrides.")
		case .addStageLayout, .addMask, .addProp:
			var required = ["id": "uuid", "name": "string"]
			var extra = ["width": "positive", "height": "positive"]
			if self != .addMask {
				extra["slide"] = "uuid"
			}
			if self == .addProp {
				required["collection"] = "uuid"; extra["action"] = "uuid"
			}
			return operation([self == .addStageLayout ? "Stage" : self == .addMask ? "Workspace" : "Props"], required, optional: extra, "Create an editable native canvas, default 1920 × 1080. Use the slide operations on its slide or base_slide.")
		case .setTestPattern: return operation(["TestPatterns"], ["pattern": "testPattern"], optional: ["properties": "value", "screen": "uuid", "location": "testLocation", "logo": "logoType", "identify": "boolean"], scopes: [.client], "Save the built-in pattern and any overrides. See workspace test-patterns. Null resets one property. Use screen or location all, audience or stage. Logo choices are none, proPresenter and user. This does not show a pattern.")
		case .resetTestPattern: return operation(["TestPatterns"], ["pattern": "testPattern"], scopes: [.client], "Remove this pattern’s overrides without changing the selected pattern or screen.")
		case .arrangeScreen: return operation(["Workspace"], ["screen": "uuid", "mode": "screenArrangement", "parts": "uuid[]", "width": "positive", "height": "positive"], optional: ["rows": "positive", "overlap": "nonnegative"], "Arrange a single output, mirror, grouped grid or edgeBlend row. Supply ordered part UUIDs and per-output pixel dimensions. Grouped uses rows. Edge blend uses overlap in pixels. Retain the parts to keep. Fresh part UUIDs create unassigned devices. Updates the shared size and this client’s arrangement.")
		case .addMessage, .setMessage:
			var required = ["message": "uuid"]
			var extra = ["dismiss": "messageDismiss", "seconds": "seconds", "network": "boolean"]
			if self == .addMessage {
				required["title"] = "string"
				required["parts"] = "messageParts"
				extra["after"] = "uuid"
			} else {
				extra["title"] = "string"
				extra["parts"] = "messageParts"
			}
			return operation(["Messages"], required, optional: extra, "Mix literal strings with objects containing an id and one of text (prompt name), timer (UUID) or clock (true). Keep token IDs to retain local values. Use manual, afterTime with seconds, or afterTimers for dismiss.")
		case .duplicateMessage: return operation(["Messages"], ["message": "uuid", "id": "uuid", "title": "string"], "Duplicate a definition with fresh token IDs and matching local prompt values.")
		case .removeMessage: return operation(["Messages"], ["message": "uuid"], "Remove a definition and its local prompts. Remove or rebind dependent actions in the same batch.")
		case .setMessageValues: return operation(["Messages"], ["message": "uuid", "values": "tokenValues"], scopes: [.client], "Set local values by token UUID. Use a string for text, a format object for clocks, or configuration and format for timers. Null restores the default.")
		case .addInput, .renameInput:
			return operation(["Workspace"], ["input": "uuid", "kind": "inputKind", "name": "string"], "Add an unassigned audio or video input or rename an existing input across both scopes.")
		case .duplicateInput:
			return operation(["Workspace"], ["input": "uuid", "kind": "inputKind", "name": "string", "id": "uuid"], "Duplicate an input without taking over hardware. Bind a source separately.")
		case .removeInput:
			return operation(["Workspace"], ["input": "uuid", "kind": "inputKind", "references": "references"], optional: ["replacement": "uuid"], "Use restrict to reject dependent position changes. Use remap with an optional replacement of the same kind to preserve consumers.")
		case .moveInput:
			return operation(["Workspace"], ["input": "uuid", "kind": "inputKind", "references": "references", "after": "uuid?"], "Move after a sibling, or to the front with null. Use remap to keep actions, media, visibility and automatic audio links on their targets.")
		case .setAudioInputMode:
			return operation(["Workspace"], ["input": "uuid", "mode": "inputMode"], optional: ["linked": "uuid[]"], scopes: [.client], "Use off, on, autoOff or autoOn. Only autoOn accepts linked video input UUIDs.")
		case .setVideoInput:
			return operation(["Workspace"], ["input": "uuid", "settings": "value"], scopes: [.client], "Set display_color, alpha_type, audio_type and an optional alternate audio_device or video_device on this computer.")
		case .bindInput:
			return operation(["Workspace"], ["input": "uuid", "kind": "inputKind", "source": "value"], scopes: [.client], "Specify a video_device or audio_device object, or null to clear the assignment. A video input requires a video device.")
		case .setCopyrightDisplay:
			return operation(["Ccli"], [:], optional: ["enabled": "boolean", "display": "copyrightDisplay", "license": "string", "parts": "copyrightParts"], "Set first, last, both or all slides. Mix literal strings and field objects for title, artist, author, publisher, year, license or song. Leaves reporting and accounts untouched.")
		case .addRecordingPreset, .setRecordingPreset:
			let creating = self == .addRecordingPreset
			let content = ["name": "string", "streams": "recordingStreams"]
			return operation(["Workspace"], creating ? content.merging(["preset": "uuid"]) { a, _ in a } : ["preset": "uuid"], optional: creating ? [:] : content, "Provide a name and streams. Each stream has id, optional screen UUID, native encoder and destinations (disk, rtmp, hls or resi). Retain stream IDs to preserve local paths and audio maps.")
		case .duplicateRecordingPreset: return operation(["Workspace"], ["preset": "uuid", "id": "uuid", "name": "string"], "Copy a saved preset with new stream IDs and matching computer-specific destinations.")
		case .removeRecordingPreset: return operation(["Workspace"], ["preset": "uuid"], "Delete both saved records. A selected preset becomes an unnamed local setup. Rebind any capture actions in the batch.")
		case .selectRecordingPreset: return operation(["Workspace"], ["preset": "uuid?"], optional: ["activeIDs": "uuid[]"], scopes: [.client], "Use a preset or null for No Preset. The local selection has its own stream IDs. Does not start recording.")
		case .setRecordingOutput: return operation(["Workspace"], ["preset": "uuid", "recording": "uuid"], optional: ["channels": "channelMap", "folder": "string", "location": "value", "destination": "nonnegative"], scopes: [.client], "Change local disk and channel settings, including the active copy. Supply an absolute or home-relative folder, or a native location (file URL, relative_path, local or external). Index destination among disk entries starting at zero. Each channels row lists zero-based routes.")
		case .addDevice:
			let kinds = NativeDeviceKind.allCases.map { $0.rawValue + " (" + $0.transports.joined(separator: ", ") + ")" }.joined(separator: ", ")
			return operation(["CommunicationDevices"], ["device": "uuid", "kind": "deviceKind", "name": "string"], optional: ["behavior": "deviceBehavior"], "Create a disconnected definition with the native parser defaults. Choose " + kinds + ".")
		case .setDevice: return operation(["CommunicationDevices"], ["device": "uuid"], optional: ["name": "string", "behavior": "deviceBehavior"], "Rename the shared device, update invocation names or set behavior to controller or device.")
		case .duplicateDevice: return operation(["CommunicationDevices"], ["device": "uuid", "id": "uuid", "name": "string"], "Duplicate a device and local assignment with connection and auto-reconnect off.")
		case .removeDevice: return operation(["CommunicationDevices"], ["device": "uuid"], "Remove the definition and its local assignment after redirecting or removing actions.")
		case .bindDevice: return operation(["CommunicationDevices"], ["device": "uuid"], optional: ["hardware": "value", "autoReconnect": "boolean"], scopes: [.client], "Set one supported hardware member (TCP and UDP require a port) or null for defaults. Auto-reconnect is a saved setting. This operation never connects a device.")
		case .unbindDevice: return operation(["CommunicationDevices"], ["device": "uuid"], scopes: [.client], "Remove only this computer’s transport settings.")
		case .setAudioChannelCount: return operation(["Workspace"], ["count": "positive"], "Resize the shared channel count and this computer's buses. Keep custom wiring for surviving buses. Use 1 through 16 for the native stepper.")
		case .setAudioBus: return operation(["Workspace"], ["bus": "nonnegative", "settings": "value"], scopes: [.client], "Set name, muted, solo or master_level on a zero-based Pro channel. ProPresenter resets test_tone on launch.")
		case .setAudioOutput: return operation(["Workspace"], ["output": "audioOutput"], optional: ["device": "value", "enabled": "boolean"], scopes: [.client], "Assign a DigitalAudio.Device with routing to main, monitor or sdiNDI, or null to unbind. Disabling Main clears its device and routes. Disabling the monitor listens on Main.")
		case .setAudioRouting: return operation(["Workspace"], ["output": "audioOutput", "channels": "channelMap?"], scopes: [.client], "Each row of channels lists zero-based Pro buses routed to one physical output. Null restores automatic routing.")
		case .setAudioChannel: return operation(["Workspace"], ["output": "audioOutput", "channel": "nonnegative?", "settings": "value"], scopes: [.client], "Set audio_delay, level, mute_enable or solo_enable for a physical channel. Use null for the master channel. ProPresenter resets tone_enable on launch.")
		case .setActionNotes: return operation(NativeRoot.kinds, ["path": "string"], content: true, "Select a Presentation slide action by path in any shared owner, including a nested cue, playlist or timeline. Preserve notes attributes.")
		case .setResourceUrl: return operation(NativeRoot.kinds, ["path": "string", "location": "value"], scopes: both, "Set a non-media URL without copying a file. Supply a native location with absolute_string, relative_path, local or external, or null to clear. Use link-resource to adopt a file.")
		case .setDataLink, .removeDataLink:
			var extra = ["occurrence": "string"]
			if self == .setDataLink {
				extra["target"] = "uuid"; extra["payload"] = "value"
			}
			return operation(NativeRoot.kinds, ["path": "string", "element": "uuid", "kind": "dataLinkKind"], optional: extra, "Select a base Slide and element. Use workspace data-links for the kind, target and payload. Replace the unique link of this kind or add it when absent. Supply an occurrence selector to disambiguate repeated links.")
		case .createPreset:
			return operation(["Effect", "Transition"], ["name": "string", "preset": "uuid"], oneOf: ["effects": "value", "transition": "value"], "Create a new preset document. Provide a separate definition UUID and either an array of effects from workspace effects or a transition.")
		case .savePreset:
			return operation(["Effect", "Transition"], ["name": "string", "preset": "uuid", "source": "uuid", "path": "string"], "Capture a source stream's Media.DrawingProperties effects or Transition at path into a new stream and preset UUID. Use apply-preset to associate an inline use.")
		case .applyPreset:
			return operation(NativeRoot.kinds, ["path": "string", "preset": "uuid"], "Apply a preset by definition UUID to a Transition, its text_animation or Media.DrawingProperties. Each consumer keeps an inline copy.")
		case .unlinkPreset:
			return operation(NativeRoot.kinds, ["path": "string"], "Detach a Transition, text_animation or Media.DrawingProperties from its preset while keeping the inline copy.")
		case .reapplyPreset:
			return operation(["Effect", "Transition"], [:], "Refresh all consumers of this preset stream with its current settings.")
		case .setTransition:
			return operation(NativeRoot.kinds, ["path": "string", "value": "value"], "Replace one Transition or Transition.TextAnimation, including duration, effect and optional text_animation. An effect accepts renderer, uuid and named values from workspace effects. Pass null to reset an optional field.")
		case .setMediaEffects:
			return operation(NativeRoot.kinds, ["path": "string", "effects": "value"], "Replace the ordered effects on Media.DrawingProperties or an Effect.Preset root, retaining unrelated geometry. An inline replacement detaches the preset. See workspace effects for names, parameters and defaults.")
		case .setMediaProperties:
			return operation(NativeRoot.kinds, ["path": "string", "settings": "value"], scopes: both, "Patch an existing Media occurrence. Supply drawing, video, audio or transport settings using native field names. Flips and native_rotation remap the crop. Supply partial rectangles and crop insets in the final orientation. An audio_channels array replaces the channel selection.")
		case .setPlaybackMarker:
			return operation(NativeRoot.kinds, ["path": "string", "marker": "uuid", "time": "seconds", "color": "value"], optional: ["name": "string"], scopes: both, "Select an Action.MediaType and set a playback marker by UUID. Use seconds, red, green, blue and optional alpha. Omit name for an unnamed marker. Keeps existing actions and sorts by time.")
		case .removePlaybackMarker:
			return operation(NativeRoot.kinds, ["path": "string", "marker": "uuid"], scopes: both, "Remove one marker and its actions by UUID from an Action.MediaType.")
		case .setTimeline:
			return operation(presentation, [:], optional: ["duration": "seconds", "loop": "boolean", "timecode": "boolean", "offset": "seconds"], "Set one or more timeline properties. Use a positive duration and a timecode base offset in seconds. This does not start playback.")
		case .addTimelineCue:
			return operation(presentation, ["cue": "uuid", "time": "seconds"], optional: ["afterPath": "string"], "Schedule a cue from this Presentation. The caption follows Master order. Repeated cue triggers are independent entries. Append by default or insert after a timeline occurrence.")
		case .setTimelineEvent:
			return operation(presentation, ["path": "string"], optional: ["time": "seconds", "name": "string", "cue": "uuid"], "Retime a timeline occurrence or rename an action event. Supply cue only when retargeting a slide trigger. Use remove-entry to delete the selected occurrence.")
		case .addTimelineMedia:
			return operation(presentation, ["action": "uuid", "occurrence": "uuid", "time": "seconds", "name": "string"], optional: ["afterPath": "string", "asset": "uuid", "destination": "string", "managed": "boolean"], oneOf: sources, "Create a timeline media or audio action. Use a file, a remote or live source or an existing occurrence with from. The name belongs to this timeline event." + locatorHelp)
		case .setSlideShow: return operation(presentation, ["duration": "seconds?"], "Set a positive per-slide duration in seconds. Null clears the slide show.")
		case .resizePresentation: return operation(presentation, ["width": "number", "height": "number"], "Resize all Presentation slides in Master, including unselected groups. Scale frames and guides by axis, typography by height and rounded corners by the shorter edge.")
		case .setPresentationBackground: return operation(presentation, ["enabled": "boolean"], optional: ["color": "value"], "Turn the Presentation background on or off and optionally set an RGBA color. Retain the color when disabling it.")
		case .setPresentationDestination: return operation(presentation, ["destination": "presentationDestination"], "Send this Presentation to presentation or announcements on playback.")
		case .setSongCredits: return operation(presentation, [:], optional: ["title": "string?", "artist": "string?", "author": "string?", "album": "string?", "publisher": "string?", "year": "nonnegative", "songNumber": "nonnegative", "showOnScreen": "boolean", "artworkFile": "file?"], "Change individual CCLI credits. Clear text or artwork with null. Supply a local image file for embedded artwork. Use zero to clear the year or song number.")
		case .setElementProperties: return operation(NativeRoot.kinds, ["path": "string", "elements": "uuid[]?"], optional: ["locked": "boolean", "aspectRatioLocked": "boolean", "hidden": "boolean", "opacity": "number", "rotation": "number", "flip": "axis"], scopes: both, "Edit the selected elements. Use elements=null for all. Opacity ranges from 0 to 1, rotation is in degrees, and horizontal, vertical or both toggles each element’s own flip state.")
		case .arrangeElements: return operation(NativeRoot.kinds, selection.merging(["position": "layerPosition"]) { a, _ in a }, scopes: both, "Move selected layers forward, backward, to the front or to the back. Preserve relative stacking order. Use forward, backward, front or back.")
		case .copyActions:
			return operation(NativeRoot.kinds, ["path": "string", "source": "uuid", "sourcePath": "string", "namespace": "uuid"], optional: ["actions": "uuid[]", "bindings": "bindings", "afterPath": "string"], "Copy an action list or selected action UUIDs in the supplied order. Use a fresh namespace to assign stable identities to actions and their children. Use bindings to redirect external dependencies. Appends unless afterPath selects a destination sibling.")
		case .repairPresentationLinks: return operation(presentation, ["previousPath": "string"], "Repair stale LibraryData membership and local backlinks left after a native rename. Select the existing Presentation by stream UUID. Supply its former Library/Name without .pro. Another document may not occupy that path. The presentation itself stays in place.")
		case .setField: return operation(NativeRoot.kinds, ["path": "string", "value": "value"], scopes: both, "Set one editable property using its native type.")
		case .resetField: return operation(NativeRoot.kinds, ["path": "string"], scopes: both, "Clear an optional property or selected union member.")
		case .insertEntry: return operation(NativeRoot.kinds, ["path": "string", "value": "value"], optional: anchor, scopes: both, "Insert into a collection. Supply a fresh identity when required. Omit afterPath for first position.")
		case .moveEntry: return operation(NativeRoot.kinds, ["path": "string"], optional: anchor, scopes: both, "Move after a sibling occurrence, or first if omitted.")
		case .removeEntry: return operation(NativeRoot.kinds, ["path": "string"], scopes: both, "Remove a collection occurrence after unlinking its consumers.")
		case .duplicateEntry: return operation(NativeRoot.kinds, ["path": "string", "id": "uuid"], optional: anchor, scopes: both, "Duplicate an identified entry with fresh identities for owned children.")
		case .renamePlaylistNode: return operation(playlists, ["node": "uuid", "name": "string"], "Local non-root node.")
		case .setPlaylistItemHidden: return operation(playlists, ["item": "uuid", "hidden": "boolean"], "Outer local visibility, including connected items.")
		case .movePlaylistNode: return operation(playlists, ["node": "uuid", "parent": "uuid"], optional: after, "Compatible local parent. Omit after for first position.")
		case .removePlaylistNode: return operation(playlists, ["node": "uuid"], "Unreferenced local leaf.")
		case .addPlaylistGroup, .addPlaylist, .addPlaylistHeader:
			return operation(playlists, ["node": "uuid", "parent": "uuid", "name": "string"], optional: after, "Supply a fresh node UUID and a compatible local parent.")
		case .addPlaylistPresentation:
			return operation(playlists, ["node": "uuid", "parent": "uuid", "name": "string", "presentation": "uuid"], optional: ["after": "uuid?", "arrangement": "uuid?"], "Resolve a local Presentation by stream UUID.")
		case .linkPlanningCenterItem:
			return operation(playlists, ["item": "uuid", "presentation": "uuid", "linkedItem": "uuid"], optional: ["arrangement": "uuid?"], "Use a fresh local link ID on an unlinked wrapper.")
		case .unlinkPlanningCenterItem: return operation(playlists, ["item": "uuid"], "Remove the local link only.")
		case .setPlaylistItemArrangement: return operation(playlists, ["item": "uuid", "arrangement": "uuid?"], "Explicit null selects Master.")
		case .setPlaylistExpanded: return operation(playlists, ["node": "uuid", "expanded": "boolean"], scopes: [.client], "The matching shared group or playlist must exist.")
		case .renameTemplate: return operation(theme, ["template": "uuid", "name": "string"], "Select by base slide UUID.")
		case .moveTemplate: return operation(theme, ["template": "uuid"], optional: after, "Omit after for first position.")
		case .setTemplateText: return operation(theme, ["template": "uuid", "element": "uuid"], content: true, "Select one template and an editable text element.")
		case .setPresentationName: return operation(presentation, ["name": "string"], "Set the stored name without moving the document.")
		case .setCopyrightTitle: return operation(presentation, ["title": "string"], "Existing CCLI map. Empty clears the title.")
		case .setNotes: return operation(presentation, ["text": "string"], "Plain Presentation notes.")
		case .setSlideNotes: return operation(presentation, ["action": "uuid"], content: true, "Select a slide action.")
		case .setText: return operation(presentation, ["action": "uuid", "element": "uuid"], content: true, "Select a slide action and a text element.")
		case .moveCue: return operation(presentation, ["cue": "uuid", "after": "uuid"], "Both cues must be in the same group.")
		case .transferCue: return operation(presentation, ["cue": "uuid", "group": "uuid"], optional: after, "Omit after to append. Removes an emptied source group and its repetitions.")
		case .renameCueGroup: return operation(presentation, ["group": "uuid", "name": "string"], "Nonempty group name.")
		case .splitCueGroup: return operation(presentation, ["cue": "uuid", "group": "uuid", "templateGroup": "uuid", "name": "string"], "Split at a later cue with a fresh group ID.")
		case .setArrangementGroups: return operation(presentation, ["arrangement": "uuid", "groups": "uuid[]"], "Ordered group IDs. Repetitions and empty sequences are allowed.")
		case .renameArrangement: return operation(presentation, ["arrangement": "uuid", "name": "string"], "Nonempty arrangement name.")
		case .selectArrangement: return operation(presentation, ["arrangement": "uuid?"], "Explicit null selects Master.")
		case .addArrangement: return operation(presentation, ["arrangement": "uuid", "name": "string", "groups": "uuid[]", "select": "boolean"], "Use a fresh ID and an explicit selection policy.")
		case .duplicateArrangement: return operation(presentation, ["arrangement": "uuid", "newArrangement": "uuid", "name": "string", "select": "boolean"], "Use distinct source and destination IDs.")
		case .removeArrangement: return operation(presentation, ["arrangement": "uuid"], "Unlink consumers in this batch or before deletion.")
		case .clearDocumentActionArrangement: return operation(presentation, ["action": "uuid"], "Clear a document action's selection.")
		case .removeMediaAction: return operation(presentation, ["action": "uuid"], "Remove one media action without deleting assets.")
		}
	}
}

public struct NativeStreamKey: Codable, Sendable, Hashable {
	public let documentID: UUID
	public let scope: NativeWorkspaceStream.Scope

	public init(documentID: UUID, scope: NativeWorkspaceStream.Scope = .shared) {
		self.documentID = documentID
		self.scope = scope
	}
}

public extension NativeWorkspaceStream.Identity {
	var key: NativeStreamKey {
		.init(documentID: documentID, scope: scope)
	}
}
