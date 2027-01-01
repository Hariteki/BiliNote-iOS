import AVFoundation
import ImageIO
import Synchronization
import XCTest
@testable import BiliNote

@MainActor
final class MediaKitTests: XCTestCase {
    func testSamplingBoundsAndLongVideo() throws {
        XCTAssertEqual(try MediaKit.samplingTimes(duration: 0.2, intervalSec: 0), [0])
        XCTAssertEqual(try MediaKit.samplingTimes(duration: 3.1, intervalSec: 1), [0, 1, 2, 3])
        XCTAssertEqual(try MediaKit.samplingTimes(duration: 180, intervalSec: 99), [0, 60, 120])
        let samples = try MediaKit.samplingTimes(duration: 3_600, intervalSec: 6)
        XCTAssertEqual(samples, Array(stride(from: 0, to: 3_600, by: 23)))
        XCTAssertThrowsError(try MediaKit.samplingTimes(duration: 0, intervalSec: 6))
        XCTAssertThrowsError(try MediaKit.samplingTimes(duration: .infinity, intervalSec: 6))
    }

    func testDuplicateFramesIgnoreSubtitlesAndKeepGridOrder() async throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        // 第二帧只换了底部字幕，第五帧回到首帧。去重后剩四张不同画面。
        let video = dir.appendingPathComponent("silent.mp4")
        try await makeVideo(video, levels: [40, 40, 90, 140, 40, 200])
        let grids = try await MediaKit.extractFrames(from: video, into: dir, intervalSec: 1)
        XCTAssertEqual(grids.count, 1)
        let image = try decode(Data(contentsOf: XCTUnwrap(grids.first)))
        XCTAssertEqual(image.width, 1920)
        XCTAssertEqual(image.height, 1080)
        for (index, expected) in [40, 90, 140, 200].enumerated() {
            let level = try brightness(image, x: index % 2 * 960 + 480, y: index / 2 * 540 + 270)
            XCTAssertEqual(level, expected, accuracy: 16)
        }

        let shot = try decode(await MediaKit.extractScreenshot(from: video, at: 2.25))
        XCTAssertEqual(shot.width, 160)
        XCTAssertEqual(shot.height, 96)
        XCTAssertEqual(try brightness(shot, x: 80, y: 48), 90, accuracy: 16)

        let output = dir.appendingPathComponent("missing.m4a")
        do {
            try await MediaKit.extractAudio(from: video, to: output)
            XCTFail("无声片不应生成音频文件")
        } catch MediaKitError.noAudioTrack {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testMergeKeepsBothPartsAndExtractsAudio() async throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("clip.mp4")
        try await makeVideo(source, levels: [40, 120])
        let clip = try await addingAudio(to: source, in: dir)
        let merged = dir.appendingPathComponent("merged.mp4")
        try await MediaKit.mergeVideos([clip, clip], to: merged)
        let duration = try await AVURLAsset(url: merged).load(.duration)
        XCTAssertEqual(duration.seconds, 4, accuracy: 0.15)
        let last = try decode(await MediaKit.extractScreenshot(from: merged, at: 3.25))
        XCTAssertEqual(try brightness(last, x: 80, y: 48), 120, accuracy: 16)

        let m4a = dir.appendingPathComponent("audio/track.m4a")
        let progress = Mutex<[Double]>([])
        try await MediaKit.extractAudio(from: merged, to: m4a) { value in
            progress.withLock { $0.append(value) }
        }
        let audio = AVURLAsset(url: m4a)
        let audioDuration = try await audio.load(.duration)
        let tracks = try await audio.loadTracks(withMediaType: .audio)
        let videos = try await audio.loadTracks(withMediaType: .video)
        XCTAssertEqual(audioDuration.seconds, 4, accuracy: 0.15)
        XCTAssertEqual(tracks.count, 1)
        XCTAssertTrue(videos.isEmpty)
        let reported = progress.withLock { $0 }
        XCTAssertFalse(reported.isEmpty, "提取音轨期间应持续回报进度")
        XCTAssertTrue(reported.allSatisfy { (0...1).contains($0) })
        XCTAssertEqual(reported.last ?? 0, 1, accuracy: 0.0001)

        // 失败分段不能破坏前一次已落盘的结果。
        let original = try Data(contentsOf: merged)
        do {
            try await MediaKit.mergeVideos([clip, m4a], to: merged)
            XCTFail("拼接时不可把纯音频当作视频")
        } catch MediaKitError.noVideoTrack {}
        XCTAssertEqual(try Data(contentsOf: merged), original)
    }

    func testMergeRetainsPortraitOrientation() async throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("portrait.mp4")
        let rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 96, ty: 0)
        try await makeVideo(source, levels: [40, 120], transform: rotation)
        let merged = dir.appendingPathComponent("merged.mp4")
        try await MediaKit.mergeVideos([source, source], to: merged)
        let shot = try decode(await MediaKit.extractScreenshot(from: merged, at: 3.25))
        XCTAssertEqual(shot.width, 96)
        XCTAssertEqual(shot.height, 160)
    }

    func testDecodeFailureDoesNotSucceedWithPartialAudio() async throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("damaged.m4a")
        let file = try AVAudioFile(forWriting: source, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000
        ])
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44_100))
        buffer.frameLength = buffer.frameCapacity
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        for i in 0..<Int(buffer.frameLength) { channel[i] = Float(sin(Double(i) * 0.25)) / 5 }
        for _ in 0..<12 { try file.write(from: buffer) }
        file.close()

        // 保留容器和前半段可解码数据，让读取器在写入部分音频后才失败。
        var bytes = try Data(contentsOf: source)
        let start = try XCTUnwrap(bytes.range(of: Data("mdat".utf8))).upperBound
        let quarter = (bytes.count - start) / 4
        bytes.resetBytes(in: (start + 2 * quarter)..<(start + 3 * quarter))
        try bytes.write(to: source)
        let input = try await ASRAudio(source)
        XCTAssertEqual(input.duration, 12, accuracy: 0.15)
        do {
            try await MediaTranscoder.transcodeToAAC(asset: input.asset, audio: input.track,
                                                     to: dir.appendingPathComponent("output.m4a"))
            XCTFail("解码失败不应把已写入的前半段当作完整音频")
        } catch MediaKitError.exportFailed(let error) {
            XCTAssertNotNil(error)
        }
    }

    func testCancellationRemovesOnlyNewPartialGrids() async throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("clip.mp4")
        try await makeVideo(source, levels: [60, 180])
        let task = Task {
            try await MediaKit.extractFrames(from: source, into: dir, intervalSec: 1, cols: 1, rows: 1) { done, total in
                XCTAssertEqual(total, 2)
                if done == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await task.value
            XCTFail("抽帧中断应抛出取消错误")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["clip.mp4"])
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func decode(_ data: Data) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func brightness(_ image: CGImage, x: Int, y: Int) throws -> Int {
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var rgb = [UInt8](repeating: 0, count: 4)
        try rgb.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return Int(rgb[0])
    }
}

/// 使用系统编码器生成离线夹具。每一秒是一个关键帧，底部 16 行交替模拟字幕。
func makeVideo(_ url: URL, levels: [UInt8], transform: CGAffineTransform = .identity) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 96,
        AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 1]
    ])
    input.transform = transform
    let attributes = CVPixelBufferCreationAttributes(
        pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA), size: .init(width: 160, height: 96)
    )
    let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
    try writer.start()
    writer.startSession(atSourceTime: .zero)
    for (index, level) in levels.enumerated() {
        var buffer = try CVMutablePixelBuffer(attributes)
        buffer.accessUnsafeMutableRawPlaneBytes { planes in
            let plane = planes[0]
            for y in 0..<96 {
                let gray: UInt8 = y < 80 ? level : (index.isMultiple(of: 2) ? 0 : 255)
                for x in 0..<160 {
                    let base = y * plane.properties.bytesPerRow + x * 4
                    plane.bytes[base] = gray
                    plane.bytes[base + 1] = gray
                    plane.bytes[base + 2] = gray
                    plane.bytes[base + 3] = 255
                }
            }
        }
        try await receiver.append(CVReadOnlyPixelBuffer(buffer), with: CMTime(value: Int64(index), timescale: 1))
    }
    writer.endSession(atSourceTime: CMTime(value: Int64(levels.count), timescale: 1))
    receiver.finish()
    await writer.finishWriting()
    if let error = writer.error { throw error }
}

private func addingAudio(to video: URL, in directory: URL) async throws -> URL {
    let m4a = directory.appendingPathComponent("test.m4a")
    let file = try AVAudioFile(forWriting: m4a, settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1
    ])
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 88_200))
    buffer.frameLength = buffer.frameCapacity
    let channel = try XCTUnwrap(buffer.floatChannelData?[0])
    channel.update(repeating: 0, count: Int(buffer.frameLength))
    try file.write(from: buffer)
    file.close()

    let composition = AVMutableComposition()
    let range = CMTimeRange(start: .zero, duration: CMTime(value: 2, timescale: 1))
    for url in [video, m4a] {
        let asset = AVURLAsset(url: url)
        let source = try await asset.load(.tracks)
        let track = try XCTUnwrap(source.first)
        let target = try XCTUnwrap(composition.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid))
        try target.insertTimeRange(range, of: track, at: .zero)
    }
    let output = directory.appendingPathComponent("clip-with-audio.mp4")
    let exporter = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
    try await exporter.export(to: output, as: .mp4)
    return output
}
