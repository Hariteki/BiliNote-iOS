import SwiftUI

/// 收藏夹内的视频列表（Aura v2.2 §5.2 / §7.5）：
/// 封面行（96×54 + 时长角标 + 三态状态角标 / 运行进度条）+ 常显选择圈 + 三态短文字，
/// 选中叠层（封面描边 + 行底 accentTint 8% + 尾勾），底部浮条「生成笔记（N）」。
struct FavoriteVideosPage: View {
    let folder: FavFolder
    let processed: Set<String>
    let jobs: [NoteJob]
    let enqueue: ([String]) -> Void

    @State private var model: FavoriteVideos
    @State private var selected: Set<String>
    @State private var query = ""
    @State private var unprocessedOnly = false
    @State private var batchLimit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(folder: FavFolder, processed: Set<String>, jobs: [NoteJob] = [],
         enqueue: @escaping ([String]) -> Void) {
        self.folder = folder
        self.processed = processed
        self.jobs = jobs
        self.enqueue = enqueue
        _model = State(initialValue: FavoriteVideos())
        _selected = State(initialValue: [])
    }

    /// 截图 / 预览：注入假数据（不发起网络请求）。
    init(folder: FavFolder, processed: Set<String>, jobs: [NoteJob] = [],
         preview videos: [FavVideo], selection: Set<String> = [],
         enqueue: @escaping ([String]) -> Void = { _ in }) {
        self.folder = folder
        self.processed = processed
        self.jobs = jobs
        self.enqueue = enqueue
        let loaded = FavoriteVideos()
        loaded.applyPreview(videos)
        _model = State(initialValue: loaded)
        _selected = State(initialValue: selection)
    }

    private var motion: Animation? {
        reduceMotion || AuraStaticUI.enabled ? nil : .snappy(duration: 0.26)
    }

    var body: some View {
        let visible = currentVisible()
        let eligible = Set(visible.filter { isSelectable($0) }.map(\.bvid))
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                AuraSearchField(placeholder: "搜索已加载的视频或 UP 主", text: $query)
                if !visible.isEmpty {
                    summaryRow(visible, eligible: eligible)
                }
                if visible.isEmpty {
                    emptyState
                } else {
                    ForEach(visible, id: \.bvid) { video in
                        videoRow(video)
                    }
                }
                if let error = model.error, !model.videos.isEmpty {
                    FavoriteRetry(message: error) { Task { await retry() } }
                        .padding(.top, 2)
                } else if model.hasMore && model.error == nil {
                    nextPage
                }
            }
            .padding(.horizontal, AuraSpace.page)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .auraPageBackground()
        .navigationTitle(folder.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("仅看未处理", systemImage: "line.3.horizontal.decrease", isOn: $unprocessedOnly)
                } label: {
                    Label("筛选", systemImage: unprocessedOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                }
                .accessibilityLabel("筛选")
                .accessibilityIdentifier("favorites-menu")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar(visible: visible, eligible: eligible) }
        .animation(motion, value: selected.isEmpty)
        .alert("每次最多加入 50 个视频", isPresented: $batchLimit) {
            Button("好", role: .cancel) {}
        } message: {
            Text("当前已选择 \(selected.count) 个视频，请减少选择后再加入队列。")
        }
        .onChange(of: eligible) { _, ids in selected.formIntersection(ids) }
        .refreshable { await model.load(folder.id, page: 1) }
        .task { if model.page == 0 { await model.load(folder.id, page: 1) } }
    }

    // MARK: - 顶部统计 / 空态 / 分页

    private func summaryRow(_ visible: [FavVideo], eligible: Set<String>) -> some View {
        HStack(spacing: 6) {
            Text("\(visible.count) 个视频 · 已加载 \(model.videos.count) 个")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Aura.ink3)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            if unprocessedOnly {
                Button {
                    withAnimation(motion) { unprocessedOnly = false }
                } label: {
                    AuraStatusChip(text: "仅看未处理", tone: .accent, symbol: "line.3.horizontal.decrease")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭仅看未处理筛选")
                .accessibilityIdentifier("filter-chip")
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            Button("全选") {
                withAnimation(motion) { selected = eligible }
            }
            .buttonStyle(AuraPillButtonStyle(tone: .tint))
            .disabled(eligible.isEmpty)
            .accessibilityIdentifier("select-all-videos")
            Button("反选") {
                withAnimation(motion) { selected = eligible.subtracting(selected) }
            }
            .buttonStyle(AuraPillButtonStyle(tone: .tint))
            .disabled(eligible.isEmpty)
            .accessibilityIdentifier("invert-videos")
        }
        .padding(.horizontal, 2)
        .animation(motion, value: unprocessedOnly)
    }

    @ViewBuilder private var emptyState: some View {
        if model.loading && model.videos.isEmpty {
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.regular)
                    .tint(Aura.accentText)
                Text("正在读取视频…")
                    .font(.system(size: 13))
                    .foregroundStyle(Aura.ink2)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 90)
        } else if model.videos.isEmpty, let error = model.error {
            VStack(spacing: 0) {
                AuraEmptyArt(symbol: "exclamationmark.triangle", title: "收藏夹加载失败", caption: error)
                Button("重试", systemImage: "arrow.clockwise") { Task { await retry() } }
                    .buttonStyle(AuraPrimaryButtonStyle())
                    .frame(maxWidth: 200)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            AuraEmptyArt(symbol: "magnifyingglass", title: "没有找到匹配的视频",
                         caption: "换个关键词，或清空搜索查看全部视频。")
                .padding(.top, 30)
        } else if unprocessedOnly {
            AuraEmptyArt(symbol: "checkmark.circle", title: "没有未处理的视频",
                         caption: "当前收藏夹里的视频都已生成过笔记。")
                .padding(.top, 30)
        } else {
            AuraEmptyArt(symbol: "film", title: "还没有可用视频",
                         caption: "这个收藏夹里还没有可读取的视频。")
                .padding(.top, 30)
        }
    }

    @ViewBuilder private var nextPage: some View {
        if model.loading {
            if !model.videos.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().tint(Aura.accentText)
                    Text("正在加载更多…")
                        .font(.system(size: 13))
                        .foregroundStyle(Aura.ink2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
        } else {
            Button("加载更多", systemImage: "arrow.down.circle") {
                Task { await model.load(folder.id, page: model.page + 1) }
            }
            .buttonStyle(AuraSoftButtonStyle(small: true))
            .frame(maxWidth: .infinity)
            .onAppear {
                // 搜索 / 筛选时不自动请求所有剩余页，由用户决定是否继续加载。
                if query.isEmpty, !unprocessedOnly, model.page > 0, !model.videos.isEmpty {
                    Task { await model.load(folder.id, page: model.page + 1) }
                }
            }
        }
    }

    // MARK: - 底部浮条

    @ViewBuilder
    private func bottomBar(visible: [FavVideo], eligible: Set<String>) -> some View {
        if !selected.isEmpty {
            HStack(spacing: 10) {
                Button {
                    let values = visible.map(\.bvid).filter { selected.contains($0) && eligible.contains($0) }
                    guard values.count <= 50 else { batchLimit = true; return }
                    guard !values.isEmpty else { return }
                    enqueue(values)
                    withAnimation(motion) { selected.removeAll() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                        Text("生成笔记（\(selected.count)）")
                            .contentTransition(.numericText())
                    }
                }
                .buttonStyle(AuraPrimaryButtonStyle())
                .accessibilityIdentifier("generate-selected")
                Button { withAnimation(motion) { selected.removeAll() } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                }
                .buttonStyle(AuraSoftButtonStyle(height: 50, radius: AuraRadius.control))
                .accessibilityLabel("清空选择")
                .accessibilityIdentifier("clear-selection")
            }
            .padding(.horizontal, AuraSpace.page)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background {
                LinearGradient(colors: [Aura.canvasBottom.opacity(0), Aura.canvasBottom.opacity(0.94)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom)
            }
            .transition(motion == nil ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: - 视频行

    private func videoRow(_ video: FavVideo) -> some View {
        let status = status(for: video)
        let selectable = status?.selectable ?? true
        let isSelected = selected.contains(video.bvid)
        return HStack(spacing: 4) {
            Button {
                toggle(video, selectable: selectable)
            } label: {
                HStack(spacing: 12) {
                    cover(video, status: status, selected: isSelected)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(video.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Aura.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if !video.upper.isEmpty {
                            Text(video.upper)
                                .font(.system(size: 13))
                                .foregroundStyle(Aura.ink2)
                                .lineLimit(1)
                        }
                        if let status {
                            HStack(spacing: 4) {
                                Image(systemName: status.symbol)
                                    .font(.system(size: 11, weight: .bold))
                                Text(status.text)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Aura.toneText(status.tone))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // 不用 .disabled：Button 的禁用态会把整行文案一起压暗（已处理 / 运行中行仍应清晰可读），
            // 点击逻辑由 toggle(_:selectable:) 里的 guard 拦截。
            .accessibilityLabel(accessibilityText(for: video, status: status))
            .accessibilityHint(selectable ? "轻点切换选择" : (status?.text ?? "不可选择"))
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])

            selectionCircle(for: video, selected: isSelected, selectable: selectable, status: status)
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: AuraRadius.row, style: .continuous)
                    .fill(Aura.accentText.opacity(0.08))
                    .transition(.opacity)
            }
        }
        .auraSoft(radius: AuraRadius.row)
    }

    private func cover(_ video: FavVideo, status: FavRowState?, selected: Bool) -> some View {
        AuraThumb(url: video.cover, width: 96, radius: 12, maxPixel: 360, placeholderSymbol: "play.rectangle")
            .overlay(alignment: .topLeading) {
                if let status {
                    coverBadge(status).padding(6)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if video.duration > 0 {
                    AuraDurationBadge(text: Self.duration(video.duration)).padding(6)
                }
            }
            .overlay(alignment: .bottom) {
                if let status, status.running, let fraction = status.fraction {
                    // 运行中：封面底边 3pt 进度条（宽度 = fraction）
                    GeometryReader { geo in
                        ZStack(alignment: .bottomLeading) {
                            Rectangle().fill(Aura.scrim.opacity(0.35)).frame(width: geo.size.width, height: 3)
                            Rectangle().fill(Aura.accentFill)
                                .frame(width: max(3, geo.size.width * clamp(fraction)), height: 3)
                        }
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Aura.accentText, lineWidth: 1.5)
                        .transition(.opacity)
                }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private func coverBadge(_ status: FavRowState) -> some View {
        if status.running, let fraction = status.fraction {
            AuraProgressRing(fraction: fraction, tone: .accent, size: 20, lineWidth: 2.25,
                             centerSymbol: status.symbol, showsPercent: false)
                .padding(2)
                .background(Circle().fill(Aura.surface.opacity(0.94)))
                .accessibilityHidden(true)
        } else {
            AuraStatusBadge(tone: status.tone, symbol: status.symbol, size: 20)
                .padding(2)
                .background(Circle().fill(Aura.surface.opacity(0.94)))
                .accessibilityHidden(true)
        }
    }

    private func selectionCircle(for video: FavVideo, selected isSelected: Bool, selectable: Bool,
                                 status: FavRowState?) -> some View {
        Button {
            toggle(video, selectable: selectable)
        } label: {
            ZStack {
                if isSelected {
                    ZStack {
                        Circle().fill(Aura.accentFill)
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .transition(.scale(scale: 0.55).combined(with: .opacity))
                } else if !selectable, status?.tone == .success {
                    ZStack {
                        Circle().fill(Aura.success.opacity(0.14))
                        Circle().strokeBorder(Aura.successText.opacity(0.45), lineWidth: 1.2)
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Aura.successText)
                    }
                    .transition(.opacity)
                } else if !selectable {
                    ZStack {
                        Circle().fill(Aura.sunken.opacity(0.55))
                        Circle().strokeBorder(Aura.lineStrong, lineWidth: 1.5)
                    }
                    .transition(.opacity)
                } else {
                    ZStack {
                        Circle().fill(Aura.surface)
                        Circle().strokeBorder(Aura.ink3.opacity(0.65), lineWidth: 1.5)
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: 22, height: 22)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .animation(motion, value: isSelected)
            .animation(motion, value: selectable)
        }
        .buttonStyle(.plain)
        .disabled(!selectable)
        .accessibilityLabel(isSelected ? "取消选择 \(video.title)" : "选择 \(video.title)")
        .accessibilityValue(isSelected ? "已选择" : (selectable ? "未选择" : (status?.text ?? "不可选择")))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - 数据与状态

    private func currentVisible() -> [FavVideo] {
        model.visible(query: query, excluding: unprocessedOnly ? processed : [])
    }

    private func isSelectable(_ video: FavVideo) -> Bool {
        status(for: video)?.selectable ?? true
    }

    private func status(for video: FavVideo) -> FavRowState? {
        FavRowState.resolve(bvid: video.bvid, jobs: jobs, processed: processed)
    }

    private func toggle(_ video: FavVideo, selectable: Bool) {
        guard selectable else { return }
        withAnimation(motion) {
            if selected.contains(video.bvid) { selected.remove(video.bvid) } else { selected.insert(video.bvid) }
        }
    }

    private func accessibilityText(for video: FavVideo, status: FavRowState?) -> String {
        var parts = [video.title]
        if !video.upper.isEmpty { parts.append(video.upper) }
        if video.duration > 0 { parts.append(Self.duration(video.duration)) }
        if let status { parts.append(status.text) }
        return parts.joined(separator: "，")
    }

    private func clamp(_ value: Double) -> Double {
        let clamped = value.isFinite ? min(1, max(0, value)) : 0
        return clamped
    }

    private func retry() async { await model.load(folder.id, page: model.failedPage ?? 1) }

    private static func duration(_ seconds: Int) -> String {
        let value = max(0, seconds)
        let tail = String(format: "%02d:%02d", value / 60 % 60, value % 60)
        return value >= 3600 ? "\(value / 3600):" + tail : tail
    }
}

/// 收藏视频行的三态解析：已处理（success）/ 队列中（pending、queued、运行、暂停）/ 失败（failed）。
/// 优先级：在途任务 > 已处理 > 失败；无状态返回 nil（普通可选行）。纯函数便于单测。
struct FavRowState: Equatable {
    let tone: AuraTone
    let symbol: String
    let text: String
    var fraction: Double? = nil
    var running = false
    var selectable = true

    static func resolve(bvid: String, jobs: [NoteJob], processed: Set<String>) -> FavRowState? {
        let matching = jobs.filter { job in
            job.info?.bvid == bvid || job.input.localizedCaseInsensitiveContains(bvid)
        }
        if let live = matching.filter({ isInFlight($0.stage) }).max(by: { $0.created < $1.created }) {
            switch live.stage {
            case .pending:
                return FavRowState(tone: .neutral, symbol: live.stage.symbol, text: "待开始", selectable: false)
            case .queued:
                return FavRowState(tone: .accent, symbol: live.stage.symbol, text: "排队中", selectable: false)
            case .paused:
                return FavRowState(tone: .neutral, symbol: live.stage.symbol, text: "已暂停",
                                   fraction: live.fraction, selectable: false)
            case .systemPaused:
                return FavRowState(tone: .warn, symbol: live.stage.symbol, text: "已暂停",
                                   fraction: live.fraction, selectable: false)
            default:
                return FavRowState(tone: .accent, symbol: live.stage.symbol,
                                   text: "\(live.stage.shortLabel) \(JobVisuals.percent(live.fraction))",
                                   fraction: live.fraction, running: true, selectable: false)
            }
        }
        if processed.contains(bvid) {
            return FavRowState(tone: .success, symbol: "checkmark.circle.fill", text: "已处理", selectable: false)
        }
        if matching.contains(where: { $0.stage == .failed }) {
            return FavRowState(tone: .danger, symbol: NoteStage.failed.symbol, text: "生成失败", selectable: true)
        }
        return nil
    }

    private static func isInFlight(_ stage: NoteStage) -> Bool {
        stage.active || [.pending, .queued, .paused, .systemPaused].contains(stage)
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

    /// 截图 / 预览注入：视为已加载完第一页，避免触发网络请求。
    func applyPreview(_ list: [FavVideo]) {
        videos = list
        page = 1
        hasMore = false
        loading = false
        error = nil
        failedPage = nil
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
