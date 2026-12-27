import AVFoundation
import CoreMedia
import Foundation

/// 采样级媒体搬运（AVAssetReader → AVAssetWriter），替代 AVAssetExportSession。
///
/// 背景：iOS 27.3 模拟器 runtime 上 `AVAssetExportPresetAppleM4A` 导出稳定失败
/// （`FigExport ... err=-12785`），而 Passthrough 预设正常；MediaKit.extractAudio 的
/// 回落路径与 ASRAudio.chunks 都踩了这个坑。这里两条路都不依赖导出会话：
/// - `copyCompressed`：压缩样本直通，只换容器（视频拼接、AAC 音轨抽 m4a）
/// - `transcodeToAAC`：解成 16 kHz 单声道 PCM 再编码 AAC（语音转写场景够用、分片小）
/// 全程结构化并发（iOS 26+ 的 outputProvider / inputReceiver 异步接口），跨 runtime 行为一致。
enum MediaTranscoder {

    private struct Feeder {
        let provider: AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>
        let receiver: AVAssetWriterInput.SampleBufferReceiver
    }

    // MARK: 压缩样本直通

    static func copyCompressed(asset: AVAsset, video: AVAssetTrack?, audio: AVAssetTrack?,
                               to output: URL, as type: AVFileType) async throws {
        guard video != nil || audio != nil else { throw MediaKitError.noVideoTrack }
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: type)
        var feeders: [Feeder] = []

        if let video {
            feeders.append(try await makeFeeder(reader: reader, writer: writer, track: video, mediaType: .video))
        }
        if let audio {
            feeders.append(try await makeFeeder(reader: reader, writer: writer, track: audio, mediaType: .audio))
        }

        try Task.checkCancellation()
        guard writer.startWriting() else { throw MediaKitError.exportFailed(writer.error) }
        writer.startSession(atSourceTime: .zero)
        guard reader.startReading() else {
            writer.cancelWriting()
            throw MediaKitError.exportFailed(reader.error)
        }
        defer {
            reader.cancelReading()
            if writer.status == .writing { writer.cancelWriting() }
        }

        // 交错拉取：每次视频、音频各取一个样本，避免写入端一侧缓冲堆积。
        var done = [Bool](repeating: false, count: feeders.count)
        while done.contains(false) {
            try Task.checkCancellation()
            for i in feeders.indices where !done[i] {
                if let sample = try await feeders[i].provider.next() {
                    try await feeders[i].receiver.append(sample)
                } else {
                    feeders[i].receiver.finish()
                    done[i] = true
                }
            }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw MediaKitError.exportFailed(writer.error) }
    }

    private static func makeFeeder(reader: AVAssetReader, writer: AVAssetWriter,
                                   track: AVAssetTrack, mediaType: AVMediaType) async throws -> Feeder {
        let formats = try await loadFormats(track)
        guard let format = formats.first else { throw MediaKitError.cannotExport }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw MediaKitError.cannotExport }
        // 直通模式（outputSettings nil）写 mp4/m4a 必须提供格式提示，否则容器不认
        let input = AVAssetWriterInput(mediaType: mediaType, outputSettings: nil, sourceFormatHint: format)
        guard writer.canAdd(input) else { throw MediaKitError.cannotExport }
        return Feeder(provider: reader.outputProvider(for: output), receiver: writer.inputReceiver(for: input))
    }

    // MARK: PCM → AAC

    /// 解成 16 kHz 单声道 PCM，再由 AVAssetWriter 编码为 AAC（m4a）
    static func transcodeToAAC(asset: AVAsset, audio: AVAssetTrack, timeRange: CMTimeRange? = nil,
                               to output: URL) async throws {
        let reader = try AVAssetReader(asset: asset)
        if let timeRange { reader.timeRange = timeRange }
        let trackOutput = AVAssetReaderTrackOutput(track: audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        trackOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(trackOutput) else { throw MediaKitError.cannotExport }

        let writer = try AVAssetWriter(outputURL: output, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ])
        guard writer.canAdd(input) else { throw MediaKitError.cannotExport }
        let provider = reader.outputProvider(for: trackOutput)
        let receiver = writer.inputReceiver(for: input)

        try Task.checkCancellation()
        guard writer.startWriting() else { throw MediaKitError.exportFailed(writer.error) }
        writer.startSession(atSourceTime: .zero)
        guard reader.startReading() else {
            writer.cancelWriting()
            throw MediaKitError.exportFailed(reader.error)
        }
        defer {
            reader.cancelReading()
            if writer.status == .writing { writer.cancelWriting() }
        }

        while let sample = try await provider.next() {
            try Task.checkCancellation()
            try await receiver.append(sample)
        }
        receiver.finish()
        await writer.finishWriting()
        guard writer.status == .completed else { throw MediaKitError.exportFailed(writer.error) }
    }

    // MARK: 工具

    /// 组合轨道（AVCompositionTrack）的 formatDescriptions 走异步加载偶有不可用，
    /// 失败时退回空数组由调用方按 cannotExport 处理。
    private static func loadFormats(_ track: AVAssetTrack) async throws -> [CMFormatDescription] {
        do {
            return try await track.load(.formatDescriptions)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw MediaKitError.exportFailed(error)
        }
    }
}
