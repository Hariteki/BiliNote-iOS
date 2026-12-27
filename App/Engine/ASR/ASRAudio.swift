import AVFoundation
import Foundation

struct ASRError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension Transcript {
    static func recognized(_ segments: [Segment], language: String?, source: String) -> Transcript {
        let code = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lan = code.isEmpty ? "zh" : code
        let separator = source == "local-sensevoice" ? "\n" : " "
        return Transcript(language: lan, fullText: segments.map(\.text).joined(separator: separator),
                          segments: segments, raw: .init(source: source, lan: lan, aiType: 1))
    }
}

struct ASRAudio {
    let asset: AVURLAsset
    let track: AVAssetTrack
    let duration: Double
    let bytes: Int

    init(_ file: URL) async throws {
        try Task.checkCancellation()
        guard file.isFileURL, let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
            throw ASRError("音频文件不存在或为空")
        }
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw MediaKitError.noAudioTrack
        }
        let duration = try await track.load(.timeRange).duration.seconds
        guard duration.isFinite && duration > 0 else { throw MediaKitError.invalidDuration }
        self.asset = asset
        self.track = track
        self.duration = duration
        bytes = size
    }

    /// 系统解码和重采样。缓冲区仅保留当前一批单声道 PCM，不随视频时长增加。
    func readPCM(consume: (UnsafeBufferPointer<Float>) throws -> Void) async throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ASRError("无法解码音轨") }
        let provider = reader.outputProvider(for: output)
        try reader.start()
        defer { reader.cancelReading() }
        while let sample = try await provider.next() {
            try Task.checkCancellation()
            guard case .dataBuffer(let buffer) = sample.content else { continue }
            let size = buffer.count
            guard size > 0, size.isMultiple(of: MemoryLayout<Float>.stride) else {
                throw ASRError("音频采样数据无效")
            }
            try withUnsafeTemporaryAllocation(of: Float.self, capacity: size / MemoryLayout<Float>.stride) { pcm in
                guard buffer.copyBytes(to: pcm) == size else {
                    throw ASRError("音频采样读取失败")
                }
                try consume(UnsafeBufferPointer(pcm))
            }
        }
    }
}
