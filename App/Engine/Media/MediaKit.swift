import AVFoundation
import Foundation

enum MediaKitError: LocalizedError {
    case noAudioTrack
    case noVideoTrack
    case invalidDuration
    case cannotExport
    case exportFailed(Error?)
    case noFrames
    case screenshotFailed
    case imageEncodingFailed

    var errorDescription: String? {
        switch self {
        case .noAudioTrack: "该视频没有音轨"
        case .noVideoTrack: "未找到可用的视频画面"
        case .invalidDuration: "无法读取视频时长"
        case .cannotExport: "无法导出媒体文件"
        case .exportFailed(let underlying):
            if let underlying { "无法导出媒体文件：\(underlying.localizedDescription)" }
            else { "无法导出媒体文件" }
        case .noFrames: "视频抽帧失败（未取到有效画面）"
        case .screenshotFailed: "无法截取该时间点的画面"
        case .imageEncodingFailed: "图片生成失败"
        }
    }
}

enum MediaKit {
    /// 仅导出第一条音轨。无音轨与文件损坏分开处理，前者可以继续走画面识别。
    static func extractAudio(from video: URL, to output: URL,
                             progress: (@Sendable (Double) -> Void)? = nil) async throws {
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

        // 兼容 M4A 的音轨优先直通封装（无损、快）；直通不成或非 AAC 编码时解 PCM 转 AAC。
        let formats = try await source.load(.formatDescriptions)
        let isAAC = formats.first.map { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC } ?? false
        if isAAC {
            do {
                try await staged(output, as: .m4a) { temporary in
                    try await MediaTranscoder.copyCompressed(asset: audio, video: nil, audio: track,
                                                             to: temporary, as: .m4a, progress: progress)
                }
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // 直通失败（结构不兼容等）不致命，落到重编码分支
            }
        }
        try await staged(output, as: .m4a) { temporary in
            try await MediaTranscoder.transcodeToAAC(asset: audio, audio: track, to: temporary, progress: progress)
        }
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
        guard let videoTrack = composition.tracks(withMediaType: .video).first else {
            throw MediaKitError.noVideoTrack
        }
        let audioTrack = composition.tracks(withMediaType: .audio).first
        try await staged(output, as: .mp4) { temporary in
            try await MediaTranscoder.copyCompressed(asset: composition, video: videoTrack, audio: audioTrack,
                                                     to: temporary, as: .mp4)
        }
    }

    /// 先写同目录临时文件，全部成功后再替换目标：中断或失败都不会破坏上一次已落盘的结果。
    private static func staged(_ output: URL, as type: AVFileType, _ body: (URL) async throws -> Void) async throws {
        let fm = FileManager.default
        let directory = output.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(type == .m4a ? "m4a" : "mp4")
        defer { if fm.fileExists(atPath: temporary.path) { try? fm.removeItem(at: temporary) } }
        try Task.checkCancellation()
        try await body(temporary)
        try Task.checkCancellation()
        if fm.fileExists(atPath: output.path) {
            _ = try fm.replaceItemAt(output, withItemAt: temporary)
        } else {
            try fm.moveItem(at: temporary, to: output)
        }
    }
}
