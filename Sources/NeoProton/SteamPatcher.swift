import Foundation

/// Puts the NeoProton module into Mac Steam (and takes it out again).
///
/// Mac Steam loads extra code through `LSEnvironment` → `DYLD_INSERT_LIBRARIES` in
/// Steam.app's Info.plist. Changing Info.plist breaks Valve's seal, so the bundle is
/// re-signed ad hoc afterwards and LaunchServices is told to re-read it.
enum SteamPatcher {
    enum State: Equatable {
        case steamMissing
        case notInstalled
        case installed
        case foreign(String)        // another tool's module is injected (e.g. NotProton)
        case moduleMissing          // Info.plist points at us but the file is gone
    }

    static let envKey = "LSEnvironment"
    static let insertKey = "DYLD_INSERT_LIBRARIES"
    // Apple's internal keyboard/trackpad HID shows up as a joystick in SDL; hide it.
    static let joystickKey = "SDL_JOYSTICK_BLACKLIST_DEVICES"
    static let joystickValue = "0x05ac/0x0004"
    static let backupName = "Info.plist.before-neoproton"
    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    static let tccServices = ["Accessibility", "PostEvent", "ListenEvent", "ScreenCapture", "Microphone"]

    static func readPlist() -> [String: Any]? {
        guard let data = try? Data(contentsOf: Paths.steamInfoPlist) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    static func insertList(_ plist: [String: Any]) -> [String] {
        let env = plist[envKey] as? [String: Any]
        let value = env?[insertKey] as? String ?? ""
        return value.split(separator: ":").map(String.init).filter { !$0.isEmpty }
    }

    static var state: State {
        guard FileManager.default.fileExists(atPath: Paths.steamApp.path) else { return .steamMissing }
        guard let plist = readPlist() else { return .notInstalled }
        let list = insertList(plist)
        if list.contains(Paths.deployedModule.path) {
            return FileManager.default.fileExists(atPath: Paths.deployedModule.path) ? .installed : .moduleMissing
        }
        if let other = list.first { return .foreign(other) }
        return .notInstalled
    }

    enum Failure: Error, CustomStringConvertible {
        case steamRunning, steamMissing, needsPermission, notOwner, io(String), sign(String)
        var description: String {
            switch self {
            case .steamRunning: return "Quit Steam first."
            case .steamMissing: return "Steam is not installed in /Applications."
            case .needsPermission: return "macOS has not allowed NeoProton to change Steam yet (System Settings → Privacy & Security → App Management)."
            case .notOwner: return "Steam.app belongs to another user of this Mac. Install NeoProton from the account that installed Steam."
            case .io(let s): return s
            case .sign(let s): return "Could not re-sign Steam: \(s)"
            }
        }
    }

    /// Asks Steam to quit and waits up to 30 s. Never force-kills it.
    static var steamRunning: Bool { Paths.steamOverride == nil && Shell.isRunning("steam_osx") }

    static func quitSteam() -> Bool {
        guard steamRunning else { return true }
        Shell.run("/usr/bin/open", ["-g", "steam://exit"])
        for _ in 0..<60 where steamRunning { Thread.sleep(forTimeInterval: 0.5) }
        return !steamRunning
    }

    /// macOS (App Management) blocks changes to other apps until the user allows them in System Settings, and no app
    /// can switch that on by itself. Checked before anything is copied; the attempt also puts NeoProton in that list.
    static func checkAccess() throws {
        guard FileManager.default.fileExists(atPath: Paths.steamApp.path) else { throw Failure.steamMissing }
        guard access(Paths.steamMacOS.path, W_OK) == 0 || errno == EPERM else { throw Failure.notOwner }
        let probe = Paths.steamMacOS.appending(path: ".neoproton-check").path
        let fd = open(probe, O_CREAT | O_WRONLY, 0o600)
        guard fd >= 0 else { throw errno == EPERM ? Failure.needsPermission : Failure.notOwner }
        close(fd); unlink(probe)
    }

    static func install(module source: URL) throws {
        guard FileManager.default.fileExists(atPath: Paths.steamApp.path) else { throw Failure.steamMissing }
        guard !steamRunning else { throw Failure.steamRunning }
        try checkAccess()
        let fm = FileManager.default

        // 1. Keep the Info.plist we found, once, so uninstall can always go back.
        // Kept outside Steam.app: any extra file inside the bundle breaks its signature.
        let backupDir = Paths.steamSupport.appending(path: "backup")
        let backup = backupDir.appending(path: backupName)
        if !fm.fileExists(atPath: backup.path) {
            do {
                try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
                try fm.copyItem(at: Paths.steamInfoPlist, to: backup)
            }
            catch { throw Failure.io("Backup of Steam's Info.plist failed: \(error.localizedDescription)") }
        }

        // 2. Module file, replaced atomically.
        let tmp = Paths.steamMacOS.appending(path: ".\(Paths.moduleName).new")
        try? fm.removeItem(at: tmp)
        do {
            try fm.copyItem(at: source, to: tmp)
            _ = try fm.replaceItemAt(Paths.deployedModule, withItemAt: tmp)
        } catch { throw Failure.io("Copying the module into Steam failed: \(error.localizedDescription)") }

        // 3. Injection: ours only. Other Steam Play modules are left on disk but no longer loaded.
        try editEnvironment { env in
            var list = (env[insertKey] as? String ?? "").split(separator: ":").map(String.init)
            list.removeAll { path in
                path == Paths.deployedModule.path
                    || Paths.foreignModuleNames.contains(URL(filePath: path).lastPathComponent)
            }
            list.insert(Paths.deployedModule.path, at: 0)
            env[insertKey] = list.joined(separator: ":")
            env[joystickKey] = joystickValue
        }
        try resign()
        Log.write("steam: module installed")
    }

    static func uninstall() throws {
        guard !steamRunning else { throw Failure.steamRunning }
        try checkAccess()
        try editEnvironment { env in
            let list = (env[insertKey] as? String ?? "").split(separator: ":").map(String.init)
                .filter { $0 != Paths.deployedModule.path }
            if list.isEmpty { env.removeValue(forKey: insertKey) } else { env[insertKey] = list.joined(separator: ":") }
            if env[joystickKey] as? String == joystickValue { env.removeValue(forKey: joystickKey) }
        }
        try? FileManager.default.removeItem(at: Paths.deployedModule)
        try resign()
        Log.write("steam: module removed")
    }

    private static func editEnvironment(_ change: (inout [String: Any]) -> Void) throws {
        guard var plist = readPlist() else { throw Failure.io("Steam's Info.plist is unreadable.") }
        var env = plist[envKey] as? [String: Any] ?? [:]
        change(&env)
        if env.isEmpty { plist.removeValue(forKey: envKey) } else { plist[envKey] = env }
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: Paths.steamInfoPlist, options: .atomic)
        } catch { throw Failure.io("Writing Steam's Info.plist failed: \(error.localizedDescription)") }
    }

    private static func cdhash() -> String? {
        let r = Shell.run("/usr/bin/codesign", ["-dvvv", Paths.steamApp.path])
        return r.output.split(separator: "\n").first { $0.hasPrefix("CDHash=") }.map { String($0.dropFirst(7)) }
    }

    private static func resign() throws {
        let before = cdhash()
        let r = Shell.run("/usr/bin/codesign", ["-f", "-s", "-", Paths.steamApp.path])
        guard r.ok else { throw Failure.sign(r.output) }
        // A test copy must never be registered (it would take over steam:// links)
        // or reset the real Steam's privacy approvals.
        guard Paths.steamOverride == nil else { return }
        Shell.run(lsregister, ["-f", Paths.steamApp.path])
        // macOS keeps privacy approvals tied to the old signature and they silently stop
        // working; clear them so Steam asks again.
        if cdhash() != before {
            for service in tccServices {
                Shell.run("/usr/bin/tccutil", ["reset", service, "com.valvesoftware.steam"])
            }
        }
    }
}
