import SwiftUI

struct CreatePage: View {
    @Binding var tab: AppTab
    let configure: () -> Void
    let openNote: (NoteJob) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(NoteLibrary.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var input = ""
    @State private var remark = ""
    @State private var custom: NoteOptions?
    @State private var editing = false
    @State private var editingJob: NoteJob?
    @State private var deletion: NoteJob?
    @State private var detailJob: NoteJob?
    @State private var submitting = false
    @State private var invalid = false
    @State private var previewInfo: VideoInfo?
    @FocusState private var typing: Bool

    private var items: [NoteJob] { library.jobs.filter { $0.stage != .success } }
    private var activeOptions: NoteOptions { custom ?? settings.options }
    private var configured: Bool {
        !settings.options.provider.model.isEmpty && settings.options.provider.hasAPIKey
    }
    private var startable: [NoteJob] {
        items.filter { [.pending, .paused, .systemPaused].contains($0.stage) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    AuraPageHeader(title: "生成")
                    if let job = library.completedJob {
                        AuraCompletionBanner(job: job, onOpen: { openNote(job) },
                                             onClose: { library.clearCompleted() })
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }
                    inputCard
                    if !configured {
                        AuraConfigBanner(action: configure)
                    }
                    queueSection
                }
                .padding(.horizontal, AuraSpace.page)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .auraPageBackground()
            .navigationTitle("生成笔记")
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) { AuraFloatingTabBar(selection: $tab) }
            .toolbar {
                ToolbarItem(placement: .keyboard) {
                    Button("完成") { typing = false }
                }
            }
            .animation(reduceMotion || AuraStaticUI.enabled ? nil : .default, value: library.completedJob?.id)
            .sheet(isPresented: $editing) {
                OptionsEditor(options: custom ?? settings.options, defaults: settings.options) { custom = $0 }
            }
            .sheet(item: $editingJob) { job in
                OptionsEditor(options: job.options, defaults: settings.options) { options in
                    try await TaskEngine.shared.edit(job.id, options: options)
                }
            }
            .sheet(item: $detailJob) { job in
                AuraJobDetailSheet(job: job,
                    onStart: { library.start([job], defaults: settings.options) },
                    onOptions: { editingJob = job },
                    onDelete: { deletion = job })
            }
            .alert("删除此任务和已下载的内容？", isPresented: Binding(
                get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { job in
                Button("删除", role: .destructive) { library.remove([job.id]) }
                Button("取消", role: .cancel) {}
            } message: { Text($0.title) }
            .task(id: library.completedJob?.id) {
                guard let id = library.completedJob?.id else { return }
                try? await Task.sleep(for: .seconds(4))
                if library.completedJob?.id == id { library.clearCompleted() }
            }
            .task(id: input) {
                previewInfo = nil
                let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
                guard BiliApi.accepts(raw) else { return }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                // 预览只需要元信息，不依赖字幕接口（字幕请求失败时元信息仍可显示）。
                if let info = try? await BiliApi.shared.fetchVideoInfo(BiliApi.normalizeInputUrl(raw)) {
                    guard !Task.isCancelled else { return }
                    previewInfo = info
                }
            }
        }
    }

    // MARK: 输入卡

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "link")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Aura.accentText)
                    // 与 15pt 首行同高并居中，修复图标与占位文字错位（TextField 至少两行高时文字贴顶、图标居中导致不齐）
                    .frame(width: 18, height: 20)
                TextField("", text: $input, prompt: Text("B 站链接或 BV 号").foregroundStyle(Aura.ink3), axis: .vertical)
                    .lineLimit(1...4)
                    .focused($typing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.system(size: 15))
                    .foregroundStyle(Aura.ink)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("video-input")
                    .onChange(of: input) { invalid = false }
                Button {
                    if let value = UIPasteboard.general.string, !value.isEmpty { input = value }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.clipboard.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text("粘贴")
                    }
                }
                .buttonStyle(AuraAccentButtonStyle())
                .accessibilityIdentifier("paste-button")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .auraInset(radius: AuraRadius.control)

            if invalid {
                Label("无法识别视频，请检查链接或编号", systemImage: "exclamationmark.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(Aura.dangerText)
            }

            if let previewInfo {
                AuraVideoPreviewCard(info: previewInfo, summary: AuraJobCard.optionsSummary(activeOptions))
            }

            TextField("", text: $remark, prompt: Text("补充要求（选填）").foregroundStyle(Aura.ink3), axis: .vertical)
                .lineLimit(1...3)
                .font(.system(size: 14))
                .foregroundStyle(Aura.ink)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .auraInset(radius: AuraRadius.small)

            optionRow

            Button(action: submit) {
                HStack(spacing: 8) {
                    if submitting {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 14, weight: .bold))
                    }
                    Text("开始生成")
                }
            }
            .buttonStyle(AuraPrimaryButtonStyle())
            .disabled(submitting || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(16)
        .auraRaised(radius: AuraRadius.card)
    }

    private var optionRow: some View {
        Button { editing = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Aura.accentText)
                Text("本次选项")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Aura.ink)
                Spacer(minLength: 4)
                Text(AuraJobCard.optionsSummary(activeOptions))
                    .font(.system(size: 13))
                    .foregroundStyle(Aura.ink2)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Aura.ink3)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("本次生成选项，\(AuraJobCard.optionsSummary(activeOptions))")
    }

    // MARK: 队列

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text(items.isEmpty ? "识别队列" : "识别队列 · \(items.count)")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Aura.ink)
                Spacer()
                if startable.count >= 2 {
                    Button(allStartTitle) {
                        library.start(startable, defaults: settings.options)
                    }
                    .buttonStyle(AuraSoftButtonStyle(small: true))
                }
            }
            if items.isEmpty {
                AuraEmptyArt(symbol: "play.square.stack", title: "队列为空",
                             caption: "在上方输入视频，或从收藏夹批量添加。")
            } else {
                ForEach(items) { job in
                    AuraJobCard(job: job,
                        onStart: { library.start([job], defaults: settings.options) },
                        onPause: { library.pause(job.id) },
                        onOptions: { editingJob = job },
                        onDelete: { deletion = job },
                        onDetail: { detailJob = job })
                }
            }
        }
    }

    private var allStartTitle: String {
        let hasPaused = startable.contains { $0.stage == .paused || $0.stage == .systemPaused }
        return hasPaused ? "全部继续(\(startable.count))" : "全部开始"
    }

    // MARK: 提交

    private func submit() {
        guard !submitting else { return }
        guard BiliApi.accepts(input) else { invalid = true; return }
        let source = input
        let originalRemark = remark
        var options = custom ?? settings.options
        let extra = remark.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            options.prompt.extras = [options.prompt.extras, extra].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        submitting = true
        typing = false
        Task {
            defer { submitting = false }
            let outcome = await library.addAndStart([source], options: options)
            guard outcome != .failed else { return }
            if outcome == .waitingForConfiguration {
                library.problem = "请先在设置中配置 AI 模型，再开始生成。"
            }
            if source == input, originalRemark == remark {
                input = ""
                remark = ""
                custom = nil
                previewInfo = nil
            }
        }
    }
}

private struct OptionsEditor: View {
    @State var options: NoteOptions
    let defaults: NoteOptions
    let save: (NoteOptions) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                // 错误提示放最上方：中等高度弹层里表单底部在折叠区之外，用户点「完成」后看不到任何反馈
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Aura.dangerText)
                    }
                }
                GenerationOptionsView(options: $options)
                Section("模型与转写") {
                    LabeledContent("模型", value: options.provider.model.isEmpty ? "尚未配置" : options.provider.model)
                    if options.provider != defaults.provider || options.transcriber != defaults.transcriber ||
                        options.asrBaseURL != defaults.asrBaseURL {
                        Button("使用当前模型与转写设置") {
                            options.provider = defaults.provider
                            options.transcriber = defaults.transcriber
                            options.asrBaseURL = defaults.asrBaseURL
                        }
                    }
                    Picker("转写方式", selection: $options.transcriber) {
                        Text("必剪").tag("bcut")
                        Text("本地模型").tag("local")
                        Text("OpenAI").tag("openai")
                        Text("Groq").tag("groq")
                    }
                }
            }
            .auraForm()
            .navigationTitle("生成选项")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        Task {
                            do { try await save(options); dismiss() }
                            catch { problem = error.localizedDescription }
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(AuraRadius.sheet)
        .presentationDragIndicator(.visible)
    }
}
