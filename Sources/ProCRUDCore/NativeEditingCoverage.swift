import Foundation

/// The rows describe the bundled Mac schema. A workspace can supply
/// additional gap observations, never evidence for a different build.
public struct NativeEditingCoverage: Encodable, Sendable {
	public enum Status: String, Encodable, Sendable, CaseIterable {
		case nativeVerified = "native-verified"
		case implemented, untested, blocked
		case inapplicable
	}

	public struct Capabilities: Encodable, Sendable {
		public let inspect: Status
		public let preserve: Status
		public let edit: Status
		public let render: Status
		public let interchange: Status
	}

	public enum Owner: String, Encodable, Sendable {
		case shared, client, identity, provider, projection, runtime, migration, obsolete, discarded, constant, inactive
	}

	public struct Trial: Encodable, Sendable {
		public let evidence: String
		public let fixtures: [String]
	}

	public struct Field: Encodable, Sendable {
		public let path: String
		public let message: String
		public let field: String
		public let number: Int
		public let type: String
		public let cases: [String: Int32]?
		public let oneof: String?
		public let storage: String
		public let optional: Bool
		public let owner: Owner
		public let restriction: String?
		public let relation: String?
		public let operations: [NativeEditCommand]
		public let status: Capabilities
		public let evidence: String?
		public let trial: String?
	}

	public struct Root: Encodable, Sendable {
		public let kind: String
		public let scope: NativeWorkspaceStream.Scope
		public let message: String
		public let fieldCount: Int
		public let byEditStatus: [String: Int]
		public let byOwner: [String: Int]
		public let operations: [NativeEditCommand]
		public let fields: [Field]?
	}

	public struct Operation: Encodable, Sendable {
		public let command: NativeEditCommand
		public let core: String
		public let test: String
		public let fixture: String?
		public let evidence: String?
		public let status: Status
		public let constraints: String
	}

	public struct External: Encodable, Sendable {
		public let command: String
		public let owner: String
		public let store: String
		public let core: String
		public let test: String
		public let operations: [String]
		public let evidence: String
	}

	public let supportedSeries = "22.x"
	public let targetVersion: NativeEditingTarget?
	public let referenceVersion = "22.2"
	public let referenceBuild = "369229837"
	public let platform = "macOS"
	public let schema: Int64
	public let store: NativeStoreLayout?
	public let storage = "sqlite-v1"
	public let loro = NativeWorkspaceSnapshot.loroBindingVersion
	public let modes = ["local", "cloud"]
	public let syncEvidence = "Internal/Research/Format/ProPresenter22CloudSync.md"
	public let operations: [Operation]
	public let roots: [Root]
	public let trials: [String: Trial]
	public let otherStores: [External]
	public let fileIntents: [String: [NativeEditCommand]]
	public let observedGaps: [NativeWorkspaceReferences.Gap]?
	public let storageMetadata = ["/root/value_array_migration_version": "Loro value-array migration", "/root/bundled_theme_rollout_sequence__version_<UInt32>": "Workspace bundled Theme rollout"]
	public let ownershipEvidence = NativeEditingCoverage.notes + "field-ownership-in-the-coverage-matrix"
	public let scopeNames = ["0": "shared", "1": "client"]
	public let prerequisites = "Resolve a registered local root, quit ProPresenter and preflight against the current revision. Inspect individual targets and references for instance-specific restrictions. ProPresenter handles Cloud delivery."
	public let evidenceScope = "Version and build identify the reference editor. The targetVersion filter selects fields available to the receiving editor. Operation evidence applies to the recorded workflow. Field evidence is specific to an owner and property. Fields use one path per declaring message and access policy. * selects an entry. Retained values can qualify preservation independently of editing. Match the trial key to trials for the reviewed fixtures. Native controls use a disposable local workspace for both modes."
	static let notes = "Internal/Research/Format/ProPresenter222Editing.md#"
	static let fixtures = "Fixtures/ProPresenter22/Native/Editing22.2/"

	public init(snapshot: NativeWorkspaceSnapshot? = nil, kind: String? = nil, scope: NativeWorkspaceStream.Scope? = nil, fields: Bool = false,
	            owner: String? = nil, command: NativeEditCommand? = nil, editStatus: Status? = nil, targetVersion: NativeEditingTarget? = nil) throws
	{
		self.targetVersion = targetVersion
		store = snapshot?.store
		schema = store?.version ?? NativeWorkspaceSnapshot.schemaVersion
		let schema = try ProtobufSchema.nativeWorkspace()
		let supported = NativeEditSchema.roots.filter { (kind == nil || kind == $0.kind) && (scope == nil || scope == $0.scope) }
		guard !supported.isEmpty else { throw NativeEditIssue(.invalidTarget, "No native root for the requested kind and scope.") }
		let controls = try NativeEditorControls(schema: schema)
		observedGaps = try snapshot.map { try NativeWorkspaceReferences.coverageGaps(in: $0, controls: controls) }
		let contracts = NativeEditCommand.allCases.map(\.contract)
		let index = try NativeFieldEvidence.index.get()
		var selectedTrials = Set<String>()
		var groups = [Root]()
		for root in supported {
			let names = contracts.filter { $0.scopesByKind[root.kind]?.contains(root.scope) == true }.map(\.op)
			if let command,!names.contains(command) {
				continue
			}
			var entries = [Field]()
			let choices = Set(names)
			for step in try NativeEditSchema.paths(root, targetVersion: targetVersion) {
				if let owner, step.route.type != owner, step.route.type != "rv.data." + owner {
					continue
				}
				let message = try schema.message(named: step.route.type)
				for field in message.fields where targetVersion?.supports(step.route.type, field.protoName) != false {
					let result = Self.entry(field, step: step, root: root, message: message, schema: schema, choices: choices, index: index, controls: controls)
					if let command,!result.operations.contains(command) {
						continue
					}
					if let editStatus, result.status.edit != editStatus {
						continue
					}
					if let trial = result.trial {
						selectedTrials.insert(trial)
					}
					entries.append(result)
				}
			}
			if owner != nil && entries.isEmpty {
				continue
			}
			groups.append(.init(kind: root.kind, scope: root.scope, message: root.message, fieldCount: entries.count,
			                    byEditStatus: Dictionary(grouping: entries, by: { $0.status.edit.rawValue }).mapValues(\.count),
			                    byOwner: Dictionary(grouping: entries, by: { $0.owner.rawValue }).mapValues(\.count),
			                    operations: names, fields: fields || owner != nil ? entries : nil))
		}
		if let owner, groups.isEmpty {
			throw NativeEditIssue(.invalidTarget, "No matching field in \(owner).")
		}
		roots = groups
		trials = index.trials.filter { selectedTrials.contains($0.key) }
		let available = Set(groups.flatMap(\.operations))
		operations = contracts.compactMap { contract in
			let op = contract.op
			guard available.contains(op), command == nil || command == op else { return nil }
			let reference = op.evidence
			let fixture = op.example.map { Self.fixtures + $0 }
			let proof = op.verifiedSection.map { Self.notes + $0 }
			return .init(command: op, core: "Sources/ProCRUDCore/" + reference.core, test: "Tests/ProCRUDCoreTests/" + reference.test,
			             fixture: fixture, evidence: proof, status: proof == nil ? .implemented : .nativeVerified, constraints: contract.constraints)
		}
		fileIntents = Self.intents
		otherStores = [
			.init(command: "workspace manage", owner: "local registration", store: "registry-v1.sqlite3", core: "NativeWorkspaceManagement.swift", test: "NativeWorkspaceManagementTests.swift", operations: NativeWorkspaceManagement.Command.allCases.map(\.rawValue), evidence: Self.notes + "new-and-duplicated-local-workspaces"),
			.init(command: "workspace device-mappings", owner: "current Mac user", store: "midiMapping-v2 and dmxBaseAddress", core: "NativeDeviceMappings.swift", test: "NativeDeviceMappingTests.swift", operations: NativeDeviceMappings.Command.allCases.map(\.rawValue), evidence: Self.notes + "mac-midi-and-dmx-maps"),
			.init(command: "workspace apply", owner: "managed files", store: "Media", core: "NativeFileTransaction.swift", test: "NativeFileTransactionTests.swift", operations: [NativeEditCommand.registerResource, .linkResource, .relocateResource, .deduplicateResource, .removeResource, .restoreResource].map(\.rawValue), evidence: Self.notes + "resource-adoption-and-relocation"),
		]
	}

	static func entry(_ field: NativeNode.Field, step: NativeEditSchema.Step, root: NativeEditSchema.Root, message: ProtobufSchema.MessageDescriptor, schema: ProtobufSchema, choices: Set<NativeEditCommand>, index: NativeFieldEvidence, controls: NativeEditorControls) -> Field {
		let policy = NativeEditSchema.restriction(step, field: field, in: message)
		let exception = policy == nil ? controls.exception(kind: root.kind, message: message.name, field: field.protoName) : nil
		let reason = policy ?? exception?.reason
		let path = NativeEditSchema.fieldPath(step, field: field, in: message)
		let node = NativeNode(path: path, route: [], parent: step.path, owner: message.name, field: field, message: field.isMessage ? field.typeName : nil, oneof: nil, collection: field.isRepeated, index: nil, mapKey: nil, value: nil, readOnly: reason)
		let key = field.protoName
		let owner: Owner
		switch reason {
		case "obsolete storage": owner = .obsolete
		case NativeEditPolicy.discardedGradient, NativeEditPolicy.discardedUDPInterface: owner = .discarded
		case NativeEditPolicy.fixedShadowStyle, NativeEditPolicy.builtInPatternName, NativeEditPolicy.fixedLibrary: owner = .constant
		case NativeEditPolicy.unusedPatternSelector, NativeEditPolicy.nestedLibraryOnly, NativeEditPolicy.catalogURL: owner = .inactive
		case NativeEditPolicy.provider: owner = .provider
		case "client playlist shell projection": owner = .projection
		case "connection state", "live Look state", NativeEditPolicy.testTone: owner = .runtime
		case "migration metadata": owner = .migration
		case "identity" where message.name == "rv.data.TemplateIdentification": owner = .shared
		case "identity", "keyed identity", "playlist kind": owner = .identity
		default: owner = exception?.owner ?? (root.scope == .client ? .client : .shared)
		}
		let storage: String
		if field.isExcludedFromNativeStorage {
			storage = "excluded by descriptor option 51301"
		} else if field.isNativeTree {
			storage = "tree"
		} else if let key = field.nativeMapKey {
			storage = "map keyed by " + key
		} else if field.isRepeated {
			storage = field.isAtomicList(in: schema) ? "atomic array" : "movable list"
		} else if !field.isMessage || field.typeName == "rv.data.UUID" {
			storage = "scalar"
		} else if field.typeName.flatMap({ schema.messages[$0] })?.isNativeAtomic == true {
			storage = "atomic message"
		} else {
			storage = "map"
		}
		let union = field.oneof.map { message.oneofNames[$0] }
		let actions = Self.operations(node: node, step: step, choices: choices, owner: owner, schema: schema)
		let relation = NativeWorkspaceReferences.relation(node)
		let observation = index.observations[root.evidenceKey]?[path]
		let evidence: String?
		switch owner {
		case .shared, .client: evidence = observation.flatMap { $0.edited ? index.trials[$0.trial]?.evidence : nil }
		case .constant where reason == NativeEditPolicy.builtInPatternName, .inactive where reason == NativeEditPolicy.unusedPatternSelector:
			evidence = Self.notes + "test-pattern-scopes"
		case .constant where reason == NativeEditPolicy.fixedLibrary, .inactive:
			evidence = Self.notes + (exception?.section ?? "catalog-links-after-a-native-rename")
		case .runtime where reason == NativeEditPolicy.testTone: evidence = Self.notes + "input-sources-and-disabled-main"
		case .discarded: evidence = Self.notes + (reason == NativeEditPolicy.discardedUDPInterface ? "audio-devices-and-local-interfaces" : "canvas-size-and-presentation-properties")
		default: evidence = Self.notes + (exception?.section ?? "field-ownership-in-the-coverage-matrix")
		}
		let status = Self.capabilities(root: root, node: node, owner: owner, operations: actions, evidence: evidence, retained: observation != nil)
		return .init(path: path, message: message.name, field: key, number: field.number, type: field.typeName ?? String(describing: field.type),
		             cases: field.typeName.flatMap { schema.enums[$0] }, oneof: union, storage: storage, optional: field.isNativeOptional,
		             owner: owner, restriction: reason, relation: relation, operations: actions, status: status, evidence: evidence, trial: observation?.trial)
	}
}
