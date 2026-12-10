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
                if filtered.isEmpty {
                    ContentUnavailableView(
                        search.isEmpty ? "No transcripts yet" : "No matches",
                        systemImage: "text.quote",
                        description: Text(search.isEmpty
                                          ? "Transcripts you make are saved here, so you never have to redo them."
                                          : "Try a different word.")
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                ForEach(filtered) { transcript in
                    // The hidden link keeps the glass card free of the grey arrow.
                    ZStack {
                        NavigationLink(value: transcript) { EmptyView() }
                            .opacity(0)
                        TranscriptRow(transcript: transcript)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                }
                .onDelete(perform: delete)
            }
            .listStyle(.plain)
            .appScreen()
            .navigationTitle("Library")
            .navigationDestination(for: Transcript.self) { transcript in
                TranscriptView(transcript: transcript)
            }
            .searchable(text: $search, prompt: "Search transcripts")
        }
    }

    private func delete(at offsets: IndexSet) {
        let items = offsets.map { filtered[$0] }
        for item in items {
            let videoID = item.videoID
            context.delete(item)
            // Remove the saved audio too, unless another transcript uses it.
            if !transcripts.contains(where: { $0.videoID == videoID && !items.contains($0) }) {
                AudioLibrary.delete(videoID: videoID)
            }
        }
        try? context.save()
    }
}
