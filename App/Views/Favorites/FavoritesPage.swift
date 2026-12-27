import SwiftUI

struct FavoritesPage: View {
    let processed: Set<String>
    let enqueue: ([String]) -> Void
    @State private var model: FavoriteFolders

    init(processed: Set<String>, api: BiliApi = .shared, enqueue: @escaping ([String]) -> Void) {
        self.processed = processed
        self.enqueue = enqueue
        _model = State(initialValue: FavoriteFolders(api: api))
    }
    @State private var query = ""
    @State private var showLogin = false
    @State private var confirmLogout = false

    var body: some View {
        NavigationStack {
            Group {
                if model.loading && model.folders.isEmpty {
                    ProgressView("正在读取收藏夹…")
                } else if let error = model.error, model.folders.isEmpty {
                    ContentUnavailableView {
                        Label("收藏夹加载失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("重试") { Task { await model.refresh() } }
                    }
                } else if !model.loggedIn {
                    ContentUnavailableView {
                        Label("登录后查看收藏夹", systemImage: "bookmark")
                    } description: {
                        Text("登录哔哩哔哩，就能从收藏夹中批量选择视频生成笔记。")
                    } actions: {
                        Button("登录哔哩哔哩") { showLogin = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    folderList
                }
            }
            .navigationTitle("收藏夹")
            .toolbar {
                if model.loggedIn {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("刷新", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                            Button("退出登录", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                                confirmLogout = true
                            }
                        } label: {
                            Label("账号与收藏夹", systemImage: "person.crop.circle")
                        }
                        .disabled(model.loading)
                    }
                }
            }
            .alert("退出哔哩哔哩登录？", isPresented: $confirmLogout) {
                Button("退出登录", role: .destructive) {
                    Task {
                        await model.logout()
                        query = ""
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("本机保存的笔记和任务会保留。")
            }
            .sheet(isPresented: $showLogin, onDismiss: { Task { await model.refresh() } }) {
                BiliLoginSheet()
            }
            .task { if !model.checked { await model.refresh() } }
        }
    }

    private var folderList: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let folders = model.folders.filter { term.isEmpty || $0.title.localizedStandardContains(term) }
        return List {
            if let error = model.error {
                FavoriteRetry(message: error) { Task { await model.refresh() } }
            }
            Section(model.name) {
                ForEach(folders, id: \.id) { folder in
                    NavigationLink {
                        FavoriteVideosPage(folder: folder, processed: processed, enqueue: enqueue)
                    } label: {
                        HStack(spacing: 12) {
                            FavoriteCover(url: folder.cover, symbol: folder.isDefault ? "star.fill" : "folder.fill",
                                          title: folder.title)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(folder.title).font(.headline)
                                Text("\(folder.mediaCount) 个视频")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .overlay {
            if folders.isEmpty && model.error == nil {
                if term.isEmpty {
                    ContentUnavailableView("还没有收藏夹", systemImage: "folder")
                } else {
                    ContentUnavailableView.search(text: term)
                }
            }
        }
        .refreshable { await model.refresh() }
        .searchable(text: $query, prompt: "搜索收藏夹")
    }
}

@MainActor @Observable
private final class FavoriteFolders {
    private let api: BiliApi
    init(api: BiliApi) { self.api = api }
    var folders: [FavFolder] = []
    var loggedIn = false
    var name = ""
    var loading = false
    var checked = false
    var error: String?

    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let result = await api.favFolders()
        guard !Task.isCancelled else { return }
        checked = true
        error = result.error
        if result.error != nil && !result.loggedIn {
            let cached = await api.cachedLoginState()
            loggedIn = cached.loggedIn
            name = cached.uname
            return
        }
        loggedIn = result.loggedIn
        name = result.uname
        if result.error == nil { folders = result.folders }
    }

    func logout() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            try await api.logout()
            loggedIn = false
            name = ""
            folders = []
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct FavoriteCover: View {
    let url: String
    let symbol: String
    let title: String
    @State private var thumbnail: UIImage?
    @ScaledMetric(relativeTo: .body) private var width = 80
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !typeSize.isAccessibilitySize {
            let size = min(100, width)
            Group {
                if let thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFill()
                } else {
                    Image(systemName: symbol).foregroundStyle(.secondary)
                }
            }
            .task(id: url) {
                thumbnail = nil
                let result = try? await NoteCache.shared.thumbnail(url)
                if !Task.isCancelled { thumbnail = result }
            }
            .frame(width: size, height: size * 0.625)
            .background(.quaternary)
            .clipShape(.rect(cornerRadius: 6))
            .accessibilityLabel("\(title)封面")
        }
    }
}

struct FavoriteRetry: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("重试", systemImage: "arrow.clockwise", action: retry)
                .buttonStyle(.borderless)
        }
    }
}
