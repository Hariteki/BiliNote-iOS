import Foundation

struct LLMProvider: Codable, Equatable, Sendable {
    var baseURL: String
    var model: String
    var type = "custom"
    // 旧设置与任务没有这个字段，沿用原有的图片输入能力。
    var textOnly: Bool?

    var endpoint: URL {
        get throws {
            var value = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            while value.hasSuffix("/") { value.removeLast() }
            guard let url = URL(string: value),
                  let host = url.host, !host.isEmpty,
                  ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
                throw LLMError("请填写有效的 API 地址")
            }
            return url
        }
    }

    // 同一服务换模型沿用密钥。改动服务地址后没有对应 Key，绝不把旧 Key 发给新地址。
    private var account: String { get throws { try "llm." + endpoint.absoluteString } }
    var hasAPIKey: Bool { apiKey() != nil }

    func apiKey() -> String? {
        guard let name = try? account, let data = Keychain.read(name) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func saveAPIKey(_ value: String) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains(where: \.isNewline) else { throw LLMError("请填写有效的 API Key") }
        guard try Keychain.write(Data(key.utf8), account) else { throw LLMError("无法将 API Key 保存到钥匙串") }
    }

    func deleteAPIKey() {
        if let name = try? account { Keychain.delete(name) }
    }

    var imageLimit: Int {
        type.lowercased() == "groq" || (try? endpoint.host?.lowercased()) == "api.groq.com" ? 3 : 10
    }
}

struct LLMError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    let status: Int?
    init(_ message: String, status: Int? = nil) {
        self.message = message
        self.status = status
    }
}

struct LLMMessage: Encodable, Sendable {
    var role = "user"
    var text: String
    var images: [String] = []
    var detail = "auto"

    private enum Keys: CodingKey { case role, content }

    func encode(to encoder: Encoder) throws {
        var message = encoder.container(keyedBy: Keys.self)
        try message.encode(role, forKey: .role)
        if images.isEmpty {
            try message.encode(text, forKey: .content)
        } else {
            var parts = message.nestedUnkeyedContainer(forKey: .content)
            try parts.encode(["type": "text", "text": text])
            for image in images {
                try parts.encode(ImagePart(image_url: ["url": image, "detail": detail]))
            }
        }
    }

    private struct ImagePart: Encodable {
        let type = "image_url"
        let image_url: [String: String]
    }
}

struct LLMRequest: Encodable, Sendable {
    var model: String
    var messages: [LLMMessage]
    var temperature: Double? = 0.7
    var max_tokens: Int?

    static func json<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
}

struct LLMClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    let provider: LLMProvider
    let maxRequestBytes: Int
    private let apiKey: @Sendable () -> String?
    private let send: Transport
    private let wait: @Sendable (Duration) async throws -> Void

    init(provider: LLMProvider, maxRequestBytes: Int = 12 * 1024 * 1024,
         apiKey: (@Sendable () -> String?)? = nil,
         send: @escaping Transport = { try await Self.session.data(for: $0) },
         wait: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.provider = provider
        self.maxRequestBytes = maxRequestBytes
        self.apiKey = apiKey ?? { provider.apiKey() }
        self.send = send
        self.wait = wait
    }

    // 独立临时会话，禁止把笔记、截图和密钥重定向到其他主机。
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: RedirectPolicy(), delegateQueue: nil)
    }()

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            let from = response.url, to = request.url
            let sameOrigin = from?.host == to?.host && from?.scheme == to?.scheme && from?.port == to?.port
            completionHandler(sameOrigin ? request : nil)
        }
    }

    func request(_ body: LLMRequest?, timeout: TimeInterval, maxAttempts: Int = 1) async throws -> Data {
        try Task.checkCancellation()
        let base = try provider.endpoint
        guard var key = apiKey() else { throw LLMError("请先在设置中填写 API Key") }
        key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains(where: \.isNewline) else { throw LLMError("请填写有效的 API Key") }
        var request = URLRequest(url: base.appending(path: body == nil ? "models" : "chat/completions"),
                                 timeoutInterval: timeout)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        var payload = body
        if body != nil {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            payload?.model = provider.model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard payload?.model.isEmpty == false else { throw LLMError("请先选择或填写一个模型") }
            if provider.type.lowercased() == "anthropic" {
                payload?.temperature = nil
                if payload?.max_tokens == nil { payload?.max_tokens = 16384 }
            }
        }
        var attempt = 1
        while true {
            try Task.checkCancellation()
            if let payload {
                let data = try LLMRequest.json(payload)
                guard data.count <= maxRequestBytes else { throw LLMError("模型请求超过字节上限") }
                request.httpBody = data
            }

            let status: Int
            let message: String
            do {
                let (data, response) = try await send(request)
                try Task.checkCancellation()
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(status) { return data }
                message = Self.errorText(data, status: status)
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                try Task.checkCancellation()
                status = 0
                message = error.localizedDescription
            }
            let reason = message.lowercased()
            // 参数协商各最多一次，和网络重试分开计数。
            if payload?.temperature != nil && reason.contains("temperature")
                && reason.contains(any: ["does not support", "unsupported", "only the default", "invalid", "must be", "below", "less than"]) {
                payload?.temperature = nil
                continue
            }
            if payload != nil && payload?.max_tokens == nil && reason.contains("max_tokens")
                && reason.contains(any: ["required", "missing", "must", "expected"]) {
                payload?.max_tokens = 16384
                continue
            }
            let retry = [0, 408, 409, 429, 500, 502, 503, 504, 524].contains(status)
                || reason.contains(any: ["timeout", "timed out", "rate limit", "connection", "service unavailable", "bad_response_status_code"])
            guard retry && attempt < maxAttempts else {
                let redacted = message.replacingOccurrences(of: key, with: "••••")
                throw LLMError(String(redacted.prefix(300)), status: status)
            }
            try await wait(.milliseconds(1500 << (attempt - 1)))
            attempt += 1
        }
    }

    private static func errorText(_ data: Data, status: Int) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let inner = json["error"] as? [String: Any]
            for value in [inner?["message"], json["message"], json["msg"], json["detail"], json["error"]] {
                if let text = value as? String, !text.isEmpty { return text }
            }
            if let details = json["detail"] as? [[String: Any]] {
                let text = details.compactMap { $0["msg"] as? String }.joined(separator: "；")
                if !text.isEmpty { return text }
            }
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "模型请求失败（HTTP \(status)）" : text
    }

    func completion(_ messages: [LLMMessage], timeout: TimeInterval = 420,
                    maxAttempts: Int = 3, temperature: Double? = 0.7) async throws -> String {
        let payload = LLMRequest(model: provider.model, messages: messages, temperature: temperature)
        let data = try await request(payload, timeout: timeout, maxAttempts: maxAttempts)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let choice = choices.first, let message = choice["message"] as? [String: Any] else {
            throw LLMError("模型返回了无法解析的数据")
        }
        // 兼容未提供结束原因的接口。明确中断的回答不能作为完整草稿或问答保存。
        switch choice["finish_reason"] as? String {
        case "length", "max_tokens":
            throw LLMError("模型输出达到长度上限，内容不完整。请缩短输出要求或更换模型后重试。")
        case "content_filter":
            throw LLMError("模型服务过滤了部分内容，未能生成完整回答。")
        default:
            break
        }
        let content = message["content"]
        let parts = (content as? [Any])?.compactMap { part in
            (part as? String) ?? ((part as? [String: Any])?["text"] as? String)
        }
        let text = ((content as? String) ?? parts?.joined() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw LLMError("模型返回内容为空") }
        return text
    }
}

private extension String {
    func contains(any terms: [String]) -> Bool { terms.contains { contains($0) } }
}
