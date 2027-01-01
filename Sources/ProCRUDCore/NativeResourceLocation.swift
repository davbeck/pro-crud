import Foundation

/// One complete native URL. Unlike file adoption this can describe a
/// disconnected volume or a remote feed without opening the resource.
enum NativeResourceLocation {
	typealias Value = NativeWorkspaceValue
	static func parse(_ input: NativeEditValue, path: String) throws -> Value {
		guard input != .null else { return .null }
		let issue = NativeSemanticError.invalidValue(path: path, expected: "one absolute_string, relative_path, local or external resource location")
		guard case var .object(fields) = input else { throw issue }
		let keys = fields.keys.filter { $0 != "platform" }
		guard keys.count == 1, let kind = keys.first else { throw issue }
		let platform: Int64
		if case let .object(external) = fields["external"], external["win32"] != nil {
			platform = 2
		} else {
			platform = 1
		}
		if fields["platform"] == nil {
			fields["platform"] = .integer(platform)
		}
		let builder = try NativeValueBuilder(schema: .nativeWorkspace())
		var url = try builder.message(.object(fields), type: "rv.data.URL", path: path).object(at: path)
		func relative(_ value: Value?) throws {
			guard case let .string(raw) = value, !raw.isEmpty, !raw.hasPrefix("/"), !raw.contains("\0"),
			      !raw.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..")
			else {
				throw NativeSemanticError.invalidValue(path: path, expected: "a nonempty relative path without parent traversal")
			}
			if kind != "external", raw.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." }) {
				throw NativeSemanticError.invalidValue(path: path, expected: "a relative path without empty or dot components")
			}
		}
		switch kind {
		case "absolute_string", "relative_path":
			url["RelativeFilePath"] = .null
			let content = try url.required("Storage", at: path).tagged(at: path).value
			if kind == "absolute_string" {
				guard case let .string(raw) = content, let address = URL(string: raw, encodingInvalidCharacters: false), address.scheme != nil else { throw issue }
			} else {
				try relative(content)
			}
		case "local", "external":
			url["Storage"] = .null
			let location = try url.required("RelativeFilePath", at: path).tagged(at: path).value.object(at: path)
			try relative(location["path"])
			if kind == "local" {
				guard case let .integer(root) = location["root"], root != 0 else { throw NativeSemanticError.invalidValue(path: path, expected: "a known local root") }
			} else {
				guard let volume = location[platform == 1 ? "macos" : "win32"], location[platform == 1 ? "win32" : "macos"] == nil,
				      url["platform"] == .integer(platform) else { throw NativeSemanticError.invalidValue(path: path, expected: "one external volume for the selected platform") }
				let properties = try volume.object(at: path)
				guard ["volume_name", "drive_letter"].contains(where: {
					key in if case let .string(text) = properties[key] {
						return !text.isEmpty
					}; return false
				})
				else {
					throw NativeSemanticError.invalidValue(path: path, expected: "a volume name or drive letter")
				}
			}
		default: throw issue
		}
		return .map(url)
	}
}

extension NativeObjectEditor {
	func linkResource(_ value: Value, at path: String) throws {
		let node = try resolve(path, as: "rv.data.URL")
		guard let field = node.field, !node.collection, field.protoName != "template_document_file_path",
		      value.catalogResource(kind: identity.kind) == nil, node.value?.catalogResource(kind: identity.kind) == nil
		else {
			throw NativeSemanticError.invalidValue(path: path, expected: "a non-catalog resource field")
		}
		try assign(value == .null && !field.isNativeOptional ? NativeContentFactory.url() : value, to: node)
	}
}
