import Foundation
import Testing
@testable import UsageCore

@Suite struct LoginItemTests {
    private let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var item: LoginItem { LoginItem(home: home) }

    /// install.sh and uninstall.sh use this same file, so the app and the scripts can't set up two copies.
    @Test func usesTheSameFileAsTheScripts() {
        #expect(item.file.path == home.path + "/Library/LaunchAgents/local.usagewidget.plist")
    }

    @Test func turnsOnAndOff() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(!item.isOn)
        try item.set(true)  // The LaunchAgents folder doesn't exist yet on a new Mac.
        #expect(item.isOn)
        let saved = try PropertyListSerialization.propertyList(from: Data(contentsOf: item.file), format: nil) as? [String: Any]
        #expect(saved?["Label"] as? String == "local.usagewidget")
        #expect(saved?["ProgramArguments"] as? [String] == ["/usr/bin/open", "-g", "/Applications/UsageWidget.app"])
        #expect(saved?["RunAtLoad"] as? Bool == true)
        try item.set(false)
        #expect(!item.isOn)
        try item.set(false)  // Already off is not an error.
    }
}
