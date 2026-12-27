import Foundation

struct CommandResult {
    let status: Int32
    let output: String
    var ok: Bool { status == 0 }
}

enum Shell {
    /// Runs a program directly (no shell), waits, and returns its combined output.
    @discardableResult
    static func run(_ program: String, _ args: [String]) -> CommandResult {
        let p = Process()
        p.executableURL = URL(filePath: program)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch {
            return CommandResult(status: -1, output: "\(program): \(error.localizedDescription)")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return CommandResult(status: p.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    static func isRunning(_ name: String) -> Bool {
        run("/usr/bin/pgrep", ["-x", name]).ok
    }
}

enum Log {
    static func write(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "\(stamp) \(line)\n"
        FileHandle.standardError.write(Data(text.utf8))
        try? FileManager.default.createDirectory(at: Paths.logDir, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: Paths.log) {
            h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close()
        } else {
            try? Data(text.utf8).write(to: Paths.log)
        }
    }
}
