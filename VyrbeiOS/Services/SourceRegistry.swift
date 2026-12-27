import Foundation

/// 音源注册表：集中管理启用的音源
@MainActor
final class SourceRegistry: ObservableObject {
    static let shared = SourceRegistry()

    @Published var enabled: Set<SourceID> {
        didSet { UserDefaults.standard.save(enabled) }
    }

    private let all: [SourceID: any MusicSource] = [
        .kugou: KugouSource(),
        .netease: NetEaseSource(),
        .qq: QQSource(),
        .migu: MiguSource(),
        .kuwo: KuwoSource()
    ]

    /// 默认启用的音源：酷我、咪咕接口已失效，默认关闭
    private static let defaultSources: Set<SourceID> = [.netease, .kugou, .qq]

    private init() {
        // v2：首次启动新版时重置为可用音源，避免旧版本残留的失效音源拖慢首页
        if UserDefaults.standard.string(forKey: "vyrbe.sources.version") != "2" {
            UserDefaults.standard.set("2", forKey: "vyrbe.sources.version")
            UserDefaults.standard.set(Self.defaultSources.map { $0.rawValue }.sorted(), forKey: "vyrbe.sources")
            self.enabled = Self.defaultSources
        } else {
            self.enabled = UserDefaults.standard.loadSources() ?? Self.defaultSources
        }
    }

    func source(for id: SourceID) -> (any MusicSource)? {
        guard enabled.contains(id) else { return nil }
        return all[id]
    }

    var activeSources: [any MusicSource] {
        SourceID.allCases.filter { enabled.contains($0) }.compactMap { all[$0] }
    }

    func toggle(_ id: SourceID) {
        if enabled.contains(id) {
            if enabled.count == 1 { return } // 至少保留一个
            enabled.remove(id)
        } else {
            enabled.insert(id)
        }
    }
}

private extension UserDefaults {
    func loadSources() -> Set<SourceID>? {
        guard let raw = stringArray(forKey: "vyrbe.sources") else { return nil }
        return Set(raw.compactMap { SourceID(rawValue: $0) })
    }
    func save(_ set: Set<SourceID>) {
        setUserDefault(set.map(\.rawValue).sorted(), forKey: "vyrbe.sources")
    }
    func setUserDefault(_ value: Any?, forKey key: String) { set(value, forKey: key) }
}
