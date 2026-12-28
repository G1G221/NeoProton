import Foundation

func describe(_ s: SteamPatcher.State) -> String {
    switch s {
    case .steamMissing: return "Steam is not installed"
    case .notInstalled: return "NeoProton is not in Steam"
    case .installed: return "NeoProton is in Steam"
    case .moduleMissing: return "Steam points at NeoProton but the module file is missing (run install)"
    case .foreign(let path): return "Another Steam Play module is loaded: \(path)"
    }
}

func cli(_ args: [String]) -> Int32 {
    switch args.first ?? "status" {
    case "hook": return Hook.cli(Array(args.dropFirst()))
    case "isvac": return VACCheck.cli(Array(args.dropFirst()))
    case "steamprefs": return VACTools.steamPrefs(Array(args.dropFirst()))
    case "cs2video": return VACTools.cs2Video(Array(args.dropFirst()))
    case "detach": return VACTools.detach(Array(args.dropFirst()))
    case "screensize": return VACTools.screenSize()
    case "report": return Reports.cli(Array(args.dropFirst()))
    case "support": return Support.cli(Array(args.dropFirst()))
    case "update": return Updates.cli(Array(args.dropFirst()))
    case "problem": Reports.problem(kind: args.dropFirst().first ?? "other", text: args.dropFirst(2).joined(separator: " ")); return 0
    case "after-game":          // detached from the game: Steam does not wait for it
        Reports.sendWaiting(); return Updates.cli(["--auto"])
    case "send-reports": print("sent \(Reports.sendWaiting())"); return 0
    case "report-test": return Reports.selfTest()
    case "reports":
        if let c = args.dropFirst().first {
            guard let v = Reports.Choice(rawValue: c) else { print("usage: NeoProton reports [yes|no|ask]"); return 2 }
            Reports.choice = v
        }
        print("Send problem reports: \(Reports.choice.rawValue). Waiting: \(Reports.waiting.count). Folder: \(Reports.dir.path)")
        return 0
    case "status":
        print(describe(SteamPatcher.state))
        print("Runners: \(Paths.runners.path)")
        print("Data:    \(Paths.neoHome.path)")
        return 0
    case "install":
        guard let payload = Installer.bundledPayload else {
            print("No payload found (bundle Resources/payload or NEOPROTON_PAYLOAD)."); return 1
        }
        let installer = Installer(payload: payload)
        do {
            try installer.installRuntime()
            if args.contains("--runtime-only") { print("Runtime installed."); return 0 }
            guard SteamPatcher.quitSteam() else { print("Steam did not quit; close it and try again."); return 1 }
            try SteamPatcher.install(module: installer.module)
            print("Installed. Start Steam and pick NeoProton in a game's Compatibility settings.")
            return 0
        } catch { print("Install failed: \(error)"); return 1 }
    case "uninstall":
        guard SteamPatcher.quitSteam() else { print("Steam did not quit; close it and try again."); return 1 }
        do { try SteamPatcher.uninstall(); print("NeoProton removed from Steam. Games and saves are untouched."); return 0 }
        catch { print("Uninstall failed: \(error)"); return 1 }
    default:
        print("usage: NeoProton [status|install [--runtime-only]|uninstall|update|reports [yes|no]]")
        return 2
    }
}

let cliArgs = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }
if cliArgs.isEmpty && Bundle.main.bundleURL.pathExtension == "app" {
    MainActor.assumeIsolated { runWindow() }
}
exit(cli(cliArgs))
