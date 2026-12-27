import SwiftUI
import WebKit

struct BiliLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var method = Method.scan
    @State private var refresh = 0
    @State private var code: BiliLoginService.Code?
    @State private var state = QrPollState.notScanned
    @State private var webError: String?

    private enum Method { case scan, web }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("登录方式", selection: $method) {
                    Text("扫码登录").tag(Method.scan)
                    Text("密码或短信").tag(Method.web)
                }
                .pickerStyle(.segmented)
                .padding()
                switch method {
                case .scan:
                    scanner.task(id: refresh) { await scan() }
                case .web:
                    if let webError {
                        ContentUnavailableView {
                            Label("登录页加载失败", systemImage: "exclamationmark.triangle")
                        } description: {
                            Text(webError)
                        } actions: {
                            Button("重试") { self.webError = nil }
                        }
                    } else {
                        OfficialLoginView(onSuccess: { dismiss() }, onError: { webError = $0 })
                    }
                }
            }
            .navigationTitle("登录哔哩哔哩")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    private var scanner: some View {
        ScrollView {
            VStack(spacing: 20) {
                switch state {
                case .scanned:
                    ContentUnavailableView("已扫码", systemImage: "iphone.badge.checkmark",
                                           description: Text("请在哔哩哔哩客户端确认登录。"))
                case .expired:
                    ContentUnavailableView("二维码已过期", systemImage: "clock.arrow.circlepath")
                    retryButton
                case .failed(let message):
                    ContentUnavailableView("扫码登录失败", systemImage: "exclamationmark.triangle",
                                           description: Text(message))
                    retryButton
                case .success:
                    ProgressView("正在登录…")
                case .notScanned:
                    if let code {
                        Image(decorative: code.image, scale: 1)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 216)
                            .padding(18)
                            .background(Color(uiColor: .systemBackground))
                            .environment(\.colorScheme, .light)
                            .accessibilityElement()
                            .accessibilityLabel("哔哩哔哩登录二维码")
                        Text("使用另一台设备上的哔哩哔哩客户端扫码")
                            .font(.headline)
                        Text("只有一台设备时，可切换到“密码或短信”在官方页面登录。")
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView("正在获取二维码…")
                    }
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding()
        }
    }

    private var retryButton: some View {
        Button("刷新二维码", systemImage: "arrow.clockwise") { refresh += 1 }
            .buttonStyle(.borderedProminent)
    }

    private func scan() async {
        code = nil
        state = .notScanned
        let service = BiliLoginService()
        do {
            let qr = try await service.generate()
            try Task.checkCancellation()
            code = qr
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(2))
                let result = try await service.poll(qr.key)
                try Task.checkCancellation()
                state = result
                switch result {
                case .notScanned, .scanned: continue
                case .success: dismiss(); return
                case .expired, .failed: return
                }
            }
        } catch {
            if !Task.isCancelled { state = .failed(message: error.localizedDescription) }
        }
    }
}

/// 登录页只在本次展示期间持有独立的数据存储，密码和验证码始终由官方页面处理。
private struct OfficialLoginView: UIViewRepresentable {
    let onSuccess: () -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        configuration.websiteDataStore.httpCookieStore.add(context.coordinator)
        web.load(URLRequest(url: URL(string: "https://passport.bilibili.com/login")!))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.pending?.cancel()
        uiView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        uiView.navigationDelegate = nil
        uiView.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        let owner: OfficialLoginView
        var pending: Task<Void, Never>?
        private var completed = false
        init(owner: OfficialLoginView) { self.owner = owner }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, url.scheme == "https" else { return .cancel }
            if action.targetFrame?.isMainFrame != false {
                guard let host = url.host, host == "bilibili.com" || host.hasSuffix(".bilibili.com") else { return .cancel }
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            failure(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            failure(error)
        }

        private func failure(_ error: Error) {
            guard !completed, (error as NSError).code != NSURLErrorCancelled else { return }
            owner.onError(error.localizedDescription)
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            guard !completed else { return }
            pending?.cancel()
            pending = Task { [weak self] in
                do {
                    // 一次登录会连续写入多条 Cookie，等这一组写完再收取。
                    try await Task.sleep(for: .milliseconds(250))
                    let values = await cookieStore.allCookies()
                    guard let self, !self.completed, values.contains(where: {
                        $0.name == "SESSDATA" && !$0.value.isEmpty &&
                        ($0.domain == "bilibili.com" || $0.domain.hasSuffix(".bilibili.com"))
                    }) else { return }
                    try await CookieStore.shared.merge(httpCookies: values, login: true)
                    try Task.checkCancellation()
                    self.completed = true
                    self.owner.onSuccess()
                } catch {
                    if !Task.isCancelled { self?.failure(error) }
                }
            }
        }
    }
}
