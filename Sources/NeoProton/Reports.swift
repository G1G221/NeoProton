// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Problem reports: crashes, games that close at once, failed installs and updates. A report is always written to this Mac only. It leaves the Mac only if the user said yes
/// (`choice == .yes`) and a report server is set. Names, home folders, Steam IDs, mail and IP addresses are
/// removed before the report is even written.
enum Reports {
    enum Choice: String { case ask, yes, no }

    static var dir: URL { Paths.neoHome.appending(path: "reports") }
    static var settings: URL { dir.appending(path: "settings.json") }
    static let keep = 30

    private static func read() -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: settings))) ?? [:]
    }
    static var choice: Choice {
        get { Choice(rawValue: read()["send"] ?? "") ?? .ask }
        set {
            var s = read(); s["send"] = newValue.rawValue
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? JSONEncoder().encode(s).write(to: settings, options: .atomic)
        }
    }
    /// False until this Mac has the address of a report inbox: then the app never offers to send anything.
    static var canSend: Bool { server != nil || bundledServer }
    private static var bundledServer: Bool {
        guard let p = Installer.bundledPayload else { return false }
        return FileManager.default.fileExists(atPath: p.appending(path: "NeoProton/conf/report-server").path)
    }

    static var server: URL? {
        guard let t = try? String(contentsOf: Paths.neoHome.appending(path: "conf/report-server"), encoding: .utf8),
              let u = URL(string: t.trimmingCharacters(in: .whitespacesAndNewlines)),
              u.scheme == "https" || u.host == "localhost", u.host != nil else { return nil }
        return u
    }

    /// Steam account and profile names of this Mac (4 letters or more), so they can be removed too.
    static let steamNames: [String] = {
        guard let t = try? String(contentsOf: Paths.steamData.appending(path: "config/loginusers.vdf"), encoding: .utf8) else { return [] }
        let ns = t as NSString
        return RX.re(#""(?:AccountName|PersonaName)"\s+"([^"]{4,})""#).matches(in: t, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }()

    static func scrub(_ text: String, home: String = NSHomeDirectory(), user: String = NSUserName(),
                      full: String = NSFullUserName(), host: String = ProcessInfo.processInfo.hostName, more: [String] = steamNames) -> String {
        var t = text
        t = RX.sub(#"(?:Z:)?[/\\]+Users[/\\]+[^/\\\s"':]+"#, "~", t, caseless: true)
        t = RX.sub(#"(?:Z:)?[/\\]+Volumes[/\\]+[^/\\"':]+"#, "<disk>", t, caseless: true)
        t = RX.sub(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "<mail>", t)
        t = RX.sub(#"\b7656119\d{10}\b"#, "<steamid>", t)
        t = RX.sub(#"\[?U:1:\d+\]?|STEAM_[0-5]:[01]:\d+"#, "<steamid>", t)
        t = RX.sub(#"(?<=userdata[/\\])\d+"#, "<steamid>", t)
        t = RX.sub(#"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, "<ip>", t)
        t = RX.sub(#"\b(?:[0-9a-f]{0,4}:){4,7}[0-9a-f]{1,4}\b"#, "<ip>", t, caseless: true)
        t = RX.sub(#"(?<![\w:])(?:[0-9a-f]{1,4}:){1,6}:(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,5})?(?![\w:])"#, "<ip>", t, caseless: true)
        // secrets: name=value and "name": "value" (also inside longer names and URLs), launch options, long random strings
        t = RX.sub(#"eyJ[\w-]{8,}\.[\w-]+\.[\w-]+"#, "<secret>", t)
        t = RX.sub(#"[\w-]*(?:token|ticket|passw(?:or)?d|secret|auth|key|session|bearer|cookie|login)[\w-]*["']?\s*[=:]\s*(?:bearer\s+)?["']?[^\s"'&,}]+"#, "<secret>", t, caseless: true)
        t = RX.sub(#"[+-]login\s+\S+(?:\s+[^\s+-]\S*)?"#, "<secret>", t, caseless: true)
        t = RX.sub(#"[+-]\w*(?:password|passwd|rcon|token|key|secret)\w*\s+\S+"#, "<secret>", t, caseless: true)
        t = RX.sub(#"\b[0-9a-f]{32,}\b"#, "<secret>", t, caseless: true)
        // the Mac's name as Windows programs see it: cut to 15 characters
        let short = host.replacingOccurrences(of: ".local", with: "")
        let parts = full.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 3 }
        for name in [home, full, host, short, String(short.prefix(15)), user] + parts + more where name.count >= 3 {
            t = RX.sub(#"(?<![A-Za-z0-9])"# + NSRegularExpression.escapedPattern(for: name) + #"(?![A-Za-z0-9])"#, "<name>", t, caseless: true)
        }
        return t
    }

    /// Short fields hold plain characters only (the inbox refuses anything else).
    private static func plain(_ s: String, _ max: Int) -> String {
        String(String(s.unicodeScalars.map { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || " ._()+-".unicodeScalars.contains($0)) ? Character($0) : "_" }).suffix(max))
    }
    private static func sysctl(_ n: String) -> String {
        Shell.run("/usr/sbin/sysctl", ["-n", n]).output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Stable id of a problem, so the same crash from many users becomes one entry.
    static func signature(app: String, exit: Int, log: String) -> String {
        let hit = RX.match(#"^.*(?:Unhandled|c0000005|err:|terminating due to|Assertion failed).*$"#, log, multiline: true, caseless: true)?[0] ?? ""
        let plain = RX.sub(#"0x[0-9a-fA-F]+|\b[0-9a-fA-F]{4,}\b|\d+"#, "#", hit)
        var h: UInt64 = 0xcbf29ce484222325
        for b in "\(app)|\(exit)|\(plain)".utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    /// report <appid> <exe> <exit> <seconds> <runner> <graphics> <log> <first log byte>
    static func cli(_ a: [String]) -> Int32 {
        guard a.count == 8, a[0].allSatisfy(\.isNumber), let code = Int(a[2]), let secs = Int(a[3]), let from = UInt64(a[7]) else {
            print("usage: report <appid> <exe> <exit> <seconds> <runner> <graphics> <log> <offset>"); return 2
        }
        var tail = ""
        if let h = try? FileHandle(forReadingFrom: URL(filePath: a[6])) {
            let end = (try? h.seekToEnd()) ?? 0
            try? h.seek(toOffset: max(from, end > 24_000 ? end - 24_000 : 0))
            tail = String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self); try? h.close()
        }
        let kind: String
        if tail.range(of: "Unhandled", options: .caseInsensitive) != nil { kind = "crash" }
        else if code != 0 { kind = "bad-exit" }
        else if secs < 20 { kind = "closed-early" }      // often "it does not start", without any error
        else { Support.goodSession(); return 0 }
        return write(kind: kind, app: a[0], exe: a[1].split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "", exit: code, seconds: secs, runner: a[4], graphics: a[5], text: tail) ? 0 : 1
    }

    /// Something NeoProton itself could not do: install, update, setup.
    static func problem(kind: String, text: String) {
        _ = write(kind: kind, app: "0", exe: "NeoProton", exit: 1, seconds: 0, runner: "", graphics: "", text: "err: " + String(text.suffix(8000)))
    }

    private static func write(kind: String, app: String, exe: String, exit: Int, seconds: Int, runner: String, graphics: String, text: String) -> Bool {
        Support.trouble()
        let log = scrub(text)
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let report: [String: String] = [
            "format": "1", "kind": kind, "neoproton": appVersion, "build": String(Updates.installedBuild), "appid": app,
            "exe": plain(scrub(exe), 80), "exit": String(exit), "seconds": String(seconds), "runner": plain(scrub(runner), 40), "graphics": plain(graphics, 24),
            "macos": "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)",
            "mac": plain(sysctl("hw.model"), 24), "chip": plain(sysctl("machdep.cpu.brand_string"), 40),
            "ram_gb": String(ProcessInfo.processInfo.physicalMemory >> 30),
            "signature": signature(app: "\(kind)|\(app)", exit: exit, log: log), "log": log,
        ]
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(report) else { return false }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = dir.appending(path: "\(choice == .yes ? prefix : local)\(Int(Date().timeIntervalSince1970 * 1000))-\(app).json")
        try? data.write(to: f, options: .atomic)
        trim()
        return true
    }

    /// "report-": written while the user agreed to send. "local-": written otherwise, never sent, also not later.
    private static let prefix = "report-", local = "local-"
    static var waiting: [URL] { files(prefix) }
    private static func files(_ start: String) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(start) && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    private static func trim() {
        for f in files(prefix).dropLast(keep) + files(local).dropLast(keep) + files("sent-").dropLast(keep) { try? FileManager.default.removeItem(at: f) }
    }

    /// Sends what is waiting; a sent report is renamed so it is never sent twice.
    @discardableResult
    static func sendWaiting() -> Int {
        guard choice == .yes, let url = server else { return 0 }
        var n = 0
        for f in waiting.suffix(10) {
            guard let body = try? Data(contentsOf: f) else { continue }
            var r = URLRequest(url: url, timeoutInterval: 10)
            r.httpMethod = "POST"; r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var ok = false, refused = false
            URLSession.shared.dataTask(with: r) { _, resp, _ in
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                ok = (200..<300).contains(code); refused = code == 400 || code == 413; done.signal()
            }.resume()
            _ = done.wait(timeout: .now() + 12)
            if refused { try? FileManager.default.removeItem(at: f); continue }
            guard ok else { break }
            try? FileManager.default.moveItem(at: f, to: dir.appending(path: "sent-" + f.lastPathComponent)); n += 1
        }
        return n
    }

    static let appVersion = "0.2.5"

    static func selfTest() -> Int32 {
        let raw = #"""
        Z:\Users\anna\Games\x.exe /Users/anna/Library "/Volumes/My Disk/Steam" mail me.you@example.com
        steam 76561198000000000 [U:1:12345] STEAM_0:1:777 userdata/998877/config 192.168.1.20 fe80:0:0:0:1:2:3:4
        token=abc123 Host Annas-MacBook-Air-2 user anna name Anna B. hanna annabel 11.23.3 code=c0000005 addr=00006FFFEB68B586
        https://x.test/cb?access_token=tokA1&api_key=tokB2 {"token": "tokC3","password":"tokD4"} Authorization: Bearer tokE5
        +connect srv +password tokF6 +rcon_password tokG7 -login acctH8 tokI9 eyJhbGciOiJIUzI1.eyJzdWIiOiIx.SflKxwRJSMeKKF2QT4
        Computer name: ROMAS-MACBOOK-A 2a02:8108::1 fe80::1c2:3 Player: xXgamerXx hello Romochka 0123456789abcdef0123456789abcdef
        time 12:34:56 std::string a::b
        """#
        let t = scrub(raw, home: "/Users/anna", user: "anna", full: "Roma Bee", host: "Annas-MacBook-Air-2.local", more: ["xXgamerXx"])
        let gone = ["tokA1", "tokB2", "tokC3", "tokD4", "tokE5", "tokF6", "tokG7", "acctH8", "tokI9", "eyJhbGci", "ROMAS-MACBOOK-A", "2a02", "fe80::", "xXgamerXx", "0123456789abcdef0123456789abcdef", "Users", "anna\\", " anna ", "My Disk", "example.com", "76561198", "12345", "STEAM_0", "998877", "192.168", "fe80", "abc123", "Annas-MacBook", "Anna B."]
        let kept = ["12:34:56", "std::string", "Romochka", "+connect srv", "hanna", "annabel", "11.23.3", "c0000005", "00006FFFEB68B586", "x.exe"]
        let bad = gone.filter(t.contains) + kept.filter { !t.contains($0) }
        let s1 = signature(app: "1", exit: 5, log: "x\nerr:seh Unhandled at 0x1234 in a"), s2 = signature(app: "1", exit: 5, log: "y\nerr:seh Unhandled at 0x9999 in a")
        print(t); print(bad.isEmpty && s1 == s2 ? "PASS" : "FAIL \(bad) \(s1 == s2)")
        return bad.isEmpty && s1 == s2 ? 0 : 1
    }
}
