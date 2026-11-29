// ──────────────────────────────────────────────────────────────
// Agent / Runtime / LLMClient.swift
//
// 【层】Runtime（运行时）
// 【职责】和大模型通信的唯一出口。
//        - LLMClient：一次 Chat Completions 请求（OpenRouter，接口与 OpenAI 兼容）
//        - LLMText：单次文本补全的便捷封装（到点提醒、后台记忆整理用）
// 【配置】App/Secrets.swift 里的 apiKey 和 model
// ──────────────────────────────────────────────────────────────

import Foundation

/// 模型客户端：OpenRouter 的 Chat Completions 接口（与 OpenAI 兼容，Swift 没有官方 SDK，直接走 HTTP）。
struct LLMClient {
    let apiKey = Secrets.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    let model = Secrets.model
    private let endpoint = "https://openrouter.ai/api/v1/chat/completions"

    struct APIError: LocalizedError {
        let status: Int
        let message: String
        var errorDescription: String? {
            switch status {
            case 401: return "API Key 无效（401）"
            case 402: return "账户余额不足（402）：\(message)"
            case 404: return "找不到模型（404）：\(message)"
            case 429: return "额度不足或请求太频繁（429）：\(message)"
            case 500...: return "模型服务暂时不可用（\(status)）"
            default: return "请求失败（\(status)）：\(message)"
            }
        }
    }

    /// 推理模型（gpt-5 / o 系列）才支持调推理强度
    private var isReasoningModel: Bool {
        let m = model.replacingOccurrences(of: "openai/", with: "")
        return m.hasPrefix("gpt-5") || m.hasPrefix("o")
    }

    /// effort：对话轮用 medium（要判断用户说过什么、该问什么），后台任务（提醒文案、匹配点、记忆整理）用 low（要快）
    func chat(messages: [JSONValue], tools: JSONValue?, effort: String = "low") async throws -> JSONValue {
        var req = URLRequest(url: URL(string: endpoint)!)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        var body: [String: JSONValue] = [
            "model": .string(model),
            "messages": .array(messages),
            "max_tokens": .number(16000),
        ]
        if isReasoningModel { body["reasoning"] = .object(["effort": .string(effort)]) }
        if let tools { body["tools"] = tools }
        req.httpBody = Data(JSONValue.object(body).compactString.utf8)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null
        guard status == 200 else {
            throw APIError(status: status, message: json["error"]?["message"]?.string ?? String(data: data, encoding: .utf8) ?? "")
        }
        return json
    }

}

/// 单次文本补全（到点提醒、后台记忆整理用）
enum LLMText {
    static func complete(system: String, user: String) async throws -> String {
        let resp = try await LLMClient().chat(messages: [
            .object(["role": .string("system"), "content": .string(system)]),
            .object(["role": .string("user"), "content": .string(user)]),
        ], tools: nil)
        return resp["choices"]?.array?.first?["message"]?["content"]?.string ?? ""
    }
}
