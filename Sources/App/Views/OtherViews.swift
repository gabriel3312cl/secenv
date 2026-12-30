import AppKit
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmClear = false

    var body: some View {
        Table(model.history) {
            TableColumn("Fecha") { entry in
                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
            }
            .width(min: 110, ideal: 130)
            TableColumn("Agente", value: \.client)
                .width(min: 80, ideal: 110)
            TableColumn("Secretos") { entry in
                Text(entry.secrets.joined(separator: ", ")).font(.system(.body, design: .monospaced))
            }
            TableColumn("Comando") { entry in
                Text(entry.command)
                    .font(.system(.body, design: .monospaced))
                    .help("\(entry.command)\n\n\(entry.cwd)")
            }
            .width(min: 160, ideal: 260)
            TableColumn("Resultado") { entry in
                HStack(spacing: 4) {
                    Image(systemName: entry.outcome.allowed ? "checkmark.circle" : "xmark.circle")
                        .foregroundStyle(entry.outcome.allowed ? .green : .red)
                    Text(entry.outcome.label)
                    if let code = entry.exitCode, code != 0 {
                        Text("(\(code))").foregroundStyle(.secondary)
                    }
                }
            }
            .width(min: 120, ideal: 150)
        }
        .overlay {
            if model.history.isEmpty {
                ContentUnavailableView("Sin actividad", systemImage: "clock",
                                       description: Text("Aquí aparece cada vez que un agente pide un secreto."))
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Borrar historial") { confirmClear = true }
                    .disabled(model.history.isEmpty)
            }
        }
        .confirmationDialog("¿Borrar todo el historial?", isPresented: $confirmClear) {
            Button("Borrar", role: .destructive) { model.clearHistory() }
        }
    }
}

struct PermissionsView: View {
    @EnvironmentObject private var model: AppModel

    private var withRules: [SecretMeta] {
        model.secrets.filter(\.trusted)
    }

    var body: some View {
        List {
            ForEach(withRules) { secret in
                Section(secret.name) {
                    if secret.trusted {
                        HStack {
                            Label("Confiable: cualquier comando", systemImage: "exclamationmark.shield")
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("Revocar") {
                                var meta = secret
                                meta.trusted = false
                                model.update(meta)
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if withRules.isEmpty {
                ContentUnavailableView("Sin secretos confiables", systemImage: "checkmark.shield",
                                       description: Text("Con la aprobación activada, todo uso pide confirmación."))
            }
        }
    }
}

struct ClientsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var copied: String?

    private var binary: String { PeerVerifier.expectedBinaryPath }

    private var claudeCommand: String {
        "claude mcp add --scope user secenv -- \"\(binary)\""
    }

    private var jsonConfig: String {
        """
        {
          "mcpServers": {
            "secenv": {
              "command": "\(binary)"
            }
          }
        }
        """
    }

    var body: some View {
        Form {
            Section {
                snippet(claudeCommand, id: "claude")
            } header: {
                Text("Claude Code")
            } footer: {
                Text("Pégalo en una terminal. Queda disponible en todas tus sesiones.")
            }

            Section {
                snippet(jsonConfig, id: "json")
            } header: {
                Text("Otros clientes (Cursor, Claude Desktop…)")
            } footer: {
                Text("Agrégalo al archivo de configuración MCP del cliente.")
            }

            Section {
                Toggle("Pedir aprobación antes de usar secretos", isOn: $model.requireApproval)
            } footer: {
                Text(model.requireApproval
                     ? "Se pregunta salvo para secretos confiables o comandos permitidos."
                     : "Los agentes usan los secretos sin preguntar. Todo queda en el historial y puedes bloquear SecEnv cuando quieras.")
            }

            Section {
                Toggle("Abrir SecEnv al iniciar sesión", isOn: Binding(
                    get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
            } footer: {
                Text("Los agentes solo pueden usar secretos mientras SecEnv está abierto. Si mueves la app, vuelve a registrar el servidor.")
            }
        }
        .formStyle(.grouped)
    }

    private func snippet(_ text: String, id: String) -> some View {
        HStack(alignment: .top) {
            Text(text)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied == id ? "Copiado" : "Copiar") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = id
            }
        }
    }
}

struct MenuBarContent: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var approvals: ApprovalCenter
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !approvals.pending.isEmpty {
                Text("Pendiente").font(.caption).foregroundStyle(.secondary)
                ForEach(approvals.pending) { request in
                    Button {
                        approvals.focus(request.id)
                    } label: {
                        HStack {
                            Image(systemName: "clock").foregroundStyle(.orange)
                            Text(request.secrets.joined(separator: ", "))
                                .font(.system(.body, design: .monospaced))
                            Spacer()
                            Text(request.client).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Divider()
            }

            Text("Reciente").font(.caption).foregroundStyle(.secondary)
            if model.history.isEmpty {
                Text("Sin actividad").foregroundStyle(.secondary)
            }
            ForEach(model.history.prefix(4)) { entry in
                HStack {
                    Image(systemName: entry.outcome.allowed ? "checkmark" : "xmark")
                        .foregroundStyle(entry.outcome.allowed ? .green : .red)
                    Text(entry.secrets.joined(separator: ", "))
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1)
                    Spacer()
                    Text(entry.date.formatted(.relative(presentation: .numeric)))
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
            }

            Divider()
            Button("Abrir SecEnv") {
                NSApp.setActivationPolicy(.regular)
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button(model.locked ? "Desbloquear" : "Bloquear todo") {
                Task { await model.toggleLock() }
            }
            Divider()
            Button("Salir de SecEnv") { NSApp.terminate(nil) }
        }
        .buttonStyle(.plain)
        .padding(12)
        .frame(width: 300)
    }
}
