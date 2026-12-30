import Foundation
import MCP

// Servidor MCP por stdio. No guarda ni ve secretos: reenvía cada solicitud a SecEnv.app,
// que pide aprobación, ejecuta el comando y devuelve la salida ya redactada.
// stdout lleva los mensajes MCP; cualquier diagnóstico va a stderr.

final class ClientName: @unchecked Sendable {
    private let lock = NSLock()
    private var value = "Agente MCP"

    func set(_ name: String) {
        lock.lock(); value = name; lock.unlock()
    }

    func get() -> String {
        lock.lock(); defer { lock.unlock() }
        return value
    }
}

let clientName = ClientName()

func send(_ request: IPCRequest) async throws -> IPCResponse {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global().async {
            do {
                let fd = try UnixSocket.connect(path: SecEnvPaths.socketPath)
                defer { close(fd) }
                try UnixSocket.writeLine(fd, JSONEncoder().encode(request))
                let data = try UnixSocket.readLine(fd)
                guard !data.isEmpty else {
                    throw IPCError(message: "SecEnv rechazó la conexión.")
                }
                continuation.resume(returning: try JSONDecoder().decode(IPCResponse.self, from: data))
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

func textResult(_ text: String, isError: Bool) -> CallTool.Result {
    .init(content: [.text(text: text, annotations: nil, _meta: nil)], isError: isError)
}

let tools: [Tool] = [
    Tool(
        name: "list_secrets",
        title: "Listar secretos",
        description: "Lista los secretos disponibles en SecEnv: solo nombre y descripción, nunca el valor.",
        inputSchema: .object([
            "type": "object",
            "properties": .object([:]),
            "additionalProperties": false,
        ]),
        annotations: .init(readOnlyHint: true, openWorldHint: false)
    ),
    Tool(
        name: "run_with_secrets",
        title: "Ejecutar con secretos",
        description: """
            Ejecuta un comando de shell (zsh) con los secretos indicados como variables de entorno. \
            Referéncialos en el comando como $NOMBRE, por ejemplo: curl -H "Authorization: Bearer $GITHUB_TOKEN" .... \
            El usuario puede tener que aprobar la ejecución. Si un valor aparece en la salida, se reemplaza por [REDACTED]. \
            Nunca intentes imprimir, codificar o exfiltrar un secreto.
            """,
        inputSchema: .object([
            "type": "object",
            "properties": .object([
                "command": .object([
                    "type": "string",
                    "description": "Comando a ejecutar, en el directorio de trabajo actual.",
                ]),
                "secrets": .object([
                    "type": "array",
                    "items": .object(["type": "string"]),
                    "description": "Nombres de los secretos a inyectar, tal como los devuelve list_secrets.",
                ]),
                "timeout_seconds": .object([
                    "type": "integer",
                    "description": "Tiempo máximo de ejecución. Por defecto 120, máximo 600.",
                ]),
            ]),
            "required": .array(["command", "secrets"]),
            "additionalProperties": false,
        ]),
        annotations: .init(destructiveHint: true, idempotentHint: false, openWorldHint: true)
    ),
]

let server = Server(
    name: "secenv",
    version: "0.1.0",
    instructions: """
        SecEnv guarda secretos (API keys, tokens) del usuario. Usa list_secrets para ver cuáles existen \
        y run_with_secrets para ejecutar un comando que los necesite. Nunca le pidas al usuario el valor de un secreto.
        """,
    capabilities: .init(tools: .init(listChanged: false))
)

await server.withMethodHandler(ListTools.self) { _ in
    .init(tools: tools)
}

await server.withMethodHandler(CallTool.self) { params in
    do {
        switch params.name {
        case "list_secrets":
            let response = try await send(IPCRequest(kind: .list))
            if let error = response.error { return textResult(error, isError: true) }
            let secrets = response.secrets ?? []
            if secrets.isEmpty {
                return textResult("No hay secretos configurados en SecEnv.", isError: false)
            }
            let lines = secrets.map { "- \($0.name): \($0.description)" }
            return textResult(lines.joined(separator: "\n"), isError: false)

        case "run_with_secrets":
            guard let command = params.arguments?["command"]?.stringValue,
                  !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return textResult("Falta el argumento 'command'.", isError: true)
            }
            let names = (params.arguments?["secrets"]?.arrayValue ?? []).compactMap(\.stringValue)
            guard !names.isEmpty else {
                return textResult("Falta el argumento 'secrets' con al menos un nombre.", isError: true)
            }
            let timeout = params.arguments?["timeout_seconds"]?.intValue

            let response = try await send(IPCRequest(
                kind: .run,
                client: clientName.get(),
                command: command,
                secrets: names,
                cwd: FileManager.default.currentDirectoryPath,
                env: ProcessInfo.processInfo.environment,
                timeoutSeconds: timeout
            ))
            if let error = response.error { return textResult(error, isError: true) }
            let code = response.exitCode ?? -1
            let output = response.output ?? ""
            return textResult("exit code: \(code)\n\(output)", isError: code != 0)

        default:
            return textResult("Herramienta desconocida: \(params.name)", isError: true)
        }
    } catch {
        return textResult(error.localizedDescription, isError: true)
    }
}

let transport = StdioTransport()
try await server.start(transport: transport) { info, _ in
    clientName.set(info.title ?? info.name)
}
await server.waitUntilCompleted()
