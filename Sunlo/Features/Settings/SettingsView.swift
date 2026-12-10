import SwiftData
import SwiftUI

struct SettingsView: View {
    @Query private var transcripts: [Transcript]
    @AppStorage("appearance") private var appearanceRaw = Appearance.dark.rawValue
    @State private var offerDelete: SpeechModel?
    @State private var audioBytes: Int64 = 0
    @State private var modelBytes: Int64 = 0
    @State private var confirmDeleteAudio = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Space.l) {
                    SectionTitle("Appearance")
                    appearancePicker

                    SectionTitle("Speech model")
                    Text("Used only when a video has no YouTube captions in the language you pick. Download or delete any model whenever you like. Your transcripts are always kept.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(SpeechModel.allCases) { model in
                        ModelCard(model: model) { downloaded in
                            ModelManager.shared.selected = downloaded
                            offerDelete = SpeechModel.allCases.first {
                                $0 != downloaded && ModelManager.shared.isDownloaded($0)
                            }
                        }
                    }

                    SectionTitle("Storage")
                    storageCard

                    SectionTitle("This build")
                    BuildInfoCard()
                }
                .padding()
                .padding(.bottom, Theme.Space.xl)
            }
            .appScreen()
            .navigationTitle("Settings")
            .onAppear {
                ModelManager.shared.refresh()
                refreshStorage()
            }
            .onChange(of: ModelManager.shared.statuses) { _, _ in refreshStorage() }
            .alert("Delete the \(offerDelete?.title ?? "") model?",
                   isPresented: Binding(get: { offerDelete != nil }, set: { if !$0 { offerDelete = nil } }),
                   presenting: offerDelete) { old in
                Button("Delete \(old.sizeLabel)", role: .destructive) {
                    ModelManager.shared.delete(old)
                    refreshStorage()
                }
                Button("Keep both", role: .cancel) {}
            } message: { old in
                Text("The new model is ready and selected. You can free \(old.sizeLabel) by deleting \(old.title). You can download it again any time.")
            }
            .confirmationDialog("Delete all saved audio?", isPresented: $confirmDeleteAudio, titleVisibility: .visible) {
                Button("Delete \(ByteFormat.string(audioBytes))", role: .destructive) {
                    AudioLibrary.deleteAll()
                    refreshStorage()
                }
            } message: {
                Text("Transcripts are kept. The audio downloads again the next time you press play.")
            }
        }
    }

    private var appearancePicker: some View {
        HStack(spacing: Theme.Space.s) {
            ForEach(Appearance.allCases) { appearance in
                let selected = appearanceRaw == appearance.rawValue
                Button {
                    withAnimation(Theme.motion) { appearanceRaw = appearance.rawValue }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: appearance.symbol)
                            .font(.title3)
                        Text(appearance.label)
                            .font(.footnote.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Space.m)
                    .foregroundStyle(selected ? Color.white : Theme.textPrimary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .glassEffect(selected ? Glass.regular.tint(Color.accentColor).interactive() : Glass.regular.interactive(),
                             in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private var storageCard: some View {
        let transcriptBytes = transcripts.reduce(Int64(0)) { $0 + Int64($1.segmentsData.count) }
        return VStack(alignment: .leading, spacing: Theme.Space.m) {
            StorageLine(symbol: "text.quote", title: "Transcripts (\(transcripts.count))", value: ByteFormat.string(transcriptBytes))
            StorageLine(symbol: "waveform", title: "Saved audio", value: ByteFormat.string(audioBytes))
            StorageLine(symbol: "cpu", title: "Speech models", value: ByteFormat.string(modelBytes))
            Divider().overlay(Theme.border)
            StorageLine(symbol: "internaldrive", title: "Total",
                        value: ByteFormat.string(transcriptBytes + audioBytes + modelBytes))
                .fontWeight(.semibold)
            if audioBytes > 0 {
                Button(role: .destructive) {
                    confirmDeleteAudio = true
                } label: {
                    Label("Delete all saved audio", systemImage: "trash")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass)
                .padding(.top, Theme.Space.xs)
            }
            Text("Saved audio is in the Files app: On My iPhone → Sunlo → Audio.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
        .glassCard()
    }

    private func refreshStorage() {
        Task {
            let numbers = await Task.detached {
                (AudioLibrary.totalSize(), DiskUsage.size(of: ModelManager.modelsBase))
            }.value
            audioBytes = numbers.0
            modelBytes = numbers.1
        }
    }
}

private struct StorageLine: View {
    let symbol: String
    let title: String
    let value: String

    var body: some View {
        HStack {
            Label(title, systemImage: symbol)
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            Text(value)
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
        }
        .font(.subheadline)
    }
}

private struct ModelCard: View {
    let model: SpeechModel
    let onDownloaded: (SpeechModel) -> Void
    @State private var expanded = false
    @State private var confirmDelete = false

    var body: some View {
        let manager = ModelManager.shared
        let isSelected = manager.selected == model

        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Button {
                withAnimation(Theme.motion) { manager.selected = model }
            } label: {
                HStack(alignment: .top, spacing: Theme.Space.m) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(isSelected ? Color.accentColor : Theme.textSecondary)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(model.title)
                                .font(.headline)
                                .foregroundStyle(Theme.textPrimary)
                            if model == .turbo {
                                Text("Recommended")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.2), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        Text("\(model.sizeLabel) · \(model.detail)")
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            statusRow

            DisclosureGroup(isExpanded: $expanded) {
                KnowMore(model: model)
                    .padding(.top, Theme.Space.s)
            } label: {
                Text("Know more")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(Color.accentColor)
        }
        .glassCard()
        .animation(Theme.motion, value: expanded)
        .confirmationDialog("Delete the \(model.title) model?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete \(model.sizeLabel)", role: .destructive) { manager.delete(model) }
        } message: {
            Text("Your transcripts are kept. You can download it again any time.")
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        switch ModelManager.shared.status(model) {
        case .downloaded:
            HStack {
                Label("On this iPhone", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.green)
                Spacer()
                Button("Delete", role: .destructive) { confirmDelete = true }
                    .buttonStyle(.glass)
            }
        case .downloading(let fraction):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Downloading…")
                    Spacer()
                    Text("\(Int(fraction * 100))%").monospacedDigit()
                }
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                ProgressView(value: fraction)
                    .tint(Color.accentColor)
                Text("Keep Sunlo open until it finishes. Wi-Fi recommended.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        case .notDownloaded:
            HStack {
                Text("Not downloaded")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                downloadButton(label: "Download")
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                downloadButton(label: "Try again")
            }
        }
    }

    private func downloadButton(label: String) -> some View {
        Button {
            Task {
                await ModelManager.shared.download(model)
                if ModelManager.shared.isDownloaded(model) { onDownloaded(model) }
            }
        } label: {
            Label("\(label) · \(model.sizeLabel)", systemImage: "arrow.down.circle.fill")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.glassProminent)
        .tint(Color.accentColor)
    }
}

private struct KnowMore: View {
    let model: SpeechModel

    private var spaceRating: Int {
        switch model {
        case .turbo: 4
        case .maximum: 3
        case .turboFull: 1
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            RatingRow(title: "Speed", value: model.speed)
            RatingRow(title: "Accuracy", value: model.accuracy)
            RatingRow(title: "Space", value: spaceRating, text: model.sizeLabel)
            ForEach(model.knowMore, id: \.title) { item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(item.text)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct RatingRow: View {
    let title: String
    let value: Int
    var text: String?

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 76, alignment: .leading)
            HStack(spacing: 4) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule()
                        .fill(index < value ? Color.accentColor : Theme.border)
                        .frame(width: 18, height: 6)
                }
            }
            if let text {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}
