import Foundation
import Security
import SwiftUI
import UsageCore

/// Keeps the OpenAI admin key in the login Keychain. Only the build that saved it can read it, or one signed with the same certificate.
enum AdminKey {
    private static let service = "local.usagewidget", account = "openai-admin"
    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    /// Checks run unattended, so macOS is told to refuse rather than show a password prompt.
    static func load() -> StoredKey {
        SecKeychainSetUserInteractionAllowed(false)
        var out: CFTypeRef?
        switch SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out) {
        case errSecItemNotFound: return .missing
        case errSecSuccess:
            guard let data = out as? Data, let key = cleanAdminKey(String(decoding: data, as: UTF8.self)) else { return .unreadable }
            return .found(key)
        default: return .unreadable
        }
    }

    static func save(_ key: String) -> Bool {
        remove()
        let new = item.merging([kSecValueData: Data(key.utf8), kSecAttrLabel: "Usage Widget: OpenAI admin key"]) { $1 }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }

    /// Uses Apple's tool, because a rebuilt app isn't allowed to delete what an earlier build saved.
    static func remove() {
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/security")
        p.arguments = ["delete-generic-password", "-s", service, "-a", account]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        p.waitUntilExit()
    }
}

/// The monthly budget, which is only used to work out a percentage.
enum Budget {
    private static let name = "openAIMonthlyBudget"
    static func load() -> Double? { UserDefaults.standard.object(forKey: name) as? Double }
    static func save(_ amount: Double?) { UserDefaults.standard.set(amount, forKey: name) }
}

/// What is typed in the key form. The key is cleared as soon as the Keychain has it.
@MainActor final class KeyForm: ObservableObject {
    @Published var key = ""
    @Published var budget = Budget.load().map { String(format: "%.12g", $0) } ?? ""
    @Published private(set) var problem: String?
    var changed: () -> Void = {}

    func save() {
        guard let amount = parseBudget(budget) else { problem = "Enter the budget in dollars."; return }
        if !key.isEmpty {
            guard let clean = cleanAdminKey(key) else { problem = "Admin keys start with sk-admin-."; return }
            guard AdminKey.save(clean) else { problem = "The Keychain didn't save it."; return }
            key = ""
        }
        Budget.save(amount)
        problem = nil
        changed()
    }

    func remove() {
        AdminKey.remove()
        key = ""
        problem = nil
        changed()
    }
}
