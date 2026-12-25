import SwiftUI
import MusicKit

// MARK: - BUILD187 #6：App 内选歌页
//
// iOS 不允许把「音乐」App 的界面嵌进来，这里用 MusicKit 自己做一页：
// 正在播放（封面、进度、上一首 / 播放 / 下一首）、我的歌单、最近播放、为你推荐、搜索。
// 点哪一项都交给系统「音乐」播放器（SystemMusicPlayer）放：锁屏、进训练页、切后台都不断，首页唱片跟着转。
// 没有 Apple Music 订阅：资料库里的歌单和歌照常能放；推荐和曲库搜索需要订阅，旁边给系统的订阅入口。
// 需要在开发者后台给 App ID 打开 MusicKit 服务（曲库请求要用到开发者令牌，系统自动处理）。

struct BojiMusicPickerSheet: View {
    @ObservedObject private var music = BojiMusicCenter.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bojiTheme) private var theme

    @State private var canPlayCatalog = false
    @State private var canOfferSubscription = false
    @State private var showOffer = false
    @State private var playlists: [Tile] = []
    @State private var recent: [Tile] = []
    @State private var recommendations: [(title: String, tiles: [Tile])] = []
    @State private var loading = true
    @State private var searchText = ""
    @State private var searchSongs: MusicItemCollection<Song> = []
    @State private var searchPlaylists: [Tile] = []
    @State private var searching = false

    /// 横排里的一格（专辑 / 歌单 / 电台统一成一种样子）。
    struct Tile: Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let artwork: Artwork?
        let play: @MainActor () async -> Void
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                        nowPlaying
                        if loading && playlists.isEmpty && recent.isEmpty {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 30)
                        }
                        shelf("我的歌单", playlists, empty: loading ? nil : "资料库里还没有歌单")
                        if !recent.isEmpty { shelf("最近播放", recent) }
                        ForEach(Array(recommendations.enumerated()), id: \.offset) { _, group in
                            shelf(group.title, group.tiles)
                        }
                        if !canPlayCatalog { subscriptionHint }
                        openMusicApp
                    } else {
                        searchResults
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("选择音乐")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: canPlayCatalog ? "搜索歌曲、歌单" : "搜索资料库里的歌")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .musicSubscriptionOffer(isPresented: $showOffer)
        .task { await loadShelves() }
        .task(id: searchText) { await runSearch() }
    }

    // MARK: 正在播放

    private var nowPlaying: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                Group {
                    if let artwork = music.artwork {
                        ArtworkImage(artwork, width: 72, height: 72)
                    } else {
                        Image(systemName: "music.note")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .frame(width: 72, height: 72)
                            .background(theme.accent.opacity(0.14))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)

                VStack(alignment: .leading, spacing: 3) {
                    Text(music.title ?? "还没有在放歌")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BojiColor.textPrimary)
                        .lineLimit(1)
                    Text(music.artist ?? (music.hasTrack ? "" : "从下面挑一张歌单开始"))
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            if music.hasTrack {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let player = SystemMusicPlayer.shared
                    let elapsed = max(0, player.playbackTime)
                    let total = currentDuration ?? 0
                    VStack(spacing: 5) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(BojiColor.textPrimary.opacity(0.1))
                                Capsule().fill(BojiColor.textPrimary.opacity(0.75))
                                    .frame(width: total > 0 ? geo.size.width * CGFloat(min(1, elapsed / total)) : 0)
                            }
                        }
                        .frame(height: 4)
                        HStack {
                            Text(Self.clock(elapsed))
                            Spacer()
                            Text(total > 0 ? "-" + Self.clock(max(0, total - elapsed)) : "")
                        }
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(BojiColor.textTertiary)
                    }
                }
            }

            HStack(spacing: 44) {
                transport("backward.fill", size: 20, enabled: music.hasTrack, label: "上一首") { await music.previous() }
                transport(music.isPlaying ? "pause.fill" : "play.fill", size: 30, enabled: music.hasTrack, label: music.isPlaying ? "暂停" : "播放") {
                    await music.togglePlay()
                }
                transport("forward.fill", size: 20, enabled: music.hasTrack, label: "下一首") { await music.next() }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(18)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var currentDuration: TimeInterval? {
        guard let item = SystemMusicPlayer.shared.queue.currentEntry?.item else { return nil }
        switch item {
        case .song(let song): return song.duration
        case .musicVideo(let video): return video.duration
        @unknown default: return nil
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func transport(_ symbol: String, size: CGFloat, enabled: Bool, label: String, action: @escaping () async -> Void) -> some View {
        Button {
            BojiHaptics.tick()
            Task { await action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(BojiColor.textPrimary.opacity(enabled ? 1 : 0.25))
                .contentTransition(.bojiReplace)
                .frame(width: 48, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bojiTap)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    // MARK: 横排

    @ViewBuilder
    private func shelf(_ title: String, _ tiles: [Tile], empty: String? = nil) -> some View {
        if !tiles.isEmpty || empty != nil {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(BojiColor.textPrimary)
                if tiles.isEmpty, let empty {
                    Text(empty)
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(tiles) { tile in tileView(tile) }
                        }
                        .bojiScrollTargets()
                    }
                    .bojiAligned()
                    .bojiUnclip()
                }
            }
        }
    }

    private func tileView(_ tile: Tile) -> some View {
        Button {
            BojiHaptics.tick()
            Task { await tile.play() }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if let artwork = tile.artwork {
                        ArtworkImage(artwork, width: 136, height: 136)
                    } else {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 28))
                            .foregroundStyle(BojiColor.textTertiary)
                            .frame(width: 136, height: 136)
                            .background(BojiColor.subtleSurface)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BojiColor.outline, lineWidth: 0.5))
                Text(tile.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BojiColor.textPrimary)
                    .lineLimit(1)
                if let subtitle = tile.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(BojiColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 136, alignment: .leading)
        }
        .buttonStyle(.bojiTap)
        .accessibilityLabel(tile.title)
        .accessibilityHint("轻点播放")
    }

    private var subscriptionHint: some View {
        HStack(spacing: 12) {
            Image(systemName: "music.note")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.accent)
                .frame(width: 36, height: 36)
                .background(theme.accent.opacity(0.14), in: Circle())
            Text("开通 Apple Music，可以搜索、播放全部曲库和推荐")
                .font(.system(size: 13))
                .foregroundStyle(BojiColor.textSecondary)
            Spacer(minLength: 4)
            if canOfferSubscription {
                Button("了解") { showOffer = true }
                    .font(.system(size: 13, weight: .semibold))
            }
        }
        .padding(14)
        .background(BojiColor.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var openMusicApp: some View {
        Button {
            BojiMusicLinks.open(.appleMusic)
        } label: {
            Text("在「音乐」中打开")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BojiColor.textSecondary)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bojiTap)
    }

    // MARK: 搜索结果

    @ViewBuilder
    private var searchResults: some View {
        if searching && searchSongs.isEmpty && searchPlaylists.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
        } else if searchSongs.isEmpty && searchPlaylists.isEmpty {
            Text("没找到「\(searchText)」")
                .font(.system(size: 15))
                .foregroundStyle(BojiColor.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        } else {
            if !searchSongs.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("歌曲")
                        .font(.system(size: 22, weight: .bold))
                        .padding(.bottom, 8)
                    ForEach(searchSongs) { song in
                        Button {
                            BojiHaptics.tick()
                            Task { await music.play(songs: searchSongs, startingAt: song) }
                        } label: {
                            HStack(spacing: 12) {
                                Group {
                                    if let artwork = song.artwork {
                                        ArtworkImage(artwork, width: 46, height: 46)
                                    } else {
                                        Color.gray.opacity(0.15).frame(width: 46, height: 46)
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.title)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(BojiColor.textPrimary)
                                        .lineLimit(1)
                                    Text(song.artistName)
                                        .font(.system(size: 13))
                                        .foregroundStyle(BojiColor.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                if let duration = song.duration {
                                    Text(Self.clock(duration))
                                        .font(.system(size: 13).monospacedDigit())
                                        .foregroundStyle(BojiColor.textTertiary)
                                }
                            }
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.bojiTap)
                        Divider().padding(.leading, 58)
                    }
                }
            }
            shelf("歌单", searchPlaylists)
        }
    }

    // MARK: 数据

    private func loadShelves() async {
        loading = true
        defer { loading = false }
        if let subscription = try? await MusicSubscription.current {
            canPlayCatalog = subscription.canPlayCatalogContent
            canOfferSubscription = subscription.canBecomeSubscriber
        }

        var library = MusicLibraryRequest<Playlist>()
        library.limit = 30
        if let response = try? await library.response() {
            playlists = response.items.map(Self.tile(playlist:))
        }

        guard canPlayCatalog else { return }
        if let response = try? await MusicRecentlyPlayedContainerRequest().response() {
            recent = response.items.prefix(20).compactMap(Self.tile(recent:))
        }
        if let response = try? await MusicPersonalRecommendationsRequest().response() {
            recommendations = response.recommendations.prefix(3).compactMap { recommendation in
                let tiles = recommendation.items.prefix(15).compactMap(Self.tile(recommended:))
                guard !tiles.isEmpty else { return nil }
                return (recommendation.title ?? "为你推荐", Array(tiles))
            }
        }
    }

    private func runSearch() async {
        let term = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { searchSongs = []; searchPlaylists = []; return }
        try? await Task.sleep(for: .milliseconds(320))
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        if canPlayCatalog {
            var request = MusicCatalogSearchRequest(term: term, types: [Song.self, Playlist.self])
            request.limit = 20
            guard let response = try? await request.response(), !Task.isCancelled else { return }
            searchSongs = response.songs
            searchPlaylists = response.playlists.map(Self.tile(playlist:))
        } else {
            var request = MusicLibrarySearchRequest(term: term, types: [Song.self, Playlist.self])
            request.limit = 20
            guard let response = try? await request.response(), !Task.isCancelled else { return }
            searchSongs = response.songs
            searchPlaylists = response.playlists.map(Self.tile(playlist:))
        }
    }

    private static func tile(playlist: Playlist) -> Tile {
        Tile(id: "p-" + playlist.id.rawValue, title: playlist.name, subtitle: playlist.curatorName, artwork: playlist.artwork) {
            await BojiMusicCenter.shared.play(playlist)
        }
    }

    private static func tile(album: Album) -> Tile {
        Tile(id: "a-" + album.id.rawValue, title: album.title, subtitle: album.artistName, artwork: album.artwork) {
            await BojiMusicCenter.shared.play(album)
        }
    }

    private static func tile(station: Station) -> Tile {
        Tile(id: "s-" + station.id.rawValue, title: station.name, subtitle: "电台", artwork: station.artwork) {
            await BojiMusicCenter.shared.play(station)
        }
    }

    private static func tile(recent item: RecentlyPlayedMusicItem) -> Tile? {
        switch item {
        case .album(let album): return tile(album: album)
        case .playlist(let playlist): return tile(playlist: playlist)
        case .station(let station): return tile(station: station)
        @unknown default: return nil
        }
    }

    private static func tile(recommended item: MusicPersonalRecommendation.Item) -> Tile? {
        switch item {
        case .album(let album): return tile(album: album)
        case .playlist(let playlist): return tile(playlist: playlist)
        case .station(let station): return tile(station: station)
        @unknown default: return nil
        }
    }
}
