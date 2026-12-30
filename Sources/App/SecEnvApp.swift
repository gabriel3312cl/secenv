import SwiftUI

@main
struct SecEnvApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("SecEnv", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.approvals)
                .frame(minWidth: 820, minHeight: 480)
                // Con la ventana abierta la app aparece en el Dock; al cerrarla queda solo en la barra de menús.
                .onAppear { NSApp.setActivationPolicy(.regular) }
                .onDisappear { NSApp.setActivationPolicy(.accessory) }
        }

        MenuBarExtra {
            MenuBarContent()
                .environmentObject(model)
                .environmentObject(model.approvals)
        } label: {
            MenuBarLabel(approvals: model.approvals, locked: model.locked)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var approvals: ApprovalCenter
    let locked: Bool

    var body: some View {
        if locked {
            Image(systemName: "lock.fill")
        } else if approvals.pending.isEmpty {
            Image(systemName: "key")
        } else {
            Label("\(approvals.pending.count)", systemImage: "key.fill")
                .labelStyle(.titleAndIcon)
        }
    }
}
