import Foundation
import Testing
@testable import UsageCore

@Suite struct LinksTests {
    @Test func linksRoundTrip() {
        #expect(AppLink.checkNow.url.absoluteString == "usagewidget://check")
        for link in [AppLink.checkNow] + SourceID.allCases.map(AppLink.open) {
            #expect(AppLink(url: link.url) == link)
        }
    }

    /// Web pages can open these links, so anything unexpected is ignored.
    @Test(arguments: [
        "usagewidget://signin/claude", "usagewidget://open", "usagewidget://open/nobody", "usagewidget://open/claude/x",
        "usagewidget://check/x", "usagewidget://check?x=1", "usagewidget://open/claude?go=1", "usagewidget://check#x",
        "https://check", "usagewidget:check",
    ]) func rejectsAnythingElse(_ raw: String) {
        #expect(AppLink(url: URL(string: raw)!) == nil)
    }

    /// The Claude API row has no reading of its own; it opens one fixed page. Every other row opens the app's window.
    @Test func onlyClaudeAPIOpensAWebPage() {
        #expect(SourceID.allCases.filter { webPage($0) != nil } == [.claudeAPI])
        #expect(webPage(.claudeAPI)?.absoluteString == "https://platform.claude.com/spending/api-usage")
    }
}
