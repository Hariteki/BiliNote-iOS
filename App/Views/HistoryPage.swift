import SwiftUI

/// 首页「笔记」：只列已完成的笔记（封面卡）；进行中/失败任务留在「生成」页队列。
struct NotesPage: View {
    @Binding var tab: AppTab
    @Binding var openedNote: NoteJob?
    @Environment(NoteLibrary.self) private var library
    @State private var search = ""
    @State private var editing: Bool
    @State private var selected: Set<UUID>
    @State private var deletion = Set<UUID>()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(tab: Binding<AppTab>, openedNote: Binding<NoteJob?>,
         editing: Bool = false, selected: Set<UUID> = []) {
        _tab = tab
        _openedNote = openedNote
        _editing = State(initialValue: editing)
        _selected = State(initialValue: selected)
    }

    private struct Group: Identifiable {
        let id: String
        let jobs: [NoteJob]
    }

    private var notes: [NoteJob] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return library.jobs.reversed().filter { job in
            guard job.stage == .success else { return false }
            guard !term.isEmpty else { return true }
            return [job.title, job.input, job.info?.owner ?? "", job.info?.bvid ?? "",
                    StyleCatalog.name(for: job.options.prompt.style)]
                .contains { $0.localizedStandardContains(term) }
        }
    }

    private var inProgress: [NoteJob] {
        library.jobs.filter { $0.stage != .success }
    }

    var body: some View {
        let all = notes
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    AuraPageHeader(title: "笔记")
                    if !inProgress.isEmpty { statusCapsule }
                    AuraSearchField(placeholder: "搜索标题、UP 主或视频编号", text: $search)
                    if all.isEmpty {
                        if editing { listHeader("笔记") }
                        emptyState
                    } else {
                        ForEach(Array(groups(all).enumerated()), id: \.element.id) { index, group in
                            if index == 0 {
                                // 选择入口 / 编辑态操作条：放在首个日期分组这一行（原页头右上角移下来）
                                listHeader(group.id)
                            } else {
                                Text(group.id)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Aura.ink3)
                                    .padding(.top, 6)
                                    .padding(.leading, 2)
                            }
                            ForEach(group.jobs) { job in
                                noteRow(job)
                            }
                        }
                    }
                }
                .padding(.horizontal, AuraSpace.page)
                .padding(.top, 8)
                .padding(.bottom, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .auraPageBackground()
            .navigationTitle("笔记")
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) { AuraFloatingTabBar(selection: $tab) }
            .navigationDestination(item: $openedNote) { job in
                SavedNote(job: job)
            }
            .onAppear { library.clearCompleted() }
            .alert("删除 \(deletion.count) 条记录？", isPresented: Binding(
                get: { !deletion.isEmpty }, set: { if !$0 { deletion = [] } }), presenting: deletion) { pending in
                Button("删除", role: .destructive) {
                    withAnimation(motion) {
                        library.remove(pending)
                        selected.subtract(pending)
                        editing = false
                        deletion = []
                    }
                }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("相关笔记、问答和下载内容也会删除。此操作无法撤销。")
            }
        }
    }

    private var motion: Animation? {
        reduceMotion || AuraStaticUI.enabled ? nil : .snappy(duration: 0.26)
    }

    private var visibleIDs: Set<UUID> { Set(notes.map(\.id)) }

    private func setEditing(_ on: Bool) {
        withAnimation(motion) {
            editing = on
            if !on { selected.removeAll() }
        }
    }

    private func toggleSelection(_ id: UUID) {
        withAnimation(motion) {
            if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        }
    }

    private func selectAllVisible() {
        withAnimation(motion) { selected = visibleIDs }
    }

    private func invertVisible() {
        withAnimation(motion) { selected = visibleIDs.subtracting(selected) }
    }

    /// 首个日期分组行：平时是「今天 … 选择」；编辑态变成「选择要删除的笔记 / 已选 N 条 … 全选 反选 删除所选 完成」。
    private func listHeader(_ title: String) -> some View {
        HStack(spacing: 6) {
            if editing {
                Text(selected.isEmpty ? "选择要删除的笔记" : "已选 \(selected.count) 条")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected.isEmpty ? Aura.ink3 : Aura.accentText)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Button("全选") { selectAllVisible() }
                    .buttonStyle(AuraPillButtonStyle(tone: .tint))
                    .disabled(visibleIDs.isEmpty)
                    .accessibilityIdentifier("select-all-notes")
                Button("反选") { invertVisible() }
                    .buttonStyle(AuraPillButtonStyle(tone: .tint))
                    .disabled(visibleIDs.isEmpty)
                    .accessibilityIdentifier("invert-notes")
                // 删除钮常驻（未选中禁用）：右侧按钮组宽度恒定，全选 / 反选的位置不会随选中状态变化而移动
                Button("删除", systemImage: "trash", role: .destructive) { deletion = selected }
                    .buttonStyle(AuraPillButtonStyle(tone: .danger))
                    .disabled(selected.isEmpty)
                    .accessibilityLabel("删除所选")
                    .accessibilityIdentifier("delete-selected")
                Button("完成") { setEditing(false) }
                    .buttonStyle(AuraPillButtonStyle(tone: .filled))
                    .accessibilityIdentifier("finish-selection")
            } else {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Aura.ink3)
                Spacer(minLength: 8)
                Button("选择", systemImage: "checkmark.circle") { setEditing(true) }
                    .buttonStyle(AuraPillButtonStyle(tone: .tint))
                    .accessibilityIdentifier("select-notes")
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .frame(minHeight: 32)
        .padding(.top, 2)
        .padding(.horizontal, 2)
        .animation(motion, value: editing)
        .animation(motion, value: selected.isEmpty)
    }

    private var statusCapsule: some View {
        let active = inProgress.filter { $0.stage.active || $0.stage == .queued }
        let waiting = inProgress.filter { $0.stage == .paused || $0.stage == .systemPaused || $0.stage == .pending }
        let failed = inProgress.filter { $0.stage == .failed }
        var parts: [String] = []
        var tone: AuraTone = .neutral
        var symbol = "clock"
        if let current = active.first {
            parts.append("正在生成 \(active.count) 条 · \(JobVisuals.percent(current.fraction))")
            tone = .accent
            symbol = "sparkles"
        }
        if !waiting.isEmpty { parts.append("\(waiting.count) 条待继续") }
        if !failed.isEmpty {
            parts.append("\(failed.count) 条失败")
            if active.isEmpty { tone = .danger; symbol = "exclamationmark.triangle.fill" }
        }
        let text = parts.joined(separator: " · ")
        return Button { tab = .create } label: {
            HStack(spacing: 8) {
                AuraStatusBadge(tone: tone, symbol: symbol, size: 20)
                Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(Aura.toneText(tone)).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Aura.ink3)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .auraSoft(radius: AuraRadius.control)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(text)，查看生成队列")
    }

    @ViewBuilder private var emptyState: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
                .padding(.top, 24)
        } else {
            AuraEmptyArt(symbol: "doc.text.image", title: "还没有记录",
                         caption: "已添加的任务和生成的笔记会显示在这里。")
        }
    }

    private func noteRow(_ job: NoteJob) -> some View {
        let isSelected = selected.contains(job.id)
        return HStack(spacing: 10) {
            if editing {
                Button {
                    toggleSelection(job.id)
                } label: {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(isSelected ? Aura.accentText : Aura.ink3)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSelected ? "取消选择 \(job.title)" : "选择 \(job.title)")
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                .transition(.asymmetric(insertion: .scale(scale: 0.6, anchor: .leading).combined(with: .opacity),
                                        removal: .opacity.combined(with: .scale(scale: 0.6, anchor: .leading))))
            }
            NoteCard(job: job, showsChevron: !editing)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .auraSoft(radius: AuraRadius.row)
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: AuraRadius.row, style: .continuous)
                    .strokeBorder(Aura.accentText, lineWidth: 1.5)
                    .transition(.opacity)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: AuraRadius.row, style: .continuous))
        .onTapGesture {
            if editing {
                toggleSelection(job.id)
            } else {
                openedNote = job
            }
        }
        .contextMenu {
            if let source = job.info?.webpageUrl, let url = URL(string: source) {
                Link("打开原片", destination: url)
            }
            Button("删除", systemImage: "trash", role: .destructive) { deletion = [job.id] }
        }
        .accessibilityAction(named: "打开") { if !editing { openedNote = job } }
        .accessibilityAction(named: "删除") { deletion = [job.id] }
    }

    private func groups(_ jobs: [NoteJob]) -> [Group] {
        let calendar = Calendar.current
        let now = Date()
        var today: [NoteJob] = [], week: [NoteJob] = [], earlier: [NoteJob] = []
        for job in jobs {
            if calendar.isDateInToday(job.created) { today.append(job) }
            else if let days = calendar.dateComponents([.day], from: job.created, to: now).day, days < 7 { week.append(job) }
            else { earlier.append(job) }
        }
        var result: [Group] = []
        if !today.isEmpty { result.append(Group(id: "今天", jobs: today)) }
        if !week.isEmpty { result.append(Group(id: "本周", jobs: week)) }
        if !earlier.isEmpty { result.append(Group(id: "更早", jobs: earlier)) }
        return result
    }
}

/// 封面笔记卡：96×54 封面 + 时长角标 + 标题 + meta（UP 主 · 风格）+ 时间。
struct NoteCard: View {
    let job: NoteJob
    var showsChevron = true

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AuraThumb(url: job.info?.cover, width: 96, radius: 12, maxPixel: 360,
                      localFallback: job.directory.appending(path: "images/0.jpg"))
                .overlay(alignment: .bottomTrailing) {
                    if let info = job.info, info.duration > 0 {
                        AuraDurationBadge(text: JobVisuals.duration(info.duration)).padding(6)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(job.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Aura.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(meta)
                    .font(.system(size: 13))
                    .foregroundStyle(Aura.ink2)
                    .lineLimit(1)
                Text(job.created.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 12))
                    .foregroundStyle(Aura.ink3)
            }
            Spacer(minLength: 2)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Aura.ink3)
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
            }
        }
    }

    private var meta: String {
        var parts: [String] = []
        if let owner = job.info?.owner, !owner.isEmpty { parts.append(owner) }
        parts.append(StyleCatalog.name(for: job.options.prompt.style))
        return parts.joined(separator: " · ")
    }
}

/// 笔记详情加载壳：读取 note.md 与 speech.json 后渲染 NotePage。
struct SavedNote: View {
    let job: NoteJob
    @Environment(AppSettings.self) private var settings
    @Environment(NoteLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var text: String?
    @State private var speech: NotePipeline.Speech?
    @State private var problem: String?
    @State private var reloads = 0

    var body: some View {
        Group {
            if let text, let info = job.info {
                NotePage(directory: job.directory, info: info, markdown: text,
                         transcript: speech?.transcript, noAudio: speech?.noAudio ?? false,
                         provider: settings.options.provider, created: job.created,
                         styleID: job.options.prompt.style,
                         onDelete: {
                             library.remove([job.id])
                             dismiss()
                         })
            } else if let problem {
                loadFailure(problem)
            } else {
                NoteLoadingView(job: job)
            }
        }
        .navigationTitle("视频笔记")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task(id: "\(job.id.uuidString)-\(reloads)") {
            do {
                guard job.info != nil else { throw BiliError.decode("缺少原片信息") }
                let dir = job.directory
                let result = try await Task.detached {
                    let markdown = try String(contentsOf: dir.appending(path: "note.md"), encoding: .utf8)
                    let data = try? Data(contentsOf: dir.appending(path: "speech.json"))
                    return (markdown, data.flatMap { try? JSONDecoder().decode(NotePipeline.Speech.self, from: $0) })
                }.value
                (text, speech) = result
            } catch { problem = error.localizedDescription }
        }
    }

    private func loadFailure(_ message: String) -> some View {
        VStack(spacing: 0) {
            AuraEmptyArt(symbol: "exclamationmark.triangle", title: "笔记读取失败", caption: message)
            Button("重试", systemImage: "arrow.clockwise") {
                problem = nil
                reloads += 1
            }
            .buttonStyle(AuraPrimaryButtonStyle())
            .frame(maxWidth: 200)
        }
        .padding(.horizontal, AuraSpace.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .auraPageBackground()
    }
}
