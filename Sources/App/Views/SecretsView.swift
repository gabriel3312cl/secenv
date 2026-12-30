import AppKit
import SwiftUI

struct SecretsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selection: String?
    @State private var search = ""
    @State private var showingNew = false

    private var filtered: [SecretMeta] {
        guard !search.isEmpty else { return model.secrets }
        return model.secrets.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.description.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(filtered, selection: $selection) { secret in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(secret.name).font(.system(.body, design: .monospaced))
                        Text(lastUsedText(secret.lastUsed))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .tag(secret.name)
                }
                .searchable(text: $search, placement: .sidebar, prompt: "Buscar")
                .overlay {
                    if model.secrets.isEmpty {
                        ContentUnavailableView {
                            Label("Agrega tu primer secreto", systemImage: "key")
                        } description: {
                            Text("Los valores se guardan en el Llavero y los agentes solo ven el nombre.")
                        } actions: {
                            Button("Nuevo secreto") { showingNew = true }
                        }
                    }
                }
            }
            .frame(minWidth: 220, idealWidth: 250, maxWidth: 340)

            Group {
                if let name = selection, let secret = model.secret(named: name) {
                    SecretDetail(name: secret.name, onDelete: { selection = nil })
                        .id(secret.name)
                } else {
                    Text("Elige un secreto")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingNew = true
                } label: {
                    Label("Nuevo secreto", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingNew) {
            NewSecretSheet { name in selection = name }
        }
    }

    private func lastUsedText(_ date: Date?) -> String {
        guard let date else { return "Nunca usado" }
        return "Usado " + date.formatted(.relative(presentation: .named))
    }
}

struct SecretDetail: View {
    @EnvironmentObject private var model: AppModel
    let name: String
    let onDelete: () -> Void

    /// Siempre lee y escribe en el modelo, para no pisar cambios hechos desde una aprobación.
    private var binding: Binding<SecretMeta> {
        Binding(
            get: { model.secret(named: name) ?? SecretMeta(name: name, description: "") },
            set: { model.update($0) })
    }

    private var secret: SecretMeta { binding.wrappedValue }

    @State private var revealed: String?
    @State private var newValue = ""
    @State private var editingValue = false
    @State private var error: String?
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Nombre") {
                    Text(secret.name)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                }
                TextField("Descripción para el agente", text: binding.description, axis: .vertical)
                    .lineLimit(1...3)
            } footer: {
                Text("El agente lee esta descripción para decidir cuándo usar el secreto.")
            }

            Section("Valor") {
                HStack {
                    Text(revealed ?? String(repeating: "•", count: 16))
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        if revealed != nil { revealed = nil } else { Task { await reveal() } }
                    } label: {
                        Image(systemName: revealed == nil ? "eye" : "eye.slash")
                    }
                    .help(revealed == nil ? "Mostrar" : "Ocultar")
                    Button {
                        Task { await copy() }
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .help("Copiar")
                }
                .buttonStyle(.borderless)

                if editingValue {
                    SecureField("Nuevo valor", text: $newValue)
                    HStack {
                        Spacer()
                        Button("Cancelar") { editingValue = false; newValue = "" }
                        Button("Guardar valor") { saveValue() }
                            .disabled(newValue.isEmpty)
                    }
                } else {
                    Button("Cambiar valor…") { editingValue = true }
                }
            }

            Section {
                Picker("Aprobación", selection: binding.trusted) {
                    Text("Preguntar siempre").tag(false)
                    Text("Confiable").tag(true)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(secret.trusted
                     ? "Cualquier comando puede usar este secreto sin preguntarte."
                     : "Pregunta cada vez, si la aprobación está activada en Clientes.")
            }

            Section {
                Button("Eliminar secreto", role: .destructive) { confirmDelete = true }
            }
        }
        .formStyle(.grouped)
        .alert("Error", isPresented: .constant(error != nil)) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
        .confirmationDialog("¿Eliminar \(secret.name)?", isPresented: $confirmDelete) {
            Button("Eliminar", role: .destructive) {
                model.deleteSecret(secret.name)
                onDelete()
            }
        } message: {
            Text("Se borra también del Llavero. No se puede deshacer.")
        }
    }

    private func saveValue() {
        do {
            try model.setValue(newValue, for: secret.name)
            newValue = ""
            editingValue = false
            revealed = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func reveal() async {
        guard await Biometrics.authenticate("mostrar \(secret.name)") else { return }
        do { revealed = try Keychain.get(secret.name) ?? "" } catch { self.error = error.localizedDescription }
    }

    private func copy() async {
        guard await Biometrics.authenticate("copiar \(secret.name)") else { return }
        do {
            let value = try Keychain.get(secret.name) ?? ""
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            // Limpia el portapapeles a los 60 s si sigue teniendo el secreto.
            let changeCount = NSPasteboard.general.changeCount
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                if NSPasteboard.general.changeCount == changeCount { NSPasteboard.general.clearContents() }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct NewSecretSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let onCreate: (String) -> Void

    @State private var name = ""
    @State private var description = ""
    @State private var value = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Nuevo secreto").font(.headline)
            Form {
                TextField("Nombre", text: $name, prompt: Text("GITHUB_TOKEN"))
                    .font(.system(.body, design: .monospaced))
                    .onChange(of: name) { name = name.uppercased().replacingOccurrences(of: " ", with: "_") }
                TextField("Descripción", text: $description, prompt: Text("Token personal, permisos de repo"))
                SecureField("Valor", text: $value)
            }
            if let error {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Crear secreto", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.isEmpty || value.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func create() {
        do {
            try model.addSecret(name: name, description: description, value: value)
            onCreate(name)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
