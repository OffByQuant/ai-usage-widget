import SwiftUI
import UsageCore

struct MainWindow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var signIn: SignIn

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let s = model.snapshot {
                ForEach(s.records, id: \.id) { r in
                    VStack(alignment: .leading, spacing: 8) {
                        SourceLine(record: r, signIn: signIn)
                        if r.id == .openaiAPI { OpenAIKeyForm(hasKey: r.latest != .notSetUp, form: model.keyForm) }
                    }
                        .padding(10)
                        .background(model.highlighted == r.id ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
                    Divider()
                }
            } else {
                Text("Checking for the first time…").padding()
            }
            RowPicker(model: model).padding(10)
            Toggle("Start at login", isOn: Binding(get: { model.startsAtLogin }, set: { model.startAtLogin($0) })).padding(.horizontal, 10)
            HStack {
                if let text = signIn.problem ?? model.message { Text(text).font(.callout).foregroundStyle(.secondary) }
                Spacer()
                if model.checking { ProgressView().controlSize(.small) }
                Button("Quit") { NSApp.terminate(nil) }.help("The widget stops updating until you open the app again.")
                Button("Check now") { model.check(.checkNow) }.disabled(model.checking)
            }
            .padding(.top, 12)
        }
        .padding()
        .frame(width: 480)
    }
}

private struct SourceLine: View {
    let record: SourceRecord
    @ObservedObject var signIn: SignIn

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title(record.id, plan: record.lastGood?.plan)).font(.headline)
                ForEach(details, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
            action
        }
    }

    private var details: [String] {
        switch record.id {
        case .claudeAPI:
            return ["Not tracked here. Your usage is in the Claude Console."]
        default: break
        }
        var lines: [String] = []
        switch record.latest {
        case .notSetUp: lines.append("Shows this month's spending. Needs an admin key, which can be limited to reading usage.")
        case .signedOut where record.id == .openaiAPI:
            lines.append("The saved key can't be used. It may have expired, lack permission to read usage, or need entering again because this app was rebuilt.")
        case .signedOut where record.id == .opencodeGo: lines.append("Connect OpenCode Go in OpenCode, then choose Check now.")
        case .signedOut: lines.append("Signed out.")
        case .noCredit: lines.append("No credit reported.")
        case .failed(let kind): lines.append("Last check failed. " + failureText(kind))
        case .ok: break
        }
        if case .signedOut = record.latest { return lines }
        for w in record.lastGood?.windows ?? [] {
            let used = w.usedPercent.map { "\(percentText($0)) used" } ?? "unavailable"
            let reset = w.resetsAt.map { ", resets \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
            lines.append("\(w.label): \(used)\(reset)")
        }
        if let c = record.lastGood?.credit {
            let end = c.endsAt.map { ", ends \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
            lines.append("\(moneyText(c.remaining, currency: "USD")) of \(moneyText(c.limit, currency: "USD")) left\(end)")
        }
        if let s = record.lastGood?.spend {
            let share = s.percent.map { ", \(percentText($0)) of your \(moneyText(s.budget!, currency: s.currency)) budget" } ?? ""
            lines.append("\(moneyText(s.used, currency: s.currency)) spent this month (UTC)\(share)")
        }
        if let e = record.lastGood?.extra {
            lines.append("Extra usage: \(moneyText(e.used, currency: e.currency)) of \(moneyText(e.limit, currency: e.currency))")
        }
        if let at = record.lastGoodAt { lines.append("Last good check: \(at.formatted(date: .abbreviated, time: .shortened))") }
        return lines
    }

    @ViewBuilder private var action: some View {
        switch (record.id, record.latest) {
        case (.claudeAPI, _): Link("Open usage page", destination: webPage(.claudeAPI)!)
        case (.duet, .noCredit), (.duet, .ok), (.duet, .failed):
            Link("Open usage page", destination: URL(string: "https://claude.ai/settings/usage")!)
        case (.claude, .signedOut), (.duet, .signedOut), (.openai, .signedOut), (.antigravity, .signedOut):
            if signIn.active == (record.id == .duet ? .claude : record.id) {
                Button("Cancel sign-in") { signIn.cancel() }
            } else {
                Button("Sign in") { signIn.start(record.id) }.disabled(signIn.active != nil)
            }
        default: EmptyView()
        }
    }
}

/// A hidden row is not checked at all. The last one can't be hidden, because the widget would be empty.
struct RowPicker: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Rows to show").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 4), alignment: .leading) {
                ForEach(SourceID.allCases, id: \.self) { id in
                    Toggle(title(id, plan: nil), isOn: Binding(get: { model.rows.contains(id) }, set: { model.show(id, $0) }))
                        .disabled(model.rows == [id])
                }
            }
            .font(.callout)
        }
    }
}

/// Where the owner types the OpenAI admin key and an optional budget.
private struct OpenAIKeyForm: View {
    let hasKey: Bool
    @ObservedObject var form: KeyForm

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SecureField(hasKey ? "New admin key (empty keeps the saved one)" : "Admin key (sk-admin-…)", text: $form.key)
                TextField("Budget $ (optional)", text: $form.budget).frame(width: 130)
            }
            HStack {
                Link("Admin keys page", destination: URL(string: "https://platform.openai.com/settings/organization/admin-keys")!)
                if let problem = form.problem { Text(problem).font(.callout).foregroundStyle(.red) }
                Spacer()
                if hasKey { Button("Remove key", action: form.remove) }
                Button("Save", action: form.save).disabled(form.key.isEmpty && !hasKey)
            }
        }
        .textFieldStyle(.roundedBorder)
    }
}
