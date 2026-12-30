import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case secrets = "Secretos"
    case history = "Historial"
    case permissions = "Permisos"
    case clients = "Clientes"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .secrets: "key"
        case .history: "clock.arrow.circlepath"
        case .permissions: "checkmark.shield"
        case .clients: "powerplug"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selection: SidebarItem? = .secrets

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                Label(item.rawValue, systemImage: item.icon).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 170)
        } detail: {
            VStack(spacing: 0) {
                if let error = model.serverError {
                    Label("El servidor local no arrancó: \(error)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(.red.opacity(0.1))
                }
                if model.locked {
                    Label("SecEnv está bloqueado: toda solicitud se deniega.", systemImage: "lock.fill")
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(.orange.opacity(0.15))
                }
                switch selection ?? .secrets {
                case .secrets: SecretsView()
                case .history: HistoryView()
                case .permissions: PermissionsView()
                case .clients: ClientsView()
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await model.toggleLock() }
                } label: {
                    Label(model.locked ? "Desbloquear" : "Bloquear todo",
                          systemImage: model.locked ? "lock.open" : "lock")
                }
            }
        }
    }
}
