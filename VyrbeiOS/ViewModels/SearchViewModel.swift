import Foundation
import Combine

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var keyword = ""
    @Published var songs: [Song] = []
    @Published var playlists: [Playlist] = []
    @Published var isLoading = false
    @Published var message: String?
    /// 搜索历史（最多 12 条，最近的在前面）
    @Published var history: [String] = []
    /// 每个音源这次返回了多少条，用于排查「为什么搜不到」
    @Published var sourceStats: [(name: String, count: Int, ok: Bool)] = []

    private static let historyKey = "vyrbe.search.history"

    init() {
        history = UserDefaults.standard.stringArray(forKey: SearchViewModel.historyKey) ?? []
    }

    private var task: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?

    /// 输入停顿后自动搜索，避免只能靠键盘回车触发
    func scheduleSearch() {
        debounceTask?.cancel()
        let key = keyword.trimmingCharacters(in: .whitespaces)
        if key.isEmpty {
            task?.cancel()
            songs = []
            playlists = []
            message = nil
            isLoading = false
            return
        }
        debounceTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            self.search()
        }
    }

    func search() {
        task?.cancel()
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else {
            songs = []
            playlists = []
            message = nil
            isLoading = false
            return
        }
        isLoading = true
        message = nil
        task = Task {
            let sources = SourceRegistry.shared.activeSources
            guard !sources.isEmpty else {
                isLoading = false
                message = "没有可用的音源，请到「我的 → 播放源管理」里打开一个"
                return
            }
            var collectedSongs: [Song] = []
            var collectedPlaylists: [Playlist] = []
            var failed: [String] = []
            var counts: [String: Int] = [:]
            await withTaskGroup(of: (String, [Song], [Playlist], Bool).self) { group in
                for source in sources {
                    group.addTask {
                        var songResult: [Song] = []
                        var playlistResult: [Playlist] = []
                        var ok = true
                        do {
                            songResult = try await source.searchSongs(key)
                        } catch {
                            ok = false
                        }
                        do {
                            playlistResult = try await source.searchPlaylists(key)
                        } catch {
                            ok = false
                        }
                        return (source.name, songResult, playlistResult, ok)
                    }
                }
                for await result in group {
                    collectedSongs.append(contentsOf: result.1)
                    collectedPlaylists.append(contentsOf: result.2)
                    if !result.3 { failed.append(result.0) }
                    counts[result.0, default: 0] += result.1.count + result.2.count
                }
            }
            guard !Task.isCancelled else { return }
            songs = collectedSongs
            playlists = collectedPlaylists
            isLoading = false
            sourceStats = sources.map { source in
                (source.name, counts[source.name] ?? 0, !failed.contains(source.name))
            }
            if songs.isEmpty && playlists.isEmpty {
                if failed.count == sources.count {
                    message = "所有音源都请求失败（\(failed.joined(separator: "、"))），检查一下网络"
                } else {
                    let detail = sourceStats.map { "\($0.name) \($0.ok ? "\($0.count) 条" : "失败")" }.joined(separator: "、")
                    message = "没有找到相关结果（\(detail)）。这几个接口对海外网络经常返回空，人在境外建议挂回国内网络再搜。"
                }
            } else if !failed.isEmpty {
                message = "部分音源请求失败：\(failed.joined(separator: "、"))"
            } else {
                message = nil
            }
        }
    }

    /// 点历史或按键盘搜索键时调用：记历史 + 立刻搜索
    func submit() {
        recordHistory(keyword)
        search()
    }

    func setKeyword(_ text: String) {
        keyword = text
        recordHistory(text)
        search()
    }

    private func recordHistory(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var list = history.filter { $0 != trimmed }
        list.insert(trimmed, at: 0)
        history = Array(list.prefix(12))
        UserDefaults.standard.set(history, forKey: SearchViewModel.historyKey)
    }

    func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: SearchViewModel.historyKey)
    }

    func removeHistory(_ text: String) {
        history.removeAll { $0 == text }
        UserDefaults.standard.set(history, forKey: SearchViewModel.historyKey)
    }

    func cancel() {
        task?.cancel()
        debounceTask?.cancel()
        isLoading = false
    }
}

extension Sequence {
    func concurrentMap<T>(_ transform: @escaping (Element) async throws -> T) async -> [T] where Element: Sendable, T: Sendable {
        await withTaskGroup(of: T?.self) { group in
            for element in self {
                group.addTask { try? await transform(element) }
            }
            var results: [T] = []
            for await value in group { if let value { results.append(value) } }
            return results
        }
    }
}
