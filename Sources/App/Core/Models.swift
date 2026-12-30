import Foundation

struct SecretMeta: Codable, Identifiable, Hashable {
    var name: String
    var description: String
    /// Confiable: se usa sin pedir aprobación.
    var trusted: Bool = false
    var lastUsed: Date?

    var id: String { name }

    static func isValidName(_ name: String) -> Bool {
        name.range(of: "^[A-Z_][A-Z0-9_]*$", options: .regularExpression) != nil
    }
}

enum Outcome: String, Codable {
    case approvedOnce, approvedAlways, auto, denied, timeout, locked, error

    var label: String {
        switch self {
        case .approvedOnce: "Permitido una vez"
        case .approvedAlways: "Permitido siempre"
        case .auto: "Permitido por regla"
        case .denied: "Denegado"
        case .timeout: "Sin respuesta"
        case .locked: "Bloqueado"
        case .error: "Error"
        }
    }

    var allowed: Bool {
        self == .approvedOnce || self == .approvedAlways || self == .auto
    }
}

struct HistoryEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var client: String
    var secrets: [String]
    var command: String
    var cwd: String
    var outcome: Outcome
    var exitCode: Int32?
}

/// Persistencia en JSON con permisos 600. Los valores nunca pasan por aquí: viven en el Llavero.
enum Storage {
    static func url(_ file: String) -> URL {
        SecEnvPaths.supportDir.appendingPathComponent(file)
    }

    static func ensureDir() {
        try? FileManager.default.createDirectory(
            at: SecEnvPaths.supportDir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
    }

    static func load<T: Decodable>(_ type: T.Type, from file: String) -> T? {
        guard let data = try? Data(contentsOf: url(file)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to file: String) {
        ensureDir()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        let target = url(file)
        try? data.write(to: target, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }
}
