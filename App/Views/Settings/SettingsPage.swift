import SwiftUI
import UserNotifications

struct SettingsPage: View {
    @Binding var tab: AppTab
    @Environment(AppSettings.self) private var settings
    @State private var showSetup = false

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section("笔记") {
                    NavigationLink {
                        SetupForm(mode: .model, options: settings.options)
                    } label: {
                        Label {
                            VStack(alignment: .leading) {
                                Text("AI 模型")
                                Text(settings.options.provider.model.isEmpty ? "尚未配置" : settings.options.provider.model)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "sparkles") }
                    }
                    NavigationLink {
                        Form { GenerationOptionsView(options: $settings.options) }
                            .auraForm()
                            .navigationTitle("生成设置")
                    } label: {
                        Label("生成设置", systemImage: "slider.horizontal.3")
                    }
                    NavigationLink {
                        SetupForm(mode: .transcription, options: settings.options)
                    } label: {
                        Label("音频转写", systemImage: "waveform")
                    }
                }
                Section {
                    Picker(selection: $settings.colorScheme) {
                        Text("跟随系统").tag(ColorScheme?.none)
                        Text("浅色").tag(ColorScheme.light)
                        Text("深色").tag(ColorScheme.dark)
                    } label: {
                        Label("外观", systemImage: "circle.lefthalf.filled")
                    }
                    NavigationLink {
                        BackgroundSettings()
                    } label: {
                        Label("后台与通知", systemImage: "bell")
                    }
                    NavigationLink {
                        CacheSettings()
                    } label: {
                        Label("存储空间", systemImage: "internaldrive")
                    }
                }
                Section {
                    Button("设置向导", systemImage: "wand.and.stars") { showSetup = true }
                    NavigationLink {
                        AboutPage()
                    } label: {
                        Label("关于 BiliNote", systemImage: "info.circle")
                    }
                }
            }
            .auraForm()
            .navigationTitle("设置")
            .toolbar(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) { AuraFloatingTabBar(selection: $tab) }
            .sheet(isPresented: $showSetup) { OnboardingPage() }
        }
    }
}

private struct BackgroundSettings: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var status: UNAuthorizationStatus = .notDetermined
    @State private var error: String?

    var body: some View {
        Form {
            Section("后台处理") {
                Text("开始生成后，iOS 会根据电量和系统资源决定后台运行时间。如果任务暂停，请返回应用继续。")
            }
            Section("任务通知") {
                switch status {
                case .notDetermined:
                    Button("允许任务通知") {
                        Task {
                            do {
                                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                                await refresh()
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                default:
                    LabeledContent("通知权限", value: status == .denied ? "未允许" : "已允许")
                    Button("打开系统设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                if let error { Text(error).foregroundStyle(Aura.dangerText) }
            }
        }
        .auraForm()
        .navigationTitle("后台与通知")
        .task(id: phase) {
            if phase == .active { await refresh() }
        }
    }

    private func refresh() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}

private struct CacheSettings: View {
    @State private var bytes: Int64?
    @State private var error: String?
    @State private var confirm = false

    var body: some View {
        Form {
            Section {
                LabeledContent("临时缓存", value: bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "计算中…")
                Button("清理缓存", role: .destructive) { confirm = true }
                    .disabled(bytes == 0)
                if let error { Text(error).foregroundStyle(Aura.dangerText) }
            } footer: {
                Text("保留历史笔记、原片截图、任务进度和本地转写模型。可在“音频转写”中单独管理模型。")
            }
        }
        .auraForm()
        .navigationTitle("存储空间")
        .task { await refresh() }
        .alert("清理临时缓存？", isPresented: $confirm) {
            Button("清理", role: .destructive) {
                Task {
                    do {
                        try await NoteCache.shared.clear()
                        await refresh()
                    } catch { self.error = error.localizedDescription }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func refresh() async {
        do {
            bytes = try await NoteCache.shared.size()
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct AboutPage: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let release = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(release) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("版本", value: version)
                Text("BiliNote 是一款非官方哔哩哔哩视频笔记工具。你可以用自己的模型服务整理笔记、查阅原文并继续提问。")
            }
            Section("数据与隐私") {
                Text("账户凭据和 API Key 存在本机钥匙串。选择云端转写时，音频由所选转写服务处理。")
                Text("生成笔记时会向模型发送视频信息、转写文本和需要分析的画面。问答会发送问题、最近的对话及相关笔记片段。")
                Text("请仅处理你有权使用的内容。模型生成的内容可能有误，请对照原片核实。")
            }
            Section("开源组件") {
                Text("sherpa-onnx、ONNX Runtime、SenseVoice、Silero VAD")
                Text("MarkdownUI、SwiftMath")
            }
        }
        .auraForm()
        .navigationTitle("关于 BiliNote")
    }
}
