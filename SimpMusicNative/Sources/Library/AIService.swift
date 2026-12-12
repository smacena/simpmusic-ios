import Foundation

/// AiClient.kt / AiService.kt: one OpenAI-style chat completion, against Gemini's OpenAI endpoint,
/// OpenAI itself, or any OpenAI-compatible server with its own base URL and headers.
enum AIService {
    enum Provider: String, CaseIterable, Identifiable {
        case openai, gemini, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .openai: "OpenAI"
            case .gemini: "Gemini"
            case .custom: "OpenAI compatível (personalizado)"
            }
        }
    }

    static let defaultCustomBaseUrl = "https://api.openai.com/v1/"
    private static var d: UserDefaults { .standard }

    static var provider: Provider {
        get { Provider(rawValue: d.string(forKey: "ai.provider") ?? "") ?? .gemini }
        set { d.set(newValue.rawValue, forKey: "ai.provider") }
    }
    static var apiKey: String {
        get { d.string(forKey: "ai.apiKey") ?? "" }
        set { d.set(newValue, forKey: "ai.apiKey") }
    }
    static var customModelId: String {
        get { d.string(forKey: "ai.modelId") ?? "" }
        set { d.set(newValue, forKey: "ai.modelId") }
    }
    static var customBaseUrl: String {
        get { d.string(forKey: "ai.baseUrl") ?? "" }
        set { d.set(newValue, forKey: "ai.baseUrl") }
    }
    /// JSON object text, as the setting stores it.
    static var customHeaders: String {
        get { d.string(forKey: "ai.headers") ?? "" }
        set { d.set(newValue, forKey: "ai.headers") }
    }
    static var useTranslation: Bool {
        get { d.bool(forKey: "ai.translate") }
        set { d.set(newValue, forKey: "ai.translate") }
    }

    private static var baseUrl: String {
        switch provider {
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai/"
        case .openai: "https://api.openai.com/v1/"
        case .custom: customBaseUrl.isEmpty ? defaultCustomBaseUrl : customBaseUrl
        }
    }

    private static var model: String {
        if !customModelId.isEmpty { return customModelId }
        return provider == .gemini ? "gemini-2.0-flash" : "gpt-4o"
    }

    private static let translateSystemPrompt = """
    You are a song lyrics translation assistant.

    TASK:
    - You will receive a JSON object where keys are line indices and values are lyrics text.
    - FIRST, detect the dominant language of the input lyrics.
    - If the detected language is the SAME as the target language code, return an EMPTY "translations" object. Do NOT translate. Do NOT paraphrase.
    - Otherwise, translate ONLY the values to the target language.
    - When translating: keep ALL keys exactly the same, output MUST have the EXACT same number of entries as the input, do NOT merge/split/add/remove any entries, and preserve the song's meaning, tone, and emotion.

    OUTPUT:
    - A JSON object with the "translations" field containing the same keys mapped to translated values (or an empty object when the input is already in the target language).
    """

    struct AIError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// One chat completion; the reply's text.
    static func chat(system: String, userParts: [String], jsonSchema: [String: Any]?) async throws -> String {
        guard !apiKey.isEmpty else { throw AIError(message: "AI service is not initialized. Please set host and apiKey.") }
        let base = baseUrl.hasSuffix("/") ? baseUrl : baseUrl + "/"
        guard let url = URL(string: base + "chat/completions") else { throw AIError(message: "Invalid URL format") }
        var body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": userParts.map { ["type": "text", "text": $0] }],
            ],
        ]
        if let jsonSchema {
            body["response_format"] = ["type": "json_schema", "json_schema": ["name": "ai_translation_schema", "schema": jsonSchema, "strict": false]]
        }
        var req = URLRequest(url: url, timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        if provider == .custom, let data = customHeaders.data(using: .utf8),
           let headers = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for (k, v) in headers { req.setValue("\(v)", forHTTPHeaderField: k) }
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await Net.session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200 ..< 300).contains(status) else {
            let message = (json?["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(status)"
            throw AIError(message: message)
        }
        guard let content = ((json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String else {
            throw AIError(message: "No response from AI")
        }
        return content
    }

    /// translateLyrics: line index → text in, the same keys translated out, timestamps kept. Fails
    /// when the lyrics are already in the target language or more than 80% came back unchanged.
    static func translate(_ lines: [LyricLine], to language: String) async throws -> [LyricLine] {
        var input: [String: String] = [:]
        for (i, line) in lines.enumerated() {
            let words = line.text.trimmingCharacters(in: .whitespaces)
            if !words.isEmpty, words != "♫" { input[String(i)] = words }
        }
        guard !input.isEmpty else { throw AIError(message: "No translatable lyrics lines found") }
        let inputJson = String(data: try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]), encoding: .utf8) ?? "{}"
        let schema: [String: Any] = [
            "type": "object",
            "properties": ["translations": ["type": "object", "additionalProperties": ["type": "string"]]],
            "required": ["translations"],
        ]
        let content = try await chat(system: translateSystemPrompt,
                                     userParts: ["Target language: \(language)", "Input lyrics: \(inputJson)"],
                                     jsonSchema: schema)
        var cleaned = content
        if let r = content.range(of: #"```json\s*([\s\S]*?)```"#, options: .regularExpression) { cleaned = String(content[r]) }
        cleaned = cleaned.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let data = cleaned.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AIError(message: "Unreadable response from AI")
        }
        let map = (object["translations"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        guard !map.isEmpty else {
            throw AIError(message: "Input lyrics are already in the target language (\(language)). Translation aborted.")
        }
        let translated = lines.enumerated().map { i, line in
            LyricLine(id: line.id, time: line.time, text: map[String(i)] ?? line.text)
        }
        let unchanged = zip(lines, translated).filter { $0.text == $1.text }.count
        let translatable = lines.filter { let t = $0.text.trimmingCharacters(in: .whitespaces); return !t.isEmpty && t != "♫" }.count
        if translatable > 0, Double(unchanged) / Double(translatable) > 0.8 {
            throw AIError(message: "Translation failed or returned empty lyrics or same language.")
        }
        return translated
    }

    // MARK: Saved translations (TranslatedLyricsEntity)

    private static func cacheURL(_ videoId: String, _ language: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ai-translations", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(videoId)_\(language).json")
    }

    static func saved(videoId: String, language: String) -> [LyricLine]? {
        guard let data = try? Data(contentsOf: cacheURL(videoId, language)),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        return rows.enumerated().map { i, r in LyricLine(id: i, time: r["t"] as? Double ?? -1, text: r["s"] as? String ?? "") }
    }

    static func save(_ lines: [LyricLine], videoId: String, language: String) {
        let rows = lines.map { ["t": $0.time, "s": $0.text] as [String: Any] }
        if let data = try? JSONSerialization.data(withJSONObject: rows) { try? data.write(to: cacheURL(videoId, language)) }
    }
}
