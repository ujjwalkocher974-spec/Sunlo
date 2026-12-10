import SwiftUI

/// The five main sections of the app. Listen and Channels are placeholders
/// until their phases are built.
struct RootView: View {
    @AppStorage("appearance") private var appearanceRaw = Appearance.dark.rawValue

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
            Tab("Settings", systemImage: "gearshape") {
                SettingsView()
            }
        }
        .tint(Color.accentColor)
        .preferredColorScheme((Appearance(rawValue: appearanceRaw) ?? .dark).colorScheme)
    }
}

private struct PlaceholderScreen: View {
    let title: String
    let symbol: String
    let phase: Int
    let blurb: String

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Space.xl) {
                Spacer()

                Image(systemName: symbol)
                    .font(.system(size: 52, weight: .regular))
                    .foregroundStyle(Color.accentColor)
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 110, height: 110)
                    .glassEffect(.regular, in: Circle())

                Text(blurb)
                    .font(.body)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Space.xxl)

                Text("Coming in Phase \(phase)")
                    .font(.footnote.weight(.bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .foregroundStyle(Color.accentColor)
                    .glassEffect(.regular.tint(Color.accentColor.opacity(0.25)), in: Capsule())

                Spacer()
            }
            .frame(maxWidth: .infinity)
            .background { AppBackground() }
            .navigationTitle(title)
        }
    }
}
