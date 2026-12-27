import Foundation

/// The only two things a link can do. Neither starts a sign-in, because web pages can open links too.
public enum AppLink: Equatable, Sendable {
    case checkNow
    case open(SourceID)

    public var url: URL {
        switch self {
        case .checkNow: URL(string: "usagewidget://check")!
        case .open(let id): URL(string: "usagewidget://open/\(id.rawValue)")!
        }
    }

    public init?(url: URL) {
        let all = [AppLink.checkNow] + SourceID.allCases.map(AppLink.open)
        guard let match = all.first(where: { $0.url.absoluteString == url.absoluteString }) else { return nil }
        self = match
    }
}

/// A source with no reading of its own, whose row opens the vendor's usage page in the browser instead of the app's window.
public func webPage(_ id: SourceID) -> URL? {
    id == .claudeAPI ? URL(string: "https://platform.claude.com/spending/api-usage")! : nil
}
