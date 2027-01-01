import SwiftUI

struct OnboardingPage: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        NavigationStack {
            SetupForm(mode: .onboarding, options: settings.options)
        }
        .interactiveDismissDisabled()
    }
}

/// 引导和二级设置复用相同的输入表单。设置中的编辑只在点保存时写回。
struct SetupForm: View {
    enum Mode { case onboarding, model, transcription }
    private enum Action { case list, test, verify, save }
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    private let mode: Mode
    @State private var step: Int
    @State private var draft: NoteOptions
    @State private var key = ""
    @State private var asrKey = ""
    @State private var models = [String]()
    @State private var showModels = false
    @State private var showDelete = false
    @State private var action: Action?
    @State private var problem: String?
    @State private var notice: String?
    @State private var modelKeyStored = false
    @State private var asrKeyRevision = 0

    init(mode: Mode, options: NoteOptions) {
        self.mode = mode
        _step = State(initialValue: mode == .transcription ? 4 : 1)
        _draft = State(initialValue: options)
    }

    private var title: String {
        if mode == .model { return "AI 模型" }
        switch step {
        case 1: return "连接 AI 服务"
        case 2: return "选择模型"
        case 3: return "生成设置"
        default: return "音频转写"
        }
    }

    private var nextLabel: String {
        if mode == .model { return "检测并保存" }
        if mode == .transcription { return "保存" }
        switch step {
        case 1: return "获取模型"
        case 2: return "检测并继续"
        case 3: return "下一步"
        default: return "完成"
        }
    }

    var body: some View {
        Form {
            if mode == .onboarding {
                Section {
                    ProgressView(value: Double(step), total: 4) {
                        Text("第 \(step) 步，共 4 步").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if let problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Aura.dangerText)
                }
            } else if let notice {
                Section { Label(notice, systemImage: "info.circle") }
            }
            if step == 1 { providerFields }
            if step == 2 || mode == .model { modelFields }
            if step == 3 { GenerationOptionsView(options: $draft) }
            if step == 4 {
                TranscriberFields(options: $draft, key: $asrKey, modelKey: key, deleteKey: deleteASRKey)
                    .id(asrKeyRevision)
            }
        }
        .id(step)
        .disabled(action != nil)
        .auraForm()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if mode == .onboarding {
                ToolbarItem(placement: .cancellationAction) {
                    if step > 1 {
                        Button("上一步", systemImage: "chevron.backward") {
                            step -= 1
                            clearFeedback()
                        }
                        .disabled(action != nil)
                    } else {
                        Button("稍后设置") {
                            settings.onboarded = true
                            dismiss()
                        }
                    }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                if action != nil {
                    ProgressView().accessibilityLabel("正在连接")
                } else {
                    Button(nextLabel, action: next)
                }
            }
        }
        .onAppear { modelKeyStored = draft.provider.hasAPIKey }
        .onChange(of: draft.provider.baseURL) {
            key = ""
            modelKeyStored = draft.provider.hasAPIKey
            models = []
            clearFeedback()
        }
        .onChange(of: draft.transcriber) { asrKey = ""; clearFeedback() }
        .onChange(of: draft.asrBaseURL) { asrKey = ""; clearFeedback() }
        .onChange(of: draft.provider.model) { clearFeedback() }
        .onChange(of: key) { clearFeedback() }
        .onChange(of: asrKey) { clearFeedback() }
        .sheet(isPresented: $showModels) {
            ModelPicker(models: modelChoices, selection: $draft.provider.model)
                .presentationDetents([.medium, .large])
        }
        .task(id: action) {
            guard let action else { return }
            await perform(action)
        }
        .sensoryFeedback(.error, trigger: problem) { _, value in value != nil }
        .sensoryFeedback(.success, trigger: notice) { _, value in value != nil }
    }

    private var providerFields: some View {
        Section {
            Picker("服务商", selection: Binding(
                get: { draft.provider.type },
                set: { id in
                    guard let preset = LLMProvider.presets.first(where: { $0.id == id }) else { return }
                    let textOnly = draft.provider.textOnly
                    draft.provider = LLMProvider(baseURL: preset.baseURL, model: "", type: id, textOnly: textOnly)
                    key = ""
                    models = []
                }
            )) {
                ForEach(LLMProvider.presets) { preset in Text(preset.name).tag(preset.id) }
            }
            if draft.provider.type == "custom" {
                TextField("API 地址，含 /v1 等路径", text: $draft.provider.baseURL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
            } else {
                Text(draft.provider.baseURL).font(.footnote).foregroundStyle(.secondary)
            }
            SecureField(modelKeyStored ? "密钥已保存，输入新密钥可替换" : "API Key", text: $key)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle("仅使用文本", isOn: Binding(
                get: { draft.provider.textOnly == true },
                set: { enabled in
                    draft.provider.textOnly = enabled ? true : nil
                    models = []
                    clearFeedback()
                }
            ))
            if modelKeyStored && mode == .model {
                Button("删除已保存的密钥", role: .destructive) { showDelete = true }
            }
        } header: {
            Text("模型服务")
        } footer: {
            if draft.provider.baseURL.lowercased().hasPrefix("http://") {
                Text("此地址使用明文 HTTP，仅在可信局域网中使用。")
            } else {
                Text("使用你自己的 API Key。密钥保存在本机钥匙串中，生成笔记和问答由所选服务计费。")
            }
        }
        .alert("删除这个服务的笔记密钥？", isPresented: $showDelete) {
            Button("删除", role: .destructive) {
                draft.provider.deleteAPIKey()
                key = ""
                modelKeyStored = draft.provider.hasAPIKey
                if modelKeyStored { problem = "无法删除 API Key" }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var modelChoices: [String] {
        if !models.isEmpty { return models }
        return LLMProvider.presets.first { $0.id == draft.provider.type }?.models ?? []
    }

    private var modelFields: some View {
        Section {
            TextField("输入模型名称", text: $draft.provider.model)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !modelChoices.isEmpty {
                Button(models.isEmpty ? "从推荐模型中选择" : "从可用模型中选择") { showModels = true }
            }
            Button("获取模型列表", systemImage: "arrow.clockwise") { action = .list }
            Button("测试连接", systemImage: "network") { action = .test }
                .disabled(draft.provider.model.isEmpty)
        } header: {
            Text("笔记模型")
        } footer: {
            if draft.provider.textOnly == true {
                Text("仅检测文本连接。笔记使用字幕或语音转写，不会向模型发送视频画面。")
            } else {
                Text("检测时会发送一张小色块图片。模型不支持图片时，请在模型服务中开启“仅使用文本”。")
            }
        }
    }

    private func clearFeedback() {
        problem = nil
        notice = nil
    }

    private func next() {
        clearFeedback()
        if mode == .model || step == 2 { action = .verify }
        else if step == 1 { action = .list }
        else if step == 3 { step += 1 }
        else { action = .save }
    }

    private func perform(_ work: Action) async {
        defer { action = nil }
        clearFeedback()
        do {
            if work == .save {
                try save()
                return
            }
            let provider = draft.provider
            _ = try provider.endpoint
            let secret = key.isEmpty ? provider.apiKey() ?? "" : key
            guard !secret.isEmpty else { throw LLMError("请先填写 API Key") }
            let client = LLMClient(provider: provider, apiKey: { secret })
            switch work {
            case .list:
                do {
                    models = try await client.availableModels()
                    try Task.checkCancellation()
                } catch let error as LLMError where mode == .onboarding && step == 1 && error.status != 401 && error.status != 403 {
                    notice = "未获取到列表，请手动填写模型名称。"
                }
                if mode == .onboarding && step == 1 {
                    step = 2
                } else {
                    showModels = true
                }
            case .test:
                try await client.testConnection()
                try Task.checkCancellation()
                notice = "连接成功"
            case .verify:
                try await client.verifyModel()
                try Task.checkCancellation()
                if mode == .model { try save() } else { step = 3 }
            case .save: break
            }
        } catch is CancellationError {
            return
        } catch {
            problem = error.localizedDescription
        }
    }

    private func save() throws {
        if mode != .model {
            if draft.transcriber == "openai" {
                draft.asrBaseURL = try LLMProvider(baseURL: draft.asrBaseURL, model: "").endpoint.absoluteString
            } else {
                draft.asrBaseURL = settings.options.asrBaseURL
            }
            if ["openai", "groq"].contains(draft.transcriber) {
                if !asrKey.isEmpty { try draft.saveASRKey(asrKey) }
                guard draft.asrKey() != nil else { throw LLMError("请先填写转写 API Key") }
            }
        }
        if mode != .transcription {
            draft.provider.baseURL = try draft.provider.endpoint.absoluteString
            draft.provider.model = draft.provider.model.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { try draft.provider.saveAPIKey(key) }
            guard draft.provider.hasAPIKey else { throw LLMError("请先填写 API Key") }
        }
        settings.options = draft
        settings.onboarded = true
        dismiss()
    }

    private func deleteASRKey() {
        do {
            try draft.deleteASRKey()
            asrKey = ""
            asrKeyRevision += 1
        } catch {
            problem = error.localizedDescription
        }
    }
}

private struct ModelPicker: View {
    let models: [String]
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List(models.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { name in
                Button {
                    selection = name
                    dismiss()
                } label: {
                    HStack {
                        Text(name).foregroundStyle(.primary)
                        Spacer()
                        if name == selection { Image(systemName: "checkmark").accessibilityLabel("已选") }
                    }
                }
            }
            .navigationTitle("选择模型")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜索模型")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
        }
    }
}
