import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// 一次登录对应一个临时会话。密码、短信与人机验证由官方网页处理。
actor BiliLoginService {
    struct Code: Sendable {
        let key: String
        let image: CGImage
    }

    private static let endpoint = "https://passport.bilibili.com/x/passport-login/web/qrcode/"
    private let session: URLSession
    private let cookies: CookieStore

    init(cookies: CookieStore = .shared) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        self.cookies = cookies
    }

    deinit { session.invalidateAndCancel() }

    private func request<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        guard let url = URL(string: Self.endpoint + path) else { throw BiliError.badInput("无效的登录链接") }
        var request = URLRequest(url: url)
        request.allHTTPHeaderFields = BiliApi.headers()
        let (bytes, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw BiliError.network("暂时无法连接登录服务，请稍后重试")
        }
        return try BiliJSON.decode(ApiEnvelope<T>.self, from: bytes).requireData("扫码登录")
    }

    func generate() async throws -> Code {
        let result = try await request("generate", as: QrGenData.self)
        guard let url = result.url, let key = result.qrcodeKey, !key.isEmpty,
              let target = URL(string: url), target.scheme == "https",
              target.host?.hasSuffix(".bilibili.com") == true else {
            throw BiliError.decode("未收到有效的二维码")
        }
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(url.utf8)
        generator.correctionLevel = "M"
        guard let output = generator.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else {
            throw BiliError.decode("无法绘制二维码")
        }
        return Code(key: key, image: image)
    }

    static func state(_ result: QrPollData) -> QrPollState {
        switch result.code {
        case 86101: .notScanned
        case 86090: .scanned
        case 86038: .expired
        case 0: .success
        default: .failed(message: result.message ?? "扫码登录失败")
        }
    }

    func poll(_ key: String) async throws -> QrPollState {
        let data = try await request("poll?qrcode_key=" + FormEncode.javaEncode(key), as: QrPollData.self)
        let state = Self.state(data)
        if state == .success {
            let values = session.configuration.httpCookieStorage?.cookies ?? []
            try await cookies.merge(httpCookies: values, login: true)
        }
        return state
    }
}
