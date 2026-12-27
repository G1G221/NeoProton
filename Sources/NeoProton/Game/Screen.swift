import Foundation
import CoreGraphics

enum Screen {
    /// Size of the main display right now, as a game sees it.
    static func size() -> (Int, Int) {
        let d = CGMainDisplayID()
        let k = ProcessInfo.processInfo.environment["NOTPROTON_RETINA"] == "1" ? 2 : 1
        return (CGDisplayPixelsWide(d) * k, CGDisplayPixelsHigh(d) * k)
    }

    static let modeset = #"\n\[Software\\\\Wine\\\\X11 Driver\][^\[]*"#

    /// Games whose settings are known get the size of the main display. -> extra game arguments
    static func fit(_ appid: String, _ exe: URL, _ prof: Profile, _ data: URL, _ b: String, _ api: String) -> [String] {
        let mode = prof["screen"] as? String
        let on = mode != "off"
        // Stretching hangs OpenGL games (that includes everything drawn by wined3d); off unless asked for.
        let stretch = mode == "stretch" && !["opengl", "wined3d"].contains(b)
            && !(b == "dgvoodoo" && !["ddraw", "d3d7", "d3d8"].contains(api))

        SettingsFile.edit(data.appending(path: "pfx/user.reg")) { t in
            let sec = RX.match(modeset, t)?[0]
            if !stretch { return RX.sub(#"\n"EmulateModeset"="Y""#, "", t) }
            if let sec, sec.contains("\"EmulateModeset\"") { return t }
            if let sec, let head = RX.match(#"^\n\[[^\n]*\n(#[^\n]*\n)?"#, sec)?[0],
               let r = t.range(of: head) {
                return t.replacingCharacters(in: r, with: head + "\"EmulateModeset\"=\"Y\"\n")
            }
            var s = t; while s.hasSuffix("\n") { s.removeLast() }
            return s + "\n\n[Software\\\\Wine\\\\X11 Driver] \(Int(Date().timeIntervalSince1970))\n\"EmulateModeset\"=\"Y\"\n"
        }
        guard on else { return [] }
        let (w, h) = size()
        guard w >= 640, h >= 480 else { return [] }
        let size = "\(w)x\(h)"
        let game = GamePaths.library(of: exe)
        func sub(_ pairs: [(String, String)]) -> (String) -> String {
            { t in pairs.reduce(t) { RX.sub($1.0, $1.1, $0, multiline: true) } }
        }
        let dir = exe.deletingLastPathComponent()
        switch appid {
        case "42700":
            // the GPU name the game stored last time: another one makes it ask about "changed hardware"
            let gpu = b == "dxvk" ? "Apple A18 Pro" : "NVIDIA GeForce 8800 GTX"
            SettingsFile.edit(dir.appending(path: "players/config.cfg"), sub([
                (#"^seta r_mode "[^"]*""#, "seta r_mode \"\(size)\""),
                (#"^seta r_fullscreen "[^"]*""#, "seta r_fullscreen \"1\""),
                (#"^seta sys_gpu "(?:Apple A18 Pro|NVIDIA GeForce 8800 GTX)""#, "seta sys_gpu \"\(gpu)\""),
            ]))
        case "4500":
            SettingsFile.edit(game.appending(path: "STALKER Shadow of Chernobyl/_appdata_/user.ltx"), sub([
                (#"^vid_mode \S+"#, "vid_mode " + size), (#"^rs_fullscreen \S+"#, "rs_fullscreen on"),
            ]))
        case "6860":
            SettingsFile.edit(dir.appending(path: "HitmanBloodMoney.ini"), sub([
                (#"^Resolution \S+"#, "Resolution " + size), (#"^Window \S+"#, "Window 0"),
            ]))
        case "246900":
            SettingsFile.edit(game.appending(path: "Viscera/UDKGame/Config/UDKSystemSettings.ini"), sub([
                (#"^ResX=\d+"#, "ResX=\(w)"), (#"^ResY=\d+"#, "ResY=\(h)"),
            ]))
        case "223710": return ["-w", String(w), "-h", String(h)]
        case "202970": return ["+set", "r_mode", size]
        default: break
        }
        return []
    }
}

enum Pad {
    static var neoInput: URL { GamePaths.ext.appending(path: "NeoInput.app") }
    static var inputLog: URL { Paths.home.appending(path: "Library/Logs/NeoInput.log") }

    /// Arguments for NeoInput, or nil when this game doesn't need it running.
    static func inputArgs(_ prof: Profile, _ exe: URL) -> [String]? {
        let i = prof["input"] as? [String: Any] ?? [:]
        let triggers = i["triggers"] as? String ?? "off"
        let haptics = i["haptics"] as? String ?? "off"
        guard FileManager.default.fileExists(atPath: neoInput.path), triggers != "off" || haptics == "audio" else { return nil }
        let gain = (i["gain"] as? Double) ?? 0.8
        return ["--exe", exe.lastPathComponent, "--triggers", triggers, "--haptics", haptics,
                "--gain", String(format: "%.2f", gain), "--log", inputLog.path]
    }

    /// `open`, so that macOS asks about sound on behalf of NeoInput and not of Steam; a clean environment keeps Steam's overlay out.
    static func inputCommand(_ args: [String], pid: String) -> [String] {
        ["/usr/bin/env", "-i", "HOME=" + Paths.home.path, "/usr/bin/open", "-g", "-n", neoInput.path,
         "--args", "run", "--pid", pid] + args
    }

    /// native: the game sees a real DualSense. Otherwise whatever was changed for that is put back.
    static func native(_ prof: Profile, _ data: URL) -> [String: String] {
        let native = (prof["input"] as? [String: Any])?["mode"] as? String == "native"
        let mark = data.appending(path: "neogame-native-pad")
        let fm = FileManager.default
        if !native && !fm.fileExists(atPath: mark.path) { return [:] }
        let key = #"\n\[System\\\\ControlSet001\\\\Services\\\\winebus\][^\n]*\n(#[^\n]*\n)*"#
        SettingsFile.edit(data.appending(path: "pfx/system.reg"), keep: false) { t0 in
            var t = t0
            var m = RX.range(key, t, caseless: true)
            if m == nil {
                if !native { return t }
                while t.hasSuffix("\n") { t.removeLast() }
                t += "\n\n[System\\\\ControlSet001\\\\Services\\\\winebus] \(Int(Date().timeIntervalSince1970))\n"
                m = RX.range(#"\n\[System\\\\ControlSet001\\\\Services\\\\winebus\][^\n]*\n$"#, t)
            }
            guard let m else { return t0 }
            let ns = t as NSString
            let bodyStart = m.location + m.length
            let next = ns.range(of: "\n[", range: NSRange(location: bodyStart - 1, length: ns.length - bodyStart + 1))
            let end = next.location == NSNotFound ? ns.length : next.location
            var body = RX.sub(#"^"(Enable SDL|Map Controllers|DisableHidraw)"=[^\n]*\n"#, "",
                              ns.substring(with: NSRange(location: bodyStart, length: end - bodyStart)),
                              multiline: true, caseless: true)
            if native {
                body = "\"DisableHidraw\"=dword:00000000\n\"Enable SDL\"=dword:00000001\n\"Map Controllers\"=dword:00000000\n" + body
            }
            return ns.substring(to: bodyStart) + body + ns.substring(from: end)
        }
        if native {
            fm.createFile(atPath: mark.path, contents: nil)
            return ["NOTPROTON_RAW_CONTROLLERS": "1", "NOTPROTON_DISABLE_HIDRAW": "0"]
        }
        try? fm.removeItem(at: mark)
        return [:]
    }
}
