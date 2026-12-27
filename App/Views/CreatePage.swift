import SwiftUI

struct CreatePage: View {
    let configure: () -> Void
    @Environment(AppSettings.self) private var settings
    @Environment(NoteLibrary.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var input = ""
    @State private var remark = ""
    @State private var custom: NoteOptions?
    @State private var editing = false
    @State private var editingJob: NoteJob?
    @State private var deletion: NoteJob?
    @State private var submitting = false
    @State private var invalid = false
    @FocusState private var typing: Bool

    private var items: [NoteJob] { library.jobs.filter { $0.stage != .success } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("视频链接、BV 号或分享文字", text: $input, axis: .vertical)
                        .lineLimit(2...5)
                        .focused($typing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("video-input")
                        .onChange(of: input) { invalid = false }
                    TextField("补充要求（选填）", text: $remark, axis: .vertical)
                        .lineLimit(1...4)
                    Button { editing = true } label: {
                        HStack {
                            Label("本次生成选项", systemImage: "slider.horizontal.3")
                            Spacer()
                            Text(custom == nil ? "默认" : "已调整").foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                    if invalid {
                        Label("无法识别视频，请检查链接或编号", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                    }
                } header: { Text("哔哩哔哩视频") }
                Section {
                    Button(action: add) {
                        Label("加入识别队列", systemImage: "plus.circle.fill")
                            .symbolEffect(.bounce, value: reduceMotion ? 0 : library.insertions)
                            .font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(submitting || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .listRowBackground(Color.clear)
                    .listRowInsets(.init())
                } footer: {
                    if settings.options.provider.model.isEmpty {
                        Button("设置 AI 模型后即可开始生成", action: configure)
                    }
                }

                Section {
                    if items.isEmpty {
                        ContentUnavailableView("队列为空", systemImage: "text.badge.plus",
                            description: Text("在上方输入视频，或从收藏夹批量添加。"))
                            .listRowBackground(Color.clear)
                    } else {
                        ForEach(items) { job in
                            VStack(alignment: .leading, spacing: 10) {
                                JobSummary(job: job)
                                HStack(spacing: 20) {
                                    if job.canStart {
                                        Button(job.stage == .pending ? "开始" : job.stage == .failed ? "重试" : "继续",
                                               systemImage: "play.fill") {
                                            library.start([job], defaults: settings.options)
                                        }
                                        Button("选项", systemImage: "slider.horizontal.3") { editingJob = job }
                                    } else {
                                        Button("暂停", systemImage: "pause.fill") { library.pause(job.id) }
                                    }
                                    Spacer()
                                    Button("删除", systemImage: "trash", role: .destructive) { deletion = job }
                                        .labelStyle(.iconOnly)
                                }
                                .buttonStyle(.borderless)
                            }
                            .swipeActions {
                                Button("删除", systemImage: "trash", role: .destructive) { deletion = job }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(items.isEmpty ? "识别队列" : "识别队列 · \(items.count)")
                        Spacer()
                        let waiting = items.filter { $0.stage == .pending }
                        if waiting.count > 1 {
                            Button("全部开始") { library.start(waiting, defaults: settings.options) }
                        }
                    }
                } footer: {
                    if !items.isEmpty { Text("任务按加入顺序逐个处理，完成后可在历史中查看笔记。") }
                }
            }
            .navigationTitle("生成笔记")
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .keyboard) {
                    Button("完成") { typing = false }
                }
            }
            .sheet(isPresented: $editing) {
                OptionsEditor(options: custom ?? settings.options, defaults: settings.options) { custom = $0 }
            }
            .sheet(item: $editingJob) { job in
                OptionsEditor(options: job.options, defaults: settings.options) { options in
                    try await TaskEngine.shared.edit(job.id, options: options)
                }
            }
            .alert("删除此任务和已下载的内容？", isPresented: Binding(
                get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { job in
                Button("删除", role: .destructive) { library.remove([job.id]) }
                Button("取消", role: .cancel) {}
            } message: { Text($0.title) }
        }
    }

    private func add() {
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
            if await library.add([source], options: options), source == input, originalRemark == remark {
                input = ""
                remark = ""
                custom = nil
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
                if let problem { Text(problem).foregroundStyle(.red) }
            }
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
    }
}

struct JobSummary: View {
    let job: NoteJob
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(job.title).font(.headline).lineLimit(3)
            if let owner = job.info?.owner, !owner.isEmpty {
                Text(owner).font(.subheadline).foregroundStyle(.secondary)
            }
            if job.stage.active {
                let fraction = job.fraction.isFinite ? min(1, max(0, job.fraction)) : 0
                ProgressView(value: fraction)
                    .accessibilityLabel("任务进度")
                    .accessibilityValue("\(Int((fraction * 100).rounded()))%")
            }
            if job.stage == .failed {
                Label(job.message, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.subheadline)
            } else {
                Text(job.message.isEmpty ? job.stage.label : job.message)
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
