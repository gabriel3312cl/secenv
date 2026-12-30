import Foundation

enum Policy {
    /// ¿Todos los secretos pedidos son confiables?
    static func autoApproved(secrets: [SecretMeta]) -> Bool {
        secrets.allSatisfy(\.trusted)
    }
}

enum Redactor {
    static let placeholder = "[REDACTED]"

    static func redact(_ text: String, values: [String]) -> String {
        var output = text
        // Los más largos primero, para no dejar restos si un valor contiene a otro.
        for value in values.sorted(by: { $0.count > $1.count }) where value.count >= 4 {
            let variants = [value, Data(value.utf8).base64EncodedString()]
            for variant in variants {
                output = output.replacingOccurrences(of: variant, with: placeholder)
            }
        }
        return output
    }
}
