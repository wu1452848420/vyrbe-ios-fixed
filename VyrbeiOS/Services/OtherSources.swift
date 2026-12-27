import Foundation

/// QQ 音乐音源
struct QQSource: MusicSource {
    let id: SourceID = .qq
    let name = "QQ音乐"

    func searchSongs(_ keyword: String) async throws -> [Song] {
        let q = NetworkClient.query(["w": keyword, "p": 1, "n": 40, "format": "json", "platform": "yqq.json"])
        guard let url = URL(string: "https://c.y.qq.com/soso/fcgi-bin/client_search_cp?\(q)") else { return [] }
        let data = try await NetworkClient.request(url, headers: ["Referer": "https://y.qq.com/"])
        // 该接口有时返回 JSONP
        var clean = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        if let open = clean.firstIndex(of: "("), clean.hasSuffix(")") {
            clean = String(clean[clean.index(after: open)..<clean.index(before: clean.endIndex)])
        }
        guard let d = clean.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let dataObj = json["data"] as? [String: Any],
              let songObj = dataObj["song"] as? [String: Any],
              let list = songObj["list"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let mid = item["songmid"] as? String else { return nil }
            let singers = item["singer"] as? [[String: Any]]
            let album = item["album"] as? [String: Any]
            return Song(
                id: "qq_\(mid)",
                title: item["songname"] as? String ?? "未知歌曲",
                artist: singers?.first?["name"] as? String ?? "未知歌手",
                album: album?["name"] as? String ?? "",
                coverURL: album?["mid"].map { "https://y.gtimg.cn/music/photo_new/T002R500x500M000\($0).jpg" },
                source: .qq,
                sourceSongID: mid,
                duration: item["interval"] as? Double ?? 0
            )
        }
    }

    func rankings() async throws -> [Ranking] {
        let q = NetworkClient.query(["g_tk": 5381, "inCharset": "utf-8", "outCharset": "utf-8", "format": "json"])
        guard let url = URL(string: "https://c.y.qq.com/splcloud/fcgi-bin/fcg_get_diss_by_tag.fcg?\(q)") else { return [] }
        let json = try await NetworkClient.json(url, headers: ["Referer": "https://y.qq.com/"])
        guard let data = json["data"] as? [String: Any],
              let list = data["list"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let mid = item["dissid"] as? String else { return nil }
            return Ranking(
                id: "qq_r_\(mid)",
                title: item["dissname"] as? String ?? "榜单",
                source: .qq,
                sourceRankID: mid,
                coverURL: item["imgurl"] as? String
            )
        }
    }

    func rankingSongs(_ ranking: Ranking) async throws -> [Song] {
        let q = NetworkClient.query(["disstid": ranking.sourceRankID, "format": "json", "inCharset": "utf-8", "outCharset": "utf-8"])
        guard let url = URL(string: "https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?\(q)") else { return [] }
        let json = try await NetworkClient.json(url, headers: ["Referer": "https://y.qq.com/"])
        guard let list = json["songlist"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let mid = item["songmid"] as? String else { return nil }
            let singers = item["singer"] as? [[String: Any]]
            let album = item["album"] as? [String: Any]
            return Song(
                id: "qq_\(mid)",
                title: item["songname"] as? String ?? "未知歌曲",
                artist: singers?.first?["name"] as? String ?? "未知歌手",
                album: album?["name"] as? String ?? "",
                coverURL: album?["mid"].map { "https://y.gtimg.cn/music/photo_new/T002R500x500M000\($0).jpg" },
                source: .qq,
                sourceSongID: mid,
                duration: item["interval"] as? Double ?? 0
            )
        }
    }

    func playURL(for song: Song) async throws -> URL? {
        nil // vkey 签名接口需服务端配合，iOS 端可在此接入自己的签名服务
    }

    func lyric(for song: Song) async throws -> [LyricLine] {
        let q = NetworkClient.query([
            "songmid": song.sourceSongID, "format": "json",
            "inCharset": "utf-8", "outCharset": "utf-8", "nobycat": 1
        ])
        guard let url = URL(string: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?\(q)") else { return [] }
        var req = URLRequest(url: url)
        req.setValue("y.qq.com", forHTTPHeaderField: "Referer")
        req.setValue(NetworkClient.sharedHeaders["User-Agent"]!, forHTTPHeaderField: "User-Agent")
        let data = try await URLSession.shared.data(for: req).0
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let b64 = json["lyric"] as? String,
              let decoded = Data(base64Encoded: b64),
              let raw = String(data: decoded, encoding: .utf8) else { return [] }
        return LyricParser.parse(raw)
    }
}

/// 酷我音乐音源
struct KuwoSource: MusicSource {
    let id: SourceID = .kuwo
    let name = "酷我音乐"

    func searchSongs(_ keyword: String) async throws -> [Song] {
        // 酷我旧搜索接口已停用，新接口需要 csrf token 校验，此处暂不返回数据
        return []
    }

    func playURL(for song: Song) async throws -> URL? {
        // 需要 csrf / 版权校验参数，暂不支持播放
        return nil
    }
}

/// 咪咕音乐音源（搜索与榜单用官方 H5 接口）
struct MiguSource: MusicSource {
    let id: SourceID = .migu
    let name = "咪咕音乐"

    func searchSongs(_ keyword: String) async throws -> [Song] {
        // 咪咕接口需要时间戳签名，当前环境返回「服务器访问用户过多」，暂不返回数据
        return []
    }

    func rankings() async throws -> [Ranking] {
        // 同上，需要签名头，暂不提供榜单
        return []
    }
}
