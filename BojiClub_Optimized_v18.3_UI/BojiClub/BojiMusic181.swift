import SwiftUI
import UIKit
import MusicKit
import Combine

// MARK: - BUILD181 #1：首页唱机用到的音乐控制
//
// 用 MusicKit 的 SystemMusicPlayer（就是系统「音乐」App 的播放器）：
// · 锁屏、进训练页、切到后台都不会断，也不会和组间休息的提示音抢音频会话；
// · 只在用户点「连接 Apple Music」并同意后才访问播放器，未授权时这里什么都不做；
// · 没有任何音乐数据离开手机。「本场原声带」只存在本机，用于这一场的分享海报。
//
// 注意：iOS 不允许第三方 App 读取 QQ 音乐 / 网易云正在放什么，所以那两家只能「一键打开」。

@MainActor
final class BojiMusicCenter: ObservableObject {
    static let shared = BojiMusicCenter()

    @Published private(set) var authorization: MusicAuthorization.Status = MusicAuthorization.currentStatus
    @Published private(set) var isPlaying = false
    @Published private(set) var title: String?
    @Published private(set) var artist: String?
    @Published private(set) var artwork: Artwork?
    /// 最近一次操作失败的原因（给唱机下方的胶囊显示一下）。
    @Published var notice: String?

    private var cancellables = Set<AnyCancellable>()
    private var observing = false

    var authorized: Bool { authorization == .authorized }
    var hasTrack: Bool { title != nil }

    private init() {}

    /// 已授权才开始监听播放器；首页出现、回到前台时调用。
    func start() {
        authorization = MusicAuthorization.currentStatus
        guard authorized else { return }
        if !observing {
            observing = true
            let player = SystemMusicPlayer.shared
            player.state.objectWillChange
                .sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }
                .store(in: &cancellables)
            player.queue.objectWillChange
                .sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }
                .store(in: &cancellables)
        }
        refresh()
    }

    func refresh() {
        guard authorized else { return }
        let player = SystemMusicPlayer.shared
        let playing = player.state.playbackStatus == .playing
        if playing != isPlaying { isPlaying = playing }
        let entry = player.queue.currentEntry
        let newTitle = entry?.title
        let changedTrack = newTitle != title
        if changedTrack { title = newTitle }
        let newArtist = entry?.subtitle
        if newArtist != artist { artist = newArtist }
        // BUILD197（用户反馈：唱片中间的蓝圈时有时无）：
        // 原来切歌那一刻 `artwork = entry?.artwork`，Apple Music 的歌名常比封面先到，封面被短暂置 nil，
        // 唱片标签就画出「米色纸 + 雾蓝描边」，封面一到又消失——这就是蓝圈忽有忽无。
        // 现在：封面只在「拿到新封面」时才换；新封面还没到就先留着上一张；真的没有曲目（队列清空）才清掉，
        // 且延后 1.2 秒确认还是空的再清，避免切歌间隙的瞬时空值。
        if let art = entry?.artwork {
            clearArtworkTask?.cancel()
            clearArtworkTask = nil
            // Artwork 不是 Equatable：用封面地址当身份；拿不到地址（资料库里的歌）就按「换歌 / 原来没有」判断。
            let newKey = BojiArtworkPalette196.key(for: art)
            let oldKey = BojiArtworkPalette196.key(for: artwork)
            if artwork == nil || changedTrack || (newKey != nil && newKey != oldKey) { artwork = art }
        } else if entry == nil {
            scheduleArtworkClear()
        } else {
            clearArtworkTask?.cancel()
            clearArtworkTask = nil
        }
    }

    private var clearArtworkTask: Task<Void, Never>?

    private func scheduleArtworkClear() {
        guard artwork != nil, clearArtworkTask == nil else { return }
        clearArtworkTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled, let self else { return }
            self.clearArtworkTask = nil
            if SystemMusicPlayer.shared.queue.currentEntry == nil, self.artwork != nil { self.artwork = nil }
        }
    }

    /// 用户主动点「连接 Apple Music」才请求授权。
    func connect() async {
        let status = await MusicAuthorization.request()
        authorization = status
        if status == .authorized {
            start()
        } else if status == .denied || status == .restricted {
            notice = "没拿到音乐权限：可以在「设置 › 薄肌 › 媒体与 Apple Music」里打开"
        }
    }

    func togglePlay() async {
        guard authorized else { return }
        let player = SystemMusicPlayer.shared
        if player.state.playbackStatus == .playing {
            player.pause()
        } else if player.queue.currentEntry == nil {
            // 播放队列是空的：交给「音乐」App 选一张专辑。
            BojiMusicLinks.open(.appleMusic)
        } else {
            do { try await player.play() } catch { notice = "「音乐」App 没有响应，稍后再试" }
        }
        refresh()
    }

    func play() async {
        guard authorized, !isPlaying else { return }
        await togglePlay()
    }

    func pause() {
        guard authorized, SystemMusicPlayer.shared.state.playbackStatus == .playing else { return }
        SystemMusicPlayer.shared.pause()
        refresh()
    }

    func next() async {
        guard authorized, hasTrack else { return }
        try? await SystemMusicPlayer.shared.skipToNextEntry()
        refresh()
    }

    func previous() async {
        guard authorized, hasTrack else { return }
        try? await SystemMusicPlayer.shared.skipToPreviousEntry()
        refresh()
    }

    /// BUILD187 #6：App 内选歌页点了一项：交给系统「音乐」播放器放（锁屏、后台都不断）。
    func play<Item: PlayableMusicItem>(_ item: Item) async {
        guard authorized else { return }
        let player = SystemMusicPlayer.shared
        player.queue = [item]
        do { try await player.play() } catch { notice = "这首暂时放不了，换一首试试" }
        refresh()
    }

    /// 从一组歌里的某一首开始放（搜索结果、歌单里的歌）。
    func play(songs: MusicItemCollection<Song>, startingAt song: Song) async {
        guard authorized else { return }
        let player = SystemMusicPlayer.shared
        player.queue = SystemMusicPlayer.Queue(for: songs, startingAt: song)
        do { try await player.play() } catch { notice = "这首暂时放不了，换一首试试" }
        refresh()
    }

    /// 「歌名 — 歌手」，只在正在播放时有值（给原声带用）。
    var nowPlayingLine: String? {
        guard authorized, isPlaying, let title, !title.isEmpty else { return nil }
        if let artist, !artist.isEmpty { return title + " — " + artist }
        return title
    }
}

/// 一键打开其它音乐 App。没装就去 App Store。
enum BojiMusicLinks {
    enum Service: CaseIterable, Identifiable {
        case appleMusic, qqMusic, netease
        var id: Self { self }
        var name: String {
            switch self {
            case .appleMusic: return "Apple Music"
            case .qqMusic: return "QQ 音乐"
            case .netease: return "网易云音乐"
            }
        }
        var scheme: String {
            switch self {
            case .appleMusic: return "music://"
            case .qqMusic: return "qqmusic://"
            case .netease: return "orpheus://"
            }
        }
        var storeURL: String {
            switch self {
            case .appleMusic: return "itms-apps://apps.apple.com/app/id1108187390"
            case .qqMusic: return "itms-apps://apps.apple.com/app/id414603431"
            case .netease: return "itms-apps://apps.apple.com/app/id590338362"
            }
        }
    }

    @MainActor static func open(_ service: Service) {
        guard let url = URL(string: service.scheme) else { return }
        UIApplication.shared.open(url, options: [:]) { opened in
            guard !opened, let store = URL(string: service.storeURL) else { return }
            UIApplication.shared.open(store)
        }
    }
}

/// 「本场原声带」：每完成一组，如果 Apple Music 正在放歌，就记下这首（同一首只记一次，最多 12 首）。
/// 只存在本机 UserDefaults，按训练场次分开；专辑封面海报的 B 面读这里。
@MainActor
enum BojiSessionSoundtrack {
    private static let prefix = "boji.soundtrack.v1."
    private static let indexKey = "boji.soundtrack.v1.index"

    static func note(sessionID: UUID?) {
        guard let sessionID, let line = BojiMusicCenter.shared.nowPlayingLine else { return }
        let defaults = UserDefaults.standard
        let key = prefix + sessionID.uuidString
        var list = defaults.stringArray(forKey: key) ?? []
        guard !list.contains(line), list.count < 12 else { return }
        list.append(line)
        defaults.set(list, forKey: key)
        // 只保留最近 40 场，避免无限增长。
        var index = defaults.stringArray(forKey: indexKey) ?? []
        if !index.contains(sessionID.uuidString) {
            index.append(sessionID.uuidString)
            while index.count > 40 { defaults.removeObject(forKey: prefix + index.removeFirst()) }
            defaults.set(index, forKey: indexKey)
        }
    }

    static func titles(for sessionID: UUID?) -> [String] {
        guard let sessionID else { return [] }
        return UserDefaults.standard.stringArray(forKey: prefix + sessionID.uuidString) ?? []
    }
}
