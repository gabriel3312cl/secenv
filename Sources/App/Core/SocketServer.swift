import Foundation
import Darwin
import Security

/// Verifica que el proceso al otro lado del socket sea exactamente el secenv-mcp incluido
/// en esta app: firma válida y mismo cdhash que el binario en disco.
enum PeerVerifier {
    static var expectedBinaryPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/secenv-mcp").path
    }

    static func verify(fd: Int32) -> Bool {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else { return false }
        let tokenData = Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)

        var code: SecCode?
        let attributes = [kSecGuestAttributeAudit: tokenData] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess
        else { return false }

        var peerStatic: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &peerStatic) == errSecSuccess, let peerStatic,
              let peerHash = cdhash(peerStatic)
        else { return false }

        var expectedStatic: SecStaticCode?
        let url = URL(fileURLWithPath: expectedBinaryPath) as CFURL
        guard SecStaticCodeCreateWithPath(url, [], &expectedStatic) == errSecSuccess, let expectedStatic,
              let expectedHash = cdhash(expectedStatic)
        else { return false }

        return peerHash == expectedHash
    }

    private static func cdhash(_ code: SecStaticCode) -> Data? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
            == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
    }
}

final class SocketServer: @unchecked Sendable {
    typealias Handler = @Sendable (IPCRequest) async -> IPCResponse

    private let path: String
    private let handler: Handler
    private var listenFD: Int32 = -1

    init(path: String, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    func start() throws {
        Storage.ensureDir()
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw IPCError(message: "No se pudo crear el socket") }
        var addr = try UnixSocket.address(for: path)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            close(fd)
            throw IPCError(message: "No se pudo abrir \(path): \(String(cString: strerror(errno)))")
        }
        chmod(path, 0o600)
        guard listen(fd, 16) == 0 else {
            close(fd)
            throw IPCError(message: "listen falló")
        }
        listenFD = fd

        let thread = Thread { [self] in acceptLoop() }
        thread.name = "SecEnv socket"
        thread.start()
    }

    private func acceptLoop() {
        while true {
            let client = accept(listenFD, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return
            }
            DispatchQueue.global().async { [self] in serve(client) }
        }
    }

    private func serve(_ fd: Int32) {
        defer { close(fd) }
        guard PeerVerifier.verify(fd: fd) else {
            respond(fd, .failure("Conexión rechazada: el proceso no es el secenv-mcp firmado de esta app."))
            return
        }
        guard let data = try? UnixSocket.readLine(fd),
              let request = try? JSONDecoder().decode(IPCRequest.self, from: data)
        else {
            respond(fd, .failure("Solicitud inválida"))
            return
        }

        let semaphore = DispatchSemaphore(value: 0)
        let box = ResponseBox()
        let handler = self.handler
        Task {
            box.value = await handler(request)
            semaphore.signal()
        }
        semaphore.wait()
        respond(fd, box.value ?? .failure("Error interno"))
    }

    private func respond(_ fd: Int32, _ response: IPCResponse) {
        if let data = try? JSONEncoder().encode(response) {
            try? UnixSocket.writeLine(fd, data)
        }
    }

    private final class ResponseBox: @unchecked Sendable {
        var value: IPCResponse?
    }
}
