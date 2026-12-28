// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// A quiet way to say thanks with money. Rules that must hold:
/// - nothing in NeoProton depends on it;
/// - it lives only inside the app window: no pop-ups, no system notifications, nothing during a game;
/// - the one request line appears when the app is opened after three game sessions in a row without a problem,
///   at most once in 30 days, and never again after "Don't show again";
/// - the goal and the names are real and come from `update.json`, which the updater downloads anyway. This file
///   makes no request of its own and sends nothing.
enum Support {
    /// The donation page and the name the story is signed with. While either is empty, the app shows nothing of this.
    #if NEOTEST
    static let page = ProcessInfo.processInfo.environment["NEOPROTON_SUPPORT_PAGE"] ?? ""       // tests only
    static let author = ProcessInfo.processInfo.environment["NEOPROTON_SUPPORT_AUTHOR"] ?? ""
    #else
    static let page = "https://ko-fi.com/g1g221"
    static let author = "Roma"
    #endif
    static var enabled: Bool { !author.isEmpty && URL(string: page)?.scheme == "https" }

    static let sessionsNeeded = 3
    static let pause: TimeInterval = 30 * 24 * 3600

    // MARK: what happened on this Mac (kept here, never sent)

    struct State: Codable { var good = 0; var asked: Double = 0; var never = false }
    private static var file: URL { Paths.neoHome.appending(path: "conf/support.json") }
    static var state: State {
        get { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State() }
        set {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let d = try? JSONEncoder().encode(newValue) { try? d.write(to: file, options: .atomic) }
        }
    }

    /// A game ran and ended normally.
    static func goodSession() { var s = state; s.good = min(s.good + 1, 1000); state = s }
    /// A crash, a game that did not start, a failed installation or update: the count starts again.
    static func trouble() { var s = state; if s.good != 0 { s.good = 0; state = s } }

    static func shouldAsk(now: Date = Date()) -> Bool {
        let s = state
        return enabled && !s.never && s.good >= sessionsNeeded && now.timeIntervalSince1970 - s.asked >= pause
    }
    /// The line is on screen: the 30 days start now, whatever the user does with it.
    static func asked(now: Date = Date()) { var s = state; s.asked = now.timeIntervalSince1970; state = s }
    static func never() { var s = state; s.never = true; state = s }

    // MARK: the goal, as last downloaded with the update check

    struct Goal: Equatable { let name: String; let target: Int; let raised: Int; let supporters: [String] }

    /// Read from the update file already on disk. With automatic updates off, this is the last known value.
    static var goal: Goal? { goal(in: known) }
    private static var known: URL { Updates.folder.appending(path: "support.json") }
    /// Called by the updater with the update file it has just downloaded; a failed check changes nothing.
    static func remember(from manifest: URL) {
        guard let g = goal(in: manifest) else { try? FileManager.default.removeItem(at: known); return }
        let keep: [String: Any] = ["support": ["goal": g.name, "target": g.target, "raised": g.raised, "supporters": g.supporters]]
        if let d = try? JSONSerialization.data(withJSONObject: keep) { try? d.write(to: known, options: .atomic) }
    }
    static func goal(in f: URL) -> Goal? {
        guard let d = try? Data(contentsOf: f), d.count < 1_000_000,
              let all = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let s = all["support"] as? [String: Any],
              let name = s["goal"] as? String, let target = s["target"] as? Int, let raised = s["raised"] as? Int,
              target > 0, target < 1_000_000, raised >= 0 else { return nil }
        let names = (s["supporters"] as? [Any] ?? []).compactMap { $0 as? String }.map { clean($0, 40) }.filter { !$0.isEmpty }
        let goal = clean(name, 80)
        return goal.isEmpty ? nil : Goal(name: goal, target: target, raised: min(raised, 10_000_000), supporters: Array(names.prefix(300)))
    }
    /// Text from the internet is shown as plain text, one line, of a sensible length.
    private static func clean(_ s: String, _ limit: Int) -> String {
        String(String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) })
            .trimmingCharacters(in: .whitespaces).prefix(limit))
    }

    /// `support`: what the app would do now, for tests. `support good|trouble|asked|never` records that event.
    static func cli(_ a: [String]) -> Int32 {
        switch a.first {
        case "good": goodSession()
        case "trouble": trouble()
        case "asked": asked()
        #if NEOTEST
        case "days-later": var s = state; s.asked -= (Double(a.dropFirst().first ?? "") ?? 0) * 86400; state = s
        #endif
        case "never": never()
        default: break
        }
        let s = state, g = goal
        print("good=\(s.good) never=\(s.never) ask=\(shouldAsk() ? "yes" : "no") enabled=\(enabled) goal=\(g.map { "\($0.name)|\($0.raised)/\($0.target)|\($0.supporters.count)" } ?? "none")")
        return 0
    }
}
