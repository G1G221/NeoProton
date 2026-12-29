// NeoHUD: RivaTuner/Afterburner-style overlay for macOS games (Wine/CrossOver/NotProton).
// FPS comes from /usr/bin/metalperftrace (system Metal stats); sensors from sensors.c.
import AppKit
import Carbon.HIToolbox
import IOKit

// MARK: - Settings

enum Corner: String, CaseIterable { case topRight, topLeft, bottomRight, bottomLeft
    var title: String { ["Top right", "Top left", "Bottom right", "Bottom left"][Corner.allCases.firstIndex(of: self)!] }
}

final class Settings {
    let d = UserDefaults.standard
    var corner: Corner { get { Corner(rawValue: d.string(forKey: "corner") ?? "") ?? .topRight } set { d.set(newValue.rawValue, forKey: "corner") } }
    var scale: Double { get { d.object(forKey: "scale") as? Double ?? 1.0 } set { d.set(newValue, forKey: "scale") } }
    var background: Bool { get { d.object(forKey: "background") as? Bool ?? true } set { d.set(newValue, forKey: "background") } }
    var hottest: Bool { get { d.object(forKey: "hottest") as? Bool ?? false } set { d.set(newValue, forKey: "hottest") } }
    var graph: Bool { get { d.object(forKey: "graph") as? Bool ?? true } set { d.set(newValue, forKey: "graph") } }
    var title: String { get { d.string(forKey: "title") ?? macTitle() } set { d.set(newValue, forKey: "title") } }
    var showTitle: Bool { get { d.object(forKey: "showTitle") as? Bool ?? true } set { d.set(newValue, forKey: "showTitle") } }
    var allCores: Bool { get { d.object(forKey: "allCores") as? Bool ?? true } set { d.set(newValue, forKey: "allCores") } }
    var visible: Bool { get { d.object(forKey: "visible") as? Bool ?? true } set { d.set(newValue, forKey: "visible") } }
    /// The launch script leaves this file when the HUD switch of the game being started is off.
    var off: Bool { FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/Application Support/NeoProton/hud.off") }
    var ingame: Bool { get { d.object(forKey: "ingame") as? Bool ?? true } set { d.set(newValue, forKey: "ingame") } }
    var margin: Double { get { d.object(forKey: "margin") as? Double ?? 10 } set { d.set(newValue, forKey: "margin") } }
}
let settings = Settings()

/// "MacBook Neo · A18 Pro": this Mac's model name and chip, for the HUD's first line.
func macTitle() -> String {
    var model = "Mac"
    let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
    if entry != 0, let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? Data {
        let s = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
        if !s.isEmpty { model = s }
    }
    if entry != 0 { IOObjectRelease(entry) }
    var size = 0
    sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
    var buf = [CChar](repeating: 0, count: max(size, 1))
    sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
    let chip = String(cString: buf).replacingOccurrences(of: "Apple ", with: "")
    return chip.isEmpty ? model : "\(model) · \(chip)"
}

// MARK: - FPS from metalperftrace

struct FrameSample {
    let date: Date; let fps: Double; let ftAvg: Double; let ftMax: Double; let process: String
    var direct: Double? = nil    // share of the frames (0...1) that macOS showed without WindowServer compositing them
    var isDirect: Bool { (direct ?? 0) >= 0.9 }
    var mode: String? {
        guard let d = direct else { return nil }
        return d >= 0.9 ? "Direct" : d <= 0.1 ? "Composited" : "Mixed \(Int(d * 100))%"
    }
}

/// Average (or hottest) temperature of the P-cores and of the E-cores.
func groupTemps(_ r: inout NHReadings) -> (Double, Double) {
    var p: [Double] = [], e: [Double] = []
    for i in 0..<Int(r.nCores) {
        let c = nh_core(&r, Int32(i)), t = settings.hottest ? c.tempMax : c.tempAvg
        if t.isNaN { continue }
        if c.isP != 0 { p.append(t) } else { e.append(t) }
    }
    func one(_ a: [Double]) -> Double { a.isEmpty ? .nan : settings.hottest ? a.max()! : a.reduce(0, +) / Double(a.count) }
    return (one(p), one(e))
}

final class FPSMonitor {
    private var proc: Process?
    private var buffer = Data()
    private let lock = NSLock()
    private var latest: [Int32: FrameSample] = [:]

    func start() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/metalperftrace")
        p.arguments = ["listen", "--json", "--interval", "1"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            if chunk.isEmpty { return }
            self?.feed(chunk)
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.start() }
        }
        do { try p.run(); proc = p } catch { NSLog("NeoHUD: metalperftrace failed: \(error)") }
    }
    func stop() { proc?.terminationHandler = nil; proc?.terminate() }

    // Output is a stream of pretty-printed JSON objects: split on top-level braces.
    private func feed(_ chunk: Data) {
        buffer.append(chunk)
        var depth = 0, inStr = false, esc = false, start: Int? = nil, consumed = 0
        let bytes = [UInt8](buffer)
        for (i, b) in bytes.enumerated() {
            if inStr {
                if esc { esc = false } else if b == 0x5C { esc = true } else if b == 0x22 { inStr = false }
                continue
            }
            if b == 0x22 { inStr = true }
            else if b == 0x7B { if depth == 0 { start = i }; depth += 1 }
            else if b == 0x7D {
                depth -= 1
                if depth == 0, let s = start {
                    parse(Data(bytes[s...i])); consumed = i + 1; start = nil
                }
            }
        }
        if consumed > 0 { buffer.removeFirst(consumed) }
        if buffer.count > 4_000_000 { buffer.removeAll() }
    }

    private func parse(_ d: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let pid = (o["PID"] as? NSNumber)?.int32Value,
              let layers = o["Layers"] as? [[String: Any]] else { return }
        var best: FrameSample? = nil
        for l in layers {
            guard let ps = l["Performance Stats"] as? [String: Any],
                  let pf = ps["Presented Frame Stats"] as? [String: Any],
                  let fps = (pf["FPS"] as? NSNumber)?.doubleValue else { continue }
            let fog = ps["Frame-On-Glass Interval Stats"] as? [String: Any]
            let avg = (fog?["Average (ms)"] as? NSNumber)?.doubleValue ?? (fps > 0 ? 1000 / fps : 0)
            let mx = (fog?["Max (ms)"] as? NSNumber)?.doubleValue ?? avg
            var s = FrameSample(date: Date(), fps: fps, ftAvg: avg, ftMax: mx, process: o["Process"] as? String ?? "")
            // "Detach Count": frames shown while the layer was detached from the compositor, which is what Apple's HUD
            // calls Direct. Checked with a test app: every frame in full screen, none in a window.
            if let n = (pf["Frame Count"] as? NSNumber)?.doubleValue, n > 0, let d = (pf["Detach Count"] as? NSNumber)?.doubleValue { s.direct = min(1, d / n) }
            if best == nil || fps > best!.fps { best = s }
        }
        if let b = best { lock.lock(); latest[pid] = b; lock.unlock() }
    }

    /// Sample for the frontmost app; if it presents nothing, the busiest recent Metal app.
    func current(frontPID: Int32?) -> FrameSample? {
        lock.lock(); defer { lock.unlock() }
        let fresh = latest.filter { Date().timeIntervalSince($0.value.date) < 2.5 }
        latest = fresh
        if let p = frontPID, let s = fresh[p], s.fps > 0 { return s }
        return nil
    }
}

// MARK: - Overlay view

final class HUDView: NSView {
    var r = NHReadings()
    var frame_: FrameSample?
    var history: [(Double, Double)] = []   // (avg ms, max ms) per second
    override var isFlipped: Bool { true }

    // RivaTuner-like palette: coloured labels, white values, smaller grey units.
    static let cGPU = NSColor(srgbRed: 0.30, green: 0.88, blue: 0.52, alpha: 1)
    static let cCPU = NSColor(srgbRed: 0.33, green: 0.68, blue: 1.00, alpha: 1)
    static let cECPU = NSColor(srgbRed: 0.45, green: 0.85, blue: 0.95, alpha: 1)
    static let cRAM = NSColor(srgbRed: 1.00, green: 0.45, blue: 0.82, alpha: 1)
    static let cSWP = NSColor(srgbRed: 0.76, green: 0.56, blue: 1.00, alpha: 1)
    static let cFPS = NSColor(srgbRed: 1.00, green: 0.82, blue: 0.20, alpha: 1)
    static let cHot = NSColor(srgbRed: 1.00, green: 0.30, blue: 0.25, alpha: 1)

    var s: CGFloat { CGFloat(settings.scale) }
    func font(_ size: CGFloat, _ w: NSFont.Weight = .bold) -> NSFont { .monospacedSystemFont(ofSize: size * s, weight: w) }

    func text(_ str: String, _ f: NSFont, _ c: NSColor) -> NSAttributedString {
        let sh = NSShadow(); sh.shadowColor = .black; sh.shadowBlurRadius = 2 * s; sh.shadowOffset = .zero
        return NSAttributedString(string: str, attributes: [.font: f, .foregroundColor: c, .shadow: sh,
                                                            .strokeColor: NSColor.black, .strokeWidth: -3.0])
    }

    struct Cell { let value: String; let unit: String; let color: NSColor }
    struct Row { let label: String; let color: NSColor; let cells: [Cell] }

    func fmt(_ v: Double, _ digits: Int = 0) -> String { v.isNaN ? "--" : String(format: "%.\(digits)f", v) }
    func fmtFreq(_ mhz: Double) -> (String, String) {
        if mhz.isNaN { return ("--", "MHz") }
        if mhz >= 1000 { return (String(format: "%.2f", mhz / 1000.0), "GHz") }
        return (String(format: "%.0f", mhz), "MHz")
    }

    /// One row per core (P0, P1, E0...): load, clock, temperature. Compact mode: one row per kind of core.
    func cpuRows() -> [Row] {
        let w = NSColor.white, hot = HUDView.cHot
        func cells(_ use: Double, _ mhz: Double, _ t: Double, shared: Bool) -> [Cell] {
            let q = fmtFreq(mhz)
            return [Cell(value: fmt(use), unit: "%", color: w), Cell(value: q.0, unit: q.1, color: w),
                    Cell(value: fmt(t), unit: shared ? "°C*" : "°C", color: (!t.isNaN && t >= 95) ? hot : (shared ? NSColor(white: 0.72, alpha: 1) : w))]
        }
        if settings.allCores && r.nCores > 0 {
            return (0..<Int(r.nCores)).map { i in
                let c = nh_core(&r, Int32(i))
                return Row(label: (c.isP != 0 ? "P" : "E") + "\(c.index)", color: c.isP != 0 ? HUDView.cCPU : HUDView.cECPU,
                           cells: cells(c.usage, c.freqMHz, settings.hottest ? c.tempMax : c.tempAvg, shared: c.tempShared != 0))
            }
        }
        let (tp, te) = groupTemps(&r)
        return [Row(label: "P-CPU", color: HUDView.cCPU, cells: cells(r.pCpuUsage.isNaN ? r.cpuUsage : r.pCpuUsage, r.pCpuFreqMHz, tp, shared: false)),
                Row(label: "E-CPU", color: HUDView.cECPU, cells: cells(r.eCpuUsage, r.eCpuFreqMHz, te, shared: false))]
    }

    func rows() -> [Row] {
        let w = NSColor.white
        let gpuT = settings.hottest ? r.gpuTempMax : r.gpuTempAvg
        func tc(_ t: Double) -> NSColor { (!t.isNaN && t >= 95) ? HUDView.cHot : w }
        let gf = fmtFreq(r.gpuFreqMHz)
        var out: [Row] = [
            Row(label: "GPU", color: HUDView.cGPU, cells: [Cell(value: fmt(r.gpuUsage), unit: "%", color: w),
                                                           Cell(value: gf.0, unit: gf.1, color: w),
                                                           Cell(value: fmt(gpuT), unit: "°C", color: tc(gpuT))]),
        ]
        out += cpuRows()
        out += [
            Row(label: "RAM", color: HUDView.cRAM, cells: [Cell(value: fmt(r.ramUsedGB, 1), unit: "GB", color: w),
                                                           Cell(value: fmt(r.ramUsedGB / r.ramTotalGB * 100), unit: "%", color: w)]),
            Row(label: "SWAP", color: HUDView.cSWP, cells: [Cell(value: fmt(r.swapUsedGB, 1), unit: "GB", color: w)]),
        ]
        if let f = frame_ {
            out.append(Row(label: "FPS", color: HUDView.cFPS, cells: [Cell(value: fmt(f.fps), unit: "", color: w),
                                                                     Cell(value: fmt(f.ftAvg, 1), unit: "ms", color: w)]))
            if let m = f.mode { out.append(Row(label: "MODE", color: HUDView.cFPS, cells: [Cell(value: "", unit: "", color: w), Cell(value: "", unit: "", color: w), Cell(value: m, unit: "", color: f.isDirect ? HUDView.cGPU : w)])) }
        } else {
            out.append(Row(label: "FPS", color: HUDView.cFPS, cells: [Cell(value: "--", unit: "", color: NSColor(white: 0.7, alpha: 1))]))
        }
        return out
    }

    // Layout constants (unscaled)
    let pad: CGFloat = 8, labelW: CGFloat = 60, valW: CGFloat = 46, unitW: CGFloat = 30, rowH: CGFloat = 21, graphH: CGFloat = 38

    func contentSize() -> NSSize {
        let rs = rows()
        let cols = max(2, rs.map { $0.cells.count }.max() ?? 2)
        var h = pad * 2 + CGFloat(rs.count) * rowH
        if settings.showTitle { h += 17 }
        if settings.graph && frame_ != nil { h += graphH + 4 }
        let w = pad * 2 + labelW + CGFloat(cols) * (valW + unitW)
        return NSSize(width: w * s, height: h * s)
    }

    override func draw(_ dirty: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(bounds)
        if settings.background {
            NSColor(white: 0, alpha: 0.42).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7 * s, yRadius: 7 * s).fill()
        }
        var y = pad * s
        let x0 = pad * s
        if settings.showTitle {
            text(settings.title, font(11, .semibold), NSColor(white: 0.85, alpha: 1)).draw(at: NSPoint(x: x0, y: y))
            y += 17 * s
        }
        for row in rows() {
            text(row.label, font(15, .heavy), row.color).draw(at: NSPoint(x: x0, y: y))
            var x = x0 + labelW * s
            for c in row.cells {
                let v = text(c.value, font(15, .bold), c.color)
                v.draw(at: NSPoint(x: x + valW * s - v.size().width, y: y))   // right-aligned numbers
                if !c.unit.isEmpty {
                    text(c.unit, font(10, .semibold), NSColor(white: 0.8, alpha: 1)).draw(at: NSPoint(x: x + valW * s + 3 * s, y: y + 4 * s))
                }
                x += (valW + unitW) * s
            }
            y += rowH * s
        }
        if settings.graph && frame_ != nil { drawGraph(NSRect(x: x0, y: y + 2 * s, width: bounds.width - 2 * x0, height: graphH * s)) }
    }

    // Frametime graph, last 60 s: line = average, bars = worst frame of each second.
    func drawGraph(_ rc: NSRect) {
        NSColor(white: 1, alpha: 0.08).setFill(); NSBezierPath(rect: rc).fill()
        let n = 60
        let data = Array(history.suffix(n))
        guard !data.isEmpty else { return }
        let top = max(50, (data.map { $0.1 }.max() ?? 50) * 1.1)
        func yv(_ ms: Double) -> CGFloat { rc.maxY - CGFloat(min(ms, top) / top) * rc.height }
        let step = rc.width / CGFloat(n - 1)
        let x0 = rc.maxX - CGFloat(data.count - 1) * step
        HUDView.cFPS.withAlphaComponent(0.35).setFill()
        for (i, d) in data.enumerated() {
            let x = x0 + CGFloat(i) * step
            NSBezierPath(rect: NSRect(x: x - 1, y: yv(d.1), width: 2, height: rc.maxY - yv(d.1))).fill()
        }
        let p = NSBezierPath(); p.lineWidth = 1.6 * s
        for (i, d) in data.enumerated() {
            let pt = NSPoint(x: x0 + CGFloat(i) * step, y: yv(d.0))
            if i == 0 { p.move(to: pt) } else { p.line(to: pt) }
        }
        HUDView.cFPS.setStroke(); p.stroke()
        let lab = text(String(format: "%.0f ms", top), font(9, .semibold), NSColor(white: 0.8, alpha: 1))
        lab.draw(at: NSPoint(x: rc.minX + 2, y: rc.minY))
    }
}

// MARK: - Window + controller

final class HUDController: NSObject {
    let panel: NSPanel
    let view = HUDView()
    let fps = FPSMonitor()
    var timer: Timer?
    var statusItem: NSStatusItem!
    var hotKey: EventHotKeyRef?

    override init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.contentView = view
        panel.sharingType = .readOnly   // visible in screen recordings
    }

    func start() {
        _ = nh_init()
        var r = NHReadings(); nh_sample(&r)   // prime CPU deltas
        fps.start()
        buildMenu()
        registerHotKey()
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
        if settings.visible && !settings.ingame { panel.orderFrontRegardless() }
    }

    func tick() {
        var r = NHReadings(); nh_sample(&r); view.r = r
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let f = fps.current(frontPID: front)
        if f?.process != view.frame_?.process { view.history.removeAll() }
        view.frame_ = f
        if let f = f { view.history.append((f.ftAvg, f.ftMax)); if view.history.count > 120 { view.history.removeFirst(30) } }
        writeInGame(r)
        writeMetalPicture()
        if settings.ingame {
            // Games that do not draw the HUD inside their picture (DirectX 12, DirectX 11 without Metal 4): float the panel over them.
            guard settings.visible, !settings.off, let p = front, gameNeedsPanel(p) else { if panel.isVisible { panel.orderOut(nil) }; return }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
        layout(frontPID: front)
        view.needsDisplay = true
    }

    /// In-game mode: the patched DXVK d3d9 HUD reads /tmp/neohud.txt (Z:\\tmp\\neohud.txt) and draws
    /// these rows inside the game's own frame, so macOS keeps direct presentation (no 60 FPS cap).
    func writeInGame(_ r: NHReadings) {
        let path = "/tmp/neohud.txt"
        guard settings.ingame && settings.visible && !settings.off else { try? FileManager.default.removeItem(atPath: path); return }
        func f(_ v: Double, _ d: Int = 0) -> String { v.isNaN ? "--" : String(format: "%.\(d)f", v) }
        let gpuT = settings.hottest ? r.gpuTempMax : r.gpuTempAvg
        var lines = ["\(Int(Date().timeIntervalSince1970))",
                     "OPT|scale|\(settings.scale)", "OPT|corner|\(settings.corner.rawValue)",
                     "OPT|background|\(settings.background ? 1 : 0)", "OPT|graph|\(settings.graph ? 1 : 0)"]
        if settings.showTitle { lines.append("TITLE|\(settings.title.replacingOccurrences(of: "·", with: "-"))") }
        // DXVK draws two values per row, so the clock goes into the small grey text after the per cent sign
        var r = r
        func ghz(_ m: Double) -> String { m.isNaN ? "" : String(format: " %.2fG", m / 1000) }
        lines.append("ROW|4DE085|GPU|\(f(r.gpuUsage))|%\(ghz(r.gpuFreqMHz))|\(f(gpuT))|C")
        if settings.allCores && r.nCores > 0 {
            for i in 0..<Int(r.nCores) {
                let c = nh_core(&r, Int32(i))
                lines.append("ROW|\(c.isP != 0 ? "54ADFF" : "73D9F2")|\(c.isP != 0 ? "P" : "E")\(c.index)|\(f(c.usage))|%\(ghz(c.freqMHz))|\(f(settings.hottest ? c.tempMax : c.tempAvg))|C\(c.tempShared != 0 ? "*" : "")")
            }
        } else {
            let (tp, te) = groupTemps(&r)
            lines.append("ROW|54ADFF|P|\(f(r.pCpuUsage.isNaN ? r.cpuUsage : r.pCpuUsage))|%\(ghz(r.pCpuFreqMHz))|\(f(tp))|C")
            lines.append("ROW|73D9F2|E|\(f(r.eCpuUsage))|%\(ghz(r.eCpuFreqMHz))|\(f(te))|C")
        }
        lines.append("ROW|FF73D1|RAM|\(f(r.ramUsedGB, 1))|GB|\(f(r.ramUsedGB / r.ramTotalGB * 100))|%")
        lines.append("ROW|C28FFF|SWAP|\(f(r.swapUsedGB, 1))|GB")
        if let m = view.frame_?.mode { lines.append("ROW|FFD133|MODE| ||\(m)|") }
        let tmp = path + ".tmp"
        if (try? (lines.joined(separator: "\n") + "\n").write(toFile: tmp, atomically: false, encoding: .utf8)) != nil {
            _ = rename(tmp, path)
        }
    }

    /// Which games get the floating panel in in-game mode: the ones that do not draw the HUD into their own picture.
    /// A DirectX 12 game (vkd3d-proton) keeps ".../dx12/vkd3d-proton.<exe>.cache.write" open and never draws it.
    /// A DirectX 10/11 game (DXMT) keeps ".../dxmt/shaders_*.db" open and draws it only on the Metal 4 path (NEO_FAST=1,
    /// the VAC tool); there it reports to /tmp/neohud-game.txt, so a quiet file means the panel has to float.
    private var floatCache: (pid: Int32, at: Date, dx12: Bool, dxmt: Bool)?
    private var dxmtSeen: (pid: Int32, at: Date)?   // the DirectX 11 game last seen in front, and when it was first seen
    func gameNeedsPanel(_ pid: Int32) -> Bool {
        var c = floatCache
        if c == nil || c!.pid != pid || Date().timeIntervalSince(c!.at) >= 5 {
            var dx12 = false, dxmt = false
            let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            if size > 0 {
                let n = Int(size) / MemoryLayout<proc_fdinfo>.stride + 16
                var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: n)
                let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(n * MemoryLayout<proc_fdinfo>.stride))
                for fd in fds.prefix(max(0, Int(got) / MemoryLayout<proc_fdinfo>.stride)) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                    var info = vnode_fdinfowithpath()
                    let r = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size))
                    guard r > 0 else { continue }
                    let path = withUnsafePointer(to: &info.pvip.vip_path) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
                    if path.contains("/dx12/vkd3d-proton.") { dx12 = true; break }
                    if path.contains("/dxmt/shaders_") { dxmt = true }
                }
            }
            c = (pid, Date(), dx12, dxmt); floatCache = c
        }
        if c!.dx12 { return true }
        guard c!.dxmt else { return false }
        if dxmtSeen?.pid != pid { dxmtSeen = (pid, Date()) }
        // the game's own report is at most 3 s old while it draws the HUD itself
        if let a = try? FileManager.default.attributesOfItem(atPath: "/tmp/neohud-game.txt"), let m = a[.modificationDate] as? Date,
           Date().timeIntervalSince(m) < 20 { return false }   // long: a loading screen must not flip the game to Composited
        // an old report written by this very game: it draws the HUD itself and is loading or was in the background
        if let t = try? String(contentsOfFile: "/tmp/neohud-game.txt", encoding: .utf8),
           let h = t.split(separator: "\n").first?.split(separator: " "), h.count >= 2, Int32(h[1]) == pid { return false }
        // a game that has only just opened its shader cache may not have shown a frame yet
        return Date().timeIntervalSince(dxmtSeen!.at) >= 5
    }

    /// In-game mode for DXMT (Metal 4) games: the game draws /tmp/neohud.bgra into its own frame and reports
    /// its frame times in /tmp/neohud-game.txt. Rendered only while such a game reported in the last 3 s.
    func writeMetalPicture() {
        let pic = "/tmp/neohud.bgra"
        guard settings.ingame && settings.visible && !settings.off,
              let txt = try? String(contentsOfFile: "/tmp/neohud-game.txt", encoding: .utf8) else { try? FileManager.default.removeItem(atPath: pic); return }
        let lines = txt.split(separator: "\n", omittingEmptySubsequences: false)
        let head = lines.first?.split(separator: " ") ?? []
        guard head.count >= 4, let ts = Double(head[0]), Date().timeIntervalSince1970 - ts < 3,
              let fps = Double(head[2]), let ft = Double(head[3]) else { try? FileManager.default.removeItem(atPath: pic); return }
        let v = HUDView()
        v.r = view.r
        v.frame_ = FrameSample(date: Date(), fps: fps, ftAvg: ft, ftMax: ft, process: "game",
                               direct: Int32(head[1]).flatMap { self.fps.current(frontPID: $0)?.direct })
        if lines.count > 1 {
            v.history = lines[1].split(separator: ";").compactMap { p in
                let a = p.split(separator: ","); guard a.count == 2, let x = Double(a[0]), let y = Double(a[1]) else { return nil }; return (x, y) }
        }
        let sz = v.contentSize(); let w = Int(ceil(sz.width)), h = Int(ceil(sz.height))
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        v.frame = NSRect(x: 0, y: 0, width: sz.width, height: sz.height)
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)   // rows top-down, like the view
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        v.draw(v.bounds)
        NSGraphicsContext.restoreGraphicsState()
        guard let px = ctx.data else { return }
        let corner: UInt32 = [.topLeft: 0, .topRight: 1, .bottomLeft: 2, .bottomRight: 3][settings.corner] ?? 1
        var hdr = Data("NHUD".utf8)
        for x in [UInt32(w), UInt32(h), corner, UInt32(12 * settings.scale), UInt32(Date().timeIntervalSince1970)] { withUnsafeBytes(of: x.littleEndian) { hdr.append(contentsOf: $0) } }
        hdr.append(Data(bytes: px, count: w * h * 4))
        let tmp = pic + ".tmp"
        if (try? hdr.write(to: URL(fileURLWithPath: tmp))) != nil { _ = rename(tmp, pic) }
    }

    /// Screen that holds the frontmost app's biggest window (the game), else the main screen.
    func targetScreen(_ pid: Int32?) -> NSScreen {
        guard let pid = pid, let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primary = NSScreen.screens.first else { return NSScreen.main ?? NSScreen.screens[0] }
        var best: CGRect? = nil
        for w in list where (w[kCGWindowOwnerPID as String] as? Int32) == pid {
            guard let bd = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let rc = CGRect(x: bd["X"] ?? 0, y: bd["Y"] ?? 0, width: bd["Width"] ?? 0, height: bd["Height"] ?? 0)
            if best == nil || rc.width * rc.height > best!.width * best!.height { best = rc }
        }
        guard let b = best else { return NSScreen.main ?? primary }
        let center = NSPoint(x: b.midX, y: primary.frame.maxY - b.midY)   // CG (top-left) -> AppKit
        return NSScreen.screens.first { $0.frame.contains(center) } ?? (NSScreen.main ?? primary)
    }

    func layout(frontPID: Int32?) {
        let size = view.contentSize()
        let sc = targetScreen(frontPID)
        let fr = sc.frame, m = CGFloat(settings.margin)
        let menuBar = fr.maxY - sc.visibleFrame.maxY      // keep clear of the menu bar when it is shown
        var o = NSPoint()
        switch settings.corner {
        case .topRight: o = NSPoint(x: fr.maxX - size.width - m, y: fr.maxY - menuBar - size.height - m)
        case .topLeft: o = NSPoint(x: fr.minX + m, y: fr.maxY - menuBar - size.height - m)
        case .bottomRight: o = NSPoint(x: fr.maxX - size.width - m, y: fr.minY + m)
        case .bottomLeft: o = NSPoint(x: fr.minX + m, y: fr.minY + m)
        }
        let target = NSRect(origin: o, size: size)
        if panel.frame != target { panel.setFrame(target, display: true) }
        view.frame = NSRect(origin: .zero, size: size)
    }

    // MARK: menu bar

    func buildMenu() {
        if statusItem == nil {
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            statusItem.button?.title = "HUD"
        }
        let m = NSMenu()
        func item(_ t: String, _ sel: Selector, _ on: Bool = false, _ tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: sel, keyEquivalent: ""); i.target = self; i.state = on ? .on : .off; i.tag = tag; return i
        }
        m.addItem(item("Show HUD  (⌥⇧H)", #selector(toggle), settings.visible))
        m.addItem(item("Draw inside the game (no 60 FPS limit)", #selector(toggleInGame), settings.ingame))
        m.addItem(item("Direct in games (less delay)", #selector(toggleDirect), directOn()))
        m.addItem(item("Limit FPS to the display's refresh rate (smoother)", #selector(toggleLimit), FileManager.default.fileExists(atPath: limitFile)))
        m.addItem(item("Record the game, keeps Direct (⌥⇧R)", #selector(toggleRecord), FileManager.default.fileExists(atPath: recordFile)))
        m.addItem(item("Open the recordings folder", #selector(openRecordings), false))
        m.addItem(.separator())
        for (i, c) in Corner.allCases.enumerated() { m.addItem(item(c.title, #selector(setCorner(_:)), settings.corner == c, i)) }
        m.addItem(.separator())
        for (i, sz) in [0.85, 1.0, 1.25, 1.5].enumerated() {
            m.addItem(item(["Small", "Normal", "Large", "Very large"][i], #selector(setScale(_:)), abs(settings.scale - sz) < 0.01, i))
        }
        m.addItem(.separator())
        m.addItem(item("Dark background", #selector(toggleBG), settings.background))
        m.addItem(item("Frame time graph", #selector(toggleGraph), settings.graph))
        m.addItem(item("Each core separately (P0, P1, E0–E3)", #selector(toggleCores), settings.allCores))
        m.addItem(item("Line with the Mac's name", #selector(toggleTitle), settings.showTitle))
        m.addItem(item("Temperature: hottest sensor", #selector(toggleHottest), settings.hottest))
        m.addItem(.separator())
        let q = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); m.addItem(q)
        statusItem.menu = m
    }
    @objc func toggle() {
        settings.visible.toggle()
        if settings.visible && !settings.ingame { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
        buildMenu(); tick()
    }
    @objc func setCorner(_ s: NSMenuItem) { settings.corner = Corner.allCases[s.tag]; refresh() }
    @objc func setScale(_ s: NSMenuItem) { settings.scale = [0.85, 1.0, 1.25, 1.5][s.tag]; refresh() }
    @objc func toggleInGame() { settings.ingame.toggle(); if !settings.ingame && settings.visible { panel.orderFrontRegardless() }; refresh() }
    @objc func toggleCores() { settings.allCores.toggle(); refresh() }
    @objc func toggleBG() { settings.background.toggle(); refresh() }
    @objc func toggleGraph() { settings.graph.toggle(); refresh() }
    @objc func toggleTitle() { settings.showTitle.toggle(); refresh() }
    @objc func toggleHottest() { settings.hottest.toggle(); refresh() }
    func refresh() { buildMenu(); tick() }

    // ~/.neodirect is read by libneodirect.dylib inside every Wine game; "off" leaves games Composited (no FPS cap).
    let directFile = NSHomeDirectory() + "/.neodirect"
    func directOn() -> Bool { !((try? String(contentsOfFile: directFile, encoding: .utf8)) ?? "").contains("off") }
    // ~/.neolimit is checked twice a second by our KosmicKrisp build (DXVK/Vulkan games).
    let limitFile = NSHomeDirectory() + "/.neolimit"
    // ~/.neorecord: games record themselves (frames + sound) while it exists, see libneodirect neorec.m.
    let recordFile = NSHomeDirectory() + "/.neorecord"
    var recKey: EventHotKeyRef?
    @objc func toggleRecord() {
        if FileManager.default.fileExists(atPath: recordFile) { try? FileManager.default.removeItem(atPath: recordFile); NSSound(named: "Bottle")?.play() }
        else { FileManager.default.createFile(atPath: recordFile, contents: nil); NSSound(named: "Tink")?.play() }
        buildMenu()
    }
    @objc func openRecordings() {
        let d = NSHomeDirectory() + "/Movies/NeoGameRunner"
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: d))
    }
    @objc func toggleLimit() {
        if FileManager.default.fileExists(atPath: limitFile) { try? FileManager.default.removeItem(atPath: limitFile) }
        else { FileManager.default.createFile(atPath: limitFile, contents: Data("on\n".utf8)) }
        buildMenu()
    }
    @objc func toggleDirect() {
        try? (directOn() ? "off\n" : "").write(toFile: directFile, atomically: true, encoding: .utf8)
        buildMenu()
    }

    // MARK: global hotkey Option+Shift+H

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, ev, ud in
            let c = Unmanaged<HUDController>.fromOpaque(ud!).takeUnretainedValue()
            var hk = EventHotKeyID()
            GetEventParameter(ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            DispatchQueue.main.async { if hk.id == 2 { c.toggleRecord() } else { c.toggle() } }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: OSType(0x4E484844), id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_H), UInt32(optionKey | shiftKey), id, GetApplicationEventTarget(), 0, &hotKey)
        RegisterEventHotKey(UInt32(kVK_ANSI_R), UInt32(optionKey | shiftKey), EventHotKeyID(signature: OSType(0x4E484844), id: 2), GetApplicationEventTarget(), 0, &recKey)
    }
}

// MARK: - main

// Debug: `NeoHUD --snapshot out.png` renders one frame with live sensors + fake FPS.
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--snapshot" {
    _ = nh_init(); var r = NHReadings(); nh_sample(&r); Thread.sleep(forTimeInterval: 1); nh_sample(&r)
    print(String(format: "cpu %.0f%% %.1f/%.1fC  gpu %.0f%% %.1f/%.1fC  ram %.1f/%.0f  swap %.2f",
                 r.cpuUsage, r.cpuTempAvg, r.cpuTempMax, r.gpuUsage, r.gpuTempAvg, r.gpuTempMax, r.ramUsedGB, r.ramTotalGB, r.swapUsedGB))
    let v = HUDView(); v.r = r
    v.frame_ = FrameSample(date: Date(), fps: 58, ftAvg: 17.2, ftMax: 31, process: "game.exe", direct: 1)
    for i in 0..<60 { let a: Double = 16.7 + Double(i % 7); let m: Double = 16.7 + Double((i * 13) % 40); v.history.append((a, m)) }
    let sz = v.contentSize(); v.frame = NSRect(origin: .zero, size: sz)
    let win = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
    win.contentView = v
    let cache = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: cache)
    let img = NSImage(size: NSSize(width: sz.width + 40, height: sz.height + 40))
    img.lockFocus()
    NSGradient(starting: NSColor(srgbRed: 0.35, green: 0.45, blue: 0.3, alpha: 1), ending: NSColor(srgbRed: 0.75, green: 0.7, blue: 0.55, alpha: 1))!
        .draw(in: NSRect(origin: .zero, size: img.size), angle: 90)
    cache.draw(in: NSRect(x: 20, y: 20, width: sz.width, height: sz.height))
    img.unlockFocus()
    let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = HUDController()
controller.start()
signal(SIGTERM) { _ in controller.fps.stop(); exit(0) }
NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in controller.fps.stop() }
app.run()
