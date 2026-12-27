import SwiftUI
import UsageCore

struct UsageView: View {
    let snapshot: Snapshot?
    let now: Date
    var isExample = false

    var body: some View {
        if let snapshot {
            VStack(spacing: 0) {
                ForEach(snapshot.records, id: \.id) { r in
                    RowView(record: r, now: now).frame(maxHeight: .infinity)
                    Divider()
                }
                footer(snapshot).padding(.top, 6)
            }
        } else {
            VStack(spacing: 6) {
                Text("No readings yet").font(.headline)
                Text("Open Usage Widget from Applications to start checking.").font(.caption).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        }
    }

    private func footer(_ s: Snapshot) -> some View {
        HStack(spacing: 4) {
            if isExample {
                Text("Example numbers")
            } else if isStale(s, now: now) {
                Label("Stale: last checked \(s.completedAt, style: .relative) ago", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else {
                Text("Updated \(s.completedAt, style: .relative) ago")
            }
            Spacer()
            Link("Check now", destination: AppLink.checkNow.url).fontWeight(.semibold)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

struct RowView: View {
    let record: SourceRecord
    let now: Date

    var body: some View {
        let shown = display(record, now: now)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title(record.id, plan: record.lastGood?.plan)).font(.caption).fontWeight(.semibold)
                subtitle(shown).font(.caption2).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: 100, alignment: .leading)
            content(shown).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func subtitle(_ d: RowDisplay) -> some View {
        switch d {
        case .windows(let windows, _, let reset):
            if let asOf = windows.lazy.compactMap(\.dimmedAsOf).first {
                Text("\(asOf, style: .relative) ago")
            } else if let reset {
                Text("resets \(resetText(reset, now: now))")
            }
        case .credit(let c, let asOf):
            if let asOf { Text("\(asOf, style: .relative) ago") }
            else if let end = c.endsAt { Text("ends \(resetText(end, now: now))") }
        case .spend(_, let asOf):
            if let asOf { Text("\(asOf, style: .relative) ago") } else { Text("this month") }
        default: EmptyView()
        }
    }

    @ViewBuilder private func content(_ d: RowDisplay) -> some View {
        switch d {
        case .signIn where record.id == .openaiAPI: note("Key can't be used", link: "Fix")
        case .signIn: note("Signed out", link: record.id == .opencodeGo ? "Connect" : "Sign in")
        case .setUp where webPage(record.id) != nil: note("Usage is on the web", link: "Open")
        case .setUp: note("Needs an admin key", link: "Set up")
        case .noCredit: note("No credit reported", link: "Open")
        case .unavailable: note("Unavailable", link: "Details")
        case .credit(let c, let asOf):
            Meter(label: "\(moneyText(c.remaining, currency: "USD")) of \(moneyText(c.limit, currency: "USD")) left",
                  percent: (c.limit - c.remaining) / c.limit * 100, dimmed: asOf != nil, suffix: " used")
        case .spend(let s, let asOf):
            if let budget = s.budget, let percent = s.percent {
                Meter(label: "\(moneyText(s.used, currency: s.currency)) of \(moneyText(budget, currency: s.currency)) budget",
                      percent: percent, dimmed: asOf != nil)
            } else {
                Text("\(moneyText(s.used, currency: s.currency)) spent").font(.caption).fontWeight(.semibold)
                    .opacity(asOf == nil ? 1 : 0.45)
            }
        case .windows(let windows, let overflow, _):
            HStack(spacing: 8) {
                ForEach(Array(windows.enumerated()), id: \.offset) { _, w in cell(w) }
                if overflow > 0 { Text("+\(overflow)").font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }

    private func note(_ text: String, link: String) -> some View {
        HStack {
            Text(text).foregroundStyle(.secondary)
            Spacer()
            Link(link, destination: AppLink.open(record.id).url).fontWeight(.semibold)
        }
        .font(.caption)
        .lineLimit(1)
    }

    @ViewBuilder private func cell(_ w: WindowDisplay) -> some View {
        switch w {
        case .value(let x): Meter(label: x.label, percent: x.usedPercent ?? 0, dimmed: false)
        case .dimmed(let x, _): Meter(label: x.label, percent: x.usedPercent ?? 0, dimmed: true)
        case .needsRefresh(let label): WordCell(label: label, word: "Needs refresh")
        case .unavailable(let label): WordCell(label: label, word: "Unavailable")
        }
    }
}

private struct Meter: View {
    let label: String
    let percent: Double
    let dimmed: Bool
    var suffix = ""

    private var color: Color {
        switch level(percent) {
        case .normal: .green
        case .warning: .orange
        case .critical: .red
        }
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    Text(label)
                    Text(label).font(.system(size: 8))
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(percentText(percent) + suffix).fontWeight(.semibold).monospacedDigit().layoutPriority(1)
                    .foregroundStyle(level(percent) == .normal ? Color.primary : color)
            }
            .font(.caption2)
            .lineLimit(1)
            GeometryReader { g in
                Capsule().fill(.quaternary)
                Capsule().fill(color).frame(width: percent > 0 ? max(4, g.size.width * min(percent, 100) / 100) : 0)
            }
            .frame(height: 4)
        }
        .opacity(dimmed ? 0.45 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(percentText(percent)) used\(dimmed ? ", old reading" : "")")
    }
}

private struct WordCell: View {
    let label: String
    let word: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
            Text(word)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension WindowDisplay {
    var dimmedAsOf: Date? {
        if case .dimmed(_, let asOf) = self { asOf } else { nil }
    }
}
