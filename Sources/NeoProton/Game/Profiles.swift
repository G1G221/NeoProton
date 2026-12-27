import Foundation

/// Per-game choices: built-in presets checked on this Mac, overridden by a saved profile.
typealias Profile = [String: Any]

enum GamePaths {
    static let home = Paths.home
    static let cache = home.appending(path: "Library/Caches/NeoGameCache")
    static var apps: URL { Paths.steamData.appending(path: "steamapps") }
    /// The "common" folder the game is in: every Steam library has its own.
    static func library(of exe: URL) -> URL {
        if let r = exe.path.range(of: "/steamapps/common/", options: .caseInsensitive) {
            return URL(filePath: String(exe.path[..<r.upperBound]))
        }
        return apps.appending(path: "common")
    }
    /// Profiles and NeoInput live where NeoGameRunner kept them, so existing choices carry over.
    static let ext = Paths.appSupport.appending(path: "NeoGameRunner")
    static var profiles: URL { ext.appending(path: "profiles") }
    static var variants: URL { Paths.steamSupport.appending(path: "variants") }
    static var plugins: URL { Paths.steamSupport.appending(path: "plugins/neogame.conf") }
    static var resources: URL { Paths.neoHome.appending(path: "resources") }
}

struct Backend {
    var gfx: String
    var variants: [String] = []
    var plugins: [String] = []
    var bits: Int? = nil
    var env: [String: String] = [:]
}

enum Catalog {
    static let memMB = 4608                                  // video memory the game is told about (8 GB Mac)
    static let layers = ["dxvk", "dxmt", "dx12", "vulkan", "metal"]

    static let backends: [String: Backend] = [
        "dxvk": Backend(gfx: "dxvk"),
        "dxmt": Backend(gfx: "dxmt"),
        "dxmt4": Backend(gfx: "dxmt"),
        "vulkan": Backend(gfx: "dxvk"),
        "dxvk64": Backend(gfx: "dxvk", plugins: ["NOTPROTON_NEO_DXVK64"], bits: 64),
        "wined3d": Backend(gfx: "wined3d"),
        "opengl": Backend(gfx: "dxvk"),
        "ddraw": Backend(gfx: "dxvk", variants: ["neo-ddraw"]),
        "d3d8": Backend(gfx: "dxvk", variants: ["neo-d3d8"]),
        "dx12": Backend(gfx: "dxvk"),
        "vkd3d": Backend(gfx: "dxvk", plugins: ["NOTPROTON_NEO_VKD3D"], bits: 64),
        "zink": Backend(gfx: "dxvk", variants: ["neo-zink"], env: ["NOTPROTON_ENV_GALLIUM_DRIVER": "zink"]),
        "d9mt": Backend(gfx: "dxvk", variants: ["neo-d9mt"]),
        "dgvoodoo": Backend(gfx: "dxmt", variants: ["neo-dgvoodoo"], bits: 32),
    ]

    /// What to use for each API, best first; the first one that is installed wins.
    static let routes: [String: [String]] = [
        "d3d12": ["dx12"], "d3d11": ["dxmt", "dxvk"], "d3d10": ["dxmt", "dxvk"],
        "d3d9": ["dxvk64", "dxvk"], "d3d8": ["d3d8", "wined3d"], "d3d7": ["wined3d"], "ddraw": ["ddraw", "wined3d"],
        "vulkan": ["vulkan"], "opengl": ["opengl"], "unknown": ["dxvk"],
    ]

    static let ticks: [(key: String, backend: String)] = [
        ("NOTPROTON_NEO_DDRAW", "ddraw"), ("NOTPROTON_NEO_D3D8", "d3d8"), ("NOTPROTON_NEO_DGVOODOO", "dgvoodoo"),
        ("NOTPROTON_NEO_VKD3D", "vkd3d"), ("NOTPROTON_NEO_DXVK64", "dxvk64"),
    ]

    /// Checked on this Mac. A saved profile wins over these.
    nonisolated(unsafe) static let presets: [String: Profile] = [
        "202970": ["name": "Call of Duty: Black Ops II", "api": "d3d11", "backend": "dxmt4",
                   "variants": ["dxmt-bo2", "audio-stereo"],
                   "env": ["DXMT_ASYNC_PSO": "1", "NOTPROTON_RETINA_DPI": "0"]],
        "42700": ["name": "Call of Duty: Black Ops", "api": "d3d9", "backend": "dxvk",
                  "env": ["NOTPROTON_RETINA_DPI": "0"]],
        "4500": ["name": "S.T.A.L.K.E.R.: Shadow of Chernobyl", "api": "d3d9", "backend": "dxvk", "exe": "bin/XR_3DA.exe",
                 "env": ["NOTPROTON_RETINA_DPI": "0"], "dxvk": ["d3d9.evictManagedOnUnlock": "True"]],
        "223710": ["name": "Cry of Fear", "api": "opengl", "backend": "opengl", "variants": ["glfix"], "exe": "cof.exe",
                   "args": ["-basedir", "cryoffear", "-game", "cryoffear"]],
        "6860": ["name": "Hitman: Blood Money", "api": "d3d9", "backend": "dxvk", "exe": "HitmanBloodMoney.exe"],
        "246900": ["name": "Viscera Cleanup Detail", "api": "d3d9", "backend": "dxvk", "exe": "Binaries/Win32/UDK.exe"],
    ]
    nonisolated(unsafe) static let csgo: Profile = ["name": "Counter-Strike: Global Offensive", "api": "d3d9", "exe": "csgo.exe",
                                "args": "-novid -nojoy -d3d9ex +mat_dxlevel 95 +mat_queue_mode 2".split(separator: " ").map(String.init)]
}

enum Profiles {
    static func manifestDir(_ appid: String) -> URL? {
        let env = ProcessInfo.processInfo.environment       // set by Steam for the game being started, in any library
        if let d = env["STEAM_COMPAT_INSTALL_PATH"], !d.isEmpty, (env["STEAM_COMPAT_APP_ID"] ?? env["SteamAppId"]) == appid {
            return URL(filePath: d)
        }
        let f = GamePaths.apps.appending(path: "appmanifest_\(appid).acf")
        guard let data = try? Data(contentsOf: f) else { return nil }
        let t = String(decoding: data, as: UTF8.self)
        guard let m = RX.match(#""installdir"\s+"([^"]*)""#, t) else { return nil }
        return GamePaths.apps.appending(path: "common").appending(path: m[1])
    }

    static func path(_ appid: String) -> URL { GamePaths.profiles.appending(path: "\(appid).json") }

    static func load(_ appid: String) -> Profile {
        var p: Profile = Catalog.presets[appid] ?? [:]
        if p.isEmpty, appid.allSatisfy(\.isNumber), let dir = manifestDir(appid),
           FileManager.default.fileExists(atPath: dir.appending(path: "csgo.exe").path) {
            p = Catalog.csgo
        }
        if let data = try? Data(contentsOf: path(appid)),
           let saved = (try? JSONSerialization.jsonObject(with: data)) as? Profile {
            for (k, v) in saved {
                if let dict = v as? [String: Any] {
                    var cur = p[k] as? [String: Any] ?? [:]
                    cur.merge(dict) { $1 }
                    p[k] = cur
                } else {
                    p[k] = v
                }
            }
        }
        return p
    }

    static func haveVariant(_ v: String) -> Bool {
        let f = GamePaths.variants.appending(path: "\(v).conf")
        guard let t = try? String(contentsOf: f, encoding: .utf8) else { return false }
        for line in t.split(separator: "\n") where line.hasPrefix("src") {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "src" else { continue }
            var isDir: ObjCBool = false
            let src = parts[1].trimmingCharacters(in: .whitespaces)
            return FileManager.default.fileExists(atPath: src, isDirectory: &isDir) && isDir.boolValue
        }
        return false
    }

    static func havePlugin(_ k: String) -> Bool {
        guard let t = try? String(contentsOf: GamePaths.plugins, encoding: .utf8) else { return false }
        return t.contains("[\(k)]")
    }

    static func usable(_ b: String, bits: Int? = nil) -> Bool {
        guard let B = Catalog.backends[b] else { return false }
        return B.variants.allSatisfy(haveVariant) && B.plugins.allSatisfy(havePlugin)
            && (bits == nil || bits == 0 || (B.bits ?? bits!) == bits!)
    }
}
