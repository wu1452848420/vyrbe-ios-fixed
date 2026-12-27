import SwiftUI

struct SearchView: View {
    @StateObject private var vm = SearchViewModel()
    @EnvironmentObject var player: AudioEngine

    var body: some View {
        NavigationStack {
            List {
                if vm.isLoading {
                    HStack { Spacer(); ProgressView("正在搜索…"); Spacer() }
                }
                if let msg = vm.message { Text(msg).foregroundStyle(.secondary) }

                if vm.keyword.trimmingCharacters(in: .whitespaces).isEmpty && !vm.isLoading {
                    if vm.history.isEmpty {
                        Text("输入歌手、歌曲名或关键词，停顿一下就会自动搜索。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Section {
                            ForEach(vm.history, id: \.self) { word in
                                Button {
                                    vm.setKeyword(word)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "clock.arrow.circlepath")
                                            .foregroundStyle(.secondary)
                                        Text(word).foregroundStyle(.primary)
                                        Spacer()
                                        Image(systemName: "arrow.up.left")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            .onDelete { indexSet in
                                for index in indexSet {
                                    vm.removeHistory(vm.history[index])
                                }
                            }
                        } header: {
                            HStack {
                                Text("最近搜索")
                                Spacer()
                                Button("清空") { vm.clearHistory() }
                                    .font(.footnote)
                                    .textCase(nil)
                            }
                        }
                    }
                }

                if !vm.songs.isEmpty {
                    Section("歌曲") {
                        ForEach(vm.songs) { song in
                            SongRow(song: song) { player.play(song, from: vm.songs) }
                        }
                    }
                }
                if !vm.playlists.isEmpty {
                    Section("歌单") {
                        ForEach(vm.playlists) { pl in
                            NavigationLink(value: pl) {
                                PlaylistRow(playlist: pl)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .listRowSeparator(.hidden)
            .navigationTitle("搜索")
            .searchable(text: $vm.keyword, prompt: "歌曲、歌单、歌手")
            .onSubmit(of: .search) { vm.submit() }
            .onChange(of: vm.keyword) { _, _ in vm.scheduleSearch() }
            .navigationDestination(for: Playlist.self) { pl in
                PlaylistDetailView(playlist: pl)
            }
        }
    }
}

struct SongRow: View {
    let song: Song
    let onPlay: () -> Void

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 12) {
                AsyncImage(url: URL(string: song.coverURL ?? "")) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    Color.gray.opacity(0.25).overlay(Image(systemName: "music.note"))
                }
                .frame(width: 48, height: 48).cornerRadius(6).clipped()

                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title).font(.body).lineLimit(1)
                    Text("\(song.artist) · \(song.source.displayName)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "play.circle").foregroundStyle(.cyan)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PlaylistRow: View {
    let playlist: Playlist
    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: URL(string: playlist.coverURL ?? "")) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                Color.gray.opacity(0.25).overlay(Image(systemName: "music.note.list"))
            }
            .frame(width: 56, height: 56).cornerRadius(8).clipped()
            VStack(alignment: .leading, spacing: 3) {
                Text(playlist.title).font(.subheadline).lineLimit(2)
                Text("\(playlist.songCount) 首 · \(playlist.source.displayName)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
