import SwiftUI

/// The four main sections of the app. Listen and Channels are placeholders
/// until their phases are built.
struct RootView: View {
    var body: some View {
        TabView {
            Tab("Transcribe", systemImage: "text.quote") {
                TranscribeView()
            }
            Tab("Listen", systemImage: "headphones") {
                PlaceholderScreen(
                    title: "Listen",
                    symbol: "headphones",
                    phase: 2,
                    blurb: "Play any video as audio, with the screen locked, a sleep timer, and saving to Files."
                )
            }
            Tab("Channels", systemImage: "dot.radiowaves.left.and.right") {
                PlaceholderScreen(
                    title: "Channels",
                    symbol: "dot.radiowaves.left.and.right",
                    phase: 3,
                    blurb: "Add channels and tap Refresh to see what's new. Nothing runs in the background."
                )
            }
            Tab("Library", systemImage: "books.vertical") {
                LibraryView()
            }
        }
    }
}

private struct PlaceholderScreen: View {
    let title: String
    let symbol: String
    let phase: Int
    let blurb: String
    var showsBuildInfo = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()

                Image(systemName: symbol)
                    .font(.system(size: 56, weight: .regular))
                    .foregroundStyle(.tint)
                    .symbolRenderingMode(.hierarchical)

                Text(blurb)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)

                Text("Coming in Phase \(phase)")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.tint.opacity(0.12), in: Capsule())
                    .foregroundStyle(.tint)

                Spacer()

                if showsBuildInfo {
                    BuildInfoCard()
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                }
            }
            .frame(maxWidth: .infinity)
            .navigationTitle(title)
        }
    }
}
