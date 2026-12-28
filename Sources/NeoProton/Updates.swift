// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// NeoProton keeps itself up to date.
///
/// Once a day, after a game ends or when the app opens, it reads `update.json` of the latest GitHub release. A small
/// patch (only the changed files) is downloaded when there is one for this build, the whole DMG otherwise. The result
/// is a complete NeoProton.app that must carry our Developer ID signature, which covers every file in it; anything
/// else is thrown away. File modes come from a list inside that signature. It is installed when no game is running
/// or starting. Prefixes, saves and shader caches are never touched.
enum Updates {
    struct File: Decodable { let name: String; let size: Int64; let sha256: String; let from: String? }
    struct Manifest: Decodable { let version: String; let build: String; let minimumSystem: String; let dmg: File; let patches: [File] }
    enum Failure: Error, CustomStringConvertible {
        case bad(String), offline
        var description: String {
            switch self {
            case .bad(let s): return s
            case .offline: return "The download page could not be reached. Check your internet connection."
            }
        }
    }
    enum Outcome: Equatable { case current, waiting(String), installed(String), off }

    static let requirement = "=anchor apple generic and identifier \"com.neoproton.app\" and certificate leaf[subject.OU] = \"KAM9338WBJ\""
    private static let env = ProcessInfo.processInfo.environment
    private static let release = "https://github.com/G1G221/NeoProton/releases/latest/download"
    #if NEOTEST
    /// Only the test build (tests/update-test.sh) can be pointed at another server; the signature check stays.
    static let base = env["NEOPROTON_UPDATE_URL"] ?? release
    private static let httpsOnly = false
    #else
    static let base = release
    private static let httpsOnly = true
    #endif
    private static let largest: Int64 = 6_000_000_000        // no update unpacks to more than this

    static var folder: URL { Paths.appSupport.appending(path: "NeoProton Updates") }
    static var staged: URL { folder.appending(path: "NeoProton.app") }
    static var applying: URL { folder.appending(path: "applying") }          // the Steam tool waits while this exists
    static var starting: URL { folder.appending(path: "starting") }          // one file per game that is starting or running
    private static var stateFile: URL { folder.appending(path: "state.json") }
    private static var fm: FileManager { .default }

    // MARK: settings and versions

    private static func state() -> [String: String] { (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: stateFile))) ?? [:] }
    private static func remember(_ key: String, _ value: String) {
        var s = state(); s[key] = value
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(s).write(to: stateFile, options: .atomic)
    }
    static var automatic: Bool {
        get { state()["automatic"] != "no" }
        set { remember("automatic", newValue ? "yes" : "no") }
    }
    static func build(of app: URL) -> Int64 {
        let plist = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        return Int64(plist?["CFBundleVersion"] as? String ?? "") ?? 0
    }
    /// The build the games use now, written by Installer as its last step. 0: unknown or interrupted, install again.
    static var installedBuild: Int64 {
        guard let t = try? String(contentsOf: Paths.neoHome.appending(path: "build"), encoding: .utf8) else { return 0 }
        return Int64(t.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    /// Where the user keeps NeoProton.app: the usual two places and the place it was last opened from.
    private static var apps: [URL] {
        var list = [Paths.steamOverride == nil ? URL(filePath: "/Applications/NeoProton.app") : nil, Paths.home.appending(path: "Applications/NeoProton.app")].compactMap { $0 }
        if let p = state()["app"], !list.contains(where: { $0.path == p }) { list.append(URL(filePath: p)) }
        return list.filter { fm.fileExists(atPath: $0.appending(path: "Contents/Info.plist").path) }
    }
    /// Called by the app when its window opens. A copy on a disk image or one macOS runs from a hidden place cannot be replaced.
    static func noteApp(_ url: URL) {
        let p = url.path
        guard url.pathExtension == "app", !p.hasPrefix("/Volumes/"), !p.contains("/AppTranslocation/"), fm.isWritableFile(atPath: url.deletingLastPathComponent().path) else { return }
        if state()["app"] != p { remember("app", p) }
    }

    private static func alive(_ pid: Int32, named words: [String]) -> Bool {
        guard pid > 0, kill(pid, 0) == 0 else { return false }
        let c = Shell.run("/bin/ps", ["-p", String(pid), "-o", "command="]).output.lowercased()
        return words.contains { c.contains($0) }
    }
    /// A game of this user is running (its wineserver) or starting (the Steam tool leaves a file named by its process id).
    static var gameRunning: Bool {
        if Shell.run("/usr/bin/pgrep", ["-U", String(getuid()), "-f", NSRegularExpression.escapedPattern(for: Paths.runners.path) + "/.*wineserver"]).ok { return true }
        var live = false
        for f in (try? fm.contentsOfDirectory(at: starting, includingPropertiesForKeys: nil)) ?? [] {
            if alive(Int32(f.lastPathComponent) ?? 0, named: ["neoproton", "neovac"]) { live = true } else { try? fm.removeItem(at: f) }
        }
        return live
    }

    /// One update or installation at a time on this Mac. nil: another one is running.
    static func locked<T>(_ work: () throws -> T) throws -> T? {
        if getenv("NEOPROTON_LOCK_HELD") != nil { return try work() }       // started by the updater, which holds it
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let lock = open(folder.appending(path: "lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw Failure.bad("The update folder cannot be written.") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return nil }
        return try work()
    }
    /// For the installer: marks "installing now" for the Steam tool; false if a game runs or starts.
    static func whileApplying(_ work: () throws -> Void) throws -> Bool {
        guard !gameRunning else { return false }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try String(ProcessInfo.processInfo.processIdentifier).write(to: applying, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: applying) }
        guard !gameRunning else { return false }        // a game that started before the mark was visible
        try work()
        return true
    }

    // MARK: the whole thing

    /// Checks (at most once a day unless `now`), downloads, and installs if no game is running.
    static func run(now: Bool, progress: @escaping @Sendable (String) -> Void = { _ in }) throws -> Outcome {
        guard now || automatic else { return .off }
        let done = try locked { () throws -> Outcome in
            tidy()
            let last = Double(state()["checked"] ?? "") ?? 0, time = Date().timeIntervalSince1970
            if now || time - last > 20 * 3600 || last > time {
                progress("Checking for updates…")
                let m = try manifest()
                // noted before the download: a release that cannot be used is not downloaded again after every game
                remember("checked", String(Int(time)))
                if let m, (Int64(m.build) ?? 0) > max(installedBuild, (apps + [staged]).map(build(of:)).max() ?? 0) {
                    progress("Downloading NeoProton \(m.version)…")
                    try fetch(m)
                }
            }
            return try apply(progress)
        }
        return done ?? .waiting("Another update is running.")
    }

    /// Leftovers of a run that was killed: its mark, its work folders, a disk image it left open.
    private static func tidy() {
        if let t = try? String(contentsOf: applying, encoding: .utf8), !alive(Int32(t) ?? 0, named: ["neoproton"]) { try? fm.removeItem(at: applying) }
        for f in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("work") { remove(f) }
    }
    /// Removes a folder even if a download made parts of it read-only.
    private static func remove(_ url: URL) {
        guard (try? fm.attributesOfItem(atPath: url.path)) != nil else { return }
        let mount = url.appending(path: "mount")
        if fm.fileExists(atPath: mount.path) { Shell.run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
        Shell.run("/bin/chmod", ["-RP", "u+rwX", url.path]); Shell.run("/usr/bin/chflags", ["-RP", "nouchg", url.path])
        try? fm.removeItem(at: url)
    }

    private static func manifest() throws -> Manifest? {
        let f = folder.appending(path: "update.json")
        guard try download("update.json", to: f, limit: 1_000_000) else { return nil }        // no release yet
        let m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: f))
        Support.remember(from: f)
        let want = m.minimumSystem.split(separator: ".").compactMap { Int($0) }
        guard want.count >= 2, ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: want[0], minorVersion: want[1], patchVersion: want.count > 2 ? want[2] : 0)) else { return nil }
        for file in [m.dmg] + m.patches where file.name.contains("/") || file.name.hasPrefix(".") || file.size <= 0 || file.size > 3_000_000_000 { throw Failure.bad("The update list is damaged.") }
        return m
    }

    private static func isRealFolder(_ u: URL) -> Bool { (try? fm.attributesOfItem(atPath: u.path)[.type] as? FileAttributeType) == .typeDirectory }
    private static func isRealFile(_ u: URL) -> Bool { (try? fm.attributesOfItem(atPath: u.path)[.type] as? FileAttributeType) == .typeRegular }

    /// Leaves a complete, checked NeoProton.app in `staged`.
    private static func fetch(_ m: Manifest) throws {
        let work = folder.appending(path: "work-\(ProcessInfo.processInfo.processIdentifier)-\(Int(Date().timeIntervalSince1970))")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { remove(work) }
        let app = work.appending(path: "NeoProton.app")

        var ready = false
        for p in m.patches {                         // the small way: this build plus the changed files
            guard let old = (apps + [staged]).first(where: { String(build(of: $0)) == p.from }) else { continue }
            do {
                try room(p.size * 4 + 500_000_000)
                try get(p, to: work.appending(path: p.name))
                try fm.copyItem(at: old, to: app)    // APFS clone
                try patch(app, with: work.appending(path: p.name), in: work)
                try check(app, m); ready = true; break
            } catch { Log.write("update: patch \(p.name) not usable (\(error)), taking the whole DMG"); remove(app); remove(work.appending(path: "new")) }
        }
        if !ready {
            try room(m.dmg.size * 6)
            let dmg = work.appending(path: "NeoProton.dmg"), mount = work.appending(path: "mount")
            try get(m.dmg, to: dmg)
            let a = Shell.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path])
            guard a.ok else { throw Failure.bad("The downloaded DMG does not open.") }
            defer { Shell.run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
            let inside = mount.appending(path: "NeoProton.app")
            guard isRealFolder(inside) else { throw Failure.bad("The downloaded DMG has no NeoProton in it.") }
            let kb = Int64(Shell.run("/usr/bin/du", ["-skP", inside.path]).output.split(separator: "\t").first ?? "") ?? Int64.max / 2048
            guard kb * 1024 < largest else { throw Failure.bad("The downloaded DMG is far too large.") }
            try room(kb * 1024 + 500_000_000)
            guard Shell.run("/usr/bin/ditto", [inside.path, app.path]).ok else { throw Failure.bad("The downloaded DMG could not be read.") }
            try check(app, m)
        }
        remove(staged)
        try fm.moveItem(at: app, to: staged)
        Log.write("update: NeoProton \(m.version) (\(m.build)) downloaded and checked")
    }

    private static func patch(_ app: URL, with archive: URL, in work: URL) throws {
        // how much it unpacks to, before anything is written
        let list = Shell.run("/usr/bin/tar", ["-tvf", archive.path])
        let total = list.output.split(separator: "\n").reduce(Int64(0)) { sum, line in
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            return sum + (f.count > 4 ? Int64(f[4]) ?? 0 : 0)
        }
        guard list.ok, total < largest else { throw Failure.bad("damaged patch") }
        try room(total + 500_000_000)
        let new = work.appending(path: "new")
        try fm.createDirectory(at: new, withIntermediateDirectories: true)
        // bsdtar refuses absolute paths, ".." and writing through links by itself
        guard Shell.run("/usr/bin/tar", ["-xf", archive.path, "-C", new.path]).ok else { throw Failure.bad("damaged patch") }
        let files = new.appending(path: "files"), removed = new.appending(path: "removed.txt")
        guard isRealFolder(files), isRealFile(removed) else { throw Failure.bad("damaged patch") }     // a link here would be followed
        let gone = try String(contentsOf: removed, encoding: .utf8)
        for line in gone.split(separator: "\n") {
            guard !line.hasPrefix("/"), !line.split(separator: "/").contains("..") else { throw Failure.bad("bad path in patch") }
            try? fm.removeItem(at: app.appending(path: String(line)))
        }
        guard Shell.run("/usr/bin/ditto", [files.path, app.path]).ok else { throw Failure.bad("patch could not be applied") }
    }

    /// Apple's signature check over every file: made by our team, unchanged, and the build the list promised.
    private static func check(_ app: URL, _ m: Manifest) throws {
        guard String(build(of: app)) == m.build else { throw Failure.bad("wrong build in the download") }
        try checkSignature(app)
        try normalise(app)
        try checkSignature(app)
    }
    static func checkSignature(_ app: URL) throws {
        let r = Shell.run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "-R", requirement, app.path])
        guard r.ok else { throw Failure.bad("The update is not signed by NeoProton: \(r.output.prefix(200))") }
    }
    /// The signature does not cover file modes and extra attributes, so they are set here: programs are the files
    /// named in `modes.txt`, which is under the signature; nothing is writable by other users.
    private static func normalise(_ app: URL) throws {
        guard let list = try? String(contentsOf: app.appending(path: "Contents/Resources/modes.txt"), encoding: .utf8) else { throw Failure.bad("The update has no list of its programs.") }
        let programs = Set(list.split(separator: "\n").map(String.init))
        Shell.run("/usr/bin/xattr", ["-cr", app.path])
        guard chmod(app.path, 0o755) == 0, let e = fm.enumerator(atPath: app.path) else { throw Failure.bad("The update cannot be prepared.") }
        for case let rel as String in e {
            let path = app.path + "/" + rel
            var s = stat()
            guard lstat(path, &s) == 0 else { throw Failure.bad("The update cannot be prepared.") }
            switch s.st_mode & S_IFMT {
            case S_IFLNK: continue
            case S_IFDIR: guard chmod(path, 0o755) == 0 else { throw Failure.bad("The update cannot be prepared.") }
            case S_IFREG:
                if (rel as NSString).lastPathComponent == ".DS_Store" { unlink(path); continue }
                guard chmod(path, programs.contains(rel) ? 0o755 : 0o644) == 0 else { throw Failure.bad("The update cannot be prepared.") }
            default: throw Failure.bad("The update holds something that is not a file.")
            }
        }
    }

    private static func room(_ bytes: Int64) throws {
        let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
        guard free > bytes else { throw Failure.bad("Not enough free space for the update: \(bytes / 1_000_000_000 + 1) GB needed.") }
    }

    // MARK: install

    /// Installs the newest NeoProton.app on this Mac that is newer than what the games use: the downloaded one, or
    /// one the user put into Applications.
    private static func apply(_ progress: @Sendable (String) -> Void) throws -> Outcome {
        let have = installedBuild
        guard have > 0 || fm.fileExists(atPath: Paths.neoHome.appending(path: "bin/neoproton").path),      // never a first installation
              let src = (apps + (fm.fileExists(atPath: staged.path) ? [staged] : [])).filter({ build(of: $0) > have }).max(by: { build(of: $0) < build(of: $1) })
        else { replaceApps(); return .current }
        let version = NSDictionary(contentsOf: src.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String ?? "?"
        let later = Outcome.waiting("NeoProton \(version) installs when no game is running.")
        let isStaged = src.path == staged.path
        do {
            try checkSignature(src)                  // it may have waited here for days
            setenv("NEOPROTON_LOCK_HELD", "1", 1)
            defer { unsetenv("NEOPROTON_LOCK_HELD") }
            var out = ""
            // the new version installs itself, so its own rules apply
            let free = try whileApplying {
                progress("Installing NeoProton \(version)…")
                let r = Shell.run(src.appending(path: "Contents/MacOS/NeoProton").path, ["install", "--runtime-only"])
                out = r.ok ? "" : "failed " + String(r.output.suffix(300))
            }
            guard free else { return later }
            guard out.isEmpty, installedBuild == build(of: src) else { throw Failure.bad("The update did not install: \(out)") }
        } catch {
            if isStaged { remove(staged) }           // a download that cannot be used is fetched again, at most once a day
            throw error
        }
        remember("installed", version)
        Log.write("update: NeoProton \(version) installed")
        replaceApps()
        return .installed(version)
    }

    /// Puts the downloaded app where the user keeps theirs. If macOS does not allow it here, the app does it itself
    /// when it is opened; the download is kept for that, and deleted once no older copy is left.
    static func replaceApps() {
        guard fm.fileExists(atPath: staged.path) else { return }
        let new = build(of: staged)
        guard new > 0, new == installedBuild else { if new < installedBuild { remove(staged) }; return }
        var older = 0
        for old in apps where build(of: old) < new {
            let next = old.deletingLastPathComponent().appending(path: ".NeoProton.app.new")
            do {
                try? fm.removeItem(at: next)
                try fm.copyItem(at: staged, to: next)
                _ = try fm.replaceItemAt(old, withItemAt: next)
            } catch { try? fm.removeItem(at: next); older += 1 }
        }
        if older == 0 { remove(staged) }
    }

    /// Steam loads its module at start, so a changed one waits for the app: only it may change Steam.
    static var steamPartWaiting: Bool {
        guard SteamPatcher.state == .installed, let p = Installer.bundledPayload else { return false }
        return !fm.contentsEqual(atPath: p.appending(path: Paths.moduleName).path, andPath: Paths.deployedModule.path)
    }

    // MARK: download

    private static func get(_ f: File, to url: URL) throws {
        guard try download(f.name, to: url, limit: f.size) else { throw Failure.bad("\(f.name) is missing from the release.") }
        let sum = Shell.run("/usr/bin/shasum", ["-a", "256", url.path]).output.prefix(64)
        guard sum == f.sha256 else { try? fm.removeItem(at: url); throw Failure.bad("\(f.name) arrived damaged.") }
    }

    /// false: the file does not exist there. curl retries by itself and keeps memory use low.
    private static func download(_ name: String, to url: URL, limit: Int64) throws -> Bool {
        let secure = httpsOnly ? ["--proto", "=https"] : []
        let r = Shell.run("/usr/bin/curl", ["-q"] + secure + ["-sSL", "--retry", "3", "--retry-delay", "5", "--connect-timeout", "20", "--speed-limit", "1000", "--speed-time", "60",
            "--max-filesize", String(limit), "-w", "\n%{http_code}", "-o", url.path, "\(base)/\(name)"])
        let code = r.output.split(separator: "\n").last.map(String.init) ?? ""
        if code == "404" { try? fm.removeItem(at: url); return false }
        if code == "000" { Log.write("update: \(r.output.prefix(160))"); try? fm.removeItem(at: url); throw Failure.offline }
        guard r.ok, code == "200" else { try? fm.removeItem(at: url); throw Failure.bad("Download failed: \(r.output.prefix(160))") }
        return true
    }

    /// update [--auto]: used by the Steam tool after a game ends
    static func cli(_ a: [String]) -> Int32 {
        do {
            let o = try run(now: !a.contains("--auto"))
            print(o); remember("error", ""); return 0
        } catch {
            print("Update failed: \(error)")
            if case Failure.offline = error { return 1 }
            Log.write("update: \(error)")
            // reported only when the same trouble comes twice in a row
            if state()["error"] == "\(error)" { Reports.problem(kind: "update", text: "\(error)") }
            remember("error", "\(error)"); return 1
        }
    }
}
