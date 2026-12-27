import AppKit
import UsageCore

/// Starts a vendor's own sign-in. Its output is thrown away, never read.
@MainActor final class SignIn: ObservableObject {
    @Published private(set) var active: SourceID?
    @Published private(set) var problem: String?
    var finished: () -> Void = {}
    private var process: Process?

    func start(_ id: SourceID) {
        problem = nil
        switch id {
        case .claude, .duet: login(.claude, tool: "claude", arguments: ["auth", "login"])
        case .openai: login(.openai, tool: "codex", arguments: ["login"])
        case .antigravity: openTerminal(tool: "agy")
        default: break
        }
    }

    func cancel() { process?.terminate() }

    private func find(_ tool: String) -> String? {
        let path = paths(tool).first { FileManager.default.isExecutableFile(atPath: $0) }
        if path == nil { problem = "The \(tool) command wasn't found on this Mac." }
        return path
    }

    private func login(_ id: SourceID, tool: String, arguments: [String]) {
        guard active == nil, let path = find(tool) else { return }
        let p = Process()
        p.executableURL = URL(filePath: path)
        p.arguments = arguments
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        let home = NSHomeDirectory()
        p.environment = ["HOME": home, "USER": NSUserName(), "LOGNAME": NSUserName(), "TMPDIR": NSTemporaryDirectory(),
                         "SHELL": "/bin/zsh", "TERM": "dumb",
                         "PATH": toolPath]
        p.standardInput = Pipe()  // Left open and unused: some tools stop if their input closes.
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] done in
            let ok = done.terminationStatus == 0
            Task { @MainActor in
                self?.active = nil
                self?.process = nil
                if !ok { self?.problem = "Sign-in didn't finish. You can try again." }
                self?.finished()
            }
        }
        do { try p.run() } catch { problem = "Sign-in couldn't start."; return }
        active = id
        process = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { if p.isRunning { p.terminate() } }
    }

    private func openTerminal(tool: String) {
        guard let path = find(tool) else { return }
        let file = FileManager.default.temporaryDirectory.appending(path: "Antigravity sign-in.command")
        try? FileManager.default.removeItem(at: file)
        let script = Data("#!/bin/sh\nexec '\(path)' login\n".utf8)
        guard FileManager.default.createFile(atPath: file.path, contents: script, attributes: [.posixPermissions: 0o700]),
              NSWorkspace.shared.open(file) else { problem = "Terminal couldn't be opened."; return }
    }
}
