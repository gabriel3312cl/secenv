import Foundation

enum CommandRunner {
    static let maxOutputBytes = 1024 * 1024

    struct Result {
        var output: String
        var exitCode: Int32
        var timedOut: Bool
    }

    private final class Buffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private(set) var truncated = false

        func append(_ chunk: Data) {
            lock.lock(); defer { lock.unlock() }
            let room = CommandRunner.maxOutputBytes - data.count
            if room <= 0 { truncated = true; return }
            data.append(chunk.prefix(room))
            if chunk.count > room { truncated = true }
        }

        func string() -> String {
            lock.lock(); defer { lock.unlock() }
            var text = String(decoding: data, as: UTF8.self)
            if truncated { text += "\n[salida truncada a 1 MB]" }
            return text
        }
    }

    static func run(command: String, cwd: String, env: [String: String], timeout: Int) async -> Result {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-c", command]
            process.environment = env
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue {
                process.currentDirectoryURL = URL(fileURLWithPath: cwd)
            }
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice

            let buffer = Buffer()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if !chunk.isEmpty { buffer.append(chunk) }
            }

            let timedOut = TimeoutFlag()
            process.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = pipe.fileHandleForReading.readDataToEndOfFile()
                if !rest.isEmpty { buffer.append(rest) }
                continuation.resume(returning: Result(
                    output: buffer.string(), exitCode: proc.terminationStatus, timedOut: timedOut.value))
            }

            do {
                try process.run()
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(returning: Result(
                    output: "No se pudo ejecutar el comando: \(error.localizedDescription)",
                    exitCode: -1, timedOut: false))
                return
            }

            DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(timeout)) {
                guard process.isRunning else { return }
                timedOut.value = true
                process.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
        }
    }

    private final class TimeoutFlag: @unchecked Sendable {
        var value = false
    }
}
