import Foundation

/// 最小 WAV 解析：16-bit PCM（单声道直接使用；双声道取均值），输出 [-1,1] Float
enum WavReader {
    struct Wav {
        let samples: [Float]
        let sampleRate: Int
    }

    enum WavError: Error, CustomStringConvertible {
        case notRIFF, noFormat, noData, unsupported(String)
        var description: String {
            switch self {
            case .notRIFF: "WavError.notRIFF"
            case .noFormat: "WavError.noFormat"
            case .noData: "WavError.noData"
            case .unsupported(let s): "WavError.unsupported(\(s))"
            }
        }
    }

    static func read(_ url: URL) throws -> Wav {
        let data = try Data(contentsOf: url)
        guard data.count > 44,
              String(data: data[0..<4], encoding: .ascii) == "RIFF",
              String(data: data[8..<12], encoding: .ascii) == "WAVE"
        else { throw WavError.notRIFF }

        var offset = 12
        var channels = 0, sampleRate = 0, bits = 0
        var dataIndex = -1, dataLen = 0

        while offset + 8 <= data.count {
            let id = String(data: data[offset..<offset+4], encoding: .ascii) ?? ""
            let size = data.subdata(in: offset+4..<offset+8).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            let body = offset + 8
            switch id {
            case "fmt ":
                let f = data.subdata(in: body..<body+Int(size))
                channels = Int(f.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 2, as: UInt16.self) })
                sampleRate = Int(f.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
                bits = Int(f.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 14, as: UInt16.self) })
            case "data":
                dataIndex = body
                dataLen = min(Int(size), data.count - body)
            default:
                break
            }
            offset = body + Int(size) + (Int(size) % 2)  // chunk 偶数对齐
        }

        guard channels > 0, sampleRate > 0 else { throw WavError.noFormat }
        guard dataIndex >= 0 else { throw WavError.noData }
        guard bits == 16 else { throw WavError.unsupported("bits=\(bits)") }

        let bytesPerSample = 2
        let frameCount = dataLen / (bytesPerSample * channels)
        var out = [Float](); out.reserveCapacity(frameCount)
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: Int16.self).baseAddress else {
                throw WavError.unsupported("bind")
            }
            let p = base + dataIndex / 2
            if channels == 1 {
                for i in 0..<frameCount { out.append(Float(p[i]) / 32768.0) }
            } else {
                for i in 0..<frameCount {
                    var acc: Float = 0
                    for c in 0..<channels { acc += Float(p[i*channels+c]) / 32768.0 }
                    out.append(acc / Float(channels))
                }
            }
        }
        return Wav(samples: out, sampleRate: sampleRate)
    }
}

/// 测试资源定位：<repo>/TestResources（模型、VAD、样音都放这里，不入库见 .gitignore）
enum TestPaths {
    private final class Anchor {}
    static var repoRoot: URL {
        // .../BiliNote-iOS/Tests/WavReader.swift → .../BiliNote-iOS
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/
            .deletingLastPathComponent()   // BiliNote-iOS/
    }
    static var resources: URL {
        // 真机无法读取开发机源码路径。测试包独立携带模型，App 只带 VAD。
        Bundle(for: Anchor.self).url(forResource: "TestResources", withExtension: nil)
            ?? repoRoot.appendingPathComponent("TestResources")
    }
}

import CryptoKit
enum Hash {
    static func sha256(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let h = SHA256.hash(data: data)
        return h.map { String(format: "%02x", $0) }.joined()
    }
}
