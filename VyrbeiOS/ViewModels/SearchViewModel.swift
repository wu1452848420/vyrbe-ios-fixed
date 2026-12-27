import Foundation
import Combine

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var keyword = ""
    @Published var songs: [Song] = []
    @Published var playlists: [Playlist] = []
    @Published var isLoading = false
    @Published var message: String?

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
                }
            }
            guard !Task.isCancelled else { return }
            songs = collectedSongs
            playlists = collectedPlaylists
            isLoading = false
            if songs.isEmpty && playlists.isEmpty {
                if failed.count == sources.count {
                    message = "所有音源都请求失败（\(failed.joined(separator: "、"))），可能是网络问题或接口变动"
                } else {
                    message = "没有找到相关结果，换个关键词试试"
                }
            } else if !failed.isEmpty {
                message = "部分音源请求失败：\(failed.joined(separator: "、"))"
            } else {
                message = nil
            }
        }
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
