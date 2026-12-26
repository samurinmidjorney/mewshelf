import Foundation

/// Где работает модель: на этом Mac, в программе с подпиской или в сервисе по ключу.
enum AIPreset: String, CaseIterable, Identifiable {
    case ollama, lmStudio, codex, antigravity, openAI, claude, gemini, openCode, openRouter, deepSeek, custom
    enum Kind: CaseIterable { case local, cli, api }

    var id: String { rawValue }

    var kind: Kind {
        switch self {
        case .ollama, .lmStudio: .local
        case .codex, .antigravity: .cli
        default: .api
        }
    }

    var name: String {
        switch self {
        case .ollama: "Ollama"
        case .lmStudio: "LM Studio"
        case .codex: "Codex CLI"
        case .antigravity: "Antigravity CLI"
        case .openAI: "OpenAI"
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .openCode: "OpenCode"
        case .openRouter: "OpenRouter"
        case .deepSeek: "DeepSeek"
        case .custom: tr("Другой адрес")
        }
    }

    var baseURL: String? {
        switch self {
        case .ollama: "http://127.0.0.1:11434"
        case .lmStudio: "http://127.0.0.1:1234/v1"
        case .openAI: "https://api.openai.com/v1"
        case .claude: "https://api.anthropic.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openCode: "https://opencode.ai/inference/openai/v1"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .deepSeek: "https://api.deepseek.com/v1"
        case .codex, .antigravity, .custom: nil
        }
    }

    /// Страница, где человек создаёт ключ или узнаёт, как поставить программу.
    var helpURL: URL? {
        switch self {
        case .codex: URL(string: "https://developers.openai.com/codex/cli")
        case .antigravity: URL(string: "https://antigravity.google/docs/cli")
        case .openAI: URL(string: "https://platform.openai.com/api-keys")
        case .claude: URL(string: "https://platform.claude.com/settings/keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .openCode: URL(string: "https://opencode.ai/auth")
        case .openRouter: URL(string: "https://openrouter.ai/settings/keys")
        case .deepSeek: URL(string: "https://platform.deepseek.com/api_keys")
        case .ollama, .lmStudio, .custom: nil
        }
    }

    var needsKey: Bool { kind == .api && self != .custom }
    /// Запрос, который отвечает только на верный ключ: список моделей OpenRouter открыт всем.
    var checkPath: String { self == .openRouter ? "key" : "models" }
    /// Сколько знаков закладок поместится в вопрос. У локальных моделей память короткая.
    var budget: Int { switch self { case .ollama: 15000; case .lmStudio: 8000; default: 40000 } }
    /// Небольшие локальные модели точнее разбирают по одной. Остальным выгоднее пачка: общая часть запроса уходит один раз.
    var batchSize: Int { kind == .local ? 1 : 10 }

    var program: String { self == .codex ? "codex" : "agy" }
    var loginCommand: String { "\(program) login" }
    var company: String { self == .codex ? "OpenAI" : "Google" }
}

struct AIModel: Hashable, Identifiable {
    var id: String
    var name: String
}

struct AIError: LocalizedError {
    let message: String
    /// Не вышло с одной страницей, а сам сервис работает: остальные закладки можно разбирать дальше.
    var skips = false
    init(_ message: String, skips: Bool = false) { self.message = message; self.skips = skips }
    var errorDescription: String? { message }
}

struct AIHTTPError: LocalizedError {
    let status: Int
    let message: String?
    var badKey: Bool { [401, 403].contains(status) || (status == 400 && message?.localizedCaseInsensitiveContains("api key") == true) }
    var isBusy: Bool { [429, 503, 529].contains(status) }
    /// Вопрос не поместился в память модели.
    var isTooLong: Bool {
        [400, 413, 422, 500].contains(status) && ["context length", "context_length", "context size", "context window", "too long", "too many tokens"].contains { message?.localizedCaseInsensitiveContains($0) == true }
    }
    var errorDescription: String? {
        if badKey { return message.map { tr("Сервис не принял ключ: \($0)") } ?? tr("Сервис не принял ключ") }
        if isTooLong { return tr("Страницы не поместились в память модели. Попробуй модель с большим контекстом") }
        return switch status {
        case 402: tr("На балансе сервиса не хватает денег")
        case 429: tr("Слишком много запросов, попробуй позже")
        case 503, 529: tr("Сервис перегружен, попробуй позже")
        default: message ?? tr("Сервис ответил ошибкой \(status)")
        }
    }
}

/// Запросы и ответы сервисов. Claude получает свой формат, остальные понимают формат OpenAI.
enum AIWire {
    static func path(_ preset: AIPreset) -> String {
        switch preset {
        case .claude: "messages"
        case .ollama: "api/chat"
        default: "chat/completions"
        }
    }
    static func modelsPath(_ preset: AIPreset) -> String { preset == .ollama ? "v1/models" : "models" }

    static func headers(_ preset: AIPreset, key: String?) -> [String: String] {
        if preset == .claude { return ["anthropic-version": "2026-10-21"].merging(key.map { ["x-api-key": $0] } ?? [:]) { $1 } }
        return key.map { ["Authorization": "Bearer \($0)"] } ?? [:]
    }

    /// Тела запроса от строгого к простому: не все модели понимают схему ответа и настройку усилия.
    static func bodies(_ preset: AIPreset, model: String, system: String, user: String, name: String, schema: [String: Any]) throws -> [[String: Any]] {
        let hint = String(decoding: try JSONSerialization.data(withJSONObject: schema, options: .sortedKeys), as: UTF8.self)
        let plainSystem = system + "\n\nJSON schema of the reply: " + hint
        if preset == .claude {
            let base: [String: Any] = ["model": model, "max_tokens": 16000, "messages": [["role": "user", "content": user]]]
            let format: [String: Any] = ["type": "json_schema", "schema": schema]
            return [
                base.merging(["system": system, "output_config": ["effort": "low", "format": format]]) { $1 },
                base.merging(["system": system, "output_config": ["format": format]]) { $1 },
                base.merging(["system": plainSystem]) { $1 },
            ]
        }
        func messages(_ system: String) -> [[String: String]] { [["role": "system", "content": system], ["role": "user", "content": user]] }
        // Своим способом Ollama позволяет задать размер памяти: обычных 4096 не хватает уже на несколько страниц.
        if preset == .ollama {
            let base: [String: Any] = ["model": model, "stream": false, "options": ["temperature": 0.1, "num_ctx": 8192] as [String: Any]]
            return [base.merging(["messages": messages(system), "format": schema, "think": false]) { $1 }, base.merging(["messages": messages(plainSystem)]) { $1 }]
        }
        var strict: [String: Any] = ["model": model, "stream": false, "messages": messages(system)]
        strict["response_format"] = ["type": "json_schema", "json_schema": ["name": name, "strict": true, "schema": schema]]
        var plain: [String: Any] = ["model": model, "stream": false, "messages": messages(plainSystem)]
        if preset.kind == .local {
            strict["temperature"] = 0.1
            plain["temperature"] = 0.1
            // Размышления не улучшают разбор закладок, но замедляют его почти в 10 раз.
            strict["reasoning_effort"] = "none"
        }
        return [strict, plain]
    }

    static func text(_ preset: AIPreset, from data: Data) throws -> String {
        let empty = AIError(tr("Модель вернула пустой ответ"), skips: true), refused = AIError(tr("Модель отказалась разбирать эту страницу"), skips: true)
        if preset == .claude {
            struct Reply: Decodable { struct Block: Decodable { var type: String; var text: String? }; var content: [Block]; var stop_reason: String? }
            guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw empty }
            if reply.stop_reason == "refusal" { throw refused }
            guard reply.stop_reason == "end_turn", let text = reply.content.last(where: { $0.type == "text" })?.text, !text.isEmpty else { throw empty }
            return text
        }
        struct Message: Decodable { var content: String?; var refusal: String? }
        struct Reply: Decodable {
            struct Choice: Decodable { var message: Message }
            var choices: [Choice]?
            var message: Message?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), let message = reply.choices?.first?.message ?? reply.message else { throw empty }
        if message.refusal?.isEmpty == false { throw refused }
        guard let text = message.content, !text.isEmpty else { throw empty }
        return text
    }

    /// Сообщение об ошибке сервисы кладут по-разному: в error.message, в error или в список.
    static func message(from data: Data) -> String? {
        let json = try? JSONSerialization.jsonObject(with: data)
        let object = json as? [String: Any] ?? (json as? [[String: Any]])?.first
        let text = (object?["error"] as? [String: Any])?["message"] as? String ?? object?["error"] as? String ?? object?["message"] as? String
        return text.map { String($0.prefix(200)) }
    }

    private static let otherModels = ["embed", "tts", "whisper", "audio", "realtime", "image", "dall-e", "moderation", "transcribe", "sora", "veo", "lyria", "imagen", "babbage", "davinci", "-live", "robotics", "computer-use", "rerank", "aqa"]

    static func models(from data: Data) throws -> [AIModel] {
        struct List: Decodable {
            struct Model: Decodable { var id: String; var name: String?; var display_name: String?; var created: Double? }
            var data: [Model]
        }
        let list = try JSONDecoder().decode(List.self, from: data).data.filter { model in !otherModels.contains { model.id.lowercased().contains($0) } }
        let sorted = list.contains { $0.created != nil } ? list.sorted { ($0.created ?? 0, $1.id) > ($1.created ?? 0, $0.id) } : list
        return sorted.map {
            let id = $0.id.hasPrefix("models/") ? String($0.id.dropFirst(7)) : $0.id
            return AIModel(id: id, name: $0.display_name ?? $0.name ?? id)
        }
    }
}

/// Как спросить модель через программу, в которую человек уже вошёл. Текст страниц чужой, поэтому инструменты программы выключены.
enum AICommand {
    private static let codexFeatures = ["shell_tool", "unified_exec", "apps", "plugins", "browser_use", "computer_use", "multi_agent", "image_generation", "hooks", "memories", "goals", "view_image", "skill_search"]
    private static let denied = #"{"permissions":{"deny":["command(*)","read_file(*)","write_file(*)","read_url(*)","execute_url(*)","mcp(*)"]}}"#

    /// Возвращает параметры запуска и то, что уйдёт на вход программы.
    static func ask(_ preset: AIPreset, model: String, prompt: String, schema: URL, answer: URL, directory: URL) -> (arguments: [String], input: String) {
        if preset == .codex {
            var arguments = ["exec", "--json", "--ephemeral", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check", "-s", "read-only",
                             "-C", directory.path, "--output-schema", schema.path, "-o", answer.path, "-c", #"web_search="disabled""#, "-c", #"model_reasoning_effort="low""#]
            // Через -c, а не --disable: новая версия Codex не откажется запускаться, если какой-то возможности в ней уже нет.
            arguments += codexFeatures.flatMap { ["-c", "features.\($0)=false"] }
            if !model.isEmpty { arguments += ["-m", model] }
            return (arguments + ["-"], prompt)
        }
        var arguments = ["-p=" + prompt, "--output-format", "json", "--json-schema", schema.path, "--settings", denied,
                         "--sandbox", "--disable-slash-commands", "--no-server"]
        if !model.isEmpty { arguments += ["--model", model] }
        return (arguments, "")
    }

    static func codexError(_ output: String, _ errors: String) -> String {
        for line in output.split(separator: "\n").reversed() {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let text = event["message"] as? String ?? (event["error"] as? [String: Any])?["message"] as? String {
                return AIWire.message(from: Data(text.utf8)) ?? String(text.prefix(200))
            }
        }
        return lastLine(errors)
    }

    struct Reply { var text: String?; var error: String?; var conversation: String? }

    static func antigravityReply(_ output: String) -> Reply? {
        // Вокруг ответа программа может напечатать что-то своё, например новость об обновлении.
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end,
              let json = try? JSONSerialization.jsonObject(with: Data(output[start...end].utf8)) as? [String: Any] else { return nil }
        let structured = json["structured_output"].flatMap { $0 is NSNull ? nil : try? JSONSerialization.data(withJSONObject: $0, options: .fragmentsAllowed) }
        let failed = json["status"] as? String != "SUCCESS"
        return Reply(text: failed ? nil : structured.map { String(decoding: $0, as: UTF8.self) } ?? json["response"] as? String,
                     error: json["error"] as? String, conversation: json["conversation_id"] as? String)
    }

    static func models(_ preset: AIPreset, from output: String) -> [AIModel] {
        if preset == .codex {
            struct List: Decodable { struct Model: Decodable { var slug: String; var display_name: String?; var visibility: String? }; var models: [Model] }
            let list = try? JSONDecoder().decode(List.self, from: Data(output.utf8)).models
            return (list ?? []).filter { $0.visibility == nil || $0.visibility == "list" }.map { AIModel(id: $0.slug, name: $0.display_name ?? $0.slug) }
        }
        return output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            return parts.count == 2 ? AIModel(id: parts[0], name: parts[1]) : nil
        }
    }

    static func lastLine(_ text: String) -> String {
        String((text.split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "").prefix(200))
    }
}
