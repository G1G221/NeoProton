import Foundation

/// Small helpers the NeoVAC scripts call (formerly Python one-liners).
enum VACTools {
    /// `steamprefs <localconfig.vdf>`: turns off Windows Steam's in-game overlay. Only while that Steam is closed.
    static func steamPrefs(_ a: [String]) -> Int32 {
        guard let p = a.first, let data = try? Data(contentsOf: URL(filePath: p)) else { return 0 }
        let s = String(decoding: data, as: UTF8.self)
        let re1 = RX.re(#"("EnableGameOverlay"\s+)"1""#)
        var n = re1.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length),
                                             withTemplate: "$1\"0\"")
        if !n.contains("\"EnableGameOverlay\""), let r = RX.range(#"\n\t"system"\n\t\{\n"#, n) {
            let ns = n as NSString
            n = ns.substring(to: r.location + r.length) + "\t\t\"EnableGameOverlay\"\t\t\"0\"\n" + ns.substring(from: r.location + r.length)
        }
        guard n != s else { return 0 }
        try? data.write(to: URL(filePath: p + ".neogame-bak"))
        try? n.write(toFile: p, atomically: true, encoding: .utf8)
        return 0
    }

    /// `cs2video <cs2_video.txt> <w> <h>`: borderless window of that size in CS2's own settings file.
    static func cs2Video(_ a: [String]) -> Int32 {
        guard a.count >= 3, let w = Int(a[1]), let h = Int(a[2]), h > 0,
              let data = try? Data(contentsOf: URL(filePath: a[0])) else { return 0 }
        var s = String(decoding: data, as: UTF8.self)
        let r = Double(w) / Double(h)
        let aspect = r < 1.5 ? 0 : r < 1.7 ? 2 : 1
        let values: [(String, Int)] = [
            ("defaultres", w), ("defaultresheight", h), ("refreshrate_numerator", 0), ("refreshrate_denominator", 0),
            ("fullscreen", 0), ("coop_fullscreen", 0), ("nowindowborder", 1), ("fullscreen_min_on_focus_loss", 0),
            ("aspectratiomode", aspect),
        ]
        for (k, v) in values {
            let re = RX.re(#"("setting\."# + NSRegularExpression.escapedPattern(for: k) + #""\s+)"[^"]*""#)
            s = re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length),
                                            withTemplate: "$1\"\(v)\"")
        }
        try? s.write(toFile: a[0], atomically: true, encoding: .utf8)
        return 0
    }

    /// `detach <program> [args…]`: runs it in a new session, so it outlives the Steam tool that started it.
    static func detach(_ a: [String]) -> Int32 {
        guard let prog = a.first else { return 2 }
        setsid()
        let argv = a.map { strdup($0) } + [nil]
        execv(prog, argv)
        perror("execv")
        return 127
    }

    /// `screensize`: main display size in points, "W H".
    static func screenSize() -> Int32 {
        let d = CGMainDisplayID()
        print("\(CGDisplayPixelsWide(d)) \(CGDisplayPixelsHigh(d))")
        return 0
    }
}

import CoreGraphics
