import Foundation

/// Small regex and file helpers with Python `re` semantics where the port needs them.
enum RX {
    static func re(_ pattern: String, multiline: Bool = false, caseless: Bool = false) -> NSRegularExpression {
        var o: NSRegularExpression.Options = []
        if multiline { o.insert(.anchorsMatchLines) }
        if caseless { o.insert(.caseInsensitive) }
        return try! NSRegularExpression(pattern: pattern, options: o)
    }

    /// Capture groups of the first match (index 0 = whole match), or nil.
    static func match(_ pattern: String, _ text: String, multiline: Bool = false, caseless: Bool = false,
                      from: Int = 0) -> [String]? {
        let ns = text as NSString
        guard from <= ns.length,
              let m = re(pattern, multiline: multiline, caseless: caseless)
                .firstMatch(in: text, range: NSRange(location: from, length: ns.length - from)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    static func range(_ pattern: String, _ text: String, multiline: Bool = false, caseless: Bool = false,
                      from: Int = 0) -> NSRange? {
        let ns = text as NSString
        guard from <= ns.length else { return nil }
        return re(pattern, multiline: multiline, caseless: caseless)
            .firstMatch(in: text, range: NSRange(location: from, length: ns.length - from))?.range
    }

    /// Replaces every match with a literal string (no backreferences).
    static func sub(_ pattern: String, _ literal: String, _ text: String, multiline: Bool = false,
                    caseless: Bool = false) -> String {
        let r = re(pattern, multiline: multiline, caseless: caseless)
        return r.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length),
                                          withTemplate: NSRegularExpression.escapedTemplate(for: literal))
    }
}

/// POSIX shell quoting, like Python's shlex.quote.
func shq(_ s: String) -> String {
    if s.isEmpty { return "''" }
    let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@%+=:,./-_")
    if s.unicodeScalars.allSatisfy({ safe.contains($0) }) { return s }
    return "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
}

enum SettingsFile {
    /// Rewrites a small settings file if `change` alters it; the first original is kept next to it.
    static func edit(_ url: URL, keep: Bool = true, _ change: (String) -> String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path), let data = try? Data(contentsOf: url),
              let old = String(data: data, encoding: .isoLatin1) else { return }
        let new = change(old)
        guard new != old, let out = new.data(using: .isoLatin1) else { return }
        let bak = url.deletingLastPathComponent().appending(path: url.lastPathComponent + ".neogame-bak")
        if keep && !fm.fileExists(atPath: bak.path) { try? fm.copyItem(at: url, to: bak) }
        try? out.write(to: url, options: .atomic)
    }
}
