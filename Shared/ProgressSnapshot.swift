import Foundation

/// 仅向扩展提供进度。标题、地址、错误详情和用户凭据留在主应用。
struct ProgressSnapshot: Codable, Equatable, Sendable {
    static let kind = "BiliNoteProgress"

    var stage: String
    var percent: Int
    var isActive: Bool
    var date: Date

    static var fileURL: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "BiliNoteAppGroup") as? String,
              group.hasPrefix("group.") else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appending(path: "latest-progress.json")
    }

    static func read() -> Self? {
        fileURL.flatMap { read(from: $0) }
    }

    static func read(from url: URL) -> Self? {
        guard let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              (0...100).contains(value.percent), !value.stage.isEmpty else { return nil }
        return value
    }
}
