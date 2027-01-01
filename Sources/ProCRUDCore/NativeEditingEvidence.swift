import Foundation

/// Operation evidence and property evidence have different granularity.
/// The former demonstrates a particular invocation. It cannot be used
/// as evidence for every property reachable from that invocation.
struct NativeEditingEvidence: Sendable {
	let core: String
	let test: String
	let section: String

	init(_ core: String, _ test: String, _ section: String) {
		self.core = "Native" + core + ".swift"
		self.test = "Native" + test + "Tests.swift"
		self.section = section
	}
}

extension NativeEditCommand {
	var evidence: NativeEditingEvidence {
		switch self {
		case .setResourceUrl: .init("ResourceLocation", "ResourceEditing", "resource-adoption-and-relocation")
		case .setActionNotes: .init("ActionEditing", "ActionEditing", "action-controls")
		case .setDataLink, .removeDataLink:.init("DataLinkEditing", "DataLink", "slide-data-links-and-visibility")
		case .createPreset, .savePreset, .applyPreset, .unlinkPreset, .reapplyPreset, .setTransition, .setMediaEffects: .init("PresetEditing", "PresetEditing", "effect-and-transition-documents")
		case .setMediaProperties, .setPlaybackMarker, .removePlaybackMarker: .init("PlaybackEditing", "PlaybackEditing", "media-settings-and-playback-markers")
		case .setTimeline, .addTimelineCue, .setTimelineEvent: .init("TimelineEditing", "TimelineEditing", "timeline-events-and-timecode")
		case .addTimelineMedia:.init("ResourceEditing", "TimelineEditing", "timeline-events-and-timecode")
		case .setSlideShow: .init("TimelineEditing", "TimelineEditing", "timeline-events-and-timecode")
		case .resizePresentation: .init("CanvasScaling", "CanvasScaling", "canvas-size-and-presentation-properties")
		case .setPresentationBackground, .setPresentationDestination, .setSongCredits: .init("PresentationSettings", "CanvasScaling", "canvas-size-and-presentation-properties")
		case .setElementProperties, .arrangeElements:.init("ElementSelection", "CanvasScaling", "canvas-size-and-presentation-properties")
		case .setTextMedia: .init("ResourceEditing", "TextFill", "text-fills-and-typography")
		case .copyActions: .init("ActionEditing", "ActionEditing", "copying-actions-across-owners")
		case .repairPresentationLinks: .init("CatalogEditing", "CatalogEditing", "catalog-links-after-a-native-rename")
		case .addLibrary, .addLibraryFolder, .moveLibrary, .reorderLibrary, .removeLibrary, .createPresentation, .createTheme, .duplicateDocument, .moveDocument, .reorderDocument, .removeDocument, .restoreDocument:
			.init("CatalogEditing", "CatalogEditing", "catalog-and-placement-transaction")
		case .addCueGroup, .addCue, .addSlide, .duplicateCue, .duplicateCueGroup, .placeCue, .moveCueGroup, .removeCue, .removeCueGroup:
			.init("CueEditing", "CueEditing", "new-and-duplicated-local-workspaces")
		case .importDocument, .copyDocument:
			.init("DocumentTransfer", "Transfer", "import-merge-and-in-place-replacement")
		case .addMediaAction, .setMedia:
			.init("MediaAuthoring", "ResourceEditing", "resource-adoption-and-relocation")
		case .registerResource, .linkResource, .relocateResource, .deduplicateResource, .removeResource, .restoreResource:
			.init("ResourceEditing", "FileTransaction", "resource-adoption-and-relocation")
		case .addTextElement, .addShape, .setShape, .setElementText, .setBackground, .resizeSlide, .transformElements, .alignElements, .layerElements, .copyElements, .removeElements:
			.init("SlideEditor", "SlideEditing", "slides-typography-and-delivery")
		case .setBuild, .removeBuild, .setBuildOrder, .setTextDelivery:
			.init("BuildEditing", "SlideEditing", "slides-typography-and-delivery")
		case .formatText, .replaceTextRange, .setTextAttribute:
			.init("TextFormatting", "SlideEditing", "slides-typography-and-delivery")
		case .reflowSlide, .joinSlides:
			.init("ReflowEditing", "DesignEditing", "template-application-linked-uses-and-reflow")
		case .addTemplate, .templateFromSlide, .applyTemplate, .setTemplateLink, .clearTemplateLink:
			.init("DesignEditing", "DesignEditing", "template-application-linked-uses-and-reflow")
		case .addPlaylistCue, .addPlaylistPlaceholder, .duplicatePlaylistNode, .removePlaylistSubtree, .setPlaylistFolder, .clearPlaylistFolder, .setPlaylistPresentation, .linkPlaylistContent, .unlinkPlaylistContent, .convertPlaylist:
			.init("PlaylistContentEditing", "PlaylistContent", "playlist-trees-templates-and-client-expansion")
		case .savePlaylistTemplate, .applyPlaylistTemplate:
			.init("PlaylistTemplates", "PlaylistContent", "playlist-trees-templates-and-client-expansion")
		case .applyPlanningCenterSequence:
			.init("PlanningCenterSequence", "PlanningCenterSequence", "playlist-adoption-and-local-reconciliation")
		case .reconcilePlaylist:
			.init("PlaylistReconciliation", "PlaylistContent", "playlist-adoption-and-local-reconciliation")
		case .importPlaylist:
			.init("PlaylistImport", "PlaylistContent", "playlist-adoption-and-local-reconciliation")
		case .setKeyMapping, .removeKeyMapping, .setHotKey:
			.init("AutomationEditing", "AutomationEditing", "linked-controls-shortcuts-and-recurring-events")
		case .excludeOccurrence, .restoreOccurrence, .endRecurrence, .detachOccurrence:
			.init("CalendarEditing", "AutomationEditing", "second-calendar-and-shortcut-check")
		case .addAction, .replaceAction, .addTimelineAction:
			.init("ActionEditing", "ActionEditing", "action-controls")
		case .setCueCompletion:
			.init("AutomationEditing", "ActionEditing", "action-controls")
		case .copyEntry, .moveEntryTo, .restoreEntry, .replaceEntry, .duplicateEntry:
			.init("EntryEditing", "EntryEditing", "entry-transfer-and-recovery")
		case .addScreen, .duplicateScreen, .renameScreen, .resizeScreen, .removeScreen, .bindScreen, .setOutputDisplay, .setScreenRendering, .setStageLayout, .addLook, .setLookLayers, .addStageLayout, .addMask, .addProp:
			.init("OutputEditing", "OutputEditing", "output-screens-stage-assignments-and-reusable-canvases")
		case .arrangeScreen, .setScreenArrangement:
			.init("ScreenArrangement", "OutputEditing", "output-arrangements")
		case .setTestPattern, .resetTestPattern:
			.init("TestPatternEditing", "OutputEditing", "test-patterns")
		case .addMessage, .setMessage, .duplicateMessage, .removeMessage, .setMessageValues:
			.init("MessageEditing", "MessageEditing", "message-definitions-values-and-actions")
		case .addInput, .renameInput, .duplicateInput, .removeInput, .moveInput, .setAudioInputMode, .setVideoInput, .bindInput:
			.init("InputEditing", "InputEditing", "inputs-and-copyright-defaults")
		case .setCopyrightDisplay:
			.init("CopyrightEditing", "InputEditing", "inputs-and-copyright-defaults")
		case .addRecordingPreset, .setRecordingPreset, .duplicateRecordingPreset, .removeRecordingPreset, .selectRecordingPreset, .setRecordingOutput:
			.init("RecordingEditing", "RecordingEditing", "capture-settings")
		case .addDevice, .setDevice, .duplicateDevice, .removeDevice, .bindDevice, .unbindDevice:
			.init("DeviceEditing", "DeviceEditing", "disconnected-communication-devices")
		case .setAudioChannelCount, .setAudioBus, .setAudioOutput, .setAudioRouting, .setAudioChannel:
			.init("DigitalAudioEditing", "DigitalAudio", "audio-setup-and-route-ownership")
		case .setField, .resetField, .insertEntry, .moveEntry, .removeEntry:
			.init("FieldEditing", "ScopedEditing", "shared-and-client-transaction")
		case .renamePlaylistNode, .setPlaylistItemHidden, .movePlaylistNode, .removePlaylistNode, .addPlaylistGroup, .addPlaylist, .addPlaylistHeader, .addPlaylistPresentation, .linkPlanningCenterItem, .unlinkPlanningCenterItem, .setPlaylistItemArrangement, .setPlaylistExpanded:
			.init("PlaylistEditing", "PlaylistEditing", "playlist-trees-templates-and-client-expansion")
		case .renameTemplate, .moveTemplate, .setTemplateText:
			.init("TemplateEditing", "TemplateEditing", "template-application-linked-uses-and-reflow")
		case .setPresentationName, .setCopyrightTitle, .setNotes:
			.init("LocalPatch", "LocalTransaction", "shared-and-client-transaction")
		case .setSlideNotes:
			.init("LocalPatch", "SlideNotes", "shared-and-client-transaction")
		case .setText:
			.init("TextEditing", "TextEditing", "shared-and-client-transaction")
		case .moveCue:
			.init("StructuralEditing", "CueOrdering", "catalog-and-placement-transaction")
		case .transferCue:
			.init("StructuralEditing", "CueTransfer", "catalog-and-placement-transaction")
		case .renameCueGroup:
			.init("StructuralEditing", "GroupEditing", "catalog-and-placement-transaction")
		case .splitCueGroup:
			.init("GroupCreation", "GroupCreation", "catalog-and-placement-transaction")
		case .setArrangementGroups, .renameArrangement, .selectArrangement:
			.init("StructuralEditing", "ArrangementEditing", "catalog-and-placement-transaction")
		case .addArrangement, .duplicateArrangement:
			.init("StructuralEditing", "ArrangementLifecycle", "catalog-and-placement-transaction")
		case .removeArrangement, .clearDocumentActionArrangement:
			.init("StructuralEditing", "ArrangementDeletion", "catalog-and-placement-transaction")
		case .removeMediaAction:
			.init("MediaActionEditing", "MediaActionEditing", "resource-adoption-and-relocation")
		}
	}
}

/// Each name points to an executable manifest or a native control
/// reconstructed using the same manifest parser. Check this index against
/// the versioned fixtures whenever the operation catalog changes.
extension NativeEditCommand {
	var example: String? {
		switch self {
		case .repairPresentationLinks: "shelves-repair.json"
		case .copyActions: "booth-copies.json"
		case .setField, .insertEntry, .duplicateEntry, .setText: "mixed.json"
		case .addLibrary, .createPresentation, .createTheme, .duplicateDocument, .moveDocument, .addPlaylist, .addPlaylistPresentation, .setCopyrightTitle, .renameCueGroup, .addArrangement, .setPlaylistExpanded: "catalog.json"
		case .addCueGroup, .addCue, .addSlide, .duplicateCue, .duplicateCueGroup, .placeCue, .moveCueGroup, .removeCue, .removeCueGroup: "structure.json"
		case .addMediaAction, .setMedia: "media.json"
		case .relocateResource: "relocate.json"
		case .formatText, .setTextAttribute, .reflowSlide, .addTemplate, .templateFromSlide, .applyTemplate: "art.json"
		case .addTextElement, .addShape, .setShape, .setElementText, .setBackground, .resizeSlide, .transformElements, .alignElements, .layerElements, .copyElements, .removeElements, .setTextDelivery, .setBuild, .setBuildOrder: "design.json"
		case .replaceTextRange: "style.json"
		case .joinSlides: "join.json"
		case .setTemplateLink: "link.json"
		case .addPlaylistPlaceholder, .duplicatePlaylistNode, .linkPlaylistContent, .savePlaylistTemplate, .applyPlaylistTemplate, .setPlaylistItemHidden, .addPlaylistGroup, .addPlaylistHeader: "tree.json"
		case .addPlaylistCue: "clips.json"
		case .setKeyMapping, .removeKeyMapping, .setHotKey, .excludeOccurrence, .restoreOccurrence, .detachOccurrence: "customize.json"
		case .addAction: "native-actions.json"
		case .replaceAction, .addTimelineAction: "second-actions.json"
		case .setCueCompletion, .copyEntry, .moveEntryTo, .restoreEntry, .removeEntry: "move-entries.json"
		case .addScreen, .setScreenRendering, .setStageLayout, .addLook, .setLookLayers, .addStageLayout, .addMask, .addProp: "studio-output.json"
		case .renameScreen: "screen-control.json"
		case .setOutputDisplay, .arrangeScreen: "splits.json"
		case .removeScreen: "finish-splits.json"
		case .setTestPattern: "pattern-control.json"
		case .addMessage, .setMessage, .duplicateMessage, .setMessageValues: "messages.json"
		case .addInput, .renameInput, .duplicateInput, .moveInput, .setAudioInputMode, .setVideoInput, .setCopyrightDisplay: "inputs.json"
		case .addRecordingPreset, .setRecordingPreset, .duplicateRecordingPreset, .selectRecordingPreset, .setRecordingOutput: "record.json"
		case .addDevice, .setDevice, .duplicateDevice, .bindDevice: "devices.json"
		case .setAudioChannelCount, .setAudioBus, .setAudioRouting, .setAudioChannel: "routing.json"
		case .setTextMedia: "atlas-fills.json"
		case .setNotes, .setSlideNotes: "atlas-layout.json"
		case .setElementProperties, .arrangeElements: "canvas-arrange.json"
		case .setPresentationDestination, .setSongCredits: "canvas-control.json"
		case .registerResource, .linkResource, .setResourceUrl: "charts.json"
		case .deduplicateResource, .removeResource: "clean-charts.json"
		case .removeDevice, .unbindDevice: "device-remove.json"
		case .duplicateScreen, .resizeScreen: "duplicate-screen.json"
		case .createPreset, .savePreset, .applyPreset, .unlinkPreset, .reapplyPreset, .setTransition, .setMediaEffects: "favorites.json"
		case .setPlaylistFolder: "folder.json"
		case .removeInput: "input-remove.json"
		case .setSlideShow: "interval.json"
		case .removeMessage: "message-remove.json"
		case .importPlaylist: "offline-return.json"
		case .clearTemplateLink, .clearPlaylistFolder, .setPlaylistPresentation, .renamePlaylistNode, .movePlaylistNode, .linkPlanningCenterItem, .unlinkPlanningCenterItem, .setTemplateText: "orbit-links.json"
		case .removeLibrary, .removeBuild, .removePlaylistSubtree, .convertPlaylist, .setScreenArrangement, .setAudioOutput, .removePlaylistNode, .removeArrangement, .clearDocumentActionArrangement, .removeMediaAction: "orbit-remove.json"
		case .endRecurrence, .replaceEntry, .bindScreen, .resetTestPattern, .bindInput, .moveEntry: "orbit-settings.json"
		case .addLibraryFolder, .moveLibrary, .reorderLibrary, .reorderDocument, .setActionNotes, .resetField, .setPlaylistItemArrangement, .setPresentationName, .moveCue, .transferCue, .splitCueGroup, .setArrangementGroups, .renameArrangement, .selectArrangement, .duplicateArrangement: "orbit.json"
		case .reconcilePlaylist: "recall.json"
		case .removeRecordingPreset: "record-remove.json"
		case .setMediaProperties, .setPlaybackMarker, .removePlaybackMarker: "reel.json"
		case .unlinkPlaylistContent: "refresh.json"
		case .removeDocument: "remove.json"
		case .importDocument: "replace.json"
		case .restoreDocument: "restore.json"
		case .restoreResource: "return-chart.json"
		case .setTimeline, .setTimelineEvent: "reverse-time.json"
		case .renameTemplate, .moveTemplate: "show.json"
		case .setDataLink, .removeDataLink: "signals-next.json"
		case .applyPlanningCenterSequence: "stored.json"
		case .addTimelineMedia: "timeline-control.json"
		case .addTimelineCue: "timing.json"
		case .copyDocument: "transfer.json"
		case .resizePresentation, .setPresentationBackground: "wide-studio.json"
		}
	}
}
