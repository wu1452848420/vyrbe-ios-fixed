import Foundation
import JavaScriptCore
import CryptoKit

// MARK: - 脚本音源模型

/// 一个已导入的 LX Music 自定义源脚本
struct LXScript: Identifiable, Codable, Hashable, Sendable {
    var id: String = UUID().uuidString
    var name: String = "音源脚本"
    var version: String = ""
    var author: String = ""
    /// 订阅地址（有值时表示来自订阅，可一键更新）
    var subscriptionURL: String? = nil
    /// 脚本文件名（存于 Documents/LXScripts 下）
    var fileName: String = ""
    var enabled: Bool = true
    var addedAt: Date = Date()

    var isSubscription: Bool { !(subscriptionURL ?? "").isEmpty }
}

/// 脚本仓库：负责导入、订阅、持久化，以及把歌曲换成播放地址
@MainActor
final class LXScriptStore: ObservableObject {
    static let shared = LXScriptStore()

    @Published private(set) var scripts: [LXScript] = []
    @Published var busy = false
    @Published var lastMessage: String?

    private var runtimes: [String: LXRuntime] = [:]
    private let dir: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        dir = docs.appendingPathComponent("LXScripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        load()
    }

    // MARK: 持久化

    private var indexURL: URL { dir.appendingPathComponent("index.json") }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([LXScript].self, from: data) else { return }
        scripts = list
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(scripts) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func fileURL(_ name: String) -> URL { dir.appendingPathComponent(name) }

    func code(for script: LXScript) -> String? {
        try? String(contentsOf: fileURL(script.fileName), encoding: .utf8)
    }

    // MARK: 导入

    /// 从脚本正文导入；重复内容会被忽略
    @discardableResult
    func addScript(code: String, fallbackName: String, subscriptionURL: String? = nil) throws -> LXScript {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 50 else { throw LXError.emptyScript }
        let digest = LXScriptStore.hash(trimmed)
        // 去重
        for script in scripts {
            if let existing = self.code(for: script), LXScriptStore.hash(existing) == digest {
                if let url = subscriptionURL, !url.isEmpty, script.subscriptionURL != url {
                    if let idx = scripts.firstIndex(where: { $0.id == script.id }) {
                        scripts[idx].subscriptionURL = url
                        persist()
                    }
                }
                throw LXError.duplicate
            }
        }
        let meta = LXScriptStore.metadata(from: trimmed, fallback: fallbackName)
        var script = LXScript(
            name: meta.name,
            version: meta.version,
            author: meta.author,
            subscriptionURL: subscriptionURL,
            fileName: "\(UUID().uuidString).js"
        )
        try trimmed.write(to: fileURL(script.fileName), atomically: true, encoding: .utf8)
        script.addedAt = Date()
        scripts.append(script)
        persist()
        return script
    }

    /// 添加订阅链接（直接指向脚本文件）
    func addSubscription(_ urlString: String) async {
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: clean), clean.hasPrefix("http") else {
            lastMessage = "订阅地址不合法，需要 http(s) 开头"
            return
        }
        busy = true
        defer { busy = false }
        do {
            let code = try await LXScriptStore.fetchText(url)
            let script = try addScript(code: code, fallbackName: url.lastPathComponent, subscriptionURL: clean)
            lastMessage = "已导入：\(script.name)"
        } catch {
            lastMessage = (error as? LXError)?.message ?? "拉取失败：\(error.localizedDescription)"
        }
    }

    /// 检查更新：重新拉取订阅内容并覆盖
    func update(_ script: LXScript) async {
        guard let raw = script.subscriptionURL, let url = URL(string: raw) else { return }
        busy = true
        defer { busy = false }
        do {
            let code = try await LXScriptStore.fetchText(url)
            try code.write(to: fileURL(script.fileName), atomically: true, encoding: .utf8)
            let meta = LXScriptStore.metadata(from: code, fallback: script.name)
            if let idx = scripts.firstIndex(where: { $0.id == script.id }) {
                scripts[idx].version = meta.version
                scripts[idx].name = meta.name
            }
            runtimes[script.id] = nil
            persist()
            lastMessage = "已更新：\(meta.name)"
        } catch {
            lastMessage = "更新失败：\(error.localizedDescription)"
        }
    }

    /// 读取本地 / iCloud 文件（会触发云端下载）
    static func readCoordinated(_ url: URL) -> Data? {
        let needsScope = url.startAccessingSecurityScopedResource()
        defer { if needsScope { url.stopAccessingSecurityScopedResource() } }
        var coordinated: Data?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { target in
            coordinated = try? Data(contentsOf: target)
        }
        if let coordinated, !coordinated.isEmpty { return coordinated }
        // 兜底：普通读取 + 触发 iCloud 下载
        if let fallback = try? Data(contentsOf: url), !fallback.isEmpty { return fallback }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        return nil
    }

    /// 导入本地文件：支持 .js 脚本、JSON 音源清单、以及 App 自己的 JSON 音源配置
    func importFile(_ url: URL) async {
        busy = true
        defer { busy = false }
        let name = url.lastPathComponent
        guard let data = LXScriptStore.readCoordinated(url) else {
            lastMessage = "读不到 \(name)：文件可能还在 iCloud 云端。请先在「文件」里把它下载到本机（长按 → 下载），或者改用「添加订阅链接」直接填脚本地址。"
            return
        }
        let head = String(decoding: data.prefix(400), as: UTF8.self)
        // 有些 .txt 里放的就是脚本，按内容判断
        let looksLikeScript = head.contains("lx.on") || head.contains("lx.request") || head.contains("function")
        // JS 脚本
        if url.pathExtension.lowercased() == "js" || (url.pathExtension.lowercased() != "json" && looksLikeScript) {
            do {
                let script = try addScript(code: String(decoding: data, as: UTF8.self), fallbackName: url.lastPathComponent)
                lastMessage = "已导入：\(script.name)"
            } catch {
                lastMessage = (error as? LXError)?.message ?? "导入失败"
            }
            return
        }
        // JSON
        let result = await importJSON(data)
        lastMessage = result
    }

    /// 扫描 App 自己的 Documents 目录（在「文件」App 里显示为「我的 iPhone → today」）
    func scanDocumentsFolder() async -> String {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let items = (try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)) ?? []
        let candidates = items.filter {
            !$0.hasDirectoryPath && ["js", "json", "txt"].contains($0.pathExtension.lowercased())
        }
        guard !candidates.isEmpty else {
            return "「文件 → 我的 iPhone → today」里没有 .js / .json 文件。把脚本拷进那个文件夹，再点这个按钮。"
        }
        var imported = 0
        var duplicated = 0
        var failed: [String] = []
        for url in candidates {
            await importFile(url)
            let message = lastMessage ?? ""
            if message.hasPrefix("已导入") { imported += 1 }
            else if message.contains("相同") { duplicated += 1 }
            else { failed.append("\(url.lastPathComponent)：\(message)") }
        }
        var parts: [String] = ["导入 \(imported) 个"]
        if duplicated > 0 { parts.append("重复 \(duplicated) 个") }
        if !failed.isEmpty { parts.append("失败 \(failed.joined(separator: "；"))") }
        return parts.joined(separator: "，")
    }

    /// 解析 JSON 音源文件
    /// 支持三种形态：
    /// 1. [{ "name": "...", "url": "https://.../script.js" }]      订阅清单
    /// 2. { "sources": [{ "name": "...", "rawScript": "..." }] }    内嵌脚本
    /// 3. 本 App 的搜索接口配置（含 searchURL 字段）
    func importJSON(_ data: Data) async -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            return "JSON 解析失败"
        }
        var entries: [[String: Any]] = []
        if let arr = obj as? [[String: Any]] {
            entries = arr
        } else if let dict = obj as? [String: Any] {
            if let arr = dict["sources"] as? [[String: Any]] {
                entries = arr
            } else if let arr = dict["data"] as? [[String: Any]] {
                entries = arr
            } else {
                entries = [dict]
            }
        }
        guard !entries.isEmpty else { return "文件里没有找到音源" }

        var addedScripts = 0
        var addedJSONSources = 0
        var failed: [String] = []

        for entry in entries {
            let name = (entry["name"] as? String) ?? (entry["title"] as? String) ?? "音源"
            // 内嵌脚本
            if let raw = (entry["rawScript"] as? String) ?? (entry["script"] as? String) ?? (entry["content"] as? String) {
                if (try? addScript(code: raw, fallbackName: name)) != nil { addedScripts += 1 }
                else { failed.append(name) }
                continue
            }
            // 订阅地址
            if let urlString = (entry["url"] as? String) ?? (entry["scriptUrl"] as? String) ?? (entry["subscription"] as? String),
               let url = URL(string: urlString), urlString.hasPrefix("http") {
                do {
                    let code = try await LXScriptStore.fetchText(url)
                    if (try? addScript(code: code, fallbackName: name, subscriptionURL: urlString)) != nil {
                        addedScripts += 1
                    } else {
                        failed.append(name)
                    }
                } catch {
                    failed.append(name)
                }
                continue
            }
            // App 自己的搜索接口配置
            if let search = entry["searchURL"] as? String, !search.isEmpty {
                var config = CustomSourceConfig()
                config.name = name
                config.searchURL = search
                if let v = entry["listPath"] as? String { config.listPath = v }
                if let v = entry["idKey"] as? String { config.idKey = v }
                if let v = entry["titleKey"] as? String { config.titleKey = v }
                if let v = entry["artistKey"] as? String { config.artistKey = v }
                if let v = entry["albumKey"] as? String { config.albumKey = v }
                if let v = entry["coverKey"] as? String { config.coverKey = v }
                if let v = entry["playURLTemplate"] as? String { config.playURLTemplate = v }
                SourceRegistry.shared.addCustom(config)
                addedJSONSources += 1
                continue
            }
            failed.append(name)
        }

        var parts: [String] = []
        if addedScripts > 0 { parts.append("导入脚本 \(addedScripts) 个") }
        if addedJSONSources > 0 { parts.append("导入接口音源 \(addedJSONSources) 个") }
        if !failed.isEmpty { parts.append("失败：\(failed.joined(separator: "、"))") }
        return parts.isEmpty ? "没有可导入的音源" : parts.joined(separator: "，")
    }

    // MARK: 管理

    func toggle(_ script: LXScript) {
        guard let idx = scripts.firstIndex(where: { $0.id == script.id }) else { return }
        scripts[idx].enabled.toggle()
        persist()
    }

    func delete(_ script: LXScript) {
        scripts.removeAll { $0.id == script.id }
        runtimes[script.id] = nil
        try? FileManager.default.removeItem(at: fileURL(script.fileName))
        persist()
    }

    // MARK: 取播放地址

    /// 依次询问已启用的脚本，拿到第一个可播放地址
    func resolveURL(for song: Song) async -> URL? {
        let active = scripts.filter { $0.enabled }
        guard !active.isEmpty else { return nil }
        let info = LXScriptStore.musicInfo(for: song)
        let source = LXScriptStore.lxSourceID(song.source)
        for script in active {
            guard let code = self.code(for: script) else { continue }
            let runtime: LXRuntime
            if let cached = runtimes[script.id] {
                runtime = cached
            } else {
                runtime = LXRuntime(code: code, name: script.name)
                runtimes[script.id] = runtime
            }
            for type in LXScriptStore.qualityChain {
                if let text = await runtime.musicURL(source: source, type: type, info: info),
                   let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    return url
                }
            }
        }
        return nil
    }

    /// 取脚本的诊断信息
    func debugSnapshot(_ script: LXScript) async -> (loadError: String?, logs: [String]) {
        guard let code = self.code(for: script) else { return ("脚本文件丢失", []) }
        let runtime = runtimes[script.id] ?? LXRuntime(code: code, name: script.name)
        runtimes[script.id] = runtime
        return await runtime.snapshot()
    }

    /// 自检：用一首公开歌曲试跑脚本，方便判断脚本本身是否可用
    func selfTest(_ script: LXScript) async -> String {
        guard let code = self.code(for: script) else { return "脚本文件丢失，请重新导入" }
        let runtime: LXRuntime
        if let cached = runtimes[script.id] {
            runtime = cached
        } else {
            runtime = LXRuntime(code: code, name: script.name)
            runtimes[script.id] = runtime
        }
        if let error = runtime.loadError { return "加载失败：\(error)" }
        let info: [String: Any] = [
            "songmid": "3790007",
            "copyrightId": "60054701923",
            "name": "晴天",
            "singer": "周杰伦",
            "albumName": "叶惠美",
            "interval": "04:29",
            "source": "mg"
        ]
        for type in ["128k"] {
            if let url = await runtime.musicURL(source: "mg", type: type, info: info) {
                return "自检通过（\(type)）：\(String(url.prefix(48)))…"
            }
        }
        let snapshot = await runtime.snapshot()
        let tail = snapshot.logs.suffix(8).joined(separator: " ⟶ ")
        lastMessage = tail
        return "自检失败：脚本没有返回可用地址。日志：\(tail.isEmpty ? "（无输出）" : tail)"
    }

    // MARK: 工具

    static let qualityChain = ["320k", "128k"]

    static func lxSourceID(_ id: SourceID) -> String {
        switch id {
        case .kugou: return "kg"
        case .netease: return "wy"
        case .qq: return "tx"
        case .migu: return "mg"
        case .kuwo: return "kw"
        case .custom: return "custom"
        }
    }

    static func musicInfo(for song: Song) -> [String: Any] {
        var info: [String: Any] = [
            "name": song.title,
            "singer": song.artist,
            "albumName": song.album,
            "interval": timeText(song.duration),
            "source": lxSourceID(song.source)
        ]
        let sid = song.sourceSongID
        switch song.source {
        case .kugou:
            info["hash"] = sid
            if let album = song.extra?["albumId"] { info["albumId"] = album }
        case .netease:
            info["songmid"] = Int(sid) ?? sid
            info["strMediaMid"] = sid
        case .qq:
            info["songmid"] = sid
            info["strMediaMid"] = song.extra?["strMediaMid"] ?? sid
        case .migu:
            info["songmid"] = sid
            info["copyrightId"] = song.extra?["copyrightId"] ?? ""
            info["contentId"] = song.extra?["contentId"] ?? ""
            if let album = song.extra?["albumId"] { info["albumId"] = album }
        case .kuwo:
            info["songmid"] = sid
        case .custom:
            info["songmid"] = sid
        }
        if let extra = song.extra {
            for (key, value) in extra where info[key] == nil { info[key] = value }
        }
        return info
    }

    private static func timeText(_ seconds: TimeInterval) -> String {
        guard seconds > 0 else { return "" }
        let total = Int(seconds.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func hash(_ text: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func metadata(from code: String, fallback: String) -> (name: String, version: String, author: String) {
        var name = fallback
        var version = ""
        var author = ""
        // 只读脚本头部的注释块
        let head = String(code.prefix(1200))
        for line in head.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("*") || text.hasPrefix("//") || text.hasPrefix("/*") else { continue }
            let body = text
                .replacingOccurrences(of: "/*", with: "")
                .replacingOccurrences(of: "*/", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "* /"))
            if body.hasPrefix("@name") {
                let v = body.replacingOccurrences(of: "@name", with: "").trimmingCharacters(in: .whitespaces)
                if !v.isEmpty { name = v }
            } else if body.hasPrefix("@version") {
                version = body.replacingOccurrences(of: "@version", with: "").trimmingCharacters(in: .whitespaces)
            } else if body.hasPrefix("@author") {
                author = body.replacingOccurrences(of: "@author", with: "").trimmingCharacters(in: .whitespaces)
            }
        }
        if name.isEmpty { name = fallback }
        return (name, version, author)
    }

    static func fetchText(_ url: URL) async throws -> String {
        var req = URLRequest(url: url)
        req.timeoutInterval = 25
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw LXError.network("HTTP \(http.statusCode)")
        }
        guard let text = String(data: data, encoding: .utf8), text.count > 50 else {
            throw LXError.emptyScript
        }
        return text
    }
}

enum LXError: Error {
    case emptyScript
    case duplicate
    case network(String)
    case runtime(String)

    var message: String {
        switch self {
        case .emptyScript: return "脚本内容为空或不是文本脚本"
        case .duplicate: return "脚本内容与已有的音源相同，先删掉旧的再导入"
        case .network(let text): return "网络错误：\(text)"
        case .runtime(let text): return "脚本运行错误：\(text)"
        }
    }
}

// MARK: - 脚本运行时（JavaScriptCore）

/// 在独立串行队列上跑一个 LX 脚本，只对外提供「给我播放地址」
final class LXRuntime {
    private let queue = DispatchQueue(label: "vyrbe.lx.runtime")
    private var context: JSContext?
    private var pending: [String: CheckedContinuation<String?, Never>] = [:]
    private var seq = 0
    private(set) var loadError: String?
    /// 脚本运行日志（最近 200 条），用于自检排错
    private var logs: [String] = []

    init(code: String, name: String) {
        queue.sync { bootstrap(code: code, name: name) }
    }

    // MARK: 对外接口

    func musicURL(source: String, type: String, info: [String: Any]) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            queue.async {
                guard let ctx = self.context, self.loadError == nil else {
                    continuation.resume(returning: nil)
                    return
                }
                self.seq += 1
                let ticket = "q\(self.seq)"
                let infoData = (try? JSONSerialization.data(withJSONObject: info)) ?? Data("{}".utf8)
                let infoJSON = String(data: infoData, encoding: .utf8) ?? "{}"
                self.pending[ticket] = continuation
                self.queue.asyncAfter(deadline: .now() + 15) { [weak self] in
                    guard let self else { return }
                    if let waiting = self.pending.removeValue(forKey: ticket) {
                        waiting.resume(returning: nil)
                    }
                }
                guard let invoke = ctx.objectForKeyedSubscript("__lxInvoke") else {
                    if let waiting = self.pending.removeValue(forKey: ticket) {
                        waiting.resume(returning: nil)
                    }
                    return
                }
                invoke.call(withArguments: ["musicUrl", source, type, infoJSON, ticket])
                self.pump()
            }
        }
    }

    // MARK: 初始化

    private func bootstrap(code: String, name: String) {
        guard let ctx = JSContext() else {
            loadError = "无法创建脚本引擎"
            return
        }
        context = ctx
        ctx.exceptionHandler = { [weak self] _, exception in
            if let message = exception?.toString() {
                self?.loadError = message
            }
        }

        let resolveBlock: @convention(block) (String, String) -> Void = { [weak self] ticket, payload in
            self?.finish(ticket: ticket, payload: payload, isError: false)
        }
        let rejectBlock: @convention(block) (String, String) -> Void = { [weak self] ticket, message in
            self?.finish(ticket: ticket, payload: message, isError: true)
        }
        let requestBlock: @convention(block) (String, String, String) -> Void = { [weak self] ticket, url, options in
            self?.startRequest(ticket: ticket, urlString: url, optionsJSON: options)
        }
        let timerBlock: @convention(block) (String, Double) -> Void = { [weak self] ticket, milliseconds in
            self?.scheduleTimer(ticket: ticket, milliseconds: milliseconds)
        }
        let logBlock: @convention(block) (String) -> Void = { [weak self] line in
            guard let self else { return }
            self.logs.append(line)
            if self.logs.count > 200 { self.logs.removeFirst(self.logs.count - 200) }
        }
        let randomBlock: @convention(block) (Int) -> [Int] = { count in
            var generator = SystemRandomNumberGenerator()
            return (0..<max(0, min(count, 1024))).map { _ in Int.random(in: 0...255, using: &generator) }
        }

        ctx.setObject(unsafeBitCast(resolveBlock, to: AnyObject.self), forKeyedSubscript: "__lxResolve" as NSString)
        ctx.setObject(unsafeBitCast(rejectBlock, to: AnyObject.self), forKeyedSubscript: "__lxReject" as NSString)
        ctx.setObject(unsafeBitCast(requestBlock, to: AnyObject.self), forKeyedSubscript: "__lxRequest" as NSString)
        ctx.setObject(unsafeBitCast(timerBlock, to: AnyObject.self), forKeyedSubscript: "__lxTimer" as NSString)
        ctx.setObject(unsafeBitCast(randomBlock, to: AnyObject.self), forKeyedSubscript: "__lxRandomBytes" as NSString)
        ctx.setObject(unsafeBitCast(logBlock, to: AnyObject.self), forKeyedSubscript: "__lxLog" as NSString)
        ctx.setObject(name, forKeyedSubscript: "__lxScriptName" as NSString)

        ctx.evaluateScript(LXRuntime.shim)
        if let exception = ctx.exception {
            loadError = "运行时初始化失败：\(exception.toString() ?? "")"
            return
        }
        ctx.evaluateScript(code)
        if let exception = ctx.exception {
            loadError = "脚本加载失败：\(exception.toString() ?? "")"
            return
        }
        let bridge = ctx.evaluateScript("typeof __lxRequest + ',' + typeof __lxResolve + ',' + typeof __lxRequestDone")
        logs.append("bridge: \(bridge?.toString() ?? "nil")")
        let hasHandler = ctx.evaluateScript("typeof __handlers['request'] === 'function'")
        if hasHandler?.toBool() != true {
            loadError = "脚本没有注册 request 回调"
        }
    }

    /// 运行时诊断信息
    func snapshot() async -> (loadError: String?, logs: [String]) {
        await withCheckedContinuation { (continuation: CheckedContinuation<(loadError: String?, logs: [String]), Never>) in
            queue.async {
                continuation.resume(returning: (self.loadError, self.logs))
            }
        }
    }

    // MARK: 回调

    private func finish(ticket: String, payload: String, isError: Bool) {
        guard let waiting = pending.removeValue(forKey: ticket) else { return }
        if isError {
            waiting.resume(returning: nil)
            return
        }
        let text = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != "null" else {
            waiting.resume(returning: nil)
            return
        }
        if let data = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) {
            if let url = object as? String {
                waiting.resume(returning: url)
                return
            }
            if let dict = object as? [String: Any], let url = dict["url"] as? String {
                waiting.resume(returning: url)
                return
            }
        }
        waiting.resume(returning: nil)
    }

    private func startRequest(ticket: String, urlString: String, optionsJSON: String) {
        let options = (optionsJSON.data(using: .utf8))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        guard let url = URL(string: urlString) else {
            deliverRequest(ticket: ticket, error: "地址不合法", body: nil)
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = ((options["method"] as? String) ?? "GET").uppercased()
        if let timeout = options["timeout"] as? Double, timeout > 0 {
            request.timeoutInterval = min(timeout / 1000, 40)
        } else {
            request.timeoutInterval = 20
        }
        var headers: [String: String] = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        ]
        if let custom = options["headers"] as? [String: Any] {
            for (key, value) in custom { headers[key] = "\(value)" }
        }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let body = options["body"] {
            if let text = body as? String {
                request.httpBody = Data(text.utf8)
            } else if let array = body as? [Any] {
                request.httpBody = Data(array.compactMap { ($0 as? NSNumber).map { UInt8(truncating: $0) } })
            }
        }
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            self.queue.async {
                if let error = error {
                    self.deliverRequest(ticket: ticket, error: error.localizedDescription, body: nil)
                    return
                }
                let http = response as? HTTPURLResponse
                var headerMap: [String: String] = [:]
                http?.allHeaderFields.forEach { key, value in
                    let name = "\(key)".lowercased()
                    if name == "content-encoding" || name == "content-length" { return }
                    headerMap["\(key)"] = "\(value)"
                }
                let payload = data ?? Data()
                let object: [String: Any] = [
                    "statusCode": http?.statusCode ?? 0,
                    "statusMessage": "",
                    "headers": headerMap,
                    "bytes": payload.prefix(6_000_000).map { Int($0) },
                    "body": String(decoding: payload, as: UTF8.self)
                ]
                let json = (try? JSONSerialization.data(withJSONObject: object))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                self.deliverRequest(ticket: ticket, error: nil, body: json)
            }
        }.resume()
    }

    private func deliverRequest(ticket: String, error: String?, body: String?) {
        guard let ctx = context else { return }
        let callback = ctx.objectForKeyedSubscript("__lxRequestDone")
        callback?.call(withArguments: [ticket, error ?? "", body ?? "{}"])
        pump()
    }

    /// 推进一次 JS 入口，促使 Promise 的后续回调被执行
    private func pump() {
        _ = context?.evaluateScript("void 0")
    }

    private func scheduleTimer(ticket: String, milliseconds: Double) {
        let seconds = max(0, min(milliseconds, 600_000)) / 1000
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, let ctx = self.context else { return }
            ctx.objectForKeyedSubscript("__lxFireTimer")?.call(withArguments: [ticket])
            self.pump()
        }
    }

    // MARK: 脚本侧的 lx 运行时

    private static let shim = #"""
var __handlers = {};
var __reqCbs = {};
var __reqSeq = 0;
var __timers = {};
var __timerSeq = 0;

function __fromUtf8(str) {
  var out = [];
  for (var i = 0; i < str.length; i++) {
    var c = str.charCodeAt(i);
    if (c < 0x80) { out.push(c); }
    else if (c < 0x800) { out.push(0xC0 | (c >> 6), 0x80 | (c & 63)); }
    else if (c >= 0xD800 && c <= 0xDBFF) {
      var c2 = str.charCodeAt(++i);
      var cp = 0x10000 + ((c - 0xD800) << 10) + (c2 - 0xDC00);
      out.push(0xF0 | (cp >> 18), 0x80 | ((cp >> 12) & 63), 0x80 | ((cp >> 6) & 63), 0x80 | (cp & 63));
    } else { out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63)); }
  }
  return new Uint8Array(out);
}

function __utf8Str(u8) {
  var s = '', i = 0;
  while (i < u8.length) {
    var b = u8[i++];
    if (b < 0x80) { s += String.fromCharCode(b); }
    else if (b < 0xE0) { s += String.fromCharCode(((b & 31) << 6) | (u8[i++] & 63)); }
    else if (b < 0xF0) { s += String.fromCharCode(((b & 15) << 12) | ((u8[i++] & 63) << 6) | (u8[i++] & 63)); }
    else {
      var cp = ((b & 7) << 18) | ((u8[i++] & 63) << 12) | ((u8[i++] & 63) << 6) | (u8[i++] & 63);
      cp -= 0x10000;
      s += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 1023));
    }
  }
  return s;
}

var __B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

function __toBase64(u8) {
  var out = '', i = 0;
  for (; i + 2 < u8.length; i += 3) {
    var n = (u8[i] << 16) | (u8[i + 1] << 8) | u8[i + 2];
    out += __B64[(n >> 18) & 63] + __B64[(n >> 12) & 63] + __B64[(n >> 6) & 63] + __B64[n & 63];
  }
  var left = u8.length - i;
  if (left === 1) {
    var n1 = u8[i] << 16;
    out += __B64[(n1 >> 18) & 63] + __B64[(n1 >> 12) & 63] + '==';
  } else if (left === 2) {
    var n2 = (u8[i] << 16) | (u8[i + 1] << 8);
    out += __B64[(n2 >> 18) & 63] + __B64[(n2 >> 12) & 63] + __B64[(n2 >> 6) & 63] + '=';
  }
  return out;
}

function __fromBase64(str) {
  var clean = String(str).replace(/[^A-Za-z0-9+/=]/g, '');
  var out = [], buf = 0, bits = 0;
  for (var i = 0; i < clean.length; i++) {
    var ch = clean.charAt(i);
    if (ch === '=') { break; }
    var v = __B64.indexOf(ch);
    if (v < 0) { continue; }
    buf = (buf << 6) | v;
    bits += 6;
    if (bits >= 8) { bits -= 8; out.push((buf >> bits) & 255); }
  }
  return new Uint8Array(out);
}

function __toHex(u8) {
  var s = '';
  for (var i = 0; i < u8.length; i++) {
    var h = u8[i].toString(16);
    s += h.length === 1 ? '0' + h : h;
  }
  return s;
}

function __fromHex(str) {
  var s = String(str).replace(/[^0-9a-fA-F]/g, '');
  var out = [];
  for (var i = 0; i + 1 < s.length; i += 2) { out.push(parseInt(s.substr(i, 2), 16)); }
  return new Uint8Array(out);
}

function __toU8(value) {
  if (value instanceof Uint8Array) { return value; }
  if (value instanceof ArrayBuffer) { return new Uint8Array(value); }
  if (typeof value === 'string') { return __fromUtf8(value); }
  if (value && value.length !== undefined) { return new Uint8Array(value); }
  return new Uint8Array(0);
}

var __buffer = {
  from: function (value, encoding) {
    if (typeof value === 'string') {
      if (encoding === 'base64') { return __fromBase64(value); }
      if (encoding === 'hex') { return __fromHex(value); }
      return __fromUtf8(value);
    }
    return __toU8(value);
  },
  bufToString: function (value, format) {
    var u8 = __toU8(value);
    if (format === 'base64') { return __toBase64(u8); }
    if (format === 'hex') { return __toHex(u8); }
    return __utf8Str(u8);
  },
  concat: function (list) {
    var total = 0, i;
    for (i = 0; i < list.length; i++) { total += __toU8(list[i]).length; }
    var out = new Uint8Array(total), offset = 0;
    for (i = 0; i < list.length; i++) {
      var part = __toU8(list[i]);
      out.set(part, offset);
      offset += part.length;
    }
    return out;
  }
};

function __md5(str) {
  var bytes = __fromUtf8(String(str));
  var len = bytes.length;
  var words = [];
  for (var i = 0; i < len; i++) { words[i >> 2] = (words[i >> 2] || 0) | (bytes[i] << ((i % 4) * 8)); }
  words[len >> 2] = (words[len >> 2] || 0) | (0x80 << ((len % 4) * 8));
  var wordCount = ((len + 8) >> 6) + 1;
  for (var w = 0; w < wordCount * 16; w++) { if (words[w] === undefined) { words[w] = 0; } }
  words[wordCount * 16 - 2] = len * 8;
  var a0 = 0x67452301, b0 = 0xEFCDAB89, c0 = 0x98BADCFE, d0 = 0x10325476;
  var S = [7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
           5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,
           4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
           6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21];
  var K = [];
  for (var k = 0; k < 64; k++) { K[k] = Math.floor(Math.abs(Math.sin(k + 1)) * 4294967296) | 0; }
  for (var block = 0; block < wordCount; block++) {
    var M = words.slice(block * 16, block * 16 + 16);
    var A = a0, B = b0, C = c0, D = d0;
    for (var step = 0; step < 64; step++) {
      var F, g;
      if (step < 16) { F = (B & C) | (~B & D); g = step; }
      else if (step < 32) { F = (D & B) | (~D & C); g = (5 * step + 1) % 16; }
      else if (step < 48) { F = B ^ C ^ D; g = (3 * step + 5) % 16; }
      else { F = C ^ (B | ~D); g = (7 * step) % 16; }
      F = (F + A + K[step] + M[g]) | 0;
      A = D;
      D = C;
      C = B;
      B = (B + ((F << S[step]) | (F >>> (32 - S[step])))) | 0;
    }
    a0 = (a0 + A) | 0; b0 = (b0 + B) | 0; c0 = (c0 + C) | 0; d0 = (d0 + D) | 0;
  }
  var out = new Uint8Array(16);
  [a0, b0, c0, d0].forEach(function (word, index) {
    out[index * 4] = word & 255;
    out[index * 4 + 1] = (word >> 8) & 255;
    out[index * 4 + 2] = (word >> 16) & 255;
    out[index * 4 + 3] = (word >> 24) & 255;
  });
  return __toHex(out);
}

var lx = {
  version: '2.0.0',
  env: 'mobile',
  EVENT_NAMES: { request: 'request', inited: 'inited', updateAlert: 'updateAlert' },
  currentScriptInfo: { name: '', description: '', version: '', author: '', homepage: '', rawScript: '' },
  on: function (name, handler) { __handlers[name] = handler; },
  send: function (name, data) { },
  request: function (url, options, callback) {
    if (typeof options === 'function') { callback = options; options = {}; }
    var ticket = String(++__reqSeq);
    __reqCbs[ticket] = callback;
    __log('req ' + String(url).slice(0, 160));
    var payload = {};
    try { payload = JSON.parse(JSON.stringify(options || {})); } catch (e) { payload = {}; }
    __lxRequest(ticket, String(url), JSON.stringify(payload));
  },
  utils: {
    buffer: __buffer,
    crypto: {
      md5: function (text) { return __md5(text); },
      randomBytes: function (count) { return new Uint8Array(__lxRandomBytes(count | 0)); },
      aesEncrypt: function () { throw new Error('当前版本未内置 AES，请换用不需要 AES 的音源脚本'); },
      aesDecrypt: function () { throw new Error('当前版本未内置 AES，请换用不需要 AES 的音源脚本'); },
      rsaEncrypt: function () { throw new Error('当前版本未内置 RSA，请换用不需要 RSA 的音源脚本'); }
    },
    zlib: {
      inflate: function () { throw new Error('当前版本未内置 zlib'); },
      deflate: function () { throw new Error('当前版本未内置 zlib'); }
    }
  }
};

function __lxRequestDone(ticket, error, json) {
  var callback = __reqCbs[ticket];
  delete __reqCbs[ticket];
  if (!callback) { return; }
  if (error) { __log('req err ' + String(error).slice(0, 160)); callback(new Error(String(error))); return; }
  var response;
  try { response = JSON.parse(json); } catch (e) { callback(new Error('响应解析失败')); return; }
  __log('resp ' + response.statusCode + ' len=' + (response.bytes ? response.bytes.length : 0));
  var bytes = new Uint8Array(response.bytes || []);
  response.bytes = bytes;
  response.raw = bytes;
  callback(null, response);
}

function __lxInvoke(action, source, type, infoJSON, ticket) {
  var handler = __handlers['request'];
  if (typeof handler !== 'function') { __lxReject(ticket, '脚本没有注册 request 回调'); return; }
  var musicInfo;
  try { musicInfo = JSON.parse(infoJSON); } catch (e) { musicInfo = {}; }
  var payload = {
    source: source,
    action: action,
    info: action === 'musicUrl' ? { type: type, musicInfo: musicInfo } : { musicInfo: musicInfo }
  };
  __log('invoke ' + source + '/' + action + '/' + type);
  var result;
  try {
    result = handler(payload);
  } catch (e) {
    __lxReject(ticket, String(e && e.message ? e.message : e));
    return;
  }
  var promise = result && result.promise ? result.promise : result;
  if (!promise || typeof promise.then !== 'function') {
    var direct;
    try { direct = JSON.stringify(promise === undefined ? null : promise); } catch (e) { direct = 'null'; }
    __log('direct result');
    __lxResolve(ticket, direct);
    return;
  }
  __startPump(ticket);
  Promise.resolve(promise).then(function (value) {
    __stopPump(ticket);
    var text;
    try { text = JSON.stringify(value === undefined ? null : value); } catch (e) { text = 'null'; }
    __log('resolved ' + String(text).slice(0, 120));
    __lxResolve(ticket, text);
  }, function (error) {
    __stopPump(ticket);
    var message = String(error && error.message ? error.message : error);
    __log('rejected ' + message.slice(0, 160));
    __lxReject(ticket, message);
  });
}

var __pumps = {};

function __startPump(ticket) {
  if (__pumps[ticket]) { return; }
  __pumps[ticket] = setInterval(function () { }, 150);
}

function __stopPump(ticket) {
  if (__pumps[ticket]) {
    clearInterval(__pumps[ticket]);
    delete __pumps[ticket];
  }
}

function __log(line) {
  try {
    if (typeof __lxLog === 'function') { __lxLog(String(line)); }
  } catch (e) { }
}

function setTimeout(fn, ms) {
  var ticket = String(++__timerSeq);
  __timers[ticket] = { fn: fn, repeat: false, ms: Number(ms) || 0 };
  __lxTimer(ticket, Number(ms) || 0);
  return ticket;
}

function setInterval(fn, ms) {
  var ticket = String(++__timerSeq);
  __timers[ticket] = { fn: fn, repeat: true, ms: Number(ms) || 0 };
  __lxTimer(ticket, Number(ms) || 0);
  return ticket;
}

function clearTimeout(ticket) { delete __timers[ticket]; }
function clearInterval(ticket) { delete __timers[ticket]; }

function __lxFireTimer(ticket) {
  var timer = __timers[ticket];
  if (!timer) { return; }
  if (!timer.repeat) { delete __timers[ticket]; }
  try { timer.fn(); } catch (e) { }
  if (timer.repeat) { __lxTimer(ticket, timer.ms); }
}

var console = {
  log: function () { __log(Array.prototype.slice.call(arguments).join(' ')); },
  warn: function () { __log('warn: ' + Array.prototype.slice.call(arguments).join(' ')); },
  error: function () { __log('error: ' + Array.prototype.slice.call(arguments).join(' ')); },
  info: function () { __log(Array.prototype.slice.call(arguments).join(' ')); }
};
"""#
}
