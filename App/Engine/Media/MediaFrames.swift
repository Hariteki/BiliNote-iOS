import AVFoundation
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension MediaKit {
    /// 沿用安卓每次最多请求 160 帧的规则，长片按整秒加大间距。
    static func samplingTimes(duration: Double, intervalSec: Int) throws -> [Int] {
        guard duration.isFinite, duration > 0, duration < Double(Int.max) else {
            throw MediaKitError.invalidDuration
        }
        let step = max(min(60, max(1, intervalSec)), Int(ceil(duration / 160)))
        return Array(stride(from: 0, to: Int(ceil(duration)), by: step).prefix(160))
    }

    /// 逐张落盘，每次只保留当前画布和已接受画面的指纹。进度按采样次数计，包含重复帧。
    static func extractFrames(
        from video: URL, into directory: URL, intervalSec: Int = 6, cols: Int = 2, rows: Int = 2,
        visionOnly: Bool = false,
        progress: (@Sendable (_ completed: Int, _ total: Int) -> Void)? = nil
    ) async throws -> [URL] {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: video)
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw MediaKitError.noVideoTrack }
        let times = try samplingTimes(duration: await asset.load(.duration).seconds, intervalSec: intervalSec)
        let grid = try FrameGrid(cols: cols, rows: rows)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = grid.cellSize
        // 允许系统优先解码邻近关键帧，避免在每个采样点从上一组关键帧逐帧解码。
        let tolerance = CMTime(seconds: min(2, Double(times.dropFirst().first ?? 1) / 2), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let batch = UUID().uuidString
        var images = [URL]()
        var signatures = [(top: [UInt8], bottom: [UInt8])]()
        func flushGrid() throws {
            let url = directory.appendingPathComponent("\(batch)-\(images.count).jpg")
            try grid.jpeg().write(to: url, options: .atomic)
            images.append(url)
            grid.clear()
        }
        do {
            for (index, second) in times.enumerated() {
                try Task.checkCancellation()
                defer { progress?(index + 1, times.count) }
                let time = CMTime(value: Int64(second), timescale: 1)
                // 单帧解码失败不影响其余网格。取消请求要和解码失败区分开。
                let result = try? await generator.image(at: time)
                try Task.checkCancellation()
                guard let result else { continue }
                try autoreleasepool {
                    let image = result.image
                    let split = max(1, image.height * 4 / 5)
                    let top = try frameSignature(image, y: 0, height: split)
                    // 无字幕和语音时，底部烧录文字可能是唯一的信息来源。单独比较，避免被静态背景稀释。
                    let bottom = visionOnly && split < image.height
                        ? try frameSignature(image, y: split, height: image.height - split) : []
                    if signatures.contains(where: {
                        isDuplicate($0.top, top) && isDuplicate($0.bottom, bottom)
                    }) { return }
                    signatures.append((top, bottom))
                    let actual = result.actualTime.isNumeric ? Int(result.actualTime.seconds) : second
                    grid.place(result.image, at: max(0, actual))
                    if grid.full { try flushGrid() }
                }
            }
            if grid.count > 0 { try flushGrid() }
            try Task.checkCancellation()
            guard !images.isEmpty else { throw MediaKitError.noFrames }
            return images
        } catch {
            for url in images { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    /// 原片截图按时间点精确定位，限制输出宽度到 1280 像素。
    static func extractScreenshot(from video: URL, at seconds: Double) async throws -> Data {
        try Task.checkCancellation()
        guard seconds.isFinite else { throw MediaKitError.screenshotFailed }
        let asset = AVURLAsset(url: video)
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw MediaKitError.noVideoTrack }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 0)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        let result = try? await generator.image(at: time)
        try Task.checkCancellation()
        guard let result else { throw MediaKitError.screenshotFailed }
        return try jpeg(result.image, quality: 0.82)
    }

    /// 取指定区域的 16×16 亮度指纹。
    private static func frameSignature(_ image: CGImage, y: Int, height: Int) throws -> [UInt8] {
        let crop = CGRect(x: 0, y: y, width: image.width, height: height)
        guard let top = image.cropping(to: crop),
              let context = makeCanvas(width: 16, height: 16), let pixels = context.data else {
            throw MediaKitError.imageEncodingFailed
        }
        context.interpolationQuality = .high
        context.draw(top, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        return withExtendedLifetime(context) {
            let bytes = pixels.assumingMemoryBound(to: UInt8.self)
            var gray = [UInt8]()
            gray.reserveCapacity(256)
            for i in stride(from: 0, to: 1024, by: 4) {
                let luma = 299 * Int(bytes[i]) + 587 * Int(bytes[i + 1]) + 114 * Int(bytes[i + 2])
                gray.append(UInt8(luma / 1000))
            }
            return gray
        }
    }

    private static func isDuplicate(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
        var sum = 0
        for i in lhs.indices {
            sum += abs(Int(lhs[i]) - Int(rhs[i]))
            if sum >= 10 * lhs.count { return false }
        }
        return true
    }

    fileprivate static func makeCanvas(width: Int, height: Int) -> CGContext? {
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)
    }

    fileprivate static func jpeg(_ image: CGImage, quality: CGFloat) throws -> Data {
        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw MediaKitError.imageEncodingFailed
        }
        CGImageDestinationAddImage(encoder, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(encoder) else { throw MediaKitError.imageEncodingFailed }
        return data as Data
    }
}

/// 只绘制交给视觉模型的 JPEG，按阅读顺序从左上角排版。未填满时以白色表示空位。
private final class FrameGrid {
    let cellSize: CGSize
    private(set) var count = 0
    private let cols: Int
    private let rows: Int
    private let context: CGContext
    private let attributes: [NSAttributedString.Key: Any]

    init(cols: Int, rows: Int) throws {
        self.cols = min(max(cols, 1), 10)
        self.rows = min(max(rows, 1), 10)
        var width = 960, height = 540
        while self.cols * self.rows * width * height > 12_000_000 {
            width /= 2
            height /= 2
        }
        cellSize = CGSize(width: width, height: height)
        guard let canvas = MediaKit.makeCanvas(width: self.cols * width, height: self.rows * height) else {
            throw MediaKitError.imageEncodingFailed
        }
        context = canvas
        context.interpolationQuality = .high
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, width >= 640 ? 44 : 30, nil)
        attributes = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 0, alpha: 1),
            NSAttributedString.Key(kCTStrokeColorAttributeName as String): CGColor(gray: 0, alpha: 1),
            NSAttributedString.Key(kCTStrokeWidthAttributeName as String): -5
        ]
        clear()
    }

    var full: Bool { count == rows * cols }

    func clear() {
        count = 0
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    }

    func place(_ image: CGImage, at seconds: Int) {
        let origin = CGPoint(x: CGFloat(count % cols) * cellSize.width, y: CGFloat(rows - 1 - count / cols) * cellSize.height)
        let cell = CGRect(origin: origin, size: cellSize)
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(cell)
        let fitted = AVMakeRect(aspectRatio: CGSize(width: image.width, height: image.height), insideRect: cell)
        context.draw(image, in: fitted)
        let label = String(format: "%02d:%02d", seconds / 60, seconds % 60)
        let text = NSAttributedString(string: label, attributes: attributes)
        context.textPosition = CGPoint(x: cell.minX + 14, y: cell.maxY - (cellSize.width >= 640 ? 52 : 36))
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        count += 1
    }

    func jpeg() throws -> Data {
        guard let image = context.makeImage() else { throw MediaKitError.imageEncodingFailed }
        return try MediaKit.jpeg(image, quality: 0.8)
    }
}
