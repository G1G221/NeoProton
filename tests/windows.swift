// SPDX-License-Identifier: GPL-3.0-or-later
// windows <pid>: the visible windows of a process, front one first
import CoreGraphics
import Foundation
let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in l where String(w["kCGWindowOwnerPID"] as? Int ?? 0) == CommandLine.arguments[1] {
    let b = w["kCGWindowBounds"] as? [String: Any] ?? [:]
    print(w["kCGWindowNumber"] ?? 0, b["Width"] ?? 0, b["Height"] ?? 0)
}
