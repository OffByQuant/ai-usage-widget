import Foundation
import SQLite3

public typealias Fetch = @Sendable (URLRequest) async throws -> (status: Int, body: Data)

struct DatabaseUnreadable: Error {}
struct ReplyTooLarge: Error {}

/// Reads the one active OpenCode Go key. Other providers' rows are never selected.
func activeOpenCodeGoKey(database: URL) throws -> String? {
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw DatabaseUnreadable() }
    sqlite3_busy_timeout(db, 2000)
    var query: OpaquePointer?
    defer { sqlite3_finalize(query) }
    let sql = "SELECT value FROM credential WHERE integration_id = 'opencode-go' AND active = 1"
    guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { throw DatabaseUnreadable() }
    switch sqlite3_step(query) {
    case SQLITE_DONE: return nil
    case SQLITE_ROW: break
    default: throw DatabaseUnreadable()
    }
    guard let text = sqlite3_column_text(query, 0),
          let value = try? JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as? [String: Any]
    else { return nil }
    return value["key"] as? String
}

func openCodeGoRequest(key: String) -> URLRequest {
    var r = URLRequest(url: URL(string: "https://opencode.ai/inference/go/v1/usage")!)
    r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    r.setValue("application/json", forHTTPHeaderField: "Accept")
    r.setValue("ai-usage-widget/1", forHTTPHeaderField: "User-Agent")
    return r
}

/// A redirect could carry the key to another host, so none is followed.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

public func liveFetch() -> Fetch {
    { request in
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 30
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        var body = Data()
        for try await byte in bytes {
            body.append(byte)
            if body.count > 1 << 20 { throw ReplyTooLarge() }
        }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, body)
    }
}
