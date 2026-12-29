import Foundation

/// Copies everything NeoProton needs from the app bundle onto the Mac.
///
/// The bundle carries a `payload` folder laid out like the destination:
///   payload/NeoWine/runners/<runner>     → ~/Library/Application Support/NeoWine/runners
///   payload/NeoProton/…                  → ~/Library/Application Support/NeoProton
///   payload/tools/<tool>                 → Steam/compatibilitytools.d/<tool>
///   payload/neoproton.dylib              → Steam.app (via SteamPatcher)
///
/// It never touches Wine prefixes, saves or shader caches.
struct Installer {
    let payload: URL
    let fm = FileManager.default

    static var bundledPayload: URL? {
        let inBundle = Bundle.main.resourceURL?.appending(path: "payload")
        if let p = inBundle, FileManager.default.fileExists(atPath: p.path) { return p }
        if let env = ProcessInfo.processInfo.environment["NEOPROTON_PAYLOAD"] { return URL(filePath: env) }
        return nil
    }

    var module: URL { payload.appending(path: Paths.moduleName) }

    /// One installation at a time, never while a game runs or starts, never an older build over a newer one.
    func installRuntime() throws {
        let app = payload.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let mine = Updates.build(of: app)
        guard mine == 0 || mine >= Updates.installedBuild else { throw Updates.Failure.bad("A newer NeoProton is already installed. Open the newest NeoProton app.") }
        let done = try Updates.locked { try Updates.whileApplying { try copyRuntime(build: mine) } }
        guard let done else { throw Updates.Failure.bad("An update is being installed. Try again in a moment.") }
        guard done else { throw Updates.Failure.bad("Close your games first, then try again.") }
    }

    /// A NeoHUD still in the menu bar is the old program, which does not know the new launch script: start the new one.
    private func restartHUD() {
        let hud = Paths.neoHome.appending(path: "NeoHUD.app"), me = String(getuid())
        func running() -> Bool { Shell.run("/usr/bin/pgrep", ["-U", me, "-x", "NeoHUD"]).ok }
        guard ProcessInfo.processInfo.environment["NEOPROTON_ROOT"] == nil, fm.fileExists(atPath: hud.path), running() else { return }
        Shell.run("/usr/bin/pkill", ["-U", me, "-x", "NeoHUD"])
        var n = 0
        while running() && n < 30 { usleep(100_000); n += 1 }      // open would only bring the dying one forward
        Shell.run("/usr/bin/open", ["-g", "-a", hud.path])
    }

    private func copyRuntime(build: Int64) throws {
        try sync(payload.appending(path: "NeoWine/runners"), into: Paths.runners)
        // conf and steam also hold the user's own settings: only the files we ship are replaced there
        try sync(payload.appending(path: "NeoProton"), into: Paths.neoHome, inside: ["conf", "steam"])
        try sync(payload.appending(path: "tools"), into: Paths.compatTools)
        restartHUD()
        // Steam's module looks up runners by build id under its support folder.
        let link = Paths.steamSupport.appending(path: "runners")
        if (try? fm.destinationOfSymbolicLink(atPath: link.path)) != Paths.runners.path {
            try? fm.removeItem(at: link)
            try fm.createDirectory(at: Paths.steamSupport, withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: link, withDestinationURL: Paths.runners)
        }
        fillInHome()
        // Last, so an interrupted installation is repeated (see Updates).
        try "\(build)\n".write(to: Paths.neoHome.appending(path: "build"), atomically: true, encoding: .utf8)
        Log.write("runtime: installed from \(payload.path)")
    }

    /// Settings files ship with @NEOHOME@ where this Mac's NeoProton folder goes.
    private func fillInHome() {
        for sub in ["conf", "steam"] {
            let root = Paths.neoHome.appending(path: sub)
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in e where url.pathExtension == "conf" {
                guard let t = try? String(contentsOf: url, encoding: .utf8), t.contains("@NEOHOME@") else { continue }
                try? t.replacingOccurrences(of: "@NEOHOME@", with: Paths.neoHome.path)
                    .write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    /// Copies each top-level item of `source` into `dest`, replacing the old copy of that item only.
    /// Items already in `dest` that the payload does not carry are left alone.
    private func sync(_ source: URL, into dest: URL, inside: Set<String> = []) throws {
        guard let items = try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) else { return }
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        for item in items where !item.lastPathComponent.hasPrefix(".") {
            if inside.contains(item.lastPathComponent) {
                try sync(item, into: dest.appending(path: item.lastPathComponent)); continue
            }
            let target = dest.appending(path: item.lastPathComponent)
            let staging = dest.appending(path: ".\(item.lastPathComponent).neoproton-new")
            try? fm.removeItem(at: staging)
            try fm.copyItem(at: item, to: staging)          // APFS clone: instant, no extra space
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: staging)
            } else {
                try fm.moveItem(at: staging, to: target)
            }
        }
    }
}
