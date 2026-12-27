import Foundation

/// 音源类型，对应 Android 版内置的几个音乐平台
enum SourceID: String, CaseIterable, Identifiable, Codable, Sendable {
    case kugou, netease, qq, migu, kuwo, custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .kugou: return "酷狗音乐"
        case .netease: return "网易云音乐"
        case .qq: return "QQ音乐"
        case .migu: return "咪咕音乐"
        case .kuwo: return "酷我音乐"
        case .custom: return "自定义音源"
        }
    }
}

/// 歌曲模型
struct Song: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var coverURL: String?
    var source: SourceID
    /// 音源内部 id，用于换取播放地址
    var sourceSongID: String
    var duration: TimeInterval = 0
    /// 自定义音源时，记录所属自定义配置的 id
    var customSourceID: String? = nil
    /// 平台额外字段（如咪咕的 copyrightId、酷狗的 AlbumID），用于换取播放地址
    var extra: [String: String]? = nil

    static func == (lhs: Song, rhs: Song) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// 歌单模型
struct Playlist: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var title: String
    var coverURL: String?
    var description: String = ""
    var source: SourceID
    var sourcePlaylistID: String
    var songCount: Int = 0
    var tags: [String] = []

    static func == (lhs: Playlist, rhs: Playlist) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// 榜单分类
struct Ranking: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var title: String
    var source: SourceID
    var sourceRankID: String
    var coverURL: String?
    var sourcePlaylistID: String = ""

    static func == (lhs: Ranking, rhs: Ranking) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// 搜索结果分组
struct SearchResults: Sendable {
    var songs: [Song] = []
    var playlists: [Playlist] = []
}

/// 一条歌词
struct LyricLine: Identifiable, Hashable, Sendable {
    var id: Int
    var time: TimeInterval
    var text: String
    var translation: String?
}

/// 自定义音源配置：把任意返回 JSON 的搜索接口接进来
struct CustomSourceConfig: Identifiable, Codable, Hashable, Sendable {
    var id: String = UUID().uuidString
    var name: String = "我的音源"
    /// 搜索地址，用 {kw} 表示关键词占位
    var searchURL: String = ""
    /// 歌曲数组在返回 JSON 中的路径，例如 data.list，留空表示返回体里直接找
    var listPath: String = "data.list"
    /// 字段名映射
    var idKey: String = "id"
    var titleKey: String = "name"
    var artistKey: String = "artist"
    var albumKey: String = "album"
    var coverKey: String = "cover"
    /// 播放地址模板，用 {id} 表示歌曲 id 占位；留空表示该音源只可搜索
    var playURLTemplate: String = ""
}

/// 播放记录（用于听歌统计与最近播放）
struct PlayRecord: Identifiable, Codable, Hashable, Sendable {
    var song: Song
    var sourceName: String
    var count: Int
    var lastPlayed: Date

    var id: String { song.id }
}
