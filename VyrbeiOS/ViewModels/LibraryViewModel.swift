import Foundation

@MainActor
final class LibraryViewModel: ObservableObject {
    static let shared = LibraryViewModel()

    @Published var playlists: [Playlist] = []
    @Published var rankings: [Ranking] = []
    @Published var isLoading = false
    @Published var message: String?
    @Published var favorites: Set<String> {
        didSet { UserDefaults.standard.set(Array(favorites), forKey: "vyrbe.favorites") }
    }
    /// 收藏歌曲的完整信息，便于「我喜欢的音乐」展示与播放
    @Published var favoriteItems: [Song] = []

    init() {
        favorites = Set(UserDefaults.standard.stringArray(forKey: "vyrbe.favorites") ?? [])
        if let data = UserDefaults.standard.data(forKey: "vyrbe.favoriteItems"),
           let list = try? JSONDecoder().decode([Song].self, from: data) {
            favoriteItems = list
        }
    }

    func isFavorite(_ song: Song) -> Bool { favorites.contains(song.id) }

    func toggleFavorite(_ song: Song) {
        if favorites.contains(song.id) {
            favorites.remove(song.id)
            favoriteItems.removeAll { $0.id == song.id }
        } else {
            favorites.insert(song.id)
            favoriteItems.insert(song, at: 0)
        }
        if let data = try? JSONEncoder().encode(favoriteItems) {
            UserDefaults.standard.set(data, forKey: "vyrbe.favoriteItems")
        }
    }

    var favoriteSongs: [Song] { favoriteItems }

    func replaceFavorites(_ songs: [Song]) {
        favoriteItems = songs
        favorites = Set(songs.map { $0.id })
        if let data = try? JSONEncoder().encode(favoriteItems) {
            UserDefaults.standard.set(data, forKey: "vyrbe.favoriteItems")
        }
    }

    func load() async {
        isLoading = true
        let sources = SourceRegistry.shared.activeSources
        async let pl = sources.concurrentMap { try await $0.recommendPlaylists() }
        async let rk = sources.concurrentMap { try await $0.rankings() }
        let p = await pl
        let r = await rk
        playlists = p.flatMap { $0 }
        rankings = r.flatMap { $0 }
        isLoading = false
        if playlists.isEmpty && rankings.isEmpty { message = "暂时无法获取推荐内容，请检查网络或启用更多音源" }
    }

    func songs(for playlist: Playlist) async -> [Song] {
        guard let source = SourceRegistry.shared.source(for: playlist.source) else { return [] }
        return (try? await source.playlistSongs(playlist)) ?? []
    }

    func songs(for ranking: Ranking) async -> [Song] {
        guard let source = SourceRegistry.shared.source(for: ranking.source) else { return [] }
        return (try? await source.rankingSongs(ranking)) ?? []
    }
}
