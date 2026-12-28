import Foundation

/// Opens the app at login. It's the same file install.sh writes and uninstall.sh removes.
public struct LoginItem: Sendable {
    public static let appPath = "/Applications/UsageWidget.app"
    let file: URL

    public init(home: URL = URL(filePath: NSHomeDirectory())) {
        file = home.appending(path: "Library/LaunchAgents/local.usagewidget.plist")
    }

    public var isOn: Bool { FileManager.default.fileExists(atPath: file.path) }

    public func set(_ on: Bool) throws {
        guard on else {
            if isOn { try FileManager.default.removeItem(at: file) }
            return
        }
        let agent: [String: Any] = [
            "Label": "local.usagewidget",
            "ProgramArguments": ["/usr/bin/open", "-g", Self.appPath],
            "RunAtLoad": true,
        ]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0).write(to: file, options: .atomic)
    }
}
