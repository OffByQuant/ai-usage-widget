import Foundation

private typealias JSON = [String: Any]

private func object(_ data: Data) -> JSON? {
    (try? JSONSerialization.jsonObject(with: data)) as? JSON
}

/// A real JSON number. Strings and booleans don't count.
private func number(_ v: Any?) -> Double? {
    guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
    return n.doubleValue
}

/// Out-of-range values are treated as unreadable, never clamped into something believable.
private func percent(_ v: Double?) -> Double? {
    v.flatMap { (0...100).contains($0) ? $0 : nil }
}

private func isoDate(_ v: Any?) -> Date? {
    guard let s = v as? String else { return nil }
    let whole = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
    return ISO8601DateFormatter().date(from: whole)
}

private func unixDate(_ v: Any?) -> Date? {
    number(v).map { Date(timeIntervalSince1970: $0) }
}

/// Stands in for a limit that is there but can't be read. Leaving it out would make the row look healthier than it is.
private func unreadable(_ label: String = "limit") -> UsageWindow {
    UsageWindow(label: label, usedPercent: nil, resetsAt: nil)
}

private func result(_ r: Reading) -> CheckOutcome {
    r.windows.isEmpty ? .failed(.badReply) : .ok(r)
}

// MARK: - Claude

public func parseClaude(_ reply: Data) -> (claude: CheckOutcome, duet: CheckOutcome) {
    let bad = (claude: CheckOutcome.failed(.badReply), duet: CheckOutcome.failed(.badReply))
    guard let usage = (object(reply)?["response"] as? JSON)?["response"] as? JSON,
          let available = usage["rate_limits_available"] as? Bool else { return bad }
    if !available, !(usage["subscription_type"] is String) { return (.signedOut, .signedOut) }
    guard let limits = usage["rate_limits"] as? JSON else { return bad }
    let credit = duet(limits["maple_sundial"])
    guard let entries = limits["limits"] as? [Any] else { return (.failed(.badReply), credit) }

    var windows: [UsageWindow] = []
    let five = limits["five_hour"] as? JSON
    if let five {
        windows.append(UsageWindow(label: "5h", usedPercent: percent(number(five["utilization"])),
                                   resetsAt: isoDate(five["resets_at"])))
    }
    for entry in entries {
        guard let limit = entry as? JSON, let kind = limit["kind"] as? String else { windows.append(unreadable()); continue }
        let isSession = limit["group"] as? String == "session"
        if isSession, five != nil { continue }  // The same limit, already added above.
        let model = ((limit["scope"] as? JSON)?["model"] as? JSON)?["display_name"] as? String
        let label = isSession ? "5h" : model ?? (kind == "weekly_all" ? "weekly" : kind.replacingOccurrences(of: "_", with: " "))
        windows.append(UsageWindow(label: label, usedPercent: percent(number(limit["percent"])),
                                   resetsAt: isoDate(limit["resets_at"])))
    }
    let claude = result(Reading(plan: usage["subscription_type"] as? String, windows: windows,
                                extra: extraUsage(limits["spend"] as? JSON)))
    return (claude, credit)
}

private func extraUsage(_ spend: JSON?) -> ExtraUsage? {
    func amount(_ v: Any?) -> Double? {
        guard let m = v as? JSON, let minor = number(m["amount_minor"]), let exponent = number(m["exponent"]),
              (0...6).contains(exponent) else { return nil }
        return minor / pow(10, exponent)
    }
    guard let spend, spend["enabled"] as? Bool == true,
          let used = amount(spend["used"]), let limit = amount(spend["limit"]),
          let currency = (spend["limit"] as? JSON)?["currency"] as? String else { return nil }
    return ExtraUsage(used: used, limit: limit, currency: currency)
}

private func duet(_ block: Any?) -> CheckOutcome {
    if block == nil || block is NSNull { return .noCredit }
    guard let b = block as? JSON, let started = b["started"] as? Bool else { return .failed(.badReply) }
    guard started else { return .noCredit }
    guard let limit = number(b["limit_dollars"]), let remaining = number(b["remaining_dollars"]),
          limit > 0, (0...limit).contains(remaining) else { return .failed(.badReply) }
    return .ok(Reading(windows: [], credit: Credit(limit: limit, remaining: remaining, endsAt: isoDate(b["ends_at"]))))
}

// MARK: - Codex

public func parseCodex(_ reply: Data) -> CheckOutcome {
    guard let root = object(reply) else { return .failed(.badReply) }
    if let message = (root["error"] as? JSON)?["message"] as? String {
        return message.contains("authentication required") ? .signedOut : .failed(.badReply)
    }
    guard let r = root["result"] as? JSON, let main = r["rateLimits"] as? JSON else { return .failed(.badReply) }

    var windows = codexWindows(main, prefix: nil)
    let others = r["rateLimitsByLimitId"] as? JSON ?? [:]
    for id in others.keys.sorted() where id != main["limitId"] as? String {
        guard let limit = others[id] as? JSON else { continue }
        windows += codexWindows(limit, prefix: limit["limitName"] as? String ?? id)
    }
    return result(Reading(plan: main["planType"] as? String, windows: windows))
}

private func codexWindows(_ limit: JSON, prefix: String?) -> [UsageWindow] {
    ["primary", "secondary"].compactMap { key in
        guard let w = limit[key] as? JSON else { return nil }
        let name = switch number(w["windowDurationMins"]) {
        case 300: "5h"
        case 10080: "weekly"
        case let minutes? where (60...525_600).contains(minutes): "\(Int(minutes / 60))h"
        default: "limit"
        }
        return UsageWindow(label: prefix.map { "\($0) \(name)" } ?? name,
                           usedPercent: percent(number(w["usedPercent"])), resetsAt: unixDate(w["resetsAt"]))
    }
}

// MARK: - Antigravity

public func parseAntigravity(exit: Int32, stdout: Data, stderr: Data) -> CheckOutcome {
    if exit != 0 {
        return String(decoding: stderr, as: UTF8.self).contains("Please sign in") ? .signedOut : .failed(.crashed)
    }
    guard let data = (object(stdout)?["command"] as? JSON)?["data"] as? JSON,
          let groups = data["groups"] as? [JSON] else { return .failed(.badReply) }
    var windows: [UsageWindow] = []
    for group in groups {
        let prefix = groups.count > 1 ? (group["name"] as? String).map { "\($0) " } ?? "" : ""
        guard let buckets = group["buckets"] as? [JSON] else { windows.append(unreadable(prefix + "limit")); continue }
        for bucket in buckets {
            let name = bucket["window"] as? String ?? "limit"
            windows.append(UsageWindow(label: prefix + name,
                                       usedPercent: percent(number(bucket["remaining_fraction"]).map { (1 - $0) * 100 }),
                                       resetsAt: isoDate(bucket["reset_time"])))
        }
    }
    return result(Reading(windows: windows))
}

// MARK: - OpenCode Go

public func parseOpenCodeGo(status: Int, body: Data) -> CheckOutcome {
    if status == 401 || status == 403 { return .signedOut }
    guard status == 200 else { return .failed(.network) }
    guard let usage = object(body)?["usage"] as? JSON else { return .failed(.badReply) }
    let expected = [("rolling", "5h"), ("weekly", "wk"), ("monthly", "mo")]
    guard expected.contains(where: { usage[$0.0] is JSON }) else { return .failed(.badReply) }
    let windows = expected.map { key, label in
        guard let w = usage[key] as? JSON else { return unreadable(label) }
        return UsageWindow(label: label, usedPercent: percent(number(w["percent"])), resetsAt: isoDate(w["resetsAt"]))
    }
    return result(Reading(windows: windows))
}
