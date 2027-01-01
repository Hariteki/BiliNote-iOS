import Foundation

// MARK: - 接口数据模型（对应 BiliApi.java 里 JSONObject.optXxx 手取的那些字段）
// 解码统一走 .convertFromSnakeCase：baseUrl/base_url、backupUrl/backup_url 这类双写法会自动归一。

struct ApiEnvelope<T: Decodable>: Decodable {
    let code: Int
    let message: String?
    let data: T?

    private enum CodingKeys: CodingKey { case code, message, data }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(Int.self, forKey: .code)
        message = try c.decodeIfPresent(String.self, forKey: .message)
        // 失败时 data 可能是空数组，保留服务端的原始错误。游客 nav 的 -101 仍包含 wbi_img。
        if code == 0 {
            data = try c.decodeIfPresent(T.self, forKey: .data)
        } else {
            data = try? c.decode(T.self, forKey: .data)
        }
    }

    func requireData(_ action: String) throws -> T {
        guard code == 0, let data else {
            let detail = message.flatMap { $0.isEmpty || $0 == "0" ? nil : $0 }
            throw BiliError.api(code: code, message: "\(action)失败：" + (detail ?? "未收到有效数据"))
        }
        return data
    }
}

enum BiliJSON {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw BiliError.decode(String(describing: error))
        }
    }
}

// nav
struct NavData: Decodable {
    let isLogin: Bool?
    let uname: String?
    let mid: Int?
    let wbiImg: WbiImg?
}
struct WbiImg: Decodable {
    let imgUrl: String?
    let subUrl: String?
}

// view
struct ViewData: Decodable {
    let bvid: String?
    let aid: Int?
    let cid: Int?
    let title: String?
    let desc: String?
    let owner: ViewOwner?
    let pic: String?
    let duration: Int?
    let tname: String?
    let pages: [ViewPage]?
}
struct ViewOwner: Decodable { let name: String? }
struct ViewPage: Decodable {
    let cid: Int?
    let duration: Int?
}

struct VideoDetails: Codable, Sendable {
    let info: VideoInfo
    let transcript: Transcript?
    /// 旧断点会把字幕请求失败也记作无字幕，解码旧文件时此字段为 nil。
    var subtitleChecked: Bool? = true
}

/// fetchInfo 的返回值（对应安卓 result.info 那块）
struct VideoInfo: Codable, Sendable {
    var bvid: String
    var aid: Int
    var cid: Int
    var title: String
    var desc: String
    var owner: String
    var cover: String
    var duration: Int
    var tname: String
    var webpageUrl: String
}

// player/wbi/v2 字幕
struct PlayerV2Data: Decodable {
    let subtitle: SubtitleWrap?
}
struct SubtitleWrap: Decodable {
    let subtitles: [SubtitleItem]?
}
struct SubtitleItem: Decodable {
    let lan: String?
    let aiType: Int?
    let subtitleUrl: String?
}
struct SubtitleBody: Decodable {
    let body: [SubtitleLine]?
}
struct SubtitleLine: Decodable {
    let from: Double?
    let to: Double?
    let content: String?
}

/// 转写结果（B 站字幕路径产出的 shape；S3 本地转写复用同一结构）
struct Transcript: Codable, Sendable {
    struct Segment: Codable, Sendable {
        var start: Double
        var end: Double
        var text: String
    }
    struct Raw: Codable, Sendable {
        var source: String
        var lan: String
        var aiType: Int
    }
    var language: String
    var fullText: String
    var segments: [Segment]
    var raw: Raw
}

// playurl
struct PlayurlData: Decodable {
    let dash: Dash?
    let durl: [Durl]?
}
struct Dash: Decodable {
    let video: [DashStream]?
    let audio: [DashStream]?
}
struct DashStream: Decodable {
    let id: Int?
    let baseUrl: String?
    let backupUrl: [String]?
    let bandwidth: Int64?
    let codecs: String?
}
struct Durl: Decodable {
    let url: String?
    let size: Int64?
    let length: Int64?
    let order: Int?
    let backupUrl: [String]?
}

// 收藏夹
struct FavFoldersData: Decodable {
    let list: [FolderItem]?
    struct FolderItem: Decodable {
        let id: Int64
        let fid: Int64?
        let title: String?
        let mediaCount: Int?
        let cover: String?
        let intro: String?
        let attr: Int?
    }
}
struct FavFolder: Codable, Hashable, Sendable {
    var id: Int64
    var fid: Int64
    var title: String
    var mediaCount: Int
    var cover: String
    var intro: String
    var isDefault: Bool
}
struct FavListData: Decodable {
    let medias: [FavMedia]?
    let hasMore: Bool?
}
struct FavMedia: Decodable {
    let bvid: String?
    let bvId: String?      // 有的接口返回 bv_id
    let title: String?
    let cover: String?
    let duration: Int?
    let id: Int64?
    let upper: FavUpper?
    let attr: Int?
}
struct FavUpper: Decodable { let name: String? }

struct FavVideo: Codable, Sendable {
    var bvid: String
    var title: String
    var cover: String
    var duration: Int
    var aid: Int64
    var upper: String
}

struct FavFoldersResult: Sendable {
    var loggedIn = false
    var uname = ""
    var mid: Int64 = 0
    var folders: [FavFolder] = []
    var error: String?
}

struct FavVideosResult: Sendable {
    var videos: [FavVideo] = []
    var hasMore = false
    var error: String?
}

// 登录状态
struct LoginState: Sendable {
    var loggedIn = false
    var uname = ""
    var mid: Int64 = 0
    var error: String?
}

// 扫码登录
struct QrGenData: Decodable {
    let url: String?
    let qrcodeKey: String?
}
struct QrPollData: Decodable {
    let code: Int?
    let message: String?
    let url: String?
}

enum QrPollState: Sendable, Equatable {
    case notScanned        // 86101 还没扫
    case scanned           // 86090 扫了等确认
    case success
    case expired           // 86038 二维码过期
    case failed(message: String)
}
