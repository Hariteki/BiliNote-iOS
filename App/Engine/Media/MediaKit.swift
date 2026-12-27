import AVFoundation
import Foundation

enum MediaKitError: LocalizedError {
    case noAudioTrack
    case noVideoTrack
    case invalidDuration
    case cannotExport
    case noFrames
    case screenshotFailed
    case imageEncodingFailed

    var errorDescription: String? {
        switch self {
        case .noAudioTrack: "该视频没有音轨"
        case .noVideoTrack: "未找到可用的视频画面"
        case .invalidDuration: "无法读取视频时长"
        case .cannotExport: "无法导出媒体文件"
        case .noFrames: "视频抽帧失败（未取到有效画面）"
        case .screenshotFailed: "无法截取该时间点的画面"
        case .imageEncodingFailed: "图片生成失败"
        }
    }
}

enum MediaKit {
    /// 仅导出第一条音轨。无音轨与文件损坏分开处理，前者可以继续走画面识别。
    static func extractAudio(from video: URL, to output: URL) async throws {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: video)
        guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
            throw MediaKitError.noAudioTrack
        }
        let range = try await source.load(.timeRange)
        guard range.duration.isNumeric, range.duration > .zero else { throw MediaKitError.noAudioTrack }
        let audio = AVMutableComposition()
        guard let track = audio.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw MediaKitError.cannotExport
        }
        try track.insertTimeRange(range, of: source, at: .zero)

        // 兼容 M4A 的音轨尽量保留原始编码，其它格式交给系统转为 AAC。
        let passthrough = AVAssetExportSession(asset: audio, presetName: AVAssetExportPresetPassthrough)
        let session = await passthrough?.compatibleFileTypes.contains(.m4a) == true
            ? passthrough : AVAssetExportSession(asset: audio, presetName: AVAssetExportPresetAppleM4A)
        try await export(session, to: output, as: .m4a)
    }

    /// 每个 durl 分段都是独立的 MP4 容器，需要重建连续时间轴，直接追加字节会丢后续分段。
    static func mergeVideos(_ parts: [URL], to output: URL) async throws {
        guard !parts.isEmpty else { throw MediaKitError.noVideoTrack }
        let composition = AVMutableComposition()
        var cursor = CMTime.zero
        for url in parts {
            try Task.checkCancellation()
            let part = AVURLAsset(url: url)
            guard let video = try await part.loadTracks(withMediaType: .video).first else {
                throw MediaKitError.noVideoTrack
            }
            let duration = try await part.load(.duration)
            guard duration.isNumeric, duration > .zero else { throw MediaKitError.invalidDuration }
            let range = CMTimeRange(start: .zero, duration: duration)
            try await composition.insertTimeRange(range, of: part, at: cursor)
            if cursor == .zero {
                let transform = try await video.load(.preferredTransform)
                composition.tracks(withMediaType: .video).first?.preferredTransform = transform
            }
            cursor = cursor + duration
        }
        let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        try await export(session, to: output, as: .mp4)
    }

    /// 只在导出成功后替换目标，确保中断时不会把半成品误认成可恢复的阶段产物。
    private static func export(_ session: AVAssetExportSession?, to output: URL, as type: AVFileType) async throws {
        guard let session else { throw MediaKitError.cannotExport }
        let fm = FileManager.default
        let directory = output.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(type == .m4a ? "m4a" : "mp4")
        defer { if fm.fileExists(atPath: temporary.path) { try? fm.removeItem(at: temporary) } }
        try Task.checkCancellation()
        try await session.export(to: temporary, as: type)
        try Task.checkCancellation()
        if fm.fileExists(atPath: output.path) {
            _ = try fm.replaceItemAt(output, withItemAt: temporary)
        } else {
            try fm.moveItem(at: temporary, to: output)
        }
    }
}
