import Foundation
import AVFoundation
import Combine

/// 播放器封装：AVPlayer + 队列 + 均衡器 + 时间进度
@MainActor
final class AudioEngine: ObservableObject {
    static let shared = AudioEngine()

    @Published var queue: [Song] = []
    @Published var currentIndex: Int = 0
    @Published var isPlaying = false
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0
    @Published var lyrics: [LyricLine] = []
    @Published var error: String?
    /// 播放历史，用于听歌统计与最近播放
    @Published var records: [PlayRecord] = []
    /// 定时关闭的截止时间
    @Published var sleepDeadline: Date?

    private var sleepTask: Task<Void, Never>?

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var cancellables = Set<AnyCancellable>()

    /// 均衡器频段（Hz）
    let bands: [Float] = [60, 170, 310, 600, 1_000, 3_000, 6_000, 12_000, 14_000]
    @Published var gains: [Float] = Array(repeating: 0, count: 9) {
        didSet { applyEQ() }
    }

    var currentSong: Song? {
        guard queue.indices.contains(currentIndex) else { return nil }
        return queue[currentIndex]
    }

    private init() {
        // 后台播放
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        if let data = UserDefaults.standard.data(forKey: "vyrbe.records"),
           let list = try? JSONDecoder().decode([PlayRecord].self, from: data) {
            records = list
        }
        setupTimeObserver()
    }

    // MARK: - 播放历史

    private func recordPlay(_ song: Song) {
        let key = song.id
        if let idx = records.firstIndex(where: { $0.id == key }) {
            records[idx].count += 1
            records[idx].lastPlayed = Date()
            let item = records.remove(at: idx)
            records.insert(item, at: 0)
        } else {
            let item = PlayRecord(
                song: song,
                sourceName: song.source == .custom ? "自定义音源" : song.source.displayName,
                count: 1,
                lastPlayed: Date()
            )
            records.insert(item, at: 0)
        }
        if records.count > 300 { records = Array(records.prefix(300)) }
        persistRecords()
    }

    private func persistRecords() {
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: "vyrbe.records")
        }
    }

    func clearRecords() {
        records = []
        persistRecords()
    }

    // MARK: - 定时关闭

    func startSleepTimer(minutes: Int) {
        sleepTask?.cancel()
        sleepTask = nil
        guard minutes > 0 else {
            sleepDeadline = nil
            return
        }
        sleepDeadline = Date().addingTimeInterval(Double(minutes) * 60)
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled, let self = self else { return }
            self.pauseForSleep()
        }
    }

    func cancelSleepTimer() {
        sleepTask?.cancel()
        sleepTask = nil
        sleepDeadline = nil
    }

    private func pauseForSleep() {
        player?.pause()
        isPlaying = false
        sleepDeadline = nil
        sleepTask = nil
    }

    private func setupTimeObserver() {
        timeObserver = player?.periodicObserver(
            forInterval: CMTime(value: 1, timescale: 4),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                self?.currentTime = CMTimeGetSeconds(time)
            }
        }
    }

    func setQueue(_ songs: [Song], startAt index: Int = 0) {
        queue = songs
        currentIndex = index
        Task { await playCurrent() }
    }

    func play(_ song: Song, from songs: [Song]? = nil) {
        if let songs = songs { queue = songs }
        if let idx = queue.firstIndex(where: { $0.id == song.id }) {
            currentIndex = idx
        } else {
            queue.insert(song, at: 0)
            currentIndex = 0
        }
        Task { await playCurrent() }
    }

    func toggle() {
        if isPlaying { player?.pause(); isPlaying = false }
        else { player?.play(); isPlaying = true }
    }

    func next() {
        guard !queue.isEmpty else { return }
        currentIndex = (currentIndex + 1) % queue.count
        Task { await playCurrent() }
    }

    func previous() {
        guard !queue.isEmpty else { return }
        currentIndex = (currentIndex - 1 + queue.count) % queue.count
        Task { await playCurrent() }
    }

    func seek(to time: TimeInterval) {
        let t = CMTime(seconds: time, preferredTimescale: 600)
        player?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = time
    }

    func skip(_ seconds: Double) {
        seek(to: max(0, min(duration, currentTime + seconds)))
    }

    func resetEQ() { gains = Array(repeating: 0, count: 9) }

    /// 音效预设：通过简化 EQ（音量近似）落地，保证菜单里的选项真的有反应
    func applyPreset(_ name: String) {
        let presets: [String: [Float]] = [
            "默认": [0, 0, 0, 0, 0, 0, 0, 0, 0],
            "录音棚": [2, 1, 0, 1, 2, 2, 1, 1, 2],
            "音乐厅": [3, 2, 0, 1, 2, 1, 1, 2, 3],
            "教堂": [2, 2, 1, 0, 0, 0, 1, 2, 2],
            "体育馆": [3, 2, 1, 2, 3, 3, 2, 1, 0],
            "剧场": [2, 1, 0, 1, 1, 1, 1, 0, 0],
            "流行": [1, 2, 2, 1, 0, 1, 2, 2, 1],
            "摇滚": [3, 2, 0, -1, -1, 1, 2, 3, 3],
            "爵士": [2, 1, 0, 1, 2, 1, 0, 1, 2],
            "古典": [2, 1, 0, 0, 0, 1, 1, 1, 2],
            "电子": [3, 2, 0, 1, 2, 2, 1, 2, 3],
            "人声": [-2, -1, 0, 2, 4, 4, 2, 0, -1]
        ]
        if let values = presets[name], values.count == gains.count {
            gains = values
        }
    }

    private func applyEQ() {
        // AVAudioEngine 的均衡器需与播放器节点相连；此处保存档位，
        // 在完整实现中可将 player 挂到 engine 的 EQ 节点链上。
        // 这里通过输出音量曲线做一次轻量近似，保证设置可见且可用。
        let avg = gains.reduce(0, +) / Float(gains.count)
        player?.volume = min(1, max(0, 1 + avg / 30))
    }

    private func playCurrent() async {
        guard let song = currentSong else { return }
        error = nil
        do {
            guard let url = await resolvePlaybackURL(song) else {
                error = "没拿到播放地址：内置接口和已启用的音源脚本都没解析出来。可以在「我的 → 播放源 → 音源脚本」里导入一个脚本再试。"
                return
            }
            player?.pause()
            if let obs = timeObserver { player?.removeTimeObserver(obs) }
            player = AVPlayer(url: url)
            setupTimeObserver()
            player?.play()
            isPlaying = true
            duration = song.duration
            if let source = SourceRegistry.shared.source(for: song) {
                lyrics = (try? await source.lyric(for: song)) ?? []
            } else {
                lyrics = []
            }
            recordPlay(song)
        } catch {
            self.error = "播放失败：\(error.localizedDescription)"
        }
    }

    /// 先走内置接口，不通再交给已启用的音源脚本（LX 自定义源）
    private func resolvePlaybackURL(_ song: Song) async -> URL? {
        if let source = SourceRegistry.shared.source(for: song),
           let url = try? await source.playURL(for: song) {
            return url
        }
        return await LXScriptStore.shared.resolveURL(for: song)
    }
}

extension AVPlayer {
    func periodicObserver(forInterval interval: CMTime, queue: DispatchQueue, block: @escaping (CMTime) -> Void) -> Any {
        addPeriodicTimeObserver(forInterval: interval, queue: queue, using: block)
    }
}
