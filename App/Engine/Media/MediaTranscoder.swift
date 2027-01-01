import AVFoundation
import CoreMedia
import Foundation

/// 采样级媒体搬运（AVAssetReader → AVAssetWriter），替代 AVAssetExportSession。
///
/// 背景：iOS 27.3 模拟器 runtime 上 `AVAssetExportPresetAppleM4A` 导出稳定失败
/// （`FigExport ... err=-12785`），而 Passthrough 预设正常；MediaKit.extractAudio 的
/// 回落路径与 ASRAudio 都踩了这个坑。这里两条路都不依赖导出会话：
/// - `copyCompressed`：压缩样本直通，只换容器（视频拼接、AAC 音轨抽 m4a）
/// - `transcodeToAAC`：解成 16 kHz 单声道 PCM 再编码 AAC（语音转写场景够用、分片小）
///
/// 实现采用经典的 `requestMediaDataWhenReady` + `copyNextSampleBuffer` 拉取循环：
/// 逐样本 async provider 在真机上约 1.9 ms/样本（23 分钟音轨要 65 秒以上，期间进度
/// 停滞还会被系统判定为无进展而终止后台任务）；同步拉取约 1–2 秒完成，并能持续回报进度。
enum MediaTranscoder {

    // MARK: 压缩样本直通

    static func copyCompressed(asset: AVAsset, video: AVAssetTrack?, audio: AVAssetTrack?,
                               to output: URL, as type: AVFileType,
                               progress: (@Sendable (Double) -> Void)? = nil) async throws {
        guard video != nil || audio != nil else { throw MediaKitError.noVideoTrack }
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: type)
        var pairs: [(AVAssetReaderTrackOutput, AVAssetWriterInput)] = []

        if let video {
            pairs.append(try await makePair(reader: reader, writer: writer, track: video, mediaType: .video))
        }
        if let audio {
            pairs.append(try await makePair(reader: reader, writer: writer, track: audio, mediaType: .audio))
        }

        try Task.checkCancellation()
        let duration = try await asset.load(.duration).seconds
        let job = Transfer(reader: reader, writer: writer, pairs: pairs, duration: duration, progress: progress)
        try await job.run()
    }

    private static func makePair(reader: AVAssetReader, writer: AVAssetWriter,
                                 track: AVAssetTrack, mediaType: AVMediaType) async throws -> (AVAssetReaderTrackOutput, AVAssetWriterInput) {
        let formats = try await loadFormats(track)
        guard let format = formats.first else { throw MediaKitError.cannotExport }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw MediaKitError.cannotExport }
        // 直通模式（outputSettings nil）写 mp4/m4a 必须提供格式提示，否则容器不认
        let input = AVAssetWriterInput(mediaType: mediaType, outputSettings: nil, sourceFormatHint: format)
        if mediaType == .video { input.transform = try await track.load(.preferredTransform) }
        guard writer.canAdd(input) else { throw MediaKitError.cannotExport }
        reader.add(output)
        writer.add(input)
        return (output, input)
    }

    // MARK: PCM → AAC

    /// 解成 16 kHz 单声道 PCM，再由 AVAssetWriter 编码为 AAC（m4a）
    static func transcodeToAAC(asset: AVAsset, audio: AVAssetTrack, timeRange: CMTimeRange? = nil,
                               to output: URL, progress: (@Sendable (Double) -> Void)? = nil) async throws {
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
        reader.add(trackOutput)
        writer.add(input)

        let full = try await asset.load(.duration)
        let range = timeRange ?? CMTimeRange(start: .zero, duration: full)
        let job = Transfer(reader: reader, writer: writer, pairs: [(trackOutput, input)],
                           start: range.start.seconds, duration: range.duration.seconds, progress: progress)
        try await job.run()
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

    private final class Transfer: @unchecked Sendable {
        private let reader: AVAssetReader
        private let writer: AVAssetWriter
        private let pairs: [(AVAssetReaderTrackOutput, AVAssetWriterInput)]
        private let start: Double
        private let duration: Double
        private let progress: (@Sendable (Double) -> Void)?
        private let queue = DispatchQueue(label: "com.hariteki.bilinote.media.transcoder", qos: .userInitiated)
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Error>?
        private var result: Result<Void, Error>?
        private var cancelled = false
        private var remaining = 0
        private var reported = -1.0

        init(reader: AVAssetReader, writer: AVAssetWriter,
             pairs: [(AVAssetReaderTrackOutput, AVAssetWriterInput)],
             start: Double = 0, duration: Double,
             progress: (@Sendable (Double) -> Void)?) {
            self.reader = reader
            self.writer = writer
            self.pairs = pairs
            self.start = start.isFinite ? start : 0
            self.duration = duration.isFinite && duration > 0 ? duration : 0
            self.progress = progress
        }

        func run() async throws {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    lock.lock()
                    if let result {
                        lock.unlock()
                        continuation.resume(with: result)
                    } else {
                        self.continuation = continuation
                        lock.unlock()
                        queue.async { [self] in startOnQueue() }
                    }
                }
            } onCancel: {
                queue.async { [self] in cancelOnQueue() }
            }
        }

        private func finish(_ result: Result<Void, Error>) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            if continuation == nil, self.result == nil { self.result = result }
            lock.unlock()
            continuation?.resume(with: result)
        }

        private func isCancelled() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        private func startOnQueue() {
            if isCancelled() {
                finish(.failure(CancellationError()))
                return
            }
            guard writer.startWriting() else {
                finish(.failure(MediaKitError.exportFailed(writer.error)))
                return
            }
            writer.startSession(atSourceTime: .zero)
            guard reader.startReading() else {
                writer.cancelWriting()
                finish(.failure(MediaKitError.exportFailed(reader.error)))
                return
            }
            remaining = pairs.count
            for (index, pair) in pairs.enumerated() {
                let (output, input) = pair
                let reports = index == 0
                input.requestMediaDataWhenReady(on: queue) { [self] in
                    while input.isReadyForMoreMediaData {
                        if isCancelled() {
                            abort()
                            return
                        }
                        if let sample = output.copyNextSampleBuffer() {
                            if !input.append(sample) {
                                abort()
                                return
                            }
                            if reports { report(sample) }
                        } else {
                            // 读失败也会返回 nil。只有其它轨道仍在读取时，才允许 reader 保持 reading。
                            let status = reader.status
                            guard status == .completed || (status == .reading && remaining > 1) else {
                                abort()
                                return
                            }
                            input.markAsFinished()
                            remaining -= 1
                            if remaining == 0 { complete() }
                            return
                        }
                    }
                }
            }
        }

        private func report(_ sample: CMSampleBuffer) {
            guard let progress, duration > 0 else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard pts.isFinite else { return }
            let fraction = min(max((pts - start) / duration, 0), 1)
            guard fraction - reported >= 0.005 || fraction == 1 else { return }
            reported = fraction
            progress(fraction)
        }

        private func abort() {
            finish(.failure(MediaKitError.exportFailed(writer.error ?? reader.error)))
            // 不在 requestMediaDataWhenReady 回调里同步阻塞取消，等回调返回后再释放资源。
            queue.async { [self] in
                if reader.status == .reading { reader.cancelReading() }
                if writer.status == .writing { writer.cancelWriting() }
            }
        }

        private func complete() {
            writer.finishWriting { [self] in
                switch writer.status {
                case .completed:
                    progress?(1)
                    finish(.success(()))
                case .cancelled:
                    finish(.failure(CancellationError()))
                default:
                    finish(.failure(MediaKitError.exportFailed(writer.error)))
                }
            }
        }

        private func cancelOnQueue() {
            lock.lock()
            cancelled = true
            lock.unlock()
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
            finish(.failure(CancellationError()))
        }
    }
}
