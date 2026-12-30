import Foundation
import ServiceManagement
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var secrets: [SecretMeta] = []
    @Published private(set) var history: [HistoryEntry] = []
    @Published var locked = false
    @Published var serverError: String?
    /// Si es false (por defecto), los secretos se usan sin mostrar la ventana de aprobación.
    @Published var requireApproval = UserDefaults.standard.bool(forKey: "requireApproval") {
        didSet { UserDefaults.standard.set(requireApproval, forKey: "requireApproval") }
    }

    let approvals = ApprovalCenter()
    private var server: SocketServer?

    private static let secretsFile = "secrets.json"
    private static let historyFile = "history.json"
    private static let historyLimit = 500

    init() {
        secrets = Storage.load([SecretMeta].self, from: Self.secretsFile) ?? []
        history = Storage.load([HistoryEntry].self, from: Self.historyFile) ?? []
        startServer()
    }

    private func startServer() {
        let server = SocketServer(path: SecEnvPaths.socketPath) { [weak self] request in
            guard let self else { return .failure("SecEnv se está cerrando") }
            return await self.handle(request)
        }
        do {
            try server.start()
            self.server = server
        } catch {
            serverError = error.localizedDescription
        }
    }

    // MARK: - Secretos

    func secret(named name: String) -> SecretMeta? {
        secrets.first { $0.name == name }
    }

    func addSecret(name: String, description: String, value: String) throws {
        guard SecretMeta.isValidName(name) else {
            throw IPCError(message: "Usa mayúsculas, números y guion bajo, por ejemplo GITHUB_TOKEN.")
        }
        guard secret(named: name) == nil else {
            throw IPCError(message: "Ya existe un secreto llamado \(name).")
        }
        try Keychain.set(value, for: name)
        secrets.append(SecretMeta(name: name, description: description))
        secrets.sort { $0.name < $1.name }
        saveSecrets()
    }

    func update(_ meta: SecretMeta) {
        guard let index = secrets.firstIndex(where: { $0.name == meta.name }) else { return }
        secrets[index] = meta
        saveSecrets()
    }

    func setValue(_ value: String, for name: String) throws {
        try Keychain.set(value, for: name)
    }

    func deleteSecret(_ name: String) {
        Keychain.delete(name)
        secrets.removeAll { $0.name == name }
        saveSecrets()
    }

    func clearHistory() {
        history = []
        Storage.save(history, to: Self.historyFile)
    }

    private func saveSecrets() {
        Storage.save(secrets, to: Self.secretsFile)
    }

    // MARK: - Bloqueo e inicio de sesión

    func toggleLock() async {
        if locked {
            if await Biometrics.authenticate("desbloquear SecEnv") { locked = false }
        } else {
            locked = true
            approvals.denyAll()
        }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            objectWillChange.send()
        }
    }

    // MARK: - Solicitudes desde secenv-mcp

    func handle(_ request: IPCRequest) async -> IPCResponse {
        switch request.kind {
        case .list:
            return IPCResponse(secrets: secrets.map { SecretSummary(name: $0.name, description: $0.description) })
        case .run:
            return await run(request)
        }
    }

    private func run(_ request: IPCRequest) async -> IPCResponse {
        let client = request.client ?? "Agente MCP"
        let command = request.command ?? ""
        let names = Array(Set(request.secrets ?? [])).sorted()
        let cwd = request.cwd ?? NSHomeDirectory()

        func record(_ outcome: Outcome, exitCode: Int32? = nil) {
            history.insert(
                HistoryEntry(client: client, secrets: names, command: command, cwd: cwd,
                             outcome: outcome, exitCode: exitCode),
                at: 0)
            if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
            Storage.save(history, to: Self.historyFile)
        }

        guard !command.isEmpty, !names.isEmpty else {
            return .failure("Faltan el comando o los secretos.")
        }
        let missing = names.filter { secret(named: $0) == nil }
        guard missing.isEmpty else {
            return .failure("No existe: \(missing.joined(separator: ", ")). Usa list_secrets para ver los disponibles.")
        }
        if locked {
            record(.locked)
            return .failure("SecEnv está bloqueado. El usuario debe desbloquearlo para usar secretos.")
        }

        let metas = names.compactMap(secret(named:))
        var outcome: Outcome = .auto
        if requireApproval && !Policy.autoApproved(secrets: metas) {
            let decision = await approvals.request(
                ApprovalRequest(client: client, secrets: names, command: command, cwd: cwd))
            switch decision {
            case .once:
                outcome = .approvedOnce
            case .deny:
                record(.denied)
                return .failure("El usuario denegó el acceso a \(names.joined(separator: ", ")). No reintentes sin preguntarle.")
            case .timeout:
                record(.timeout)
                return .failure("El usuario no respondió a la solicitud de aprobación.")
            }
            if locked {
                record(.locked)
                return .failure("SecEnv se bloqueó mientras esperaba la aprobación.")
            }
        }

        var env = request.env ?? [:]
        var values: [String] = []
        do {
            for name in names {
                guard let value = try Keychain.get(name) else {
                    record(.error)
                    return .failure("El secreto \(name) no tiene valor en el Llavero.")
                }
                env[name] = value
                values.append(value)
            }
        } catch {
            record(.error)
            return .failure(error.localizedDescription)
        }

        let timeout = min(max(request.timeoutSeconds ?? 120, 1), 600)
        let result = await CommandRunner.run(command: command, cwd: cwd, env: env, timeout: timeout)
        var output = Redactor.redact(result.output, values: values)
        if result.timedOut { output += "\n[cancelado tras \(timeout) s]" }

        let now = Date()
        for var meta in names.compactMap(secret(named:)) {
            meta.lastUsed = now
            update(meta)
        }
        record(outcome, exitCode: result.exitCode)
        return IPCResponse(output: output, exitCode: result.exitCode)
    }
}
