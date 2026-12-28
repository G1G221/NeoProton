// SPDX-License-Identifier: GPL-3.0-or-later
// windows <pid>: the windows of a process (200 x 150 or larger), front one first
import CoreGraphics
import Foundation
// all windows, not only those on the Space in front: the test must also work while someone uses the Mac full screen
let l = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
for w in l where String(w["kCGWindowOwnerPID"] as? Int ?? 0) == CommandLine.arguments[1] && (w["kCGWindowLayer"] as? Int ?? 1) == 0 {
    let b = w["kCGWindowBounds"] as? [String: Any] ?? [:]
    guard (b["Width"] as? Double ?? 0) >= 200, (b["Height"] as? Double ?? 0) >= 150 else { continue }
    print(w["kCGWindowNumber"] ?? 0, b["Width"] ?? 0, b["Height"] ?? 0)
}
