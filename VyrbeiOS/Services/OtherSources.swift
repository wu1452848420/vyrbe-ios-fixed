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
                duration: item["interval"] as? Double ?? 0,
                customSourceID: nil,
                extra: ["strMediaMid": (item["strMediaMid"] as? String) ?? (item["media_mid"] as? String) ?? mid]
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
                duration: item["interval"] as? Double ?? 0,
                customSourceID: nil,
                extra: ["strMediaMid": (item["strMediaMid"] as? String) ?? (item["media_mid"] as? String) ?? mid]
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

/// 咪咕音乐音源（官方 App 接口，搜索 + 128k/320k/无损播放地址）
struct MiguSource: MusicSource {
    let id: SourceID = .migu
    let name = "咪咕音乐"

    private let headers = [
        "User-Agent": "okhttp/3.12.12",
        "channel": "014000D"
    ]

    private func text(_ value: Any?) -> String? {
        if let s = value as? String, !s.isEmpty { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    func searchSongs(_ keyword: String) async throws -> [Song] {
        let switchJSON = #"{"song":1,"album":0,"singer":0,"tagSong":0,"mvSong":0,"bestShow":0,"songList":0}"#
        let q = NetworkClient.query([
            "text": keyword, "pageNo": 1, "pageSize": 40,
            "isCorrect": 1, "isFromPage": 1, "sort": 1,
            "searchSwitch": switchJSON
        ])
        guard let url = URL(string: "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/search_all.do?\(q)") else { return [] }
        let json = try await NetworkClient.json(url, headers: headers)
        guard let result = json["songResultData"] as? [String: Any],
              let list = result["result"] as? [[String: Any]] else { return [] }
        return list.compactMap { item -> Song? in
            guard let sid = text(item["id"]) else { return nil }
            let singers = item["singers"] as? [[String: Any]]
            let albums = item["albums"] as? [[String: Any]]
            var cover: String?
            if let images = item["imgItems"] as? [[String: Any]], let first = images.first {
                cover = (first["img"] as? String)?.replacingOccurrences(of: "{size}", with: "500")
            }
            var extra: [String: String] = [:]
            if let copyright = text(item["copyrightId"]) { extra["copyrightId"] = copyright }
            if let content = text(item["contentId"]) { extra["contentId"] = content }
            if let albumID = text(albums?.first?["id"]) { extra["albumId"] = albumID }
            let rates = (item["newRateFormats"] as? [[String: Any]] ?? []).compactMap { $0["formatType"] as? String }
            if !rates.isEmpty { extra["rateFormats"] = rates.joined(separator: ",") }
            return Song(
                id: "migu_\(sid)",
                title: text(item["name"]) ?? "未知歌曲",
                artist: text(singers?.first?["name"]) ?? "未知歌手",
                album: text(albums?.first?["name"]) ?? "",
                coverURL: cover,
                source: .migu,
                sourceSongID: sid,
                duration: 0,
                customSourceID: nil,
                extra: extra
            )
        }
    }

    func playURL(for song: Song) async throws -> URL? {
        // 咪咕优先级：无损 → 高品质 → 标准；没版权的一律回落标准
        for flag in ["SQ", "HQ", "PQ"] {
            let q = NetworkClient.query([
                "netType": "01", "resourceType": "2",
                "songId": song.sourceSongID, "toneFlag": flag
            ])
            guard let url = URL(string: "https://app.c.nf.migu.cn/MIGUM2.0/strategy/listen-url/v2.4?\(q)") else { continue }
            guard let json = try? await NetworkClient.json(url, headers: headers) else { continue }
            if let data = json["data"] as? [String: Any],
               let link = data["url"] as? String,
               link.hasPrefix("http"),
               let target = URL(string: link) {
                return target
            }
        }
        return nil
    }

}
