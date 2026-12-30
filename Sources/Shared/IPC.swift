import Foundation
import Darwin

/// Ubicaciones compartidas entre la app y secenv-mcp.
enum SecEnvPaths {
    static var supportDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SecEnv", isDirectory: true)
    }

    static var socketPath: String {
        supportDir.appendingPathComponent("secenv.sock").path
    }
}

struct SecretSummary: Codable, Sendable {
    var name: String
    var description: String
}

/// Una solicitud por conexión: el cliente escribe una línea JSON y lee una línea JSON.
struct IPCRequest: Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        case list
        case run
    }

    var kind: Kind
    var client: String?
    var command: String?
    var secrets: [String]?
    var cwd: String?
    var env: [String: String]?
    var timeoutSeconds: Int?
}

struct IPCResponse: Codable, Sendable {
    var secrets: [SecretSummary]?
    var output: String?
    var exitCode: Int32?
    var error: String?

    static func failure(_ message: String) -> IPCResponse {
        IPCResponse(error: message)
    }
}

struct IPCError: Error, LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum UnixSocket {
    static let maxMessageBytes = 8 * 1024 * 1024

    static func address(for path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            throw IPCError(message: "Ruta de socket demasiado larga: \(path)")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            buf.copyBytes(from: bytes)
            buf[bytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    static func connect(path: String) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw IPCError(message: "No se pudo crear el socket") }
        var addr = try address(for: path)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(fd)
            throw IPCError(message: "SecEnv no está abierto. Pídele al usuario que abra la app SecEnv.")
        }
        return fd
    }

    static func writeLine(_ fd: Int32, _ data: Data) throws {
        var payload = data
        payload.append(0x0A)
        try payload.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw IPCError(message: "Error escribiendo en el socket")
                }
                offset += n
            }
        }
    }

    static func readLine(_ fd: Int32) throws -> Data {
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 {
                if errno == EINTR { continue }
                throw IPCError(message: "Error leyendo del socket")
            }
            if n == 0 { break }
            if let newline = buffer[0..<n].firstIndex(of: 0x0A) {
                result.append(contentsOf: buffer[0..<newline])
                return result
            }
            result.append(contentsOf: buffer[0..<n])
            if result.count > maxMessageBytes {
                throw IPCError(message: "Mensaje demasiado grande")
            }
        }
        return result
    }
}
