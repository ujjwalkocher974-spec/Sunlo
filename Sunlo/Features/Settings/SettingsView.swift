import SwiftUI

struct SettingsView: View {
    var body: some View {
        Form {
            Section {
                ForEach(SpeechModel.allCases) { model in
                    ModelRow(model: model)
                }
            } header: {
                Text("Speech model")
            } footer: {
                Text("Used only when a video has no YouTube captions for the language you pick. A model downloads once and stays on your iPhone. You can switch any time; your transcripts are kept.")
            }

            Section("This build") {
                BuildInfoCard()
                    .listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle("Settings")
        .onAppear { ModelManager.shared.refresh() }
    }
}

private struct ModelRow: View {
    let model: SpeechModel
    @State private var confirmDelete = false

    var body: some View {
        let manager = ModelManager.shared
        let status = manager.status(model)
        let isSelected = manager.selected == model

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    manager.selected = model
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.title).font(.headline)
                            Text(model.sizeLabel).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                switch status {
                case .downloaded:
                    Button("Delete", role: .destructive) { confirmDelete = true }
                        .buttonStyle(.borderless)
                case .downloading(_):
                    Text("Downloading…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .notDownloaded, .failed(_):
                    Button("Download") {
                        Task { await manager.download(model) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Text(model.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)

            if case .downloading(let fraction) = status {
                ProgressView(value: fraction)
                Text("Keep Sunlo open until it finishes. Wi-Fi recommended.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if case .failed(let message) = status {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if status == .downloaded {
                Label("On this iPhone", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog("Delete the \(model.title) model?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete \(model.sizeLabel)", role: .destructive) { manager.delete(model) }
        } message: {
            Text("Your transcripts are kept. Sunlo will offer to download it again when it's needed.")
        }
    }
}
