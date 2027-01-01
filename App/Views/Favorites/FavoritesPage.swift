import SwiftUI

struct FavoritesPage: View {
    @Binding var tab: AppTab
    let processed: Set<String>
    let jobs: [NoteJob]
    let enqueue: ([String]) -> Void
    @State private var model: FavoriteFolders

    init(tab: Binding<AppTab>, processed: Set<String> = [], jobs: [NoteJob] = [],
         api: BiliApi = .shared, enqueue: @escaping ([String]) -> Void) {
        _tab = tab
        self.processed = processed
        self.jobs = jobs
        self.enqueue = enqueue
        _model = State(initialValue: FavoriteFolders(api: api))
    }
    @State private var query = ""
    @State private var showLogin = false
    @State private var confirmLogout = false
    @State private var openedFolder: FavFolder?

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
                    VStack(spacing: 14) {
                        AuraEmptyArt(symbol: "bookmark", title: "登录后查看收藏夹",
                                     caption: "登录哔哩哔哩，就能从收藏夹中批量选择视频生成笔记。")
                        Button("登录哔哩哔哩") { showLogin = true }
                            .buttonStyle(AuraPrimaryButtonStyle())
                            .frame(maxWidth: 240)
                    }
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    folderList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { AuraBackground() }
            .navigationTitle("收藏夹")
            .toolbar(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) { AuraFloatingTabBar(selection: $tab) }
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
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            Section {
                ForEach(folders, id: \.id) { folder in
                    folderRow(folder)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
                }
            } header: {
                if !model.name.isEmpty {
                    Text(model.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Aura.ink2)
                        .textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .tint(Aura.accentText)
        .navigationDestination(item: $openedFolder) { folder in
            FavoriteVideosPage(folder: folder, processed: processed, jobs: jobs, enqueue: enqueue)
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

    /// 收藏夹卡片行：整行可点（自定义 chevron 收进卡片内，避免系统 DisclosureIndicator 落在卡片外）。
    private func folderRow(_ folder: FavFolder) -> some View {
        HStack(spacing: 12) {
            FavoriteCover(url: folder.cover, symbol: folder.isDefault ? "star.fill" : "folder.fill",
                          title: folder.title)
            VStack(alignment: .leading, spacing: 4) {
                Text(folder.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Aura.ink)
                Text("\(folder.mediaCount) 个视频")
                    .font(.system(size: 13))
                    .foregroundStyle(Aura.ink2)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Aura.ink3)
                .accessibilityHidden(true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .auraSoft(radius: AuraRadius.row)
        .contentShape(RoundedRectangle(cornerRadius: AuraRadius.row, style: .continuous))
        .onTapGesture { openedFolder = folder }
        .accessibilityAction(named: "打开收藏夹") { openedFolder = folder }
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
                    Image(systemName: symbol).foregroundStyle(Aura.accentText.opacity(0.6))
                }
            }
            .task(id: url) {
                thumbnail = nil
                let result = try? await NoteCache.shared.thumbnail(url)
                if !Task.isCancelled { thumbnail = result }
            }
            .frame(width: size, height: size * 0.625)
            .background(Aura.accentTint)
            .clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Aura.line, lineWidth: 1) }
            .accessibilityLabel("\(title)封面")
        }
    }
}

/// 内联失败重试卡：警告图标 + 说明 + 次按钮（收藏夹列表 / 视频列表共用 Aura 样式）。
struct FavoriteRetry: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Aura.warnText)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Aura.ink2)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            Button("重试", systemImage: "arrow.clockwise", action: retry)
                .buttonStyle(AuraSoftButtonStyle(small: true))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .auraSoft(radius: AuraRadius.control)
    }
}
