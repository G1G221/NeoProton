import Foundation

struct HookError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

enum Plan {
    static func zpath(_ u: URL) -> String { "Z:" + u.path }       // how a Windows program sees a Mac path

    static func cacheDir(_ appid: String, _ exe: URL, _ layer: String) -> URL {
        let stem = exe.deletingPathExtension().lastPathComponent
        let safe = RX.sub(#"[^\w.-]"#, "_", stem)
        let d = GamePaths.cache.appending(path: "\(appid)_\(safe)").appending(path: layer)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func pickBackend(_ prof: Profile, _ info: GameScan) throws -> String {
        if let b = prof["backend"] as? String, !b.isEmpty {
            guard Profiles.usable(b, bits: info.bits) else {
                throw HookError("backend \(b) isn't installed, or isn't for \(info.bits)-bit games")
            }
            return b
        }
        let api = (prof["api"] as? String) ?? info.api
        return (Catalog.routes[api] ?? ["dxvk"]).first { Profiles.usable($0, bits: info.bits) } ?? "dxvk"
    }

    /// First run: start from the shaders already compiled, so nothing is compiled twice. Never deletes a cache.
    static func seedCaches(_ appid: String, _ exe: URL) {
        let fm = FileManager.default
        let dst = cacheDir(appid, exe, "dxvk")
        let stem = exe.deletingPathExtension().lastPathComponent.lowercased()
        let dirs = Set([exe.deletingLastPathComponent(), exe.deletingLastPathComponent().deletingLastPathComponent()])
        var old: [(URL, Date)] = []
        for d in dirs {
            for name in (try? fm.contentsOfDirectory(atPath: d.path)) ?? [] where name.hasSuffix(".dxvk-cache") {
                let u = d.appending(path: name)
                guard u.deletingPathExtension().lastPathComponent.lowercased() == stem else { continue }
                let m = (try? fm.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? .distantPast
                old.append((u, m))
            }
        }
        if let newest = old.max(by: { $0.1 < $1.1 }) {
            let t = dst.appending(path: exe.deletingPathExtension().lastPathComponent + ".dxvk-cache")
            if !fm.fileExists(atPath: t.path) { try? fm.copyItem(at: newest.0, to: t) }
        }
        let mesa = cacheDir(appid, exe, "vulkan")
        let src = Paths.home.appending(path: ".cache/mesa_shader_cache")
        if fm.fileExists(atPath: src.path), ((try? fm.contentsOfDirectory(atPath: mesa.path)) ?? []).isEmpty {
            try? fm.copyItem(at: src, to: mesa.appending(path: "mesa_shader_cache"))
        }
    }

    static func writeDXVKConf(_ appid: String, _ exe: URL, _ prof: Profile) -> URL {
        var conf: [String: String] = [
            "dxvk.enableAsync": "True", "dxvk.numCompilerThreads": "4", "dxvk.numAsyncThreads": "4",
            "d3d9.maxFrameLatency": "1", "d3d9.presentInterval": "0", "dxgi.maxFrameLatency": "1",
            "dxgi.maxDeviceMemory": String(Catalog.memMB), "dxgi.maxSharedMemory": "512", "d3d9.maxAvailableMemory": "2048",
        ]
        for d in [exe.deletingLastPathComponent().deletingLastPathComponent(), exe.deletingLastPathComponent()] {
            let f = d.appending(path: "dxvk.conf")              // the game's own dxvk.conf stays in force
            guard let data = try? Data(contentsOf: f) else { continue }
            for line in String(decoding: data, as: UTF8.self).components(separatedBy: .newlines) {
                if let m = RX.match(#"^\s*([\w.]+)\s*=\s*(.+?)\s*$"#, line) { conf[m[1]] = m[2] }
            }
        }
        for (k, v) in prof["dxvk"] as? [String: Any] ?? [:] { conf[k] = "\(v)" }
        let out = cacheDir(appid, exe, "dxvk").appending(path: "dxvk.conf")
        let body = "# written by NeoProton on every start\n"
            + conf.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)\n" }.joined()
        try? body.write(to: out, atomically: true, encoding: .utf8)
        return out
    }

    static func make(_ appid: String, _ exe: URL, _ prof: inout Profile, _ info: GameScan, _ data: URL)
        throws -> (String, [String: String]) {
        let b = try pickBackend(prof, info)
        let B = Catalog.backends[b]!
        seedCaches(appid, exe)
        var c: [String: URL] = [:]
        for l in Catalog.layers { c[l] = cacheDir(appid, exe, l) }
        var env: [String: String] = [
            "CX_GRAPHICS_BACKEND": B.gfx,
            "DXVK_STATE_CACHE": "1", "DXVK_STATE_CACHE_PATH": zpath(c["dxvk"]!), "DXVK_ASYNC": "1",
            "DXVK_CONFIG_FILE": zpath(writeDXVKConf(appid, exe, prof)), "DXVK_LOG_PATH": zpath(c["dxvk"]!),
            "DXMT_SHADER_CACHE_PATH": c["dxmt"]!.path,
            "NOTPROTON_ENV_MESA_SHADER_CACHE_DIR": c["vulkan"]!.path,
            "NOTPROTON_ENV_VKD3D_SHADER_CACHE_PATH": zpath(c["dx12"]!),
        ]
        env.merge(B.env) { $1 }
        for k in B.plugins { env[k] = "1" }
        let fm = FileManager.default
        if b == "ddraw" {
            let ini = cacheDir(appid, exe, "dxvk").appending(path: "ddraw.ini")
            if !fm.fileExists(atPath: ini.path) {
                try? "[ddraw]\nrenderer=direct3d9\nfullscreen=true\nmaintas=true\nmaxfps=-1\n"
                    .write(to: ini, atomically: true, encoding: .utf8)
            }
            env["NOTPROTON_ENV_CNC_DDRAW_CONFIG_FILE"] = zpath(ini)
        }
        if b == "dgvoodoo" {                                     // its settings file lives in the game's prefix
            let roam = data.appending(path: "pfx/drive_c/users/steamuser/AppData/Roaming")
            let conf = roam.appending(path: "dgVoodoo/dgVoodoo.conf")
            if fm.fileExists(atPath: roam.path), !fm.fileExists(atPath: conf.path) {
                try? fm.createDirectory(at: conf.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.copyItem(at: GamePaths.resources.appending(path: "dgVoodoo.conf"), to: conf)
            }
        }
        var vars = B.variants + ((prof["variants"] as? [String]) ?? []).filter { !($0.hasPrefix("dxmt") && B.gfx != "dxmt") }
        if b == "dxmt4" {                                        // the Metal 4 build in place of any other DXMT
            let bo2 = vars.contains("dxmt-bo2") && info.bits == 32
            vars = vars.filter { !$0.hasPrefix("dxmt") }
                + [info.bits == 64 ? "dxmt-metal4-x64" : bo2 ? "dxmt-bo2-metal4" : "dxmt-metal4"]
        }
        for v in vars where !Profiles.haveVariant(v) { throw HookError("variant \(v) is missing") }
        if !vars.isEmpty { env["NOTPROTON_RUNNER_VARIANT"] = vars.joined(separator: "+") }
        for (k, v) in prof["env"] as? [String: Any] ?? [:] { env[k] = "\(v)" }
        return (b, env)
    }
}
