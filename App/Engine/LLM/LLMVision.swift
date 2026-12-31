import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension LLMProvider {
    struct Preset: Identifiable, Sendable {
        let id: String
        let name: String
        let baseURL: String
        let models: [String]
    }

    // 与安卓 constants.ts 保持一致。在线元数据优先，预设只用于初选和服务未提供列表时的兜底。
    static let presets: [Preset] = [
        .init(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1",
              models: ["gpt-5.5", "gpt-5.4", "gpt-5.4-mini", "gpt-5.4-nano"]),
        .init(id: "anthropic", name: "Anthropic Claude", baseURL: "https://api.anthropic.com/v1",
              models: ["claude-opus-5-6", "claude-sonnet-4-6"]),
        .init(id: "gemini", name: "Google Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
              models: ["gemini-3.8-flash"]),
        .init(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com", models: ["deepseek-flash"]),
        .init(id: "qwen", name: "通义千问 Qwen", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
              models: ["qwen3.8-flash", "qwen4-max", "qwen3-vl-plus", "qwen-vl-max"]),
        .init(id: "groq", name: "Groq", baseURL: "https://api.groq.com/openai/v1", models: ["qwen/qwen3.8-27b"]),
        .init(id: "openrouter", name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", models: []),
        .init(id: "custom", name: "自定义", baseURL: "", models: [])
    ]

    fileprivate var defaults: [String] {
        Self.presets.first { $0.id == type.lowercased() }?.models ?? []
    }

    private func possibleChatModel(_ id: String) -> Bool {
        if defaults.contains(id) { return true }
        let name = id.lowercased()
        func matches(_ pattern: String) -> Bool { name.range(of: pattern, options: .regularExpression) != nil }
        if matches(#"embed|whisper|transcribe|speech|audio|realtime|dall-?e|imagen|moderation|rerank|sora|flux|stable-?diffusion|sdxl|midjourney|ideogram|recraft|kolors|cogview|seedream|lyria|kling|hailuo|cogvideo|(^|[-_/.])(tts|image|veo\d*|music|pika)([-_/.]|$)"#) {
            return false
        }
        if textOnly == true { return true }
        switch type.lowercased() {
        case "openai":
            return !matches(#"^gpt-3\.5|davinci|babbage|curie|ada|instruct|^o1-(mini|preview)|^o3-mini|^gpt-4$|^gpt-4-(0314|0613|32k)|search"#)
        case "anthropic": return !matches(#"claude-(instant|1|2)(\b|[-.])"#)
        case "gemini":
            return !matches(#"aqa|learnlm|^gemma(?!-?3)"#) && (!name.hasPrefix("gemini-1.0-pro") || name.contains("vision"))
        case "deepseek": return matches(#"(^|/)deepseek-flash|vl|vision"#)
        case "qwen": return matches("vl|vision|qvq|omni")
        case "groq": return matches(#"llama-?4|maverick|scout|vision|qwen3\.?8|qwen3-vl"#)
        case "openrouter":
            return matches(#"vl|vision|qvq|omni|pixtral|llava|internvl|llama-?4|gemma-?3|mistral-small-3|phi-?4.*multimodal|gpt-4o|gpt-4\.1|gpt-4-turbo|gpt-5|chatgpt|claude|gemini|grok-[2-9]|o[134](-|$)|qwen3\.?8"#)
        default: return true
        }
    }

    fileprivate func models(from data: Data) throws -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = (json["data"] ?? json["models"]) as? [Any] else {
            throw LLMError("无法解析服务商返回的模型列表")
        }
        let requiredInput: Substring = textOnly == true ? "text" : "image"
        var seen = Set<String>()
        var models = [String]()
        for entry in list {
            let model = entry as? [String: Any]
            let raw = (entry as? String) ?? (model?["id"] as? String) ?? (model?["name"] as? String)
            guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, seen.insert(name).inserted else { continue }
            let architecture = model?["architecture"] as? [String: Any]
            var acceptsInput: Bool?
            for field in [architecture?["input_modalities"], architecture?["modality"], model?["input_modalities"], model?["modalities"]] {
                let text = (field as? [String])?.joined(separator: " ") ?? field as? String ?? ""
                let input = text.lowercased().components(separatedBy: "->")[0]
                let modalities = input.split(whereSeparator: { !$0.isLetter })
                if !modalities.isEmpty {
                    acceptsInput = modalities.contains(requiredInput)
                    break
                }
            }
            if acceptsInput ?? possibleChatModel(name) { models.append(name) }
        }
        return models
    }
}

extension LLMClient {
    func testConnection() async throws {
        let ping = LLMRequest(model: provider.model, messages: [LLMMessage(text: "ping")], temperature: 0, max_tokens: 1)
        let data = try await request(ping, timeout: 30)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [Any], !choices.isEmpty else {
            throw LLMError("服务未返回兼容的对话响应，请检查 API 地址")
        }
    }

    func availableModels() async throws -> [String] {
        do {
            let data = try await request(nil, timeout: 20)
            let models = try provider.models(from: data)
            guard !models.isEmpty else { throw LLMError("未找到符合输入要求的模型，请检查输入设置或手动填写") }
            return models
        } catch let error as LLMError {
            // 认证失败或列表中没有符合输入要求的模型时，不用预设覆盖结果。
            guard let code = error.status, code != 401, code != 403, !provider.defaults.isEmpty else { throw error }
            return provider.defaults
        }
    }

    func verifyModel() async throws {
        if provider.textOnly == true {
            try await testConnection()
        } else {
            try await probeVision()
        }
    }

    /// 仅提交程序生成的 64 × 64 色块。提示词不含答案，可以检出接受图片但忽略图片的接口。
    func probeVision() async throws {
        guard let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw LLMError("无法创建视觉检测图片")
        }
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let png = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
            throw LLMError("无法编码视觉检测图片")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw LLMError("无法写入视觉检测图片") }
        let message = LLMMessage(text: "Name the dominant color of this image. Reply with one English word only.",
                                 images: ["data:image/png;base64," + png.base64EncodedString()], detail: "low")
        let answer = try await completion([message], timeout: 45, maxAttempts: 1, temperature: nil)
        let color = answer.lowercased().trimmingCharacters(in: .letters.inverted)
        guard ["red", "红", "红色", "紅色"].contains(color) else {
            throw LLMError("视觉能力检测未通过，模型没有正确识别测试图的颜色")
        }
    }
}
