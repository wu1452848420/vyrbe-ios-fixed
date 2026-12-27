import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct MoreView: View {
    @EnvironmentObject var registry: SourceRegistry
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var library: LibraryViewModel
    @EnvironmentObject var player: AudioEngine

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { LocalModeView() } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                LinearGradient(colors: settings.theme.gradientColors,
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
                                Image(systemName: "person.fill").font(.title).foregroundColor(.white)
                            }
                            .frame(width: 56, height: 56).clipShape(Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text("本地模式").font(.headline)
                                Text("无需登录，收藏与设置只保存在本机").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("音乐库") {
                    NavigationLink { FavoritesView() } label: {
                        Label("我喜欢的音乐", systemImage: "heart.fill").tint(.pink)
                    }
                    NavigationLink { RecentView() } label: {
                        Label("最近播放", systemImage: "clock.fill").tint(.orange)
                    }
                    NavigationLink { SourcesView() } label: {
                        Label("播放源管理", systemImage: "slider.horizontal.3").tint(settings.theme.primary)
                    }
                    NavigationLink {
                        PendingFeatureView(title: "本地音乐",
                                           detail: "受 iOS 沙盒限制，读取系统音乐库需要在 Info.plist 声明媒体库权限并使用 MediaPlayer 框架；当前重建版还没有接入这一层，所以先不放入口的假按钮。")
                    } label: {
                        Label("本地音乐", systemImage: "folder.fill").tint(.blue)
                    }
                    NavigationLink {
                        PendingFeatureView(title: "听歌识曲",
                                           detail: "识曲依赖 ShazamKit：需要麦克风权限、系统音频匹配服务与 Apple 侧能力，当前版本尚未接入。")
                    } label: {
                        Label("听歌识曲", systemImage: "waveform.path.ecg").tint(.green)
                    }
                }

                Section("外观") {
                    ThemePicker()
                    Stepper {
                        HStack { Label("字号", systemImage: "textformat.size"); Spacer(); Text(fontSizeName) }
                    } onIncrement: { if settings.fontSize < 3 { settings.fontSize += 1 } }
                    onDecrement: { if settings.fontSize > 0 { settings.fontSize -= 1 } }
                    Toggle(isOn: $settings.blurCover) {
                        Label("模糊封面", systemImage: "circle.lefthalf.filled")
                    }
                }

                Section("工具") {
                    NavigationLink { StatsView() } label: {
                        Label("听歌统计", systemImage: "chart.bar.xaxis").tint(.purple)
                    }
                    NavigationLink { BackupView() } label: {
                        Label("备份与恢复", systemImage: "externaldrive.fill").tint(.teal)
                    }
                    NavigationLink { SleepTimerView() } label: {
                        Label("定时关闭", systemImage: "moon.fill").tint(.indigo)
                    }
                    NavigationLink { PlaylistCodeView() } label: {
                        Label("歌单口令", systemImage: "key.fill").tint(.brown)
                    }
                }

                Section("关于 today") {
                    NavigationLink { AboutView() } label: {
                        Label("关于与鸣谢", systemImage: "info.circle")
                    }
                    NavigationLink { AgreementView() } label: {
                        Label("用户协议", systemImage: "doc.text")
                    }
                    NavigationLink { PrivacyView() } label: {
                        Label("隐私政策", systemImage: "hand.raised.fill")
                    }
                    NavigationLink { FeedbackView() } label: {
                        Label("意见反馈", systemImage: "envelope.fill")
                    }
                    HStack {
                        Label("版本", systemImage: "number")
                        Spacer()
                        Text("1.1 (iOS 重建版)").foregroundStyle(.secondary).font(.caption)
                    }
                }
            }
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private var fontSizeName: String {
        ["小", "标准", "大", "特大"][settings.fontSize]
    }
}

// MARK: - 主题色选择器

private struct ThemePicker: View {
    @EnvironmentObject var settings: AppSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("主题色", systemImage: "paintpalette.fill")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 10) {
                ForEach(AppTheme.allCases) { t in
                    Button { settings.theme = t } label: {
                        ZStack {
                            Circle().fill(LinearGradient(colors: t.gradientColors,
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                            if settings.theme == t {
                                Image(systemName: "checkmark").font(.caption.bold()).foregroundColor(.white)
                            }
                        }
                        .frame(width: 30, height: 30)
                        .overlay(Circle().stroke(settings.theme == t ? Color.primary : Color.clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

// MARK: - 音乐库

struct FavoritesView: View {
    @EnvironmentObject var library: LibraryViewModel
    @EnvironmentObject var player: AudioEngine
    var body: some View {
        List {
            if library.favoriteSongs.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "heart").font(.system(size: 44)).foregroundStyle(.pink)
                    Text("还没有收藏，播放页右上角点一下心形").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 40)
                .listRowBackground(Color.clear)
            } else {
                ForEach(library.favoriteSongs) { song in
                    SongRow(song: song) { player.play(song, from: library.favoriteSongs) }
                }
            }
        }
        .navigationTitle("我喜欢的音乐")
    }
}

struct RecentView: View {
    @EnvironmentObject var player: AudioEngine

    private var songsOfRecords: [Song] { player.records.map { $0.song } }

    var body: some View {
        List {
            if player.records.isEmpty {
                Text("还没有播放记录").foregroundStyle(.secondary)
            } else {
                ForEach(player.records) { record in
                    HStack {
                        SongRow(song: record.song) { player.play(record.song, from: songsOfRecords) }
                        Text("\(record.count) 次")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("最近播放")
    }
}

private struct LocalModeView: View {
    var body: some View {
        List {
            Section {
                Text("当前是本地模式：不需要注册账号，收藏、音源设置、播放统计都存在本机 UserDefaults 中。")
                Text("卸载 App 会一起清掉这些数据，重要内容请用「备份与恢复」导出。")
            }
        }
        .navigationTitle("本地模式")
    }
}

private struct PendingFeatureView: View {
    let title: String
    let detail: String

    var body: some View {
        List {
            Section {
                Text(detail).font(.callout)
            } footer: {
                Text("保留这个入口是为了说明现状，避免点了没有任何反应。")
            }
        }
        .navigationTitle(title)
    }
}

// MARK: - 工具

struct StatsView: View {
    @EnvironmentObject var player: AudioEngine

    private var totalPlays: Int { player.records.reduce(0) { $0 + $1.count } }

    var body: some View {
        List {
            Section {
                HStack {
                    Text("累计播放")
                    Spacer()
                    Text("\(totalPlays) 次").foregroundStyle(.secondary)
                }
                HStack {
                    Text("歌曲数")
                    Spacer()
                    Text("\(player.records.count) 首").foregroundStyle(.secondary)
                }
            }
            Section("最常播放") {
                if player.records.isEmpty {
                    Text("暂无记录，播放几首再来看").foregroundStyle(.secondary)
                } else {
                    ForEach(topRecords) { record in
                        HStack {
                            SongRow(song: record.song) { player.play(record.song, from: topRecords.map { $0.song }) }
                            Text("\(record.count) 次").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                Button("清空统计", role: .destructive) { player.clearRecords() }
            }
        }
        .navigationTitle("听歌统计")
    }

    private var topRecords: [PlayRecord] {
        Array(player.records.sorted { $0.count > $1.count }.prefix(20))
    }
}

struct SleepTimerView: View {
    @EnvironmentObject var player: AudioEngine
    private let options = [15, 30, 45, 60, 90]

    var body: some View {
        List {
            Section {
                if let deadline = player.sleepDeadline {
                    HStack {
                        Text("将在")
                        Text(deadline, style: .time)
                        Text("停止播放")
                    }
                } else {
                    Text("当前没有定时关闭").foregroundStyle(.secondary)
                }
            } header: {
                Text("状态")
            }
            Section("设置") {
                ForEach(options, id: \.self) { minutes in
                    Button("\(minutes) 分钟后停止") {
                        player.startSleepTimer(minutes: minutes)
                    }
                }
                Button("取消定时", role: .destructive) {
                    player.cancelSleepTimer()
                }
            }
        }
        .navigationTitle("定时关闭")
    }
}

struct PlaylistCodeView: View {
    @EnvironmentObject var player: AudioEngine
    @State private var code = ""
    @State private var message: String?

    var body: some View {
        List {
            Section {
                Text("把当前播放队列生成一串口令，复制后可以发给自己或朋友，粘贴回来就能还原队列。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("生成") {
                Button("复制当前队列口令") { generate() }
                if !code.isEmpty {
                    Text(code).font(.caption.monospaced()).textSelection(.enabled)
                    Button("重新复制") {
                        UIPasteboard.general.string = code
                        message = "已复制到剪贴板"
                    }
                }
            }
            Section("导入") {
                TextField("粘贴口令", text: $code, axis: .vertical)
                    .lineLimit(3, reservesSpace: true)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                Button("导入并播放") { importCode() }
            }
            if let message {
                Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("歌单口令")
    }

    private func generate() {
        guard !player.queue.isEmpty else {
            message = "队列是空的，先播几首"
            return
        }
        guard let data = try? JSONEncoder().encode(player.queue) else {
            message = "生成失败"
            return
        }
        code = data.base64EncodedString()
        UIPasteboard.general.string = code
        message = "已生成并复制到剪贴板"
    }

    private func importCode() {
        let raw = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            message = "先粘贴口令"
            return
        }
        guard let data = Data(base64Encoded: raw),
              let songs = try? JSONDecoder().decode([Song].self, from: data),
              !songs.isEmpty else {
            message = "口令无法解析"
            return
        }
        player.setQueue(songs)
        message = "已导入 \(songs.count) 首"
    }
}

struct BackupView: View {
    @EnvironmentObject var library: LibraryViewModel
    @EnvironmentObject var registry: SourceRegistry
    @EnvironmentObject var settings: AppSettings

    @State private var text = ""
    @State private var message: String?

    var body: some View {
        List {
            Section {
                Text("备份包含：收藏歌曲、已启用音源、自定义音源配置、主题与外观设置。导出的是一串文本，可自己存到备忘录。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("导出") {
                Button("导出并复制到剪贴板") { export() }
                if !text.isEmpty {
                    Text(text).font(.caption2.monospaced()).lineLimit(4).textSelection(.enabled)
                }
            }
            Section("恢复") {
                TextField("粘贴备份文本", text: $text, axis: .vertical)
                    .lineLimit(3, reservesSpace: true)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                Button("从上方文本恢复") { restore() }
                Button("从剪贴板恢复") {
                    text = UIPasteboard.general.string ?? ""
                    restore()
                }
            }
            if let message {
                Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("备份与恢复")
    }

    private func export() {
        let payload = BackupPayload(
            favorites: library.favoriteSongs,
            sources: registry.enabled.map { $0.rawValue }.sorted(),
            customs: registry.customConfigs,
            theme: settings.theme.rawValue,
            fontSize: settings.fontSize,
            blurCover: settings.blurCover
        )
        guard let data = try? JSONEncoder().encode(payload) else {
            message = "导出失败"
            return
        }
        text = data.base64EncodedString()
        UIPasteboard.general.string = text
        message = "已导出并复制到剪贴板"
    }

    private func restore() {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            message = "先粘贴备份文本"
            return
        }
        guard let data = Data(base64Encoded: raw),
              let payload = try? JSONDecoder().decode(BackupPayload.self, from: data) else {
            message = "备份内容无法解析"
            return
        }
        library.replaceFavorites(payload.favorites)
        registry.replaceAll(sources: Set(payload.sources.compactMap { SourceID(rawValue: $0) }),
                            customs: payload.customs)
        if let theme = AppTheme(rawValue: payload.theme) { settings.theme = theme }
        settings.fontSize = payload.fontSize
        settings.blurCover = payload.blurCover
        message = "已恢复：\(payload.favorites.count) 首收藏、\(payload.customs.count) 个自定义音源"
    }
}

private struct BackupPayload: Codable {
    var favorites: [Song]
    var sources: [String]
    var customs: [CustomSourceConfig]
    var theme: String
    var fontSize: Int
    var blurCover: Bool
}

// MARK: - 播放源管理

struct SourcesView: View {
    @EnvironmentObject var registry: SourceRegistry
    @EnvironmentObject var settings: AppSettings
    @State private var showAdd = false

    var body: some View {
        List {
            Section {
                ForEach(SourceID.allCases) { sid in
                    Toggle(isOn: Binding(
                        get: { registry.enabled.contains(sid) },
                        set: { _ in registry.toggle(sid) }
                    )) {
                        HStack(spacing: 10) {
                            Image(systemName: "waveform").foregroundStyle(settings.theme.primary)
                            Text(sid.displayName)
                        }
                    }
                }
            } header: {
                Text("内置音源")
            } footer: {
                Text("至少保留一个。咪咕已恢复搜索与 128k 播放；开启音源脚本后，酷狗、QQ、咪咕、酷我的播放地址都能解析出来。")
            }

            Section {
                NavigationLink {
                    LXScriptsView()
                } label: {
                    Label("音源脚本（订阅 / 导入）", systemImage: "curlybraces")
                }
            } header: {
                Text("音源脚本")
            } footer: {
                Text("支持落雪音乐（LX Music）格式的自定义源：填订阅链接可自动拉取并更新，也能导入 .js 脚本或 JSON 音源清单。脚本负责把歌换成真实播放地址，酷狗、QQ、咪咕、酷我都能吃到。")
            }

            Section {
                ForEach(registry.customConfigs) { config in
                    NavigationLink {
                        CustomSourceEditView(config: config, isNew: false)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(config.name)
                            Text(config.searchURL).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .onDelete { indexSet in
                    for index in indexSet {
                        registry.deleteCustom(registry.customConfigs[index])
                    }
                }
                Button {
                    showAdd = true
                } label: {
                    Label("添加自定义音源", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("自定义音源")
            } footer: {
                Text("只要接口返回 JSON，就能接进来：搜索地址里用 {kw} 表示关键词，列表路径写 data.list 这类点号路径，再填好字段名即可。")
            }
        }
        .navigationTitle("播放源")
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                CustomSourceEditView(config: CustomSourceConfig(), isNew: true)
            }
        }
    }
}

struct CustomSourceEditView: View {
    @EnvironmentObject var registry: SourceRegistry
    @Environment(\.dismiss) var dismiss

    let isNew: Bool
    @State private var config: CustomSourceConfig

    init(config: CustomSourceConfig, isNew: Bool) {
        self.isNew = isNew
        _config = State(initialValue: config)
    }

    var body: some View {
        Form {
            Section("名称") {
                TextField("音源名称", text: $config.name)
            }
            Section {
                TextField("搜索地址，用 {kw} 占位", text: $config.searchURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .keyboardType(.URL)
                TextField("歌曲数组路径，如 data.list", text: $config.listPath)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
            } header: {
                Text("搜索接口")
            } footer: {
                Text("例：https://api.example.com/search?kw={kw}")
            }
            Section("字段映射") {
                TextField("id 字段名", text: $config.idKey)
                TextField("歌名字段名", text: $config.titleKey)
                TextField("歌手字段名", text: $config.artistKey)
                TextField("专辑字段名", text: $config.albumKey)
                TextField("封面字段名", text: $config.coverKey)
            }
            Section {
                TextField("播放地址模板，用 {id} 占位", text: $config.playURLTemplate)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .keyboardType(.URL)
            } header: {
                Text("播放接口（可选）")
            } footer: {
                Text("留空表示该音源只能搜索、不能播放。")
            }
            Section {
                Button(isNew ? "添加" : "保存") { save() }
                    .disabled(config.searchURL.isEmpty)
                if !isNew {
                    Button("删除这个音源", role: .destructive) {
                        registry.deleteCustom(config)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(isNew ? "新建音源" : "编辑音源")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
        }
    }

    private func save() {
        if isNew {
            registry.addCustom(config)
        } else {
            registry.updateCustom(config)
        }
        dismiss()
    }
}

// MARK: - 音源脚本

struct LXScriptsView: View {
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var store = LXScriptStore.shared

    private enum Panel: String, Identifiable {
        case subscribe, paste, logs
        var id: String { rawValue }
    }

    @State private var panel: Panel?
    @State private var showImporter = false
    @State private var subscribeURL = ""
    @State private var pastedCode = ""
    @State private var logText = ""
    @State private var status: String?
    @State private var importing = false

    var body: some View {
        List {
            Section {
                Button {
                    subscribeURL = ""
                    panel = .subscribe
                } label: {
                    Label("添加订阅链接", systemImage: "link.badge.plus")
                }
                Button {
                    showImporter = true
                } label: {
                    Label("从文件导入（.js / .json / .txt）", systemImage: "doc.badge.plus")
                }
                Button {
                    Task {
                        importing = true
                        status = await store.scanDocumentsFolder()
                        importing = false
                    }
                } label: {
                    Label("扫描「文件」里的 today 文件夹", systemImage: "folder.badge.questionmark")
                }
                Button {
                    pastedCode = ""
                    panel = .paste
                } label: {
                    Label("粘贴脚本内容", systemImage: "doc.on.clipboard")
                }
            } header: {
                Text("导入")
            } footer: {
                Text("订阅地址是形如 https://xxx/script 的链接，返回内容本身就是 JS。JSON 里可以写 [{ \"name\": \"音源名\", \"url\": \"脚本地址\" }]，也可以内嵌 rawScript。导入后点【自检】能立刻看出脚本是否可用。")
            }

            Section {
                if importing {
                    HStack { Spacer(); ProgressView("正在导入…"); Spacer() }
                }
                if store.scripts.isEmpty {
                    Text("还没有导入脚本。").font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(store.scripts) { script in
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(isOn: Binding(
                            get: { script.enabled },
                            set: { _ in store.toggle(script) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(script.name)
                                Text(subtitle(script))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        HStack(spacing: 18) {
                            Button("自检") {
                                Task { status = await store.selfTest(script) }
                            }
                            Button("查看日志") {
                                Task {
                                    let snapshot = await store.debugSnapshot(script)
                                    var lines = snapshot.logs
                                    if let error = snapshot.loadError { lines.insert("加载错误：\(error)", at: 0) }
                                    logText = lines.isEmpty ? "（没有日志）" : lines.joined(separator: "\n")
                                    panel = .logs
                                }
                            }
                            if script.isSubscription {
                                Button("检查更新") {
                                    Task {
                                        await store.update(script)
                                        status = store.lastMessage
                                    }
                                }
                            }
                        }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                    }
                }
                .onDelete { indexSet in
                    for index in indexSet {
                        store.delete(store.scripts[index])
                    }
                }
            } header: {
                Text("已导入（\(store.scripts.count)）")
            } footer: {
                if let message = status ?? store.lastMessage {
                    Text(message)
                }
                Text("播放顺序：先走内置接口，取不到地址再按这里的顺序问脚本。带 AES/RSA 加密的脚本目前会提示不支持。")
            }
        }
        .navigationTitle("音源脚本")
        .listRowSeparator(.hidden)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: importTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                importing = true
                Task {
                    var reports: [String] = []
                    for url in urls {
                        await store.importFile(url)
                        if let message = store.lastMessage { reports.append(message) }
                    }
                    importing = false
                    status = reports.joined(separator: " / ")
                }
            case .failure(let error):
                status = "选择文件失败：\(error.localizedDescription)"
            }
        }
        .sheet(item: $panel) { kind in
            switch kind {
            case .subscribe:
                NavigationStack {
                    Form {
                        Section {
                            TextField("https://example.com/script", text: $subscribeURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                                .keyboardType(.URL)
                        } header: {
                            Text("订阅链接")
                        } footer: {
                            Text("会立刻拉取一次，之后可以随时点「检查更新」。")
                        }
                        Section {
                            Button("添加") {
                                let target = subscribeURL
                                panel = nil
                                status = "正在拉取…"
                                Task {
                                    await store.addSubscription(target)
                                    status = store.lastMessage
                                }
                            }
                            .disabled(subscribeURL.isEmpty)
                        }
                    }
                    .navigationTitle("添加订阅")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { panel = nil }
                        }
                    }
                }
            case .paste:
                NavigationStack {
                    Form {
                        Section {
                            TextEditor(text: $pastedCode)
                                .frame(minHeight: 240)
                                .font(.caption.monospaced())
                        } header: {
                            Text("脚本内容")
                        }
                        Section {
                            Button("导入") {
                                let code = pastedCode
                                panel = nil
                                do {
                                    let script = try store.addScript(code: code, fallbackName: "粘贴的音源")
                                    status = "已导入：\(script.name)"
                                } catch {
                                    status = (error as? LXError)?.message ?? "导入失败"
                                }
                            }
                            .disabled(pastedCode.count < 50)
                        }
                    }
                    .navigationTitle("粘贴脚本")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { panel = nil }
                        }
                    }
                }
            case .logs:
                NavigationStack {
                    ScrollView {
                        Text(logText)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .navigationTitle("运行日志")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { panel = nil }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            Button("复制") { UIPasteboard.general.string = logText }
                        }
                    }
                }
            }
        }
    }

    private var importTypes: [UTType] {
        var types: [UTType] = []
        if let js = UTType(filenameExtension: "js") { types.append(js) }
        types.append(contentsOf: [.json, .plainText, .text, .sourceCode, .data])
        return types
    }

    private func subtitle(_ script: LXScript) -> String {
        var parts: [String] = []
        if !script.version.isEmpty { parts.append("v\(script.version)") }
        if !script.author.isEmpty { parts.append(script.author) }
        parts.append(script.isSubscription ? "订阅" : "本地导入")
        parts.append(script.enabled ? "已启用" : "已关闭")
        return parts.joined(separator: " · ")
    }
}

// MARK: - 关于

private struct AboutView: View {
    @EnvironmentObject var settings: AppSettings
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ZStack {
                    LinearGradient(colors: settings.theme.gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: 60)).foregroundColor(.white)
                }
                .frame(width: 100, height: 100).cornerRadius(24).shadow(radius: 8)

                Text("today").font(.largeTitle.bold())
                Text("听见喜欢的每一首").font(.subheadline).foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 10) {
                    Text("本项目依据 Vyrbe（Melo）Android 版的功能结构重建，为第三方开源重构版本，与原作者无关。")
                    Text("音源接口来自公开 Web 接口：网易云可用；酷狗、QQ 可搜索与查看列表，播放需要额外的签名或登录态；酷我、咪咕接口已停用。")
                    Text("致谢：Vyrbe 原作者、LX Music 社区的音源整理，以及 SwiftUI / AVFoundation 生态。")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 30)
        }
        .navigationTitle("关于")
    }
}

private struct AgreementView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("用户协议").font(.title2.bold())
                Text("1. 本应用为第三方开源重建版本，按「现状」提供，不承诺可用性与稳定性。")
                Text("2. 应用内展示的音乐、歌单、榜单等内容均来自各音乐平台的公开接口，版权归原平台与权利人所有，本应用不存储、不分发音频文件。")
                Text("3. 请勿将本应用用于商业用途或任何侵犯版权、违反当地法律的行为。")
                Text("4. 因使用本应用产生的任何直接或间接损失，开发者不承担责任。")
                Text("5. 继续使用即表示你接受以上条款。")
            }
            .font(.callout)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("用户协议")
    }
}

private struct PrivacyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("隐私政策").font(.title2.bold())
                Text("1. 本应用不需要注册或登录，不收集你的账号、手机号、通讯录等个人信息。")
                Text("2. 收藏、播放记录、音源配置、外观设置全部保存在本机，卸载应用即清除。")
                Text("3. 搜索与播放时，关键词和歌曲 id 会直接发送给对应音乐平台的公开接口，请参考各平台的隐私政策。")
                Text("4. 本应用不含任何第三方统计 SDK、广告 SDK 或埋点。")
                Text("5. 备份文本由你自己保存，导出后请注意妥善保管。")
            }
            .font(.callout)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("隐私政策")
    }
}

private struct FeedbackView: View {
    @EnvironmentObject var registry: SourceRegistry
    @EnvironmentObject var player: AudioEngine
    @State private var message: String?

    var body: some View {
        List {
            Section {
                Text("这个重建版没有服务器，也没有反馈后台。点下面的按钮会把你当前的运行状态复制下来，粘到任意渠道发给我就能定位问题。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Button("复制运行状态") {
                    UIPasteboard.general.string = diagnostics()
                    message = "已复制，粘贴发给开发者即可"
                }
            }
            if let message {
                Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            Section("常见问题") {
                Text("• 列表空白：多为该音源接口失效，换到网易云试试。")
                    .font(.footnote)
                Text("• 点播提示未返回播放地址：酷狗、QQ 需要签名或登录态，属已知限制。")
                    .font(.footnote)
            }
        }
        .navigationTitle("意见反馈")
    }

    private func diagnostics() -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
        let system = UIDevice.current.systemVersion
        let sources = registry.enabled.map { $0.rawValue }.sorted().joined(separator: ",")
        return "today \(version)(\(build)) iOS \(system) 音源[\(sources)] 自定义\(registry.customConfigs.count)个 记录\(player.records.count)条 最近错误:\(player.error ?? "无")"
    }
}
