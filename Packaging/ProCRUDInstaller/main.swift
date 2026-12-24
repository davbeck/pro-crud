import AppKit

if let package = Bundle.main.url(forResource: "pro-crud", withExtension: "pkg") {
	NSWorkspace.shared.open(package)
}
