import Foundation

/// What the Steam tool asks right before a game starts. Prints shell code for the run script to eval:
/// `export K=V` lines, background helper lines, and `set -- "$@" …` for extra game arguments.
/// Launch options typed in Steam always win.
enum Hook {
    static func panelChoice(_ typed: [String: String]) -> String? {
        if let b = typed["NOTPROTON_ENV_NEO_GRAPHICS"] ?? typed["NEO_GRAPHICS"], Catalog.backends[b] != nil { return b }
        return Catalog.ticks.first { typed[$0.key] == "1" }?.backend
    }

    struct Result {
        var env: [(String, String)] = []
        var shell: [String] = []
        var extra: [String] = []
        var note = ""
    }

    static func run(preset: String, verb: String, exe exePath: String, args: [String]) throws -> Result {
        // Any game counts: other Steam libraries, other drives, games added by hand. Only Windows' own programs don't.
        guard exePath.lowercased().hasSuffix(".exe"), !exePath.lowercased().contains("/drive_c/windows/") else {
            return Result(note: "not a game")
        }
        let typed = ProcessInfo.processInfo.environment
        let appid = typed["STEAM_COMPAT_APP_ID"] ?? typed["SteamAppId"] ?? "0"
        let exe = URL(filePath: exePath)
        var prof = Profiles.load(appid)

        if preset == "auto", let cx = typed["CX_GRAPHICS_BACKEND"], ["dxmt", "dxvk", "wined3d"].contains(cx),
           !(prof["backend"] as? String == "dxmt4" && cx == "dxmt") {
            prof["backend"] = cx
        }
        let info = try GameScan.run(exe, quick: prof["api"] != nil)
        let picked = preset == "auto" ? panelChoice(typed) : nil
        if let picked { prof["backend"] = picked }
        if preset != "auto" {
            prof["backend"] = Profiles.usable(preset, bits: info.bits) ? preset
                : (preset == "dxvk" && Profiles.usable("dxvk64", bits: info.bits) ? "dxvk64" : nil)
        }
        if let b = prof["backend"] as? String, !Profiles.usable(b, bits: info.bits) { prof["backend"] = nil }

        let data = URL(filePath: typed["STEAM_COMPAT_DATA_PATH"]
                       ?? GamePaths.apps.appending(path: "compatdata/\(appid)").path)
        let (b, planned) = try Plan.make(appid, exe, &prof, info, data)
        var env = planned

        var forced = Set<String>()
        if picked != nil || typed["CX_GRAPHICS_BACKEND"] == "auto" || (preset != "auto" && prof["backend"] != nil) {
            forced.insert("CX_GRAPHICS_BACKEND")
        }
        let ticked = Catalog.ticks.filter { typed[$0.key] == "1" }.map(\.backend)
        if !ticked.isEmpty, let v = env["NOTPROTON_RUNNER_VARIANT"] {       // the panel adds these parts itself
            let parts = Set(ticked.flatMap { Catalog.backends[$0]?.variants ?? [] })
            env["NOTPROTON_RUNNER_VARIANT"] = v.split(separator: "+").map(String.init).filter { !parts.contains($0) }
                .joined(separator: "+")
        }
        if env["WINEDLLOVERRIDES"] != nil, let t = typed["WINEDLLOVERRIDES"], !t.isEmpty {
            env["WINEDLLOVERRIDES"]! += ";" + t
            forced.insert("WINEDLLOVERRIDES")
        }
        if let mine = env["NOTPROTON_RUNNER_VARIANT"], let t = typed["NOTPROTON_RUNNER_VARIANT"], !t.isEmpty {
            var have = t.split(separator: "+").map(String.init)
                .filter { !($0.hasPrefix("dxmt") && env["CX_GRAPHICS_BACKEND"] != "dxmt") }
            var ours = mine.split(separator: "+").map(String.init).filter { !$0.isEmpty }
            if have.contains(where: { $0.hasPrefix("dxmt") }) {   // one DXMT at a time
                if b == "dxmt4" { have.removeAll { $0.hasPrefix("dxmt") } } else { ours.removeAll { $0.hasPrefix("dxmt") } }
            }
            var seen = Set<String>()
            env["NOTPROTON_RUNNER_VARIANT"] = (have + ours).filter { seen.insert($0).inserted }.joined(separator: "+")
            forced.insert("NOTPROTON_RUNNER_VARIANT")
        }
        env = env.filter { k, v in
            (forced.contains(k) || typed[k] == nil) && !(k == "NOTPROTON_RUNNER_VARIANT" && v.isEmpty)
        }
        for k in ["DXVK_FRAME_RATE", "DXVK_HUD", "DXMT_VRAM_MB", "NEO_RAM_MB"] {        // rows of our panel
            if let v = typed["NOTPROTON_ENV_" + k], !v.isEmpty, typed[k] == nil { env[k] = v }
        }

        var result = Result()
        var extra = Catalog.presets[appid] != nil ? [] : ((prof["args"] as? [String]) ?? []).filter { !args.contains($0) }
        let api = (prof["api"] as? String) ?? info.api
        let fit = Screen.fit(appid, exe, prof, data, b, api)
        if Set(fit).isDisjoint(with: args) { extra += fit }
        let (w, h) = Screen.size()
        var note = "\(w)x\(h)"

        env.merge(Pad.native(prof, data)) { $1 }
        if let ds = Pad.inputArgs(prof, exe) {
            let cmd = Pad.inputCommand(ds, pid: "@PID@").map(shq).joined(separator: " ").replacingOccurrences(of: "@PID@", with: "$$")
            result.shell.append(cmd + " >/dev/null 2>&1 &")
            note += ", controller " + ds[2..<6].joined(separator: " ")
        }
        if (prof["input"] as? [String: Any])?["mode"] as? String == "native",
           (typed["SDL_GAMECONTROLLER_IGNORE_DEVICES"] ?? "").lowercased().contains("0ce6") {
            note += " (Steam Input is ON, turn it off)"
        }

        result.env = env.sorted { $0.key < $1.key }
        result.extra = extra
        result.note = "\(appid) \(exe.lastPathComponent) \(info.bits)-bit \(api) -> \(b), \(note)"
        return result
    }

    /// `NeoProton hook <preset> <tool-dir> <verb> <exe> [args…]`. Whatever goes wrong, the game still starts
    /// (exit 1 and nothing printed means plain NeoProton defaults).
    static func cli(_ a: [String]) -> Int32 {
        guard a.count >= 4 else { return 1 }
        let stamp: String = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f.string(from: Date()) }()
        do {
            let r = try run(preset: a[0], verb: a[2], exe: a[3], args: Array(a.dropFirst(4)))
            FileHandle.standardError.write(Data("\(stamp) [\(a[0])] \(r.note)\n".utf8))
            var out = ""
            for (k, v) in r.env { out += "export \(k)=\(shq(v))\n" }
            for l in r.shell { out += l + "\n" }
            if !r.extra.isEmpty { out += "set -- \"$@\" " + r.extra.map(shq).joined(separator: " ") + "\n" }
            FileHandle.standardOutput.write(Data(out.utf8))
            return 0
        } catch {
            FileHandle.standardError.write(Data("\(stamp) \(a.prefix(4)): \(error)\n".utf8))
            return 1
        }
    }
}

/// `NeoProton isvac <appid> [appinfo.vdf]`: exit 0 if Steam lists the game as "Valve Anti-Cheat enabled" (category_8).
enum VACCheck {
    static func cli(_ a: [String]) -> Int32 {
        guard let first = a.first, let appid = UInt32(first) else { return 2 }
        let path = a.count > 1 ? a[1] : Paths.steamData.appending(path: "appcache/appinfo.vdf").path
        guard let d = try? Data(contentsOf: URL(filePath: path), options: .alwaysMapped) else { return 1 }
        return isVAC(appid, [UInt8](d)) ? 0 : 1
    }

    static func isVAC(_ appid: UInt32, _ d: [UInt8]) -> Bool {
        func u32(_ o: Int) -> UInt32? {
            guard o >= 0, o + 4 <= d.count else { return nil }
            return UInt32(d[o]) | UInt32(d[o + 1]) << 8 | UInt32(d[o + 2]) << 16 | UInt32(d[o + 3]) << 24
        }
        func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xff), UInt8(v >> 8 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 24)] }
        guard let magic = u32(0) else { return false }
        let ver = magic & 0xff
        let key = Array("category_8".utf8)
        var pos = 8
        var patterns: [[UInt8]]
        if ver >= 0x29 {                                     // keys are indexes into a string table at the end
            guard let lo = u32(8), let hi = u32(12) else { return false }
            let tab = Int(UInt64(lo) | UInt64(hi) << 32)
            pos = 16
            guard let n = u32(tab) else { return false }
            var idx: UInt32? = nil
            var i: UInt32 = 0, start = tab + 4
            while i < n, start < d.count {
                var e = start; while e < d.count, d[e] != 0 { e += 1 }
                if Array(d[start..<e]) == key { idx = i; break }
                start = e + 1; i += 1
            }
            guard let idx else { return false }
            patterns = [[1] + le32(idx) + Array("1".utf8) + [0], [2] + le32(idx) + le32(1)]
        } else {
            patterns = [[1] + key + [0] + Array("1".utf8) + [0], [2] + key + [0] + le32(1)]
        }
        while pos + 8 <= d.count {
            guard let aid = u32(pos), let size = u32(pos + 4) else { break }
            if aid == 0 { break }
            if aid == appid {
                let e = Data(d[(pos + 8)..<min(d.count, pos + 8 + Int(size))])
                return patterns.contains { e.range(of: Data($0)) != nil }
            }
            pos += 8 + Int(size)
        }
        return false
    }
}
