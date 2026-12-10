import SwiftData
import SwiftUI

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Transcript.createdAt, order: .reverse) private var transcripts: [Transcript]
    @State private var search = ""

    private var filtered: [Transcript] {
        guard !search.isEmpty else { return transcripts }
        return transcripts.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.channel.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    StorageSummary(transcripts: transcripts)
                }
                Section("Transcripts") {
                    if filtered.isEmpty {
                        ContentUnavailableView(
                            search.isEmpty ? "No transcripts yet" : "No matches",
                            systemImage: "text.quote",
                            description: Text(search.isEmpty
                                              ? "Transcripts you make are saved here, so you never have to redo them."
                                              : "Try a different word.")
                        )
                    }
                    ForEach(filtered) { transcript in
                        NavigationLink(value: transcript) {
                            TranscriptRow(transcript: transcript)
                        }
                    }
                    .onDelete(perform: delete)
                }
            }
            .navigationTitle("Library")
            .navigationDestination(for: Transcript.self) { transcript in
                TranscriptView(transcript: transcript)
            }
            .searchable(text: $search, prompt: "Search transcripts")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
        }
    }

    private func delete(at offsets: IndexSet) {
        let items = offsets.map { filtered[$0] }
        for item in items { context.delete(item) }
        try? context.save()
    }
}

private struct StorageSummary: View {
    let transcripts: [Transcript]
    @State private var modelBytes: Int64 = 0

    var body: some View {
        let transcriptBytes = transcripts.reduce(Int64(0)) { $0 + Int64($1.segmentsData.count) }
        VStack(alignment: .leading, spacing: 8) {
            Label("Storage used", systemImage: "internaldrive")
                .font(.headline)
            LabeledContent("Transcripts (\(transcripts.count))", value: ByteFormat.string(transcriptBytes))
            LabeledContent("Speech models", value: ByteFormat.string(modelBytes))
            LabeledContent("Saved audio", value: "Phase 2")
        }
        .font(.subheadline)
        .padding(.vertical, 4)
        .task {
            modelBytes = await Task.detached { DiskUsage.size(of: ModelManager.modelsBase) }.value
        }
    }
}
