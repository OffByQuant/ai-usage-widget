import Foundation
import Testing
@testable import UsageCore

private func sh(_ script: String, _ exchanges: [Exchange] = [], timeout: Duration = .seconds(10)) -> Command {
    Command(candidates: ["/bin/sh"], arguments: ["-c", script], exchanges: exchanges, timeout: timeout)
}

private func has(_ text: String) -> @Sendable (Data) -> Bool {
    { String(decoding: $0, as: UTF8.self).contains(text) }
}

private func text(_ d: Data) -> String { String(decoding: d, as: UTF8.self) }

@Suite struct ProcessRunnerTests {
    @Test func missingToolIsNotFound() async {
        let c = Command(candidates: ["/nope/a", "/nope/b"], arguments: [])
        guard case .notFound = await run(c) else { Issue.record("expected notFound"); return }
    }

    @Test func usesFirstExistingCandidate() async {
        let c = Command(candidates: ["/nope/a", "/bin/echo"], arguments: ["hi"])
        guard case .exited(0, let out, _) = await run(c) else { Issue.record("expected exit 0"); return }
        #expect(text(out) == "hi\n")
    }

    @Test func capturesExitAndOutput() async {
        guard case .exited(let code, let out, let err) = await run(sh("echo out; echo err >&2; exit 3")) else {
            Issue.record("expected exit"); return
        }
        #expect(code == 3)
        #expect(text(out) == "out\n")
        #expect(text(err) == "err\n")
    }

    @Test func stdinIsClosedWithoutExchanges() async {
        guard case .exited(0, let out, _) = await run(sh("cat; echo done")) else { Issue.record("expected exit"); return }
        #expect(text(out) == "done\n")
    }

    @Test func timeoutKillsChildren() async throws {
        let pidFile = FileManager.default.temporaryDirectory.appending(path: "uw-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        let result = await run(sh("sleep 61 & echo $! > '\(pidFile.path)'; wait", timeout: .seconds(1)))
        guard case .timeout = result else { Issue.record("expected timeout, got \(result)"); return }
        let pid = try #require(Int32(try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        try await Task.sleep(for: .milliseconds(200))
        #expect(kill(pid, 0) == -1)
    }

    @Test func stubbornProcessIsKilled() async {
        let start = ContinuousClock.now
        guard case .timeout = await run(sh("trap '' TERM; while :; do sleep 0.1; done", timeout: .seconds(1))) else {
            Issue.record("expected timeout"); return
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func leftoverChildDoesNotHang() async {
        let start = ContinuousClock.now
        guard case .exited(0, let out, _) = await run(sh("sleep 62 & echo hi")) else { Issue.record("expected exit"); return }
        #expect(text(out) == "hi\n")
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func oversizedOutputStops() async {
        let start = ContinuousClock.now
        guard case .tooLarge = await run(sh("yes")) else { Issue.record("expected tooLarge"); return }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func conversationReturnsReplies() async {
        let c = sh("read a; echo noise; echo \"got $a\"; read b; read c; echo \"got $c\"; sleep 63", [
            Exchange(line: "one", isReply: has("got one")),
            Exchange(line: "two", isReply: nil),
            Exchange(line: "three", isReply: has("got three")),
        ])
        guard case .replied(let r) = await run(c) else { Issue.record("expected replies"); return }
        #expect(r.map(text) == ["got one", "got three"])
    }

    @Test func earlyExitDuringConversation() async {
        guard case .exited(4, _, _) = await run(sh("exit 4", [Exchange(line: "x", isReply: has("never"))])) else {
            Issue.record("expected exit 4"); return
        }
    }

    @Test func environmentIsMinimal() async {
        setenv("ANTHROPIC_BASE_URL", "https://example.invalid", 1)
        defer { unsetenv("ANTHROPIC_BASE_URL") }
        var c = Command(candidates: ["/usr/bin/env"], arguments: [])
        c.extraEnvironment = ["EXTRA": "yes"]
        guard case .exited(0, let out, _) = await run(c) else { Issue.record("expected exit"); return }
        let names = Set(text(out).split(separator: "\n").map { String($0.prefix { $0 != "=" }) })
        #expect(names.isSubset(of: ["HOME", "USER", "LOGNAME", "TMPDIR", "SHELL", "TERM", "BROWSER", "NO_BROWSER", "PATH", "EXTRA"]))
        #expect(text(out).contains("EXTRA=yes"))
    }

    @Test func workingFolderIsPrivateAndRemoved() async {
        guard case .exited(0, let out, _) = await run(sh("pwd; stat -f %Lp .")) else { Issue.record("expected exit"); return }
        let lines = text(out).split(separator: "\n").map(String.init)
        #expect(lines[1] == "700")
        #expect(!FileManager.default.fileExists(atPath: lines[0]))
    }

    @Test func cannotOpenBrowser() async {
        guard case .exited(let code, _, let err) = await run(sh("/usr/bin/open -h")) else { Issue.record("expected exit"); return }
        #expect(code != 0)
        #expect(text(err).contains("Operation not permitted"))
    }

    /// Tools look in these folders when they start, which made macOS ask the owner for access on our behalf.
    @Test(arguments: ["Documents", "Desktop", "Downloads"]) func cannotReadPersonalFolders(_ name: String) async {
        guard case .exited(let code, _, let err) = await run(sh("ls ~/\(name)")) else { Issue.record("expected exit"); return }
        #expect(code != 0)
        #expect(text(err).contains("Operation not permitted"))
    }
}
