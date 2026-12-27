import Foundation

/// What a Windows program links to, read straight from its PE headers.
struct PEInfo {
    var bits: Int
    var imports: [String]
    var delay: [String]
    var strings: [String]
    var d3d7: Bool
    var ex9: Bool
    var dotnet: Bool
}

enum PEScan {
    static let apiDLLs: [String: String] = [
        "d3d12": "d3d12", "d3d11": "d3d11", "d3d10": "d3d10", "d3d10_1": "d3d10", "d3d10core": "d3d10",
        "d3d9": "d3d9", "d3d8": "d3d8", "ddraw": "ddraw", "vulkan-1": "vulkan", "opengl32": "opengl",
    ]
    /// A newer API wins; ddraw is last because many newer games import it only to ask for the video memory size.
    static let order = ["d3d12", "d3d11", "vulkan", "d3d10", "d3d9", "d3d8", "opengl", "ddraw"]

    /// IDirect3D, 2, 3, 7 and the HAL device (little-endian GUID bytes): a DirectDraw game that draws in 3D.
    static let d3d7IIDs: [Data] = [
        "3BBA0080-2421-11CF-A31A-00AA00B93356", "6AAE1EC1-662A-11D0-889D-00AA00BBB76A",
        "BB223240-E72B-11D0-A9B4-00AA00C0993E", "F5049E77-4861-11D2-A407-00A0C90629A8",
        "84E63DE0-46AA-11CF-816F-0000C020156E",
    ].compactMap { s in
        guard let u = UUID(uuidString: s) else { return nil }
        var b = withUnsafeBytes(of: u.uuid) { Array($0) }
        b[0...3].reverse(); b[4...5].reverse(); b[6...7].reverse()
        return Data(b)
    }

    static func scan(_ url: URL) -> PEInfo? {
        guard let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count > 0x40 else { return nil }
        let bytes = [UInt8](d)
        func u16(_ o: Int) -> Int? { o >= 0 && o + 2 <= bytes.count ? Int(bytes[o]) | Int(bytes[o + 1]) << 8 : nil }
        func u32(_ o: Int) -> Int? {
            guard o >= 0, o + 4 <= bytes.count else { return nil }
            return Int(bytes[o]) | Int(bytes[o + 1]) << 8 | Int(bytes[o + 2]) << 16 | Int(bytes[o + 3]) << 24
        }
        func u64(_ o: Int) -> Int? {
            guard let lo = u32(o), let hi = u32(o + 4) else { return nil }
            return lo | hi << 32
        }
        guard bytes[0] == 0x4D, bytes[1] == 0x5A, let pe = u32(0x3C), pe + 4 <= bytes.count,
              bytes[pe] == 0x50, bytes[pe + 1] == 0x45, bytes[pe + 2] == 0, bytes[pe + 3] == 0,
              let mach = u16(pe + 4), let nsec = u16(pe + 6), let optsz = u16(pe + 20),
              let magic = u16(pe + 24) else { return nil }
        let opt = pe + 24
        let plus = magic == 0x20B
        let dirs = opt + (plus ? 112 : 96)
        var secs: [(vs: Int, va: Int, rs: Int, ro: Int)] = []
        for i in 0..<nsec {
            let o = opt + optsz + 40 * i + 8
            guard let vs = u32(o), let va = u32(o + 4), let rs = u32(o + 8), let ro = u32(o + 12) else { return nil }
            secs.append((vs, va, rs, ro))
        }
        guard let base = plus ? u64(opt + 24) : u32(opt + 28) else { return nil }

        func off(_ rva: Int) -> Int? {
            for s in secs where s.va <= rva && rva < s.va + max(s.vs, s.rs) && rva - s.va < s.rs {
                return s.ro + rva - s.va
            }
            return nil
        }
        func cstr(_ rva: Int) -> String {
            guard let o = off(rva), o < bytes.count else { return "" }
            var e = o
            while e < bytes.count, e < o + 260, bytes[e] != 0 { e += 1 }
            return String(decoding: bytes[o..<e].map { $0 }, as: UTF8.self).lowercased()
        }
        func table(_ idx: Int, _ size: Int, _ nameAt: Int, vaBased: Bool = false) -> [String] {
            var out: [String] = []
            guard let rva = u32(dirs + 8 * idx), rva != 0, var o = off(rva) else { return out }
            while out.count < 512, o + size <= bytes.count {
                let rec = bytes[o..<(o + size)]
                if !rec.contains(where: { $0 != 0 }) { break }
                guard var n = u32(o + nameAt) else { break }
                if vaBased && bytes[o] & 1 == 0 { n -= base }      // old delay-import format keeps full addresses
                let name = n > 0 ? cstr(n) : ""
                if name.isEmpty { break }
                out.append(name.replacingOccurrences(of: #"\.(dll|drv)$"#, with: "", options: .regularExpression))
                o += size
            }
            return out
        }

        let low = Data(bytes.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 32 : $0 })
        var strings = Set<String>()
        for dll in apiDLLs.keys {
            let s = dll + ".dll"
            let utf16 = Data(s.utf8.flatMap { [$0, 0] })
            if low.range(of: Data(s.utf8)) != nil || low.range(of: utf16) != nil { strings.insert(dll) }
        }
        let d3d7 = d3d7IIDs.contains { d.range(of: $0) != nil }
        let bits = [0x14C: 32, 0x8664: 64, 0xAA64: 64][mach] ?? 0
        let dotnet = optsz > 200 ? (u32(dirs + 8 * 14) ?? 0) != 0 : false
        return PEInfo(bits: bits, imports: table(1, 20, 12), delay: table(13, 32, 4, vaBased: true),
                      strings: strings.sorted(), d3d7: d3d7,
                      ex9: d.range(of: Data("Direct3DCreate9Ex".utf8)) != nil, dotnet: dotnet)
    }
}

/// Which graphics API a game uses: the .exe first, then the DLLs next to it (engines keep the renderer there).
struct GameScan {
    var exe: URL
    var bits: Int
    var api: String

    enum Failure: Error { case notWindows(String) }

    static func run(_ exe: URL, quick: Bool) throws -> GameScan {
        guard let me = PEScan.scan(exe) else { throw Failure.notWindows(exe.path) }
        var found: [String: Int] = [:]
        func note(_ api: String, _ weight: Int) { if found[api, default: 0] < weight { found[api] = weight } }

        var linked = Set<String>()
        for n in me.imports + me.delay {
            linked.insert(n)
            if let api = PEScan.apiDLLs[n] { note(api, 3) }
        }
        if !quick {
            let fm = FileManager.default
            let dir = exe.deletingLastPathComponent()
            let dlls = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
                .filter { $0.lowercased().hasSuffix(".dll") }.sorted().prefix(300)
            let skipPrefixes = ["d3dx", "d3dcompiler", "sdl", "steam", "cef", "libcef", "qt", "nv", "ati"]
            for name in dlls {
                let url = dir.appending(path: name)
                let stem = String(name.dropLast(4)).lowercased()
                let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
                if PEScan.apiDLLs[stem] != nil || skipPrefixes.contains(where: { stem.hasPrefix($0) })
                    || ["libegl", "libglesv2", "dxgi"].contains(stem) || size > 80 << 20 { continue }
                guard let info = PEScan.scan(url), info.bits == me.bits else { continue }
                for n in info.imports + info.delay {
                    if let api = PEScan.apiDLLs[n] { note(api, linked.contains(stem) || stem.contains("render") ? 3 : 2) }
                }
            }
        }
        if found.isEmpty {                                   // loaded by hand (LoadLibrary)
            for n in me.strings { if let api = PEScan.apiDLLs[n] { note(api, 1) } }
        }
        let best = found.values.max() ?? 0
        var api = found.isEmpty ? "unknown" : (PEScan.order.first { found[$0] == best } ?? "unknown")
        if api == "ddraw" && me.d3d7 { api = "d3d7" }
        return GameScan(exe: exe, bits: me.bits, api: api)
    }
}
