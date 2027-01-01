import Foundation

extension NativeEditingCoverage {
	/// A concrete mapping for the file CLI, including batch-only commands.
	/// Tests compare the keys to ArgumentParser's subcommand registry.
	static let intents: [String: [NativeEditCommand]] = [
		"create presentation": [.createPresentation], "create theme": [.createTheme], "create playlist": [.addPlaylist],
		"edit apply": NativeEditCommand.allCases,
		"edit apply-template": [.applyTemplate], "edit set-media-batch": [.setMedia, .addMediaAction],
		"edit patch": [.setField, .resetField, .insertEntry, .removeEntry, .replaceEntry],
		"edit add-slide": [.addSlide], "edit add-cue-group": [.addCueGroup],
		"edit set-cue-group-cues": [.placeCue, .transferCue, .moveCue],
		"edit move-cue-to-group": [.placeCue, .transferCue],
		"edit set-cue-group-color": [.setField], "edit set-cue-group-hotkey": [.setHotKey],
		"edit duplicate-cue-group": [.duplicateCueGroup], "edit remove-cue-group": [.removeCueGroup],
		"edit add-arrangement": [.addArrangement], "edit set-arrangement-groups": [.setArrangementGroups],
		"edit select-arrangement": [.selectArrangement], "edit clear-selected-arrangement": [.selectArrangement],
		"edit rename": [.setField, .moveDocument, .setPresentationName, .renamePlaylistNode, .renameTemplate, .renameCueGroup, .renameArrangement],
		"edit duplicate": [.duplicateEntry, .duplicateDocument, .duplicateCue, .duplicatePlaylistNode],
		"edit remove": [.removeEntry, .removeDocument, .removeCue, .removePlaylistNode],
		"edit move": [.moveEntry, .moveEntryTo, .moveDocument, .moveCue, .movePlaylistNode],
		"edit set-text": [.setText, .setElementText, .setTemplateText], "edit set-text-delivery": [.setTextDelivery],
		"edit set-background": [.setBackground], "edit set-media": [.setMedia],
		"edit add-element": [.addTextElement, .addShape, .insertEntry], "edit add-action": [.addAction, .addMediaAction],
		"edit remove-action": [.removeEntry, .removeMediaAction], "edit add-template": [.addTemplate],
		"edit add-playlist-item": [.addPlaylistPresentation, .addPlaylistHeader, .addPlaylistPlaceholder, .addPlaylistCue],
		"edit set-playlist-item-hidden": [.setPlaylistItemHidden], "edit link-planning-center-item": [.linkPlanningCenterItem],
		"edit unlink-planning-center-item": [.unlinkPlanningCenterItem],
	]

	static func operations(node: NativeNode, step: NativeEditSchema.Step, choices: Set<NativeEditCommand>, owner: Owner, schema: ProtobufSchema) -> [NativeEditCommand] {
		guard let field = node.field, [Owner.shared, .client, .identity].contains(owner) else { return [] }
		var result = NativeEditPolicy.operations(for: node)
		if field.isRepeated {
			let entry = NativeNode(path: node.path + "/*", route: [], parent: node.path, owner: node.owner, field: field, message: node.message, oneof: nil, collection: false, index: field.nativeMapKey == nil ? 0 : nil, mapKey: field.nativeMapKey, value: nil, readOnly: node.readOnly)
			result += NativeEditPolicy.operations(for: entry)
		}
		if let index = field.oneof {
			let group = NativeNode(path: node.path, route: [], parent: node.parent, owner: node.owner, field: nil, message: nil, oneof: index, collection: false, index: nil, mapKey: nil, value: nil, readOnly: node.readOnly)
			result += NativeEditPolicy.operations(for: group)
		}
		var all = Set(result.compactMap(NativeEditCommand.init(rawValue:)))
		all.formUnion(specialized(node.owner, field: field))
		if all.contains(.copyEntry), let type = field.typeName, let descriptor = schema.messages[type],
		   descriptor.fields.contains(where: { $0.typeName == "rv.data.UUID" && ["uuid", "id"].contains($0.protoName) })
		{
			all.insert(.duplicateEntry)
		}
		if field.typeName == "rv.data.URL" || node.owner.hasPrefix("rv.data.URL") {
			if step.route.restriction != nil || node.readOnly != nil && node.owner != "rv.data.URL" {
				all.subtract([.linkResource, .setResourceUrl])
			}
			if node.field?.protoName == "template_document_file_path" {
				all.subtract([.linkResource, .setResourceUrl]); all.formUnion([.setTemplateLink, .clearTemplateLink])
			}
		}
		if let inherited = step.route.restriction {
			switch inherited {
			case "media identity and adoption": all.insert(.setMedia)
			case "use the owning resource field": all.formUnion([.linkResource, .setResourceUrl])
			case "use a library or document operation": all.formUnion([.moveLibrary, .moveDocument, .reorderDocument])
			case "use a playlist linking operation": all.formUnion([.setPlaylistPresentation, .setPlaylistItemArrangement])
			case "use a build or delivery operation": all.formUnion([.setBuild, .setTextDelivery])
			case "keyed identity": all.insert(.setKeyMapping)
			default: break
			}
		}
		return all.intersection(choices).sorted { $0.rawValue < $1.rawValue }
	}

	static func specialized(_ type: String, field: NativeNode.Field) -> [NativeEditCommand] {
		let name = field.protoName
		return switch (String(type.dropFirst("rv.data.".count)), name) {
		case ("Effect.Preset", "name"), ("Transition.Preset", "name"): [.moveDocument, .createPreset, .savePreset]
		case ("Transition.Preset", "transition"): [.setTransition, .createPreset, .savePreset, .reapplyPreset]
		case ("Effect.Preset", "effects"): [.setMediaEffects, .createPreset, .savePreset, .reapplyPreset]
		case ("Media.DrawingProperties", "effects"), ("Media.DrawingProperties", "selected_effect_preset_uuid"): [.setMediaEffects, .applyPreset, .unlinkPreset]
		case ("Transition", _), ("Transition.TextAnimation", _): [.setTransition, .applyPreset, .unlinkPreset]
		case (_, "transition") where field.typeName == "rv.data.Transition": [.setTransition, .applyPreset, .unlinkPreset]
		case ("Presentation", "cues"): [.addCue, .duplicateCue, .addSlide, .removeCue, .reflowSlide, .joinSlides]
		case ("Presentation", "cue_group_placements"): [.addCueGroup, .duplicateCueGroup, .moveCueGroup, .placeCue, .removeCueGroup, .splitCueGroup, .moveCue, .transferCue]
		case ("Presentation", "slide_show_duration"): [.setSlideShow]
		case ("Presentation", "timeline"), ("Presentation.Timeline", "cues_v2"): [.addTimelineCue, .addTimelineAction, .addTimelineMedia, .setTimelineEvent]
		case ("Presentation.Timeline", _): [.setTimeline]
		case ("Presentation.Timeline.Cue", _): [.addTimelineCue, .addTimelineAction, .addTimelineMedia, .setTimelineEvent]
		case ("Presentation", "name"): [.setPresentationName]
		case ("Presentation.CCLI", "song_title"): [.setCopyrightTitle, .setSongCredits]
		case ("Action.DocumentType", "selected_arrangement"): [.clearDocumentActionArrangement]
		case ("Slide", "draws_background_color"), ("Slide", "background_color"): [.setBackground]
		case ("Presentation", "content_destination"): [.setPresentationDestination]
		case ("Presentation", "ccli"), ("Presentation.CCLI", _): [.setSongCredits]
		case ("Presentation", "background"), ("Background", "color"), ("Background", "is_enabled"): [.setPresentationBackground]
		case ("Presentation", "notes"): [.setNotes]
		case ("Presentation", "selected_arrangement"): [.selectArrangement]
		case ("Presentation", "arrangements"): [.addArrangement, .removeArrangement, .duplicateArrangement]
		case ("Presentation.Arrangement", "group_identifiers_v2"): [.setArrangementGroups]
		case ("Presentation.Arrangement", "name"): [.renameArrangement]
		case ("Presentation.CueGroupPlacementNode", _): [.placeCue, .addCueGroup, .moveCueGroup]
		case ("Presentation.CueGroupPlacementNode.GroupNode", "name"): [.renameCueGroup]
		case ("Template.Document", "slides"): [.addTemplate, .templateFromSlide, .moveTemplate]
		case ("Template.Slide", "name"): [.renameTemplate]
		case ("TemplateIdentification", _): [.setTemplateLink, .clearTemplateLink]
		case ("Slide.Element", "data_links"), ("Slide.Element.DataLink", _): [.setDataLink, .removeDataLink]
		case ("Slide", "elements"): [.addTextElement, .addShape, .copyElements, .removeElements, .layerElements, .arrangeElements, .applyTemplate]
		case ("Slide", "size"), ("Slide", "guidelines"), ("PresentationSlide", "template_guidelines"): [.resizeSlide, .resizePresentation]
		case ("Slide", "element_build_order_v2"): [.setBuildOrder]
		case ("Slide.Element", "childBuilds"), ("Slide.Element", "reveal_from_index"), ("Slide.Element", "reveal_type"): [.setTextDelivery]
		case ("Slide.Element", "build_in"), ("Slide.Element", "build_out"), ("Slide.Element.Build", _), ("Slide.Element.ChildBuild", _): [.setBuild, .removeBuild, .setTextDelivery]
		case ("Graphics.Element", "bounds"): [.transformElements, .alignElements]
		case ("Graphics.Element", "flipMode"), ("Graphics.Element", "rotation"), ("Graphics.Element", "opacity"), ("Graphics.Element", "hidden"), ("Graphics.Element", "locked"), ("Graphics.Element", "aspect_ratio_locked"): [.setElementProperties]
		case ("Graphics.Element", "path"): [.setShape]
		case ("Graphics.Text", "rtf_data"): [.setElementText, .setText, .setTemplateText, .replaceTextRange, .formatText, .setTextAttribute]
		case ("PresentationSlide.Notes", "rtf_data"): [.setSlideNotes, .setActionNotes]
		case ("Cue", "actions"): [.addAction, .replaceAction, .addMediaAction, .removeMediaAction]
		case ("Cue", _) where name.hasPrefix("completion_"): [.setCueCompletion]
		case ("Action", _): [.addAction, .replaceAction, .addTimelineAction]
		case ("Action.MediaType", "markers"), ("Action.MediaType.PlaybackMarker", "time"), ("Action.MediaType.PlaybackMarker", "color"), ("Action.MediaType.PlaybackMarker", "name"): [.setPlaybackMarker, .removePlaybackMarker]
		case ("Media.DrawingProperties", _), ("Media.VideoProperties", _), ("Media.AudioProperties", _), ("Media.TransportProperties", _), ("Media.Audio.Channel", _), ("Media.Audio.Channel.Output", _): [.setMediaProperties]
		case ("Media", _), ("FileProperties", _): [.setMedia, .addMediaAction]
		case ("URL", _): [.linkResource, .setResourceUrl]
		case ("Library", _), ("LibraryTreeDocument", _), ("LibraryItem", _): [.addLibrary, .addLibraryFolder, .removeLibrary, .moveLibrary, .moveDocument, .reorderLibrary, .reorderDocument]
		case ("PlaylistDocument", "type"), ("PlaylistLocalDocument", "type"): []
		case ("PlaylistTemplate", "templates"), ("PlaylistTemplate.Template", "playlist_items"): [.savePlaylistTemplate]
		case ("PlaylistNode", "name"): [.renamePlaylistNode]
		case ("PlaylistNode.Item", "is_hidden"): [.setPlaylistItemHidden]
		case ("PlaylistNode.Playlist", "smart_directory"), ("Playlist.FolderDirectory", _): [.setPlaylistFolder, .clearPlaylistFolder]
		case ("PlaylistDocument", "playlists"), ("PlaylistDocument", "live_video_playlist_nodes"), ("PlaylistNode", "item"), ("PlaylistNode", "playlist"), ("PlaylistNode", "group"): [.addPlaylist, .addPlaylistGroup, .addPlaylistHeader, .addPlaylistPresentation, .addPlaylistCue, .duplicatePlaylistNode, .movePlaylistNode, .removePlaylistNode, .removePlaylistSubtree, .addPlaylistPlaceholder, .importPlaylist, .applyPlaylistTemplate, .convertPlaylist, .reconcilePlaylist]
		case ("PlaylistNodeLocal", "expanded"), ("PlaylistLocalDocument", "node_states"): [.setPlaylistExpanded]
		case ("PlaylistItem.Presentation", _): [.setPlaylistPresentation, .setPlaylistItemArrangement]
		case ("PlaylistItem.PlanningCenter", "linked_data"): [.linkPlaylistContent, .unlinkPlaylistContent, .linkPlanningCenterItem, .unlinkPlanningCenterItem, .applyPlanningCenterSequence, .reconcilePlaylist]
		case ("PlaylistItem.Placeholder", "linked_data"): [.linkPlaylistContent, .unlinkPlaylistContent]
		case ("KeyMappingDocument", _), ("KeyMapping", _): [.setKeyMapping, .removeKeyMapping]
		case ("HotKey", _): [.setHotKey]
		case ("Calendar", "events"), ("Calendar.Event", _): [.excludeOccurrence, .restoreOccurrence, .endRecurrence, .detachOccurrence]
		case ("CCLIDocument", _), ("CopyrightLayout", _): [.setCopyrightDisplay]
		case ("ProPresenterWorkspace", "masks"): [.addMask]
		case ("ProPresenterWorkspace", "audience_looks"): [.addLook]
		case ("ProAudienceLook", "screen_looks"), ("ProAudienceLook.ProScreenLook", _): [.setLookLayers]
		case ("ProPresenterLocalWorkspace", "stage_layout_mappings"): [.setStageLayout]
		case ("ProPresenterScreen", "rendering_enabled"): [.setScreenRendering]
		case ("ProPresenterScreen", "arrangement_single"), ("ProPresenterScreen", "arrangement_combined"), ("ProPresenterScreen", "arrangement_edge_blend"): [.arrangeScreen, .setScreenArrangement, .setOutputDisplay]
		case ("Stage.Document", "layouts"): [.addStageLayout]
		case ("PropDocument.PropCollection", "cues"): [.addProp]
		case ("Recording.SettingsDocument", "presets"), ("Recording.SettingsLocalDocument", "presets"): [.addRecordingPreset, .removeRecordingPreset, .duplicateRecordingPreset]
		case ("ProPresenterWorkspace", "audio_channel_count"): [.setAudioChannelCount]
		case ("ProPresenterWorkspace", "cloud_output_screens"): [.addScreen, .duplicateScreen, .renameScreen, .resizeScreen, .removeScreen]
		case ("CloudProPresenterScreen", "size"): [.resizeScreen, .arrangeScreen]
		case ("ProPresenterLocalWorkspace", "pro_screens"): [.bindScreen, .setScreenArrangement, .setOutputDisplay, .arrangeScreen]
		case ("ProPresenterWorkspace", "cloud_audio_inputs"), ("ProPresenterWorkspace", "cloud_video_inputs"): [.addInput, .moveInput, .duplicateInput, .removeInput, .renameInput]
		case ("ProPresenterLocalWorkspace", "audio_inputs"), ("ProPresenterLocalWorkspace", "video_inputs"): [.bindInput, .setVideoInput, .setAudioInputMode]
		case ("DigitalAudio.Bus", _): [.setAudioBus]
		case ("DigitalAudio.Device.Channel", _): [.setAudioChannel]
		case ("DigitalAudio.Device.Map", _): [.setAudioRouting, .setRecordingOutput]
		case ("DigitalAudio.Setup", _): [.setAudioOutput]
		case ("ProPresenterCommunications", _), ("CommunicationDeviceCloud", _): [.addDevice, .setDevice, .duplicateDevice, .removeDevice]
		case ("ProPresenterLocalCommunications", _), ("CommunicationDeviceLocal", _): [.bindDevice, .unbindDevice]
		case ("Recording.Preset", _), ("Recording.Stream", _): [.addRecordingPreset, .setRecordingPreset, .duplicateRecordingPreset, .selectRecordingPreset]
		case ("Recording.LocalStream", _): [.setRecordingOutput]
		case ("Message", _): [.addMessage, .setMessage, .duplicateMessage, .removeMessage]
		case ("LocalMessage", _): [.setMessageValues]
		default: extra(type, field: field)
		}
	}

	private static func extra(_ type: String, field: NativeNode.Field) -> [NativeEditCommand] {
		if type.hasPrefix("rv.data.Slide.Element.DataLink.") {
			return [.setDataLink]
		}
		if type.hasPrefix("rv.data.Media.") {
			return [.setMedia]
		}
		if type.hasPrefix("rv.data.CommunicationDevice.") {
			return [.bindDevice]
		}
		if type.hasPrefix("rv.data.TestPatternDocument") {
			return [.setTestPattern, .resetTestPattern]
		}
		if field.typeName == "rv.data.URL" {
			return [.linkResource, .setResourceUrl]
		}
		if field.typeName == "rv.data.Action" {
			return [.addAction, .replaceAction, .addTimelineAction]
		}
		return []
	}
}

extension NativeEditCommand {
	var verifiedSection: String? {
		// These workflows have local controls or continued native editing
		// trials. Keep entries without an observed control at implemented.
		switch self {
		case .setElementProperties, .arrangeElements: return evidence.section
		case .resizePresentation, .setPresentationBackground, .setPresentationDestination, .setSongCredits: return evidence.section
		case .setSlideShow, .setTimeline, .addTimelineCue, .setTimelineEvent, .addTimelineMedia: return evidence.section
		case .setMediaProperties, .setPlaybackMarker, .removePlaybackMarker: return evidence.section
		case .createPreset, .savePreset, .applyPreset, .unlinkPreset, .reapplyPreset, .setTransition, .setMediaEffects: return evidence.section
		case .setDataLink, .removeDataLink: return evidence.section
		case .setActionNotes, .setResourceUrl, .addLibraryFolder, .moveLibrary, .reorderLibrary, .removeLibrary, .reorderDocument,
		     .registerResource, .linkResource, .deduplicateResource, .removeResource, .restoreResource,
		     .removeBuild, .clearTemplateLink, .removePlaylistSubtree, .clearPlaylistFolder, .setPlaylistPresentation,
		     .convertPlaylist, .endRecurrence, .replaceEntry, .bindScreen, .setScreenArrangement,
		     .resetTestPattern, .bindInput, .setAudioOutput, .resetField, .moveEntry,
		     .renamePlaylistNode, .movePlaylistNode, .removePlaylistNode, .linkPlanningCenterItem, .unlinkPlanningCenterItem,
		     .setPlaylistItemArrangement, .setTemplateText, .setPresentationName, .setNotes, .setSlideNotes,
		     .moveCue, .transferCue, .splitCueGroup, .setArrangementGroups, .renameArrangement,
		     .selectArrangement, .duplicateArrangement, .removeArrangement, .clearDocumentActionArrangement, .removeMediaAction: return "studio-orbit-mixed-editing-trial"
		case .addLibrary, .createPresentation, .createTheme, .duplicateDocument, .moveDocument,
		     .removeDocument, .restoreDocument, .addCueGroup, .addCue, .addSlide,
		     .duplicateCue, .duplicateCueGroup, .placeCue, .moveCueGroup, .removeCue,
		     .removeCueGroup, .importDocument, .copyDocument, .addMediaAction, .setMedia,
		     .relocateResource, .addTextElement, .addShape, .setShape, .setElementText,
		     .setBackground, .resizeSlide, .transformElements, .alignElements, .layerElements,
		     .copyElements, .removeElements, .setTextDelivery, .setBuild, .setBuildOrder,
		     .formatText, .replaceTextRange, .setTextAttribute, .reflowSlide, .joinSlides,
		     .addTemplate, .templateFromSlide, .applyTemplate, .setTemplateLink, .addPlaylistCue,
		     .addPlaylistPlaceholder, .duplicatePlaylistNode, .setPlaylistFolder, .linkPlaylistContent, .unlinkPlaylistContent,
		     .savePlaylistTemplate, .applyPlaylistTemplate, .applyPlanningCenterSequence, .reconcilePlaylist, .importPlaylist,
		     .setKeyMapping, .removeKeyMapping, .setHotKey, .excludeOccurrence, .restoreOccurrence,
		     .detachOccurrence, .addAction, .replaceAction, .addTimelineAction, .setCueCompletion,
		     .copyEntry, .moveEntryTo, .restoreEntry, .addScreen, .duplicateScreen,
		     .renameScreen, .resizeScreen, .removeScreen, .setOutputDisplay, .setScreenRendering,
		     .setStageLayout, .addLook, .setLookLayers, .addStageLayout, .addMask,
		     .addProp, .setTestPattern, .arrangeScreen, .addMessage, .setMessage,
		     .duplicateMessage, .removeMessage, .setMessageValues, .addInput, .renameInput,
		     .duplicateInput, .removeInput, .moveInput, .setAudioInputMode, .setVideoInput,
		     .setCopyrightDisplay, .addRecordingPreset, .setRecordingPreset, .duplicateRecordingPreset, .removeRecordingPreset,
		     .selectRecordingPreset, .setRecordingOutput, .addDevice, .setDevice, .duplicateDevice,
		     .removeDevice, .bindDevice, .unbindDevice, .setAudioChannelCount, .setAudioBus,
		     .setAudioRouting, .setAudioChannel, .setField, .insertEntry, .removeEntry,
		     .duplicateEntry, .setPlaylistItemHidden, .addPlaylistGroup, .addPlaylist, .addPlaylistHeader,
		     .addPlaylistPresentation, .renameTemplate, .moveTemplate, .setCopyrightTitle, .setText,
		     .renameCueGroup, .addArrangement, .setPlaylistExpanded: return evidence.section
		}
	}
}

extension NativeEditingCoverage {
	static func acceptance(root: NativeEditSchema.Root, node: NativeNode) -> String? {
		guard let key = node.field?.protoName else { return nil }
		let type = String(node.owner.dropFirst("rv.data.".count))
		let section: String?
		switch (root.kind, type, key) {
		case ("Presentation", "Presentation", "content_destination"), ("Presentation", "Presentation", "background"), ("Presentation", "Presentation", "ccli"), ("Presentation", "Presentation", "music"), ("Presentation", "Presentation", "music_key"), ("Presentation", "Presentation.Music", _), ("Presentation", "MusicKeyScale", _), ("Presentation", "Background", "color"), ("Presentation", "Background", "is_enabled"), ("Presentation", "Presentation.CCLI", "artwork"), ("Presentation", "Presentation.CCLI", "song_number"), ("Presentation", "Presentation.CCLI", "display"), ("Presentation", "Presentation.CCLI", "artist_credits"), ("Presentation", "Presentation.CCLI", "album"), ("Presentation", "Presentation.CCLI", "copyright_year"), ("Presentation", "Slide", "size"), ("Presentation", "Slide", "guidelines"), ("Presentation", "PresentationSlide", "template_guidelines"), ("Presentation", "AlignmentGuide", "location"), ("Presentation", "AlignmentGuide", "orientation"), ("Presentation", "Slide.Element", "text_scroller"), ("Presentation", "Slide.Element.TextScroller", _), ("Presentation", "Graphics.Element", "rotation"), ("Presentation", "Graphics.Element", "opacity"), ("Presentation", "Graphics.Element", "locked"), ("Presentation", "Graphics.Element", "aspect_ratio_locked"), ("Presentation", "Graphics.Element", "flipMode"), ("Presentation", "Graphics.Element", "hidden"), ("Presentation", "Graphics.Fill", "gradient"), ("Presentation", "Graphics.Gradient", _), ("Presentation", "Graphics.Gradient.ColorStop", _), ("Presentation", "Graphics.Stroke", "style"), ("Presentation", "Graphics.Stroke", "width"), ("Presentation", "Graphics.Stroke", "enable"), ("Presentation", "Graphics.Text", "margins"), ("Presentation", "Graphics.EdgeInsets", _), ("Presentation", "Graphics.Text.Attributes.CustomAttribute", "chord"), ("Presentation", "Cue", "completion_target_uuid"), ("Presentation", "Cue", "completion_action_uuid"):
			section = "canvas-size-and-presentation-properties"
		case ("Presentation", "Presentation", "timeline"), ("Presentation", "Presentation", "slide_show_duration"), ("Presentation", "Presentation.Timeline", "duration"), ("Presentation", "Presentation.Timeline", "loop"), ("Presentation", "Presentation.Timeline", "timecode_enable"), ("Presentation", "Presentation.Timeline", "timecode_offset"), ("Presentation", "Presentation.Timeline", "cues_v2"), ("Presentation", "Presentation.Timeline.Cue", "trigger_time"), ("Presentation", "Presentation.Timeline.Cue", "name"), ("Presentation", "Presentation.Timeline.Cue", "action"), ("Presentation", "Presentation.Timeline.Cue", "cue_id"), ("Presentation", "Cue", "name"), ("Presentation", "Action.Label", "text"): section = "timeline-events-and-timecode"
		case ("PlaylistMedia", "Action.MediaType", _) where ["markers"].contains(key):
			section = "media-settings-and-playback-markers"
		case ("PlaylistMedia", "Action.MediaType.PlaybackMarker", _) where ["name", "color", "time", "actions"].contains(key):
			section = "media-settings-and-playback-markers"
		case ("PlaylistMedia", "Media.TransportProperties", _) where ["in_point", "out_point", "play_rate", "playback_behavior", "times_to_loop", "retrigger", "fade_in_duration", "fade_out_duration"].contains(key):
			section = "media-settings-and-playback-markers"
		case ("PlaylistMedia", "Media.VideoProperties", _) where ["soft_loop", "soft_loop_duration", "hardware_decoding", "end_behavior", "thumbnail_position"].contains(key):
			section = "media-settings-and-playback-markers"
		case ("PlaylistMedia", "Media.DrawingProperties", _) where ["flipped_vertically", "flipped_horizontally", "scale_alignment", "scale_behavior", "crop_enable", "crop_insets", "native_rotation", "custom_image_rotation", "custom_image_bounds", "custom_image_aspect_locked", "alpha_inverted"].contains(key):
			section = "media-settings-and-playback-markers"
		case ("PlaylistMedia", "Media.AudioProperties", _) where ["volume"].contains(key):
			section = "media-settings-and-playback-markers"
		case ("PlaylistMedia", "Graphics.EdgeInsets", _) where ["left", "right", "top", "bottom"].contains(key):
			section = "media-settings-and-playback-markers"
		case ("Effect", "Effect.Preset", "name"), ("Effect", "Effect.Preset", "effects"),
		     ("Transition", "Transition.Preset", "name"), ("Transition", "Transition.Preset", "transition"),
		     ("Transition", "Transition", "duration"), ("Transition", "Transition", "favorite_uuid"), ("Transition", "Transition", "effect"),
		     ("Presentation", "Presentation", "transition"), ("Presentation", "PresentationSlide", "transition"), ("Presentation", "Action.MediaType", "transition"),
		     ("Presentation", "Transition", "duration"), ("Presentation", "Transition", "effect"), ("Presentation", "Transition", "text_animation"),
		     ("Presentation", "Transition", "favorite_uuid"), ("Presentation", "Transition.TextAnimation", "duration"), ("Presentation", "Transition.TextAnimation", "effect"),
		     ("PlaylistMedia", "Media.DrawingProperties", "effects"), ("Presentation", "Media.DrawingProperties", "effects"),
		     ("PlaylistMedia", "Media.DrawingProperties", "selected_effect_preset_uuid"), ("Presentation", "Media.DrawingProperties", "selected_effect_preset_uuid"),
		     ("PlaylistMedia", "Effect", "enabled"), ("Effect", "Effect", "variables"), ("Effect", "Effect", "enabled"), ("Effect", "Effect", "render_id"):
			section = "effect-and-transition-documents"
		case ("Stage", "Slide.Element", "data_links"), ("Stage", "Slide.Element.DataLink.VisibilityLink", "conditions"), ("Stage", "Slide.Element.DataLink.VisibilityLink", "visibility_criterion"):
			section = "slide-data-links-and-visibility"
		case ("Stage", "Slide.Element.DataLink", _) where NativeDataLinkKind(rawValue: key) != nil:
			section = "slide-data-links-and-visibility"
		case ("Presentation", "Presentation", "notes"), ("Presentation", "Presentation", "name"), ("Presentation", "Presentation", "chord_chart"), ("Presentation", "PresentationSlide", "chord_chart"), ("Presentation", "PresentationSlide.Notes", "rtf_data"), ("Presentation", "Presentation", "selected_arrangement"), ("Presentation", "Presentation.Arrangement", "name"), ("Presentation", "Presentation.CCLI", "author"), ("Presentation", "Presentation.CCLI", "publisher"), ("Presentation", "Action.DocumentType", "selected_arrangement"), ("Workspace", "DigitalAudio.Setup", "disable_main_output_device"), ("Workspace", "VideoInput", "video_input_device"), ("Workspace", "ProPresenterScreen", "arrangement_single"), ("Workspace", "CloudProPresenterScreen", "size"), ("PlaylistLibrary", "PlaylistItem.Presentation", "arrangement"), ("PlaylistLibrary", "PlaylistItem.Presentation", "arrangement_name"), ("PlaylistLibrary", "PlaylistItem.Presentation", "document_path"), ("PlaylistLibrary", "PlaylistItem.PlanningCenter", "linked_data"), ("PlaylistTemplates", "PlaylistItem.Presentation", "arrangement"), ("PlaylistTemplates", "PlaylistItem.Presentation", "arrangement_name"), ("PlaylistTemplates", "PlaylistItem.Presentation", "document_path"), ("PlaylistTemplates", "PlaylistItem.Placeholder", "linked_data"), ("Groups", "Group", "name"), ("Groups", "Group", "color"), ("Groups", "GroupsDocument", "groups"):
			section = "studio-orbit-mixed-editing-trial"
		case ("Workspace", "ProPresenterWorkspace", "audio_channel_count"), ("Workspace", "DigitalAudio.Bus", "name"), ("Workspace", "DigitalAudio.Bus", "muted"), ("Workspace", "DigitalAudio.Device.Channel", "mute_enable"), ("Workspace", "DigitalAudio.Device.Channel", "audio_delay"), ("Workspace", "DigitalAudio.Device.Channel", "level"), ("Workspace", "DigitalAudio.Device.Map", "mapped_indices"), ("Workspace", "DigitalAudio.Device.Routing", "is_custom_map"):
			section = "audio-setup-and-route-ownership"
		case ("Workspace", "Recording.Preset", "name"), ("Workspace", "Recording.Stream.Encoder", "frameRate"), ("Workspace", "Recording.Stream.Encoder", "video_bitrate"), ("Workspace", "Recording.Stream.Encoder", "video_width"), ("Workspace", "Recording.Stream.Encoder", "video_height"), ("Workspace", "Recording.LocalStream", "audio_map"):
			section = "capture-settings"
		case ("CommunicationDevices", "CommunicationDeviceCloud", "behavior"), ("CommunicationDevices", "CommunicationDeviceCloud", "name"), ("CommunicationDevices", "CommunicationDeviceCloud", "device_type"), ("CommunicationDevices", "CommunicationDevice.TCPHardware", "port"), ("CommunicationDevices", "CommunicationDevice.TCPHardware", "name"), ("CommunicationDevices", "CommunicationDevice.TCPHardware", "mode"), ("CommunicationDevices", "CommunicationDeviceLocal", "auto_reconnect"):
			section = "disconnected-communication-devices"
		case ("Ccli", "CCLIDocument", "enable_ccli_display"), ("Ccli", "CCLIDocument", "display_type"), ("Ccli", "CopyrightLayout", "tokens_v2"), ("Workspace", "VideoInput", "user_description"), ("Workspace", "AudioInput", "user_description"), ("Workspace", "AudioInput.BehaviorMode.AutoOn", "linked_video_inputs"):
			section = "inputs-and-copyright-defaults"
		case ("Presentation", "Presentation", "cues"), ("Presentation", "Presentation", "arrangements"), ("Presentation", "Presentation", "cue_group_placements"), ("Presentation", "Presentation.Arrangement", "group_identifiers_v2"):
			section = "catalog-and-placement-transaction"
		case ("Presentation", "Presentation.CCLI", "song_title"), ("Timers", "Timer", "name"), ("Macros", "MacrosDocument.Macro", "actions"):
			section = "shared-and-client-transaction"
		case ("Presentation", "Cue", "actions"), ("Presentation", "Action", "isEnabled"), ("Presentation", "Action", "delay_time"), ("Presentation", "Cue", "completion_time"), ("Presentation", "Cue", "completion_target_type"), ("Presentation", "HotKey", "code"):
			section = "action-controls"
		case ("Presentation", "Graphics.Text", "rtf_data"), ("Presentation", "Slide", "elements"), ("Presentation", "Graphics.Element", "bounds"), ("Presentation", "Graphics.Element", "path"), ("Presentation", "Graphics.Element", "name"), ("Presentation", "Slide", "element_build_order_v2"), ("Presentation", "Slide.Element", "build_in"):
			section = "slides-typography-and-delivery"
		case ("Theme", "Template.Document", "slides"), ("Theme", "Graphics.Text", "rtf_data"), ("Theme", "Template.Slide", "name"):
			section = "template-application-linked-uses-and-reflow"
		case ("Messages", "Message", "message_text"), ("Messages", "Message", "tokens"), ("Messages", "Message", "name"), ("Messages", "LocalMessage", "token_values"):
			section = "message-definitions-values-and-actions"
		case ("Calendar", "Calendar", "events"), ("Calendar", "Calendar.Event", "recurrence_limit_date"), ("KeyMappings", "KeyMapping", "keyboard"), ("KeyMappings", "KeyMapping", "midi"):
			section = "second-calendar-and-shortcut-check"
		case ("Stage", "Stage.Layout", "name"), ("Workspace", "CloudProPresenterScreen", "name"), ("Workspace", "ProPresenterLocalWorkspace", "stage_layout_mappings"), ("Props", "PropDocument.PropCollection", "cues"):
			section = "output-screens-stage-assignments-and-reusable-canvases"
		case ("PlaylistLibrary", "PlaylistNodeLocal", "expanded"), ("PlaylistLibrary", "PlaylistNode", "name"), ("PlaylistLibrary", "PlaylistDocument", "playlists"), ("PlaylistAudio", "PlaylistDocument", "playlists"), ("PlaylistMedia", "PlaylistDocument", "live_video_playlist_nodes"), ("PlaylistTemplates", "PlaylistTemplate", "templates"):
			section = "playlist-trees-templates-and-client-expansion"
		default: section = nil
		}
		return section.map { notes + $0 }
	}

	static func capabilities(root: NativeEditSchema.Root, node: NativeNode, owner: Owner, operations: [NativeEditCommand], evidence: String?) -> Capabilities {
		if owner == .obsolete {
			return .init(inspect: .inapplicable, preserve: .inapplicable, edit: .inapplicable, render: .inapplicable, interchange: .untested)
		}
		let edit: Status
		switch owner {
		case .projection, .runtime, .provider, .migration, .identity, .discarded: edit = .inapplicable
		case .client, .shared:
			if operations.isEmpty {
				edit = node.readOnly == nil ? .untested : .blocked
			} else {
				edit = evidence == nil ? .implemented : .nativeVerified
			}
		default: edit = .inapplicable
		}
		let visual = node.owner.hasPrefix("rv.data.Graphics.") || node.owner.hasPrefix("rv.data.Slide") || node.owner.hasPrefix("rv.data.Media") || node.owner.hasPrefix("rv.data.Transition")
		let rendered = root.kind == "Presentation" && ["rv.data.Graphics.Text", "rv.data.Graphics.Element"].contains(node.owner) && ["bounds", "rtf_data", "path"].contains(node.field?.protoName ?? "")
		let exported = root.scope == .shared && ["Presentation", "Theme", "PlaylistLibrary", "PlaylistAudio", "PlaylistMedia"].contains(root.kind)
		return .init(inspect: .implemented, preserve: .implemented, edit: edit,
		             render: rendered ? .implemented : (visual ? .untested : .inapplicable),
		             interchange: exported ? .untested : .inapplicable)
	}
}
