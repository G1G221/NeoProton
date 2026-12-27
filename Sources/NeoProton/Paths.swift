import Foundation

/// Every location NeoProton reads or writes, in one place.
enum Paths {
    /// NEOPROTON_ROOT stands in for the home folder in tests: nothing outside it is touched.
    static let home: URL = ProcessInfo.processInfo.environment["NEOPROTON_ROOT"].flatMap { $0.isEmpty ? nil : URL(filePath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser
    static let appSupport = home.appending(path: "Library/Application Support")

    /// Our data: DLLs, Vulkan driver, settings, the Steam module's support files.
    static var neoHome: URL {
        if let custom = ProcessInfo.processInfo.environment["NEOPROTON_HOME"], !custom.isEmpty {
            return URL(filePath: custom)
        }
        return appSupport.appending(path: "NeoProton")
    }
    static var steamSupport: URL { neoHome.appending(path: "steam") }
    static var runners: URL { appSupport.appending(path: "NeoWine/runners") }

    // Steam
    /// NEOPROTON_STEAM_APP points at a copy of Steam.app for testing; the real Steam is then left alone.
    static let steamOverride = ProcessInfo.processInfo.environment["NEOPROTON_STEAM_APP"].flatMap { $0.isEmpty ? nil : $0 }
    static let steamApp = URL(filePath: steamOverride ?? "/Applications/Steam.app")
    static var steamInfoPlist: URL { steamApp.appending(path: "Contents/Info.plist") }
    static var steamMacOS: URL { steamApp.appending(path: "Contents/MacOS") }
    static var steamData: URL { appSupport.appending(path: "Steam") }
    static var compatTools: URL { steamData.appending(path: "compatibilitytools.d") }

    static let moduleName = "neoproton.dylib"
    static var deployedModule: URL { steamMacOS.appending(path: moduleName) }

    /// Modules from other Steam Play tools that we take over from (kept as a backup, never deleted).
    static let foreignModuleNames = ["notproton.dylib"]

    static var logDir: URL { home.appending(path: "Library/Logs") }
    static var log: URL { logDir.appending(path: "NeoProton.log") }
}
