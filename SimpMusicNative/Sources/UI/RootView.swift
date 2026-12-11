import SwiftUI

/// SimpMusic's shell: content behind a floating mini player and a floating capsule tab bar
/// (Início / Biblioteca) with the round search button beside it.
struct RootView: View {
    enum Tab { case home, mix, analytics, library, search }
    @EnvironmentObject private var player: PlayerEngine
    @State private var tab: Tab = .home
    @State private var showPlayer = false
    /// `-ui-screen localplaylist`: a sample playlist opened on its own page (screenshots).
    @State private var demoPlaylist: UUID?

    /// Screenshot runs (GitHub Actions): `-ui-tab library|search`, `-ui-player`, `-ui-style <style>`,
    /// `-ui-demo` (a sample song in the queue so the player has something to show; nothing plays).
    private static let args = ProcessInfo.processInfo.arguments
    private static func arg(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.background.ignoresSafeArea()
            Group {
                switch tab {
                case .home: NavigationStack { HomeView() }
                case .mix: NavigationStack { MixForYouView() }
                case .analytics: NavigationStack { StatsView(showsBack: false) }
                case .library: NavigationStack { LibraryView() }
                case .search: NavigationStack { SearchView() }
                }
            }
            VStack(spacing: 10) {
                if player.current != nil {
                    MiniPlayer { showPlayer = true }
                }
                TabBar(tab: $tab)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
        }
        .tint(Theme.seed)
        .onAppear {
            if let style = Self.arg("-ui-style") { UserDefaults.standard.set(style, forKey: "player.style") }
            if Self.args.contains("-ui-demo") { player.loadDemo() }
            if Self.args.contains("-ui-video") { player.showVideoLayoutForScreenshot() }
            switch Self.arg("-ui-tab") {
            case "library": tab = .library
            case "search": tab = .search
            case "analytics": Library.shared.demoPlays(); tab = .analytics
            default: break
            }
            if Self.arg("-ui-screen") == "localplaylist" { demoPlaylist = Library.shared.demoPlaylist() }
            if Self.args.contains("-ui-player") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { showPlayer = true } }
        }
        .routerSheets(enabled: !showPlayer)
        .fullScreenCover(isPresented: Binding(get: { demoPlaylist != nil }, set: { if !$0 { demoPlaylist = nil } })) {
            NavigationStack { LocalPlaylistView(id: demoPlaylist ?? UUID()) }.environmentObject(player)
                .environmentObject(Library.shared).environmentObject(Downloads.shared)
        }
        .fullScreenCover(isPresented: $showPlayer) { PlayerView().routerSheets() }
        #if DEBUG
        // Test hook for headless simulator runs: `simctl launch … -debugScreen applog`.
        .sheet(isPresented: .constant(UserDefaults.standard.string(forKey: "debugScreen")?.hasPrefix("applog") == true)) {
            NavigationStack { AppLogView() }
        }
        .sheet(isPresented: .constant(UserDefaults.standard.string(forKey: "debugScreen")?.hasPrefix("artist:") == true)) {
            let id = String(UserDefaults.standard.string(forKey: "debugScreen")!.dropFirst(7))
            NavigationStack {
                if id.hasPrefix("MPAD") { MoreAlbumsView(browseId: id, params: "ggMIegYIARoCAQI%3D") } else { ArtistView(browseId: id, fallbackName: "") }
            }.environmentObject(PlayerEngine.shared)
        }
        .sheet(isPresented: .constant(UserDefaults.standard.string(forKey: "debugScreen")?.hasPrefix("browse:") == true)) {
            // `browse:<browseId>[|params]` or `mood:<params>` style hook for headless tests.
            let raw = String(UserDefaults.standard.string(forKey: "debugScreen")!.dropFirst(7)).split(separator: "|").map(String.init)
            NavigationStack { BrowseView(browseId: raw[0], params: raw.count > 1 ? raw[1] : nil, title: nil) }.environmentObject(PlayerEngine.shared)
        }
        .sheet(isPresented: .constant(UserDefaults.standard.string(forKey: "debugScreen")?.hasPrefix("album:") == true)) {
            NavigationStack { AlbumView(browseId: String(UserDefaults.standard.string(forKey: "debugScreen")!.dropFirst(6))) }.environmentObject(PlayerEngine.shared)
        }
        .sheet(isPresented: .constant(UserDefaults.standard.string(forKey: "debugScreen")?.hasPrefix("playlist:") == true)) {
            NavigationStack { PlaylistView(playlistId: String(UserDefaults.standard.string(forKey: "debugScreen")!.dropFirst(9))) }.environmentObject(PlayerEngine.shared)
        }
        .sheet(isPresented: .constant(UserDefaults.standard.string(forKey: "debugScreen") == "stats")) {
            NavigationStack { StatsView().onAppear { Library.shared.demoPlays() } }.environmentObject(PlayerEngine.shared)
                .environmentObject(Library.shared).environmentObject(Downloads.shared)
        }
        // `wrapped:<card>` opens the reel paused at a card over 45 days of sample history;
        // `wrapped-empty` shows the not-enough-data screen.
        .fullScreenCover(isPresented: .constant(UserDefaults.standard.string(forKey: "debugScreen")?.hasPrefix("wrapped") == true)) {
            let raw = UserDefaults.standard.string(forKey: "debugScreen")!
            WrappedView(startCard: Int(raw.split(separator: ":").last ?? "") ?? 0, paused: true)
                .onAppear { if raw.hasPrefix("wrapped:") { Library.shared.demoPlays(days: 45) } }
        }
        .sheet(isPresented: .constant(UserDefaults.standard.string(forKey: "debugScreen")?.hasPrefix("mood:") == true)) {
            NavigationStack { MoodView(params: String(UserDefaults.standard.string(forKey: "debugScreen")!.dropFirst(5)), fallbackTitle: "") }.environmentObject(PlayerEngine.shared)
        }
        #endif
        .alert("Erro", isPresented: Binding(get: { player.errorMessage != nil }, set: { if !$0 { player.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(player.errorMessage ?? "") }
    }
}

private struct TabBar: View {
    @Binding var tab: RootView.Tab
    @ObservedObject private var account = Account.shared
    @AppStorage("history.tracking") private var tracking = true

    /// AppBottomNavigationBar: Home, Mix (only signed in to YouTube), Analytics (only while local
    /// tracking is on), Library; Search is the round button. A tab that goes away sends its page home.
    private var tabs: [(RootView.Tab, String, String)] {
        var out: [(RootView.Tab, String, String)] = [(.home, "house.fill", "Início")]
        if account.isSignedIn { out.append((.mix, "dot.radiowaves.left.and.right", "Mix")) }
        if tracking { out.append((.analytics, "chart.xyaxis.line", "Estatísticas")) }
        out.append((.library, "music.note.list", "Biblioteca"))
        return out
    }

    private var itemWidth: CGFloat { tabs.count <= 2 ? 100 : tabs.count == 3 ? 84 : 70 }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(tabs, id: \.0) { t in item(t.0, t.1, t.2) }
            }
            .padding(6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.06)))
            Button { tab = .search } label: {
                Image(icon: "magnifyingglass").font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(tab == .search ? Theme.seed : .white)
                    .frame(width: 60, height: 60)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.06)))
            }
        }
        .onChange(of: account.isSignedIn) { signedIn in if !signedIn, tab == .mix { tab = .home } }
        .onChange(of: tracking) { on in if !on, tab == .analytics { tab = .home } }
    }

    private func item(_ value: RootView.Tab, _ icon: String, _ title: String) -> some View {
        Button { tab = value } label: {
            VStack(spacing: 2) {
                Image(icon: icon).font(.system(size: 20, weight: .semibold))
                Text(title).font(Theme.poppins(12, .medium))
            }
            .foregroundStyle(tab == value ? Theme.seed : Color.white.opacity(0.85))
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: itemWidth, height: 48)
            .background(tab == value ? Color.white.opacity(0.08) : .clear, in: Capsule())
        }
    }
}
