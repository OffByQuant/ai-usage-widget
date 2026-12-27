import Foundation
import UsageCore

/// Which rows the owner wants. The hidden ones are stored, so rows added by an update start out visible.
enum Rows {
    private static let name = "hiddenRows"

    static func load() -> Set<SourceID> {
        let hidden = UserDefaults.standard.stringArray(forKey: name) ?? []
        return Set(SourceID.allCases.filter { !hidden.contains($0.rawValue) })
    }

    static func save(_ shown: Set<SourceID>) {
        UserDefaults.standard.set(SourceID.allCases.filter { !shown.contains($0) }.map(\.rawValue), forKey: name)
    }
}
