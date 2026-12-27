import Foundation

/// 网易云音乐音源（官方 Web 接口，免登录即可搜索 / 榜单 / 歌单 / 歌词 / 免费曲目播放）
struct NetEaseSource: MusicSource {
    let id: SourceID = .netease
    let name = "网易云音乐"
    private let base = "https://music.163.com"

    /// 统一歌曲映射，兼容新旧两种字段结构
    /// 新版：ar / al / dt    旧版：artists / album / duration
    private func makeSong(_ item: [String: Any]) -> Song? {
        guard let sid = item["id"] else { return nil }
        let artists = (item["ar"] as? [[String: Any]]) ?? (item["artists"] as? [[String: Any]])
        let album = (item["al"] as? [String: Any]) ?? (item["album"] as? [String: Any])
        let rawDuration = (item["dt"] as? NSNumber) ?? (item["duration"] as? NSNumber)
        let seconds = (rawDuration?.doubleValue ?? 0) / 1000
        return Song(
            id: "netease_\(sid)",
            title: item["name"] as? String ?? "未知歌曲",
            artist: artists?.first?["name"] as? String ?? "未知歌手",
            album: album?["name"] as? String ?? "",
            coverURL: album?["picUrl"] as? String,
            source: .netease,
            sourceSongID: "\(sid)",
            duration: seconds
        )
    }

    // MARK: - 搜索

    func searchSongs(_ keyword: String) async throws -> [Song] {
        let q = NetworkClient.query(["s": keyword, "type": 1, "offset": 0, "limit": 40])
        // 主域名拿不到结果时换备用域名再试一次（部分网络/地区只放通其一）
        for host in [base, "https://interface.music.163.com", "https://interface3.music.163.com"] {
            guard let url = URL(string: "\(host)/api/search/get/web?\(q)") else { continue }
            guard let json = try? await NetworkClient.json(url),
                  let result = json["result"] as? [String: Any],
                  let list = result["songs"] as? [[String: Any]],
                  !list.isEmpty else { continue }
            return list.compactMap { makeSong($0) }
        }
        return []
    }

    func searchPlaylists(_ keyword: String) async throws -> [Playlist] {
        let q = NetworkClient.query(["s": keyword, "type": 1000, "offset": 0, "limit": 30])
        guard let url = URL(string: "\(base)/api/search/get/web?\(q)") else { return [] }
        let json = try await NetworkClient.json(url)
        guard let result = json["result"] as? [String: Any],
              let list = result["playlists"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let pid = item["id"] else { return nil }
            return Playlist(
                id: "netease_pl_\(pid)",
                title: item["name"] as? String ?? "歌单",
                coverURL: item["coverImgUrl"] as? String,
                description: item["description"] as? String ?? "",
                source: .netease,
                sourcePlaylistID: "\(pid)",
                songCount: (item["trackCount"] as? NSNumber)?.intValue ?? 0,
                tags: item["tags"] as? [String] ?? []
            )
        }
    }

    // MARK: - 推荐 / 歌单详情

    func recommendPlaylists() async throws -> [Playlist] {
        let q = NetworkClient.query(["cat": "全部", "limit": 30, "offset": 0, "order": "hot"])
        guard let url = URL(string: "\(base)/api/playlist/list?\(q)") else { return [] }
        let json = try await NetworkClient.json(url)
        guard let list = json["playlists"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let pid = item["id"] else { return nil }
            return Playlist(
                id: "netease_pl_\(pid)",
                title: item["name"] as? String ?? "歌单",
                coverURL: item["coverImgUrl"] as? String,
                description: item["description"] as? String ?? "",
                source: .netease,
                sourcePlaylistID: "\(pid)",
                songCount: (item["trackCount"] as? NSNumber)?.intValue ?? 0,
                tags: item["tags"] as? [String] ?? []
            )
        }
    }

    func playlistSongs(_ playlist: Playlist) async throws -> [Song] {
        guard let url = URL(string: "\(base)/api/v6/playlist/detail?id=\(playlist.sourcePlaylistID)&n=1000") else { return [] }
        let json = try await NetworkClient.json(url)
        var tracks: [[String: Any]] = []
        if let pl = json["playlist"] as? [String: Any],
           let t = pl["tracks"] as? [[String: Any]] {
            tracks = t
        } else if let result = json["result"] as? [String: Any],
                  let t = result["tracks"] as? [[String: Any]] {
            tracks = t
        }
        return tracks.compactMap { makeSong($0) }
    }

    // MARK: - 榜单

    func rankings() async throws -> [Ranking] {
        guard let url = URL(string: "\(base)/api/toplist") else { return [] }
        let json = try await NetworkClient.json(url)
        guard let list = json["list"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let rid = item["id"] else { return nil }
            return Ranking(
                id: "netease_r_\(rid)",
                title: item["name"] as? String ?? "榜单",
                source: .netease,
                sourceRankID: "\(rid)",
                coverURL: item["coverImgUrl"] as? String
            )
        }
    }

    func rankingSongs(_ ranking: Ranking) async throws -> [Song] {
        let p = Playlist(
            id: ranking.id,
            title: ranking.title,
            coverURL: ranking.coverURL,
            source: ranking.source,
            sourcePlaylistID: ranking.sourceRankID
        )
        return try await playlistSongs(p)
    }

    // MARK: - 播放与歌词

    func playURL(for song: Song) async throws -> URL? {
        // 先走播放地址接口，拿到可直连的音频地址
        let q = NetworkClient.query(["ids": "[\(song.sourceSongID)]", "br": 320000])
        if let apiURL = URL(string: "\(base)/api/song/enhance/player/url?\(q)") {
            if let json = try? await NetworkClient.json(apiURL),
               let data = json["data"] as? [[String: Any]],
               let first = data.first,
               let playURLString = first["url"] as? String,
               !playURLString.isEmpty {
                return URL(string: playURLString)
            }
        }
        // 兜底：官方外链，免费曲目可直接 302 到音频流
        return URL(string: "\(base)/song/media/outer/url?id=\(song.sourceSongID).mp3")
    }

    func lyric(for song: Song) async throws -> [LyricLine] {
        guard let url = URL(string: "\(base)/api/song/lyric?id=\(song.sourceSongID)&lv=1&kv=1&tv=-1") else { return [] }
        let json = try await NetworkClient.json(url)
        let lrc = (json["lrc"] as? [String: Any])?["lyric"] as? String ?? ""
        let trans = (json["tlyric"] as? [String: Any])?["lyric"] as? String ?? ""
        var lines = LyricParser.parse(lrc)
        let translations = LyricParser.parse(trans)
        for i in lines.indices {
            if let match = translations.first(where: { abs($0.time - lines[i].time) < 0.2 }) {
                lines[i].translation = match.text
            }
        }
        return lines
    }
}
