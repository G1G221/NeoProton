import AppKit
import SwiftUI

@MainActor var updateRunning = false

@MainActor
final class Model: ObservableObject {
    @Published var state: SteamPatcher.State = SteamPatcher.state
    @Published var busy = false
    @Published var message = ""
    @Published var reports = Reports.choice { didSet { Reports.choice = reports } }
    @Published var automatic = Updates.automatic { didSet { Updates.automatic = automatic } }
    @Published var updateText = ""
    @Published var updating = false
    @Published var steamPart = Updates.steamPartWaiting
    @Published var askReports = Reports.canSend && Reports.choice == .ask
    /// The one quiet request, decided once when the app opens; see Support.
    /// Not together with the question about problem reports: one question at a time.
    @Published var askSupport: Bool = {
        let ask = Support.shouldAsk() && !(Reports.canSend && Reports.choice == .ask); if ask { Support.asked() }; return ask
    }()
    #if NEOTEST
    @Published var supportPanel = ProcessInfo.processInfo.environment["NEOPROTON_SUPPORT_OPEN"] != nil     // for a picture of it
    #else
    @Published var supportPanel = false
    #endif
    @Published var goal = Support.goal
    func openSupportPage() { if let u = URL(string: Support.page) { NSWorkspace.shared.open(u) } }

    /// What to finish once the user allows NeoProton to change Steam. Kept on disk, because macOS may restart the
    /// app when that switch is turned on; forgotten after an hour.
    enum Pending: String { case install, uninstall }
    @Published var pending: Pending? = {
        let d = UserDefaults.standard
        guard Date().timeIntervalSince1970 - d.double(forKey: "pendingSince") < 3600 else { return nil }
        return Pending(rawValue: d.string(forKey: "pending") ?? "")
    }() {
        didSet {
            UserDefaults.standard.set(pending?.rawValue, forKey: "pending")
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "pendingSince")
        }
    }
    private var lastTry = Date.distantPast

    func refresh() { state = SteamPatcher.state; steamPart = Updates.steamPartWaiting; goal = Support.goal }

    /// Checks, downloads and installs in the background; the window stays usable.
    func update(now: Bool) {
        guard !updating, !busy, state != .notInstalled, state != .steamMissing else { return }
        Updates.noteApp(Bundle.main.bundleURL)
        updating = true; updateRunning = true; if now { updateText = "Checking for updates…" }
        Task.detached {
            Reports.sendWaiting()
            var text = "", reopen = false
            let mine = Updates.build(of: Bundle.main.bundleURL)
            do {
                switch try Updates.run(now: now, progress: { t in Task { @MainActor in self.updateText = t } }) {
                case .current: text = now ? "NeoProton is up to date." : ""
                case .waiting(let t): text = t
                case .installed(let v): text = "Updated to NeoProton \(v)."
                case .off: break
                }
                reopen = Updates.build(of: Bundle.main.bundleURL) > mine      // the app itself was replaced
            } catch { text = now ? "The update did not work: \(error)" : ""; Log.write("update: \(error)") }
            let (t, r) = (text, reopen)
            await MainActor.run {
                self.updating = false; updateRunning = false; self.updateText = t; self.refresh()
                if r { self.reopen() }
                else if NSApp.windows.allSatisfy({ !$0.isVisible }) { NSApp.terminate(nil) }    // the window was closed meanwhile
            }
        }
    }
    private func reopen() {
        let c = NSWorkspace.OpenConfiguration(); c.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { app, _ in
            if app != nil { Task { @MainActor in NSApp.terminate(nil) } }
        }
    }

    /// Called when the window opens and whenever the user comes back to it from System Settings.
    func resume() {
        refresh()
        guard let p = pending, !busy, !updating, Date().timeIntervalSince(lastTry) > 1 else { return }
        p == .install ? install() : uninstall()
    }

    static let settingsPage = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AppBundles")!
    func openSettings() { NSWorkspace.shared.open(Self.settingsPage) }
    func openSteam() { NSWorkspace.shared.open(Paths.steamApp) }

    func install() {
        guard !updating else { message = "An update is being installed. Try again in a moment."; return }
        guard let payload = Installer.bundledPayload else { message = "The app is missing NeoProton's files."; return }
        run(.install, "Installing…") {
            try SteamPatcher.checkAccess()
            let installer = Installer(payload: payload)
            try installer.installRuntime()
            guard SteamPatcher.quitSteam() else { throw SteamPatcher.Failure.steamRunning }
            try SteamPatcher.install(module: installer.module)
            return "Done. Open Steam and choose NeoProton in a game's Properties → Compatibility."
        }
    }

    func uninstall() {
        guard !updating else { message = "An update is being installed. Try again in a moment."; return }
        run(.uninstall, "Removing from Steam…") {
            try SteamPatcher.checkAccess()
            guard SteamPatcher.quitSteam() else { throw SteamPatcher.Failure.steamRunning }
            try SteamPatcher.uninstall()
            return "NeoProton was removed from Steam. Games and saves are untouched."
        }
    }

    private func run(_ what: Pending, _ title: String, _ work: @escaping @Sendable () throws -> String) {
        busy = true; message = title; lastTry = Date()
        Task.detached {
            var text = "", blocked = false
            do { text = try work() }
            catch SteamPatcher.Failure.needsPermission { blocked = true }
            catch { text = "It did not work: \(error)"; Reports.problem(kind: what.rawValue, text: "\(error)") }
            let (t, b) = (text, blocked)
            await MainActor.run {
                self.busy = false; self.message = t; self.lastTry = Date()
                self.pending = b ? what : nil
                self.refresh()
            }
        }
    }
}

struct MainView: View {
    @StateObject var model = Model()

    var statusText: String {
        switch model.state {
        case .steamMissing: return "Steam is not in Applications. Install Steam first."
        case .notInstalled: return "NeoProton is not in Steam yet."
        case .installed: return "NeoProton is in Steam."
        case .moduleMissing: return "The installation is damaged: press Install again."
        case .foreign(let p): return "Steam has another module (\(URL(filePath: p).lastPathComponent)). Install replaces it with NeoProton."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("NeoProton").font(.largeTitle.bold())
            Text("Windows games in Steam for Mac").foregroundStyle(.secondary)
            Divider()
            Text(statusText).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(model.state == .installed ? "Reinstall" : "Install") { model.install() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.busy || model.updating || model.state == .steamMissing)
                Button("Remove from Steam") { model.uninstall() }
                    .disabled(model.busy || model.updating || model.state != .installed)
                if model.busy { ProgressView().controlSize(.small) }
            }
            if model.pending != nil && !model.busy {
                VStack(alignment: .leading, spacing: 8) {
                    Text("One switch left").font(.headline)
                    Text("macOS asks you before one app may change another, and NeoProton adds itself to Steam.\n1. Click the button below.\n2. Turn on NeoProton in the list. If macOS offers to reopen NeoProton, agree.\n3. Come back to this window. The rest happens by itself.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Button("Open System Settings") { model.openSettings() }.buttonStyle(.borderedProminent)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            }
            if model.steamPart && !model.busy && !model.updating && model.pending == nil {
                Text("The last update also changes the part inside Steam. Steam closes for a moment.").font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("Finish update") { model.install() }.buttonStyle(.borderedProminent)
            }
            if model.state == .installed && !model.busy && model.pending == nil {
                Button("Open Steam") { model.openSteam() }
            }
            if !model.message.isEmpty {
                Text(model.message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.askSupport && !model.busy && model.pending == nil && model.state == .installed {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Glad it works. NeoProton is free and made by one person. If you like it, a coffee helps keep it going.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Support") { model.askSupport = false; model.supportPanel = true }
                        Button("Maybe later") { model.askSupport = false }
                        Button("Don't show again") { Support.never(); model.askSupport = false }
                    }.controlSize(.small)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            }
            Divider()
            if model.state != .notInstalled && model.state != .steamMissing {
                HStack {
                    Toggle("Update automatically", isOn: $model.automatic)
                    Spacer()
                    if model.updating { ProgressView().controlSize(.small) }
                    Button("Check now") { model.update(now: true) }.disabled(model.updating || model.busy)
                }
                Text(model.updateText.isEmpty ? "Version \(Reports.appVersion) (\(String(Updates.installedBuild)))" : model.updateText)
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if Reports.canSend {
                Toggle("Send problem reports", isOn: Binding(get: { model.reports == .yes }, set: { model.reports = $0 ? .yes : .no }))
            }
            HStack {
                Text(Reports.canSend ? "Without your name, folders or Steam ID." : "Problem reports stay on this Mac.").font(.footnote).foregroundStyle(.secondary)
                Button("Show reports") {
                    try? FileManager.default.createDirectory(at: Reports.dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(Reports.dir)
                }.buttonStyle(.link).font(.footnote)
            }
            HStack {
                Text("Steam closes during installation.").font(.footnote).foregroundStyle(.tertiary)
                Spacer()
                if Support.enabled {
                    Button("Support NeoProton") { model.supportPanel = true }.buttonStyle(.plain).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear { model.resume() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.resume() }
        .task { model.update(now: false) }
        .sheet(isPresented: $model.supportPanel) { SupportView(model: model) }
        .alert("Help fix games?", isPresented: $model.askReports) {
            Button("Yes, send") { model.reports = .yes }
            Button("No", role: .cancel) { model.reports = .no }
        } message: {
            Text("If a game or an update fails, NeoProton can send which game it was, its log, your Mac model and macOS version. Problems are fixed in the weekly update. Your name, folders, mail and Steam ID are removed first. You can change this at any time.")
        }
    }
}

/// Opened only by the user's own click. No timers, no counters, nothing that changes what NeoProton does.
struct SupportView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Support NeoProton").font(.title2.bold())
            Text("I'm \(Support.author). I make NeoProton alone, on one MacBook Neo. It is free and will stay free.")
                .fixedSize(horizontal: false, vertical: true)
            if let g = model.goal {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Current goal: ").bold() + Text(verbatim: g.name)
                    ProgressView(value: Double(min(g.raised, g.target)), total: Double(g.target))
                    Text(verbatim: "$\(g.raised) of $\(g.target)").font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("Goal not loaded yet.").font(.footnote).foregroundStyle(.secondary)
            }
            Button("Support on Ko-fi") { model.openSupportPage() }
            Text("Want to help every month? You can choose that on the Ko-fi page.").font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("Thank you").font(.headline)
            if let names = model.goal?.supporters, !names.isEmpty {
                ScrollView { Text(verbatim: names.joined(separator: ", ")).font(.callout).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 90)
            } else {
                Text("No names here yet.").font(.callout).foregroundStyle(.secondary)
            }
            HStack { Spacer(); Button("Close") { model.supportPanel = false }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(width: 360)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    func applicationDidFinishLaunching(_ n: Notification) {
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "NeoProton"
        w.contentView = NSHostingView(rootView: MainView())
        w.center(); w.makeKeyAndOrderFront(nil)
        window = w
        NSApp.activate()
    }
    /// An update that is being downloaded or installed finishes first; the app quits right after it.
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { !updateRunning }
}

@MainActor
func runWindow() -> Never {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
    exit(0)
}
