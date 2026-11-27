// 模型配置模板。使用方法：
//   cp Secrets.example.swift TiantianAgent/App/Secrets.swift
// 然后把 apiKey 换成自己的 OpenRouter Key。
// TiantianAgent/App/Secrets.swift 已加入 .gitignore，不会被提交。
enum Secrets {
    static let apiKey = "sk-or-v1-你的Key"
    static let model = "openai/gpt-5"
}
