import SwiftUI
import UsageCore
import WidgetKit

struct UsageEntry: TimelineEntry {
    let date: Date
    let snapshot: Snapshot?
    var isExample = false
}

struct UsageProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry {
        UsageEntry(date: .now, snapshot: exampleSnapshot(at: .now), isExample: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        let real = SnapshotStore.standard().load()
        completion(real == nil && context.isPreview ? placeholder(in: context) : UsageEntry(date: .now, snapshot: real))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        let now = Date()
        let snapshot = SnapshotStore.standard().load()
        let dates = snapshot.map { timelineDates($0, now: now) } ?? [now]
        completion(Timeline(entries: dates.map { UsageEntry(date: $0, snapshot: snapshot) }, policy: .after(now + 3600)))
    }
}

func exampleSnapshot(at now: Date) -> Snapshot {
    func record(_ id: SourceID, _ windows: [(String, Double)]) -> SourceRecord {
        let r = Reading(windows: windows.map { UsageWindow(label: $0.0, usedPercent: $0.1, resetsAt: now + 90_000) })
        return SourceRecord(id: id, latest: .ok(r), checkedAt: now, lastGood: r, lastGoodAt: now)
    }
    func empty(_ id: SourceID, _ o: CheckOutcome) -> SourceRecord {
        SourceRecord(id: id, latest: o, checkedAt: now, lastGood: nil, lastGoodAt: nil)
    }
    return Snapshot(completedAt: now, records: [
        record(.claude, [("weekly", 30), ("Fable", 10)]), empty(.duet, .noCredit), record(.openai, [("weekly", 50)]),
        record(.antigravity, [("weekly", 20), ("5h", 80)]), record(.opencodeGo, [("5h", 10), ("wk", 40), ("mo", 60)]),
        empty(.claudeAPI, .notSetUp), empty(.openaiAPI, .notSetUp),
    ])
}

@main struct UsageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "usage", provider: UsageProvider()) { entry in
            UsageView(snapshot: entry.snapshot, now: entry.date, isExample: entry.isExample)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("AI Usage")
        .description("How much of your AI plans you have used.")
        .supportedFamilies([.systemLarge])
    }
}
