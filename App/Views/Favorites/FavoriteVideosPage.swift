import SwiftUI

struct FavoriteVideosPage: View {
    let folder: FavFolder
    let processed: Set<String>
    let enqueue: ([String]) -> Void

    @State private var model = FavoriteVideos()
    @State private var selected: Set<String> = []
    @State private var query = ""
    @State private var unprocessedOnly = false
    @State private var batchLimit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let visible = model.visible(query: query, excluding: unprocessedOnly ? processed : [])
        let eligible = Set(visible.map(\.bvid)).subtracting(processed)
        List(selection: $selected) {
            if visible.isEmpty && !model.loading && model.error == nil {
                if !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if unprocessedOnly {
                    ContentUnavailableView("没有未处理的视频", systemImage: "checkmark.circle")
                } else {
                    ContentUnavailableView("还没有可用视频", systemImage: "film")
                }
            }
            Section {
                ForEach(visible, id: \.bvid) { video in
                    videoRow(video)
                        .tag(video.bvid)
                        .selectionDisabled(processed.contains(video.bvid))
                }
            } header: {
                if !visible.isEmpty {
                    Text("\(visible.count) 个视频 · 已加载 \(model.videos.count) 个")
                }
            }
            if let error = model.error, !model.videos.isEmpty {
                FavoriteRetry(message: error) { Task { await retry() } }
            } else if model.hasMore && model.error == nil {
                nextPage
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(folder.title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索已加载的视频或 UP 主")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("仅看未处理", systemImage: "line.3.horizontal.decrease", isOn: $unprocessedOnly)
                    Section("当前列表") {
                        Button("全选未处理", systemImage: "checkmark.circle") { selected = eligible }
                            .disabled(eligible.isEmpty)
                        Button("反选", systemImage: "circle.lefthalf.filled") { selected = eligible.subtracting(selected) }
                            .disabled(eligible.isEmpty)
                        Button("清空选择", systemImage: "xmark.circle") { selected.removeAll() }
                            .disabled(selected.isEmpty)
                    }
                } label: {
                    Label("筛选与批量选择", systemImage: unprocessedOnly ? "line.3.horizontal.decrease.circle.fill" : "ellipsis.circle")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !selected.isEmpty {
                Button {
                    let values = visible.map(\.bvid).filter { selected.contains($0) && eligible.contains($0) }
                    guard values.count <= 50 else { batchLimit = true; return }
                    guard !values.isEmpty else { return }
                    enqueue(values)
                    selected.removeAll()
                } label: {
                    Label("加入队列（\(selected.count)）", systemImage: "text.badge.plus")
                        .font(.headline)
                        .padding(.horizontal)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .padding(.bottom, 8)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: selected.isEmpty)
        .alert("每次最多加入 50 个视频", isPresented: $batchLimit) {
            Button("好", role: .cancel) {}
        } message: {
            Text("当前已选择 \(selected.count) 个视频，请减少选择后再加入队列。")
        }
        .overlay {
            if model.videos.isEmpty {
                if model.loading { ProgressView("正在读取视频…") }
                else if let error = model.error {
                    ContentUnavailableView {
                        Label("收藏夹加载失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("重试") { Task { await retry() } }
                    }
                }
            }
        }
        .onChange(of: eligible) { _, ids in selected.formIntersection(ids) }
        .refreshable { await model.load(folder.id, page: 1) }
        .task { if model.page == 0 { await model.load(folder.id, page: 1) } }
    }

    private var nextPage: some View {
        HStack {
            Spacer()
            if model.loading {
                if !model.videos.isEmpty { ProgressView("正在加载更多…") }
            } else {
                Button("加载更多") { Task { await model.load(folder.id, page: model.page + 1) } }
                    .buttonStyle(.borderless)
                    .onAppear {
                        // 搜索时不自动请求所有剩余页，由用户决定是否继续加载。
                        if query.isEmpty, !unprocessedOnly, model.page > 0, !model.videos.isEmpty {
                            Task { await model.load(folder.id, page: model.page + 1) }
                        }
                    }
            }
            Spacer()
        }
    }

    private func retry() async { await model.load(folder.id, page: model.failedPage ?? 1) }

    private func videoRow(_ video: FavVideo) -> some View {
        HStack(spacing: 12) {
            FavoriteCover(url: video.cover, symbol: "play.rectangle", title: video.title)
            VStack(alignment: .leading, spacing: 4) {
                Text(video.title).lineLimit(3)
                Text([video.upper, Self.duration(video.duration)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if processed.contains(video.bvid) {
                    Label("已处理", systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private static func duration(_ seconds: Int) -> String {
        let value = max(0, seconds)
        let tail = String(format: "%02d:%02d", value / 60 % 60, value % 60)
        return value >= 3600 ? "\(value / 3600):" + tail : tail
    }
}

@MainActor @Observable
final class FavoriteVideos {
    var videos: [FavVideo] = []
    var page = 0
    var hasMore = false
    var loading = false
    var error: String?
    var failedPage: Int?

    func visible(query: String, excluding: Set<String>) -> [FavVideo] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return videos.filter {
            !excluding.contains($0.bvid) &&
            (term.isEmpty || $0.title.localizedStandardContains(term) || $0.upper.localizedStandardContains(term))
        }
    }

    func load(_ folderID: Int64, page requested: Int, api: BiliApi = .shared) async {
        guard !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        let result = await api.favVideos(mediaID: folderID, page: requested)
        guard !Task.isCancelled else { return }
        if let message = result.error {
            failedPage = requested
            error = message
            return
        }
        if requested == 1 { videos.removeAll() }
        var ids = Set(videos.map(\.bvid))
        videos.append(contentsOf: result.videos.filter { ids.insert($0.bvid).inserted })
        failedPage = nil
        page = requested
        hasMore = result.hasMore
    }
}
