import SwiftUI

/// The five main sections of the app. A mini player sits above the tabs
/// whenever something is loaded.
struct RootView: View {
    @AppStorage("appearance") private var appearanceRaw = Appearance.dark.rawValue
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var player = AudioPlayer.shared
    @Bindable private var router = AppRouter.shared

    var body: some View {
        TabView(selection: $router.tab) {
            Tab("Transcribe", systemImage: "text.quote", value: AppRouter.TabID.transcribe) {
                TranscribeView().withMiniPlayer()
            }
            Tab("Listen", systemImage: "headphones", value: AppRouter.TabID.listen) {
                ListenView().withMiniPlayer()
            }
            Tab("Channels", systemImage: "dot.radiowaves.left.and.right", value: AppRouter.TabID.channels) {
                ChannelsView().withMiniPlayer()
            }
            .badge(ChannelStore.shared.newCount)
            Tab("Library", systemImage: "books.vertical", value: AppRouter.TabID.library) {
                LibraryView().withMiniPlayer()
            }
            Tab("Settings", systemImage: "gearshape", value: AppRouter.TabID.settings) {
                SettingsView().withMiniPlayer()
            }
        }
        .tint(Color.accentColor)
        .sheet(isPresented: $player.showFullPlayer) {
            NowPlayingView()
                .presentationDragIndicator(.visible)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { player.saveHistoryNow() }
        }
        .preferredColorScheme((Appearance(rawValue: appearanceRaw) ?? .dark).colorScheme)
    }
}

extension View {
    /// Shows the glass "now playing" bar above the tab bar.
    func withMiniPlayer() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            MiniPlayerBar()
                .animation(Theme.motion, value: AudioPlayer.shared.item?.videoID)
        }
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
