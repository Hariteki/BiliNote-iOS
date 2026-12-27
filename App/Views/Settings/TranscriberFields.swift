import SwiftUI

struct TranscriberFields: View {
    @Binding var options: NoteOptions
    @Binding var key: String
    let modelKey: String
    let deleteKey: () -> Void
    @State private var confirmDeletion = false

    private var canReuseKey: Bool {
        let url = options.transcriber == "groq" ? "https://api.groq.com/openai/v1" : options.asrBaseURL
        guard let endpoint = try? LLMProvider(baseURL: url, model: "").endpoint,
              let modelEndpoint = try? options.provider.endpoint,
              endpoint == modelEndpoint else { return false }
        return !modelKey.isEmpty || options.provider.hasAPIKey
    }

    var body: some View {
        Section {
            Picker("转写方式", selection: $options.transcriber) {
                Text("必剪").tag("bcut")
                Text("本地转写").tag("local")
                Text("OpenAI 兼容").tag("openai")
                Text("Groq").tag("groq")
            }
        } header: {
            Text("音频转写")
        } footer: {
            switch options.transcriber {
            case "bcut": Text("优先使用已有字幕。没有字幕时，会将音频上传至必剪转写。")
            case "local": Text("音频在设备上转写，生成笔记时仍需向配置的模型发送转写文本。")
            default: Text("没有字幕时，会将音频上传至你选择的转写服务。")
            }
        }

        if options.transcriber == "openai" || options.transcriber == "groq" {
            Section {
                if options.transcriber == "openai" {
                    TextField("转写 API 地址", text: $options.asrBaseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                SecureField(options.asrKey() == nil ? "转写 API Key" : "密钥已保存，输入新密钥可替换", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if canReuseKey {
                    Button("使用同一服务的笔记密钥") {
                        key = modelKey.isEmpty ? options.provider.apiKey() ?? "" : modelKey
                    }
                }
                if options.asrKey() != nil {
                    Button("删除已保存的转写密钥", role: .destructive) { confirmDeletion = true }
                }
            } header: {
                Text("转写服务")
            } footer: {
                if options.transcriber == "openai" && options.asrBaseURL.lowercased().hasPrefix("http://") {
                    Text("此地址使用明文 HTTP，仅在可信局域网中使用。")
                } else {
                    Text("转写密钥单独存放在本机钥匙串中。")
                }
            }
            .alert("删除这个服务的转写密钥？", isPresented: $confirmDeletion) {
                Button("删除", role: .destructive, action: deleteKey)
                Button("取消", role: .cancel) {}
            }
        }

        if options.transcriber == "local" {
            LocalModelSection()
        }
    }
}

@Observable @MainActor
private final class LocalModel {
    // 下载跨页面保留，返回设置时可以继续查看进度或暂停。
    static let shared = LocalModel()
    private(set) var installed = false
    private(set) var partial = false
    private(set) var fraction: Double?
    private(set) var message: String?
    private var download: Task<Void, Never>?

    func refresh() async { installed = await ASRModelStore.shared.isInstalled() }

    func install() {
        guard download == nil else { return }
        message = nil
        fraction = 0
        download = Task {
            do {
                try await ASRModelStore.shared.install { value in
                    Task { @MainActor in
                        if self.fraction != nil { self.fraction = value }
                    }
                }
                message = "模型校验通过"
                partial = false
            } catch {
                partial = true
                message = Task.isCancelled ? "已暂停，可继续下载" : error.localizedDescription
            }
            await refresh()
            fraction = nil
            download = nil
        }
    }

    func pause() { download?.cancel() }

    func remove() async {
        do {
            try await ASRModelStore.shared.remove()
            message = "已删除模型"
            partial = false
        } catch {
            message = error.localizedDescription
        }
        await refresh()
    }
}

private struct LocalModelSection: View {
    @State private var model = LocalModel.shared
    @State private var confirmRemoval = false

    var body: some View {
        Section {
            LabeledContent("SenseVoice", value: model.installed ? "已安装" : "约 228 MB")
            if let value = model.fraction {
                ProgressView(value: value) {
                    Text("正在下载并校验")
                } currentValueLabel: {
                    Text(value, format: .percent.precision(.fractionLength(0)))
                }
                Button("暂停下载", action: model.pause)
            } else {
                Button(model.installed ? "校验并修复模型" : (model.partial ? "继续下载" : "下载模型"), action: model.install)
                if model.installed || model.partial {
                    Button("删除本地模型", role: .destructive) { confirmRemoval = true }
                }
            }
            if let message = model.message { Text(message).foregroundStyle(.secondary) }
        } header: {
            Text("本地模型")
        } footer: {
            Text("支持中、英、日、韩及粤语。删除后可重新下载，已生成的笔记会保留。")
        }
        .task { await model.refresh() }
        .alert("删除本地模型和下载进度？", isPresented: $confirmRemoval) {
            Button("删除", role: .destructive) { Task { await model.remove() } }
            Button("取消", role: .cancel) {}
        }
    }
}
