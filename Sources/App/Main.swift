import AppKit
import Network
import SwiftUI
import UsageCore
import WidgetKit

@MainActor final class AppModel: ObservableObject {
    @Published var snapshot: Snapshot?
    @Published var highlighted: SourceID?
    @Published var checking = false
    @Published var message: String?
    @Published private(set) var rows = Rows.load()
    @Published private(set) var startsAtLogin = LoginItem().isOn
    let signIn = SignIn()
    let keyForm = KeyForm()
    private let runner: RoundRunner

    init() {
        let store = SnapshotStore.standard()
        let checks = Checks.live(openAIKey: AdminKey.load, openAIBudget: Budget.load, wanted: Rows.load)
        snapshot = store.load()
        runner = RoundRunner(check: { await checks.all() }, store: store, now: { Date() })
        signIn.finished = { [weak self] in self?.check(.launch) }
        keyForm.changed = { [weak self] in self?.check(.launch) }
    }

    func show(_ id: SourceID, _ on: Bool) {
        if on { rows.insert(id) } else { rows.remove(id) }
        Rows.save(rows)
        check(.launch)
    }

    func startAtLogin(_ on: Bool) {
        do { try LoginItem().set(on) } catch { message = "The login setting couldn't be changed." }
        startsAtLogin = LoginItem().isOn
    }

    func check(_ trigger: Trigger) {
        let first = !checking  // The runner decides what to do with a request made during a round.
        if first {
            checking = true
            message = nil
        }
        Task {
            if let new = await runner.request(trigger) {
                snapshot = new
                WidgetCenter.shared.reloadAllTimelines()
                if trigger != .retry, mayRecover(new) { retrySoon() }
            } else if first, trigger == .checkNow {
                message = "Already checked less than a minute ago."
            }
            if first { checking = false }
        }
    }

    private func retrySoon() {
        Task {
            try? await Task.sleep(for: .seconds(60))
            check(.retry)
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var window: NSWindow?
    private var timer: Timer?
    private let network = NWPathMonitor()

    func applicationDidFinishLaunching(_ note: Notification) {
        guard Bundle.main.bundlePath == LoginItem.appPath else { return askToMove() }
        NSApp.mainMenu = editMenu()
        welcome()
        model.check(.launch)
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [model] _ in
            MainActor.assumeIsolated { model.check(.hourly) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [model] _ in
            MainActor.assumeIsolated { model.check(.wake) }
        }
        // Waking often comes before Wi-Fi does. This only starts a round if one is due or the last one had failures.
        network.pathUpdateHandler = { [model] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in model.check(.wake) }
        }
        network.start(queue: .main)
    }

    /// Run from the disk image, the widget would vanish when the image is ejected.
    private func askToMove() {
        let alert = NSAlert()
        alert.messageText = "Move Usage Widget to Applications"
        alert.informativeText = "Drag it into your Applications folder, then open it from there."
        alert.addButton(withTitle: "Quit")
        NSApp.activate()
        alert.runModal()
        NSApp.terminate(nil)
    }

    /// The first time only: starts at login from now on, and shows the window, where that can be turned off.
    private func welcome() {
        guard !UserDefaults.standard.bool(forKey: "welcomed") else { return }
        UserDefaults.standard.set(true, forKey: "welcomed")
        model.startAtLogin(true)
        showWindow()
    }

    func application(_ app: NSApplication, open urls: [URL]) {
        for link in urls.compactMap(AppLink.init(url:)) {
            switch link {
            case .checkNow: model.check(.checkNow)
            case .open(let id):
                if let page = webPage(id) { NSWorkspace.shared.open(page); continue }
                model.highlighted = id
                showWindow()
            }
        }
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    /// An app without a menu bar still needs these for Command-V to work in the key field.
    private func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        main.addItem(NSMenuItem())
        let holder = NSMenuItem()
        holder.submenu = edit
        main.addItem(holder)
        return main
    }

    private func showWindow() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: MainWindow(model: model, signIn: model.signIn)))
            w.title = "Usage Widget"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

@main struct Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
