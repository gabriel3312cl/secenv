import AppKit
import SwiftUI

struct ApprovalRequest: Identifiable {
    let id = UUID()
    let date = Date()
    let client: String
    let secrets: [String]
    let command: String
    let cwd: String
}

enum ApprovalDecision {
    case once, deny, timeout
}

/// Muestra una ventana flotante por solicitud. No toma el foco del teclado y no tiene botón
/// por defecto: un Enter tipeado en otra app nunca aprueba nada.
@MainActor
final class ApprovalCenter: ObservableObject {
    static let timeoutSeconds = 60

    @Published private(set) var pending: [ApprovalRequest] = []

    private var continuations: [UUID: CheckedContinuation<ApprovalDecision, Never>] = [:]
    private var panels: [UUID: NSPanel] = [:]

    func request(_ request: ApprovalRequest) async -> ApprovalDecision {
        await withCheckedContinuation { continuation in
            continuations[request.id] = continuation
            pending.append(request)
            show(request)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.timeoutSeconds))
                self?.resolve(request.id, .timeout)
            }
        }
    }

    func resolve(_ id: UUID, _ decision: ApprovalDecision) {
        guard let continuation = continuations.removeValue(forKey: id) else { return }
        pending.removeAll { $0.id == id }
        panels.removeValue(forKey: id)?.close()
        continuation.resume(returning: decision)
    }

    func denyAll() {
        for id in continuations.keys { resolve(id, .deny) }
    }

    func focus(_ id: UUID) {
        panels[id]?.orderFrontRegardless()
    }

    private func show(_ request: ApprovalRequest) {
        let view = ApprovalView(request: request) { [weak self] decision in
            self?.resolve(request.id, decision)
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 260),
            styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
            backing: .buffered, defer: false)
        panel.title = "SecEnv"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: view)
        panel.setContentSize(panel.contentView!.fittingSize)
        panel.center()
        let offset = CGFloat(panels.count * 24)
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX + offset, y: panel.frame.minY - offset))
        panels[request.id] = panel
        panel.orderFrontRegardless()
        NSSound.beep()
    }
}

struct ApprovalView: View {
    let request: ApprovalRequest
    let decide: (ApprovalDecision) -> Void

    @State private var remaining = ApprovalCenter.timeoutSeconds
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield")
                    .font(.title)
                    .foregroundStyle(.orange)
                Text("\(request.client) quiere usar \(request.secrets.count == 1 ? "un secreto" : "\(request.secrets.count) secretos")")
                    .font(.headline)
            }

            LabeledContent("Secretos") {
                Text(request.secrets.joined(separator: ", "))
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Comando").foregroundStyle(.secondary)
                ScrollView {
                    Text(request.command)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                Text("Directorio: \((request.cwd as NSString).abbreviatingWithTildeInPath)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("Se deniega en \(remaining) s")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Denegar", role: .cancel) { decide(.deny) }
                Button("Permitir una vez") { decide(.once) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onReceive(tick) { _ in remaining = max(remaining - 1, 0) }
    }
}
