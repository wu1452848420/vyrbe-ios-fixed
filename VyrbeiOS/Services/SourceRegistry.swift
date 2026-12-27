import Foundation

/// 音源注册表：集中管理启用的音源（内置 + 自定义）
@MainActor
final class SourceRegistry: ObservableObject {
    static let shared = SourceRegistry()

    @Published var enabled: Set<SourceID> {
        didSet { UserDefaults.standard.set(enabled.map { $0.rawValue }.sorted(), forKey: "vyrbe.sources") }
    }

    @Published var customConfigs: [CustomSourceConfig] {
        didSet { SourceRegistry.saveCustomConfigs(customConfigs) }
    }

    private let builtins: [SourceID: any MusicSource] = [
        .kugou: KugouSource(),
        .netease: NetEaseSource(),
        .qq: QQSource(),
        .migu: MiguSource(),
        .kuwo: KuwoSource()
    ]

    /// 默认启用的音源：酷我接口仍失效，默认关闭
    private static let defaultSources: Set<SourceID> = [.netease, .kugou, .qq, .migu]
    private static let customsKey = "vyrbe.customs"
    private static let sourcesKey = "vyrbe.sources"

    private init() {
        // v2：首次启动新版时重置为可用音源，避免旧版本残留的失效音源拖慢首页
        if UserDefaults.standard.string(forKey: "vyrbe.sources.version") != "3" {
            UserDefaults.standard.set("3", forKey: "vyrbe.sources.version")
            UserDefaults.standard.set(SourceRegistry.defaultSources.map { $0.rawValue }.sorted(),
                                      forKey: SourceRegistry.sourcesKey)
            self.enabled = SourceRegistry.defaultSources
        } else {
            self.enabled = UserDefaults.standard.loadSources() ?? SourceRegistry.defaultSources
        }
        self.customConfigs = SourceRegistry.loadCustomConfigs()
    }

    // MARK: - 内置音源

    func source(for id: SourceID) -> (any MusicSource)? {
        guard id != .custom else { return nil }
        guard enabled.contains(id) else { return nil }
        return builtins[id]
    }

    /// 按歌曲反查音源，自定义音源按配置 id 匹配
    func source(for song: Song) -> (any MusicSource)? {
        if song.source == .custom {
            guard let cid = song.customSourceID,
                  let config = customConfigs.first(where: { $0.id == cid }) else { return nil }
            return CustomSource(config: config)
        }
        return source(for: song.source)
    }

    /// 参与搜索 / 首页聚合的音源列表
    var activeSources: [any MusicSource] {
        var list: [any MusicSource] = SourceID.allCases
            .filter { $0 != .custom && enabled.contains($0) }
            .compactMap { builtins[$0] }
        if enabled.contains(.custom) {
            list.append(contentsOf: customConfigs.map { CustomSource(config: $0) as any MusicSource })
        }
        return list
    }

    func toggle(_ id: SourceID) {
        if enabled.contains(id) {
            if enabled.count == 1 { return } // 至少保留一个
            enabled.remove(id)
        } else {
            enabled.insert(id)
        }
    }

    // MARK: - 自定义音源

    func addCustom(_ config: CustomSourceConfig) {
        customConfigs.append(config)
        enabled.insert(.custom)
    }

    func updateCustom(_ config: CustomSourceConfig) {
        guard let idx = customConfigs.firstIndex(where: { $0.id == config.id }) else { return }
        customConfigs[idx] = config
    }

    func deleteCustom(_ config: CustomSourceConfig) {
        customConfigs.removeAll { $0.id == config.id }
        if customConfigs.isEmpty {
            enabled.remove(.custom)
        }
    }

    /// 备份恢复时整体替换音源配置
    func replaceAll(sources: Set<SourceID>, customs: [CustomSourceConfig]) {
        customConfigs = customs
        var target = sources
        if !customs.isEmpty { target.insert(.custom) }
        if target.isEmpty { target = SourceRegistry.defaultSources }
        enabled = target
    }

    private static func loadCustomConfigs() -> [CustomSourceConfig] {
        guard let data = UserDefaults.standard.data(forKey: customsKey),
              let list = try? JSONDecoder().decode([CustomSourceConfig].self, from: data) else { return [] }
        return list
    }

    private static func saveCustomConfigs(_ list: [CustomSourceConfig]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        UserDefaults.standard.set(data, forKey: customsKey)
    }
}

private extension UserDefaults {
    func loadSources() -> Set<SourceID>? {
        guard let raw = stringArray(forKey: "vyrbe.sources") else { return nil }
        return Set(raw.compactMap { SourceID(rawValue: $0) })
    }
}

// MARK: - 自定义音源实现

/// 按用户填写的 JSON 接口配置实现的音源
struct CustomSource: MusicSource {
    let config: CustomSourceConfig

    var id: SourceID { .custom }
    var name: String { config.name }

    func searchSongs(_ keyword: String) async throws -> [Song] {
        guard !config.searchURL.isEmpty else { return [] }
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? keyword
        let urlString = config.searchURL.replacingOccurrences(of: "{kw}", with: encoded)
        guard let url = URL(string: urlString) else { return [] }
        let json = try await NetworkClient.json(url)
        let items = extractItems(from: json)
        return items.compactMap { item -> Song? in
            guard let rawID = stringValue(item[config.idKey]), !rawID.isEmpty else { return nil }
            return Song(
                id: "custom_\(config.id)_\(rawID)",
                title: stringValue(item[config.titleKey]) ?? "未知歌曲",
                artist: stringValue(item[config.artistKey]) ?? "未知歌手",
                album: stringValue(item[config.albumKey]) ?? "",
                coverURL: stringValue(item[config.coverKey]),
                source: .custom,
                sourceSongID: rawID,
                duration: 0,
                customSourceID: config.id
            )
        }
    }

    func playURL(for song: Song) async throws -> URL? {
        guard !config.playURLTemplate.isEmpty else { return nil }
        let filled = config.playURLTemplate.replacingOccurrences(of: "{id}", with: song.sourceSongID)
        return URL(string: filled)
    }

    private func extractItems(from json: [String: Any]) -> [[String: Any]] {
        guard !config.listPath.isEmpty else { return [] }
        var node: Any = json
        for key in config.listPath.split(separator: ".") {
            guard let dict = node as? [String: Any], let next = dict[String(key)] else { return [] }
            node = next
        }
        if let arr = node as? [[String: Any]] { return arr }
        if let dict = node as? [String: Any] {
            for key in ["list", "songs", "items", "data"] {
                if let arr = dict[key] as? [[String: Any]] { return arr }
            }
        }
        return []
    }

    private func stringValue(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }
}
