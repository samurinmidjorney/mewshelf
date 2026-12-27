import Foundation
import Testing

struct ProviderTests {
    private func bodies(_ preset: AIPreset) throws -> [[String: Any]] {
        try AIWire.bodies(preset, model: "m", system: "правила", user: "страница", name: "bookmark", schema: AIFormat.organizeSchema)
    }

    @Test func claudeUsesItsOwnFormat() throws {
        #expect(AIWire.path(.claude) == "messages")
        #expect(AIWire.headers(.claude, key: "k") == ["anthropic-version": "2026-10-21", "x-api-key": "k"])
        let all = try bodies(.claude), first = all[0]
        #expect(first["system"] as? String == "правила")
        let config = try #require(first["output_config"] as? [String: Any])
        #expect(config["effort"] as? String == "low")
        #expect((config["format"] as? [String: Any])?["type"] as? String == "json_schema")
        #expect(all.count == 3 && all[2]["output_config"] == nil && (all[2]["system"] as? String)?.contains("\"new_folder\"") == true)

        let good = #"{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"{\"tags\":[]}"}],"stop_reason":"end_turn"}"#
        #expect(try AIWire.text(.claude, from: Data(good.utf8)) == #"{"tags":[]}"#)
        for stop in ["refusal", "max_tokens", "schema_enforcement_failed"] {
            let error = #expect(throws: AIError.self) { try AIWire.text(.claude, from: Data(good.replacingOccurrences(of: "end_turn", with: stop).utf8)) }
            #expect(error?.skips == true)
        }
    }

    @Test func otherServicesUseOpenAIFormat() throws {
        for preset in AIPreset.allCases where preset.kind != .cli && ![.claude, .ollama].contains(preset) {
            #expect(AIWire.path(preset) == "chat/completions")
            #expect(AIWire.headers(preset, key: "k") == ["Authorization": "Bearer k"])
            let all = try bodies(preset)
            #expect(all[0]["response_format"] != nil && all[1]["response_format"] == nil)
            // Новые модели OpenAI не принимают температуру, поэтому шлём её только локальным.
            #expect((all[0]["temperature"] != nil) == (preset.kind == .local))
        }
        #expect(try AIWire.text(.openAI, from: Data(#"{"choices":[{"message":{"content":"ok"}}]}"#.utf8)) == "ok")
        #expect(throws: AIError.self) { try AIWire.text(.openAI, from: Data(#"{"choices":[{"message":{"content":null,"refusal":"no"}}]}"#.utf8)) }
    }

    /// Обычной памяти Ollama не хватает на несколько страниц, поэтому размер задаём сами.
    @Test func ollamaGetsEnoughMemory() throws {
        #expect(AIWire.path(.ollama) == "api/chat" && AIWire.modelsPath(.ollama) == "v1/models" && AIWire.modelsPath(.lmStudio) == "models")
        for body in try bodies(.ollama) { #expect((body["options"] as? [String: Any])?["num_ctx"] as? Int == 8192) }
        #expect(try bodies(.ollama)[0]["format"] != nil && bodies(.ollama)[1]["format"] == nil)
        #expect(try AIWire.text(.ollama, from: Data(#"{"message":{"role":"assistant","content":"ok"},"done":true}"#.utf8)) == "ok")
        #expect(throws: AIError.self) { try AIWire.text(.ollama, from: Data(#"{"done":true}"#.utf8)) }
        #expect(AIHTTPError(status: 400, message: "the prompt is longer than the context length currently available").isTooLong)
        #expect(!AIHTTPError(status: 400, message: "Unknown parameter").isTooLong)
    }

    @Test func readsErrorsAndModels() throws {
        #expect(AIWire.message(from: Data(#"{"error":{"message":"bad"}}"#.utf8)) == "bad")
        #expect(AIWire.message(from: Data(#"[{"error":{"message":"list"}}]"#.utf8)) == "list")
        #expect(AIHTTPError(status: 400, message: "Please pass a valid API key").badKey)
        #expect(!AIHTTPError(status: 400, message: "Unknown parameter").badKey && AIHTTPError(status: 529, message: nil).isBusy)
        let list = #"{"data":[{"id":"old","created":1},{"id":"text-embedding-3","created":9},{"id":"models/new","created":5,"display_name":"New"}]}"#
        #expect(try AIWire.models(from: Data(list.utf8)) == [AIModel(id: "new", name: "New"), AIModel(id: "old", name: "old")])
    }

    @Test func runsProgramsWithoutTools() {
        let file = URL(filePath: "/tmp/x")
        func ask(_ preset: AIPreset, _ model: String) -> (arguments: [String], input: String) {
            AICommand.ask(preset, model: model, prompt: "--danger", schema: file, answer: file, directory: file)
        }
        let codex = ask(.codex, "gpt")
        #expect(codex.input == "--danger" && codex.arguments.last == "-" && codex.arguments.contains("features.shell_tool=false"))
        #expect(codex.arguments.contains("read-only") && codex.arguments.contains("--ephemeral") && codex.arguments.contains("gpt"))
        #expect(!ask(.codex, "").arguments.contains("-m"))
        // Текст страницы не может превратиться в параметр запуска.
        let agy = ask(.antigravity, "")
        #expect(agy.arguments[0] == "-p=--danger" && !agy.arguments.contains("--model"))
        #expect(agy.arguments.contains { $0.contains("command(*)") && $0.contains("read_file(*)") })
    }

    @Test func readsProgramReplies() throws {
        let ok = AICommand.antigravityReply(#"{"conversation_id":"c1","status":"SUCCESS","response":"x","structured_output":{"tags":["a"]}}"#)
        #expect(ok?.text == #"{"tags":["a"]}"# && ok?.conversation == "c1")
        let bad = AICommand.antigravityReply(#"{"conversation_id":"c2","status":"ERROR","response":"","error":"quota"}"#)
        #expect(bad?.text == nil && bad?.error == "quota")
        #expect(AICommand.codexError("{\"type\":\"turn.started\"}\n{\"type\":\"turn.failed\",\"error\":{\"message\":\"usage limit\"}}", "") == "usage limit")
        #expect(AICommand.codexError("", "a\nlast\n") == "last")
        #expect(AICommand.models(.antigravity, from: "Fetching available models...\ngemini-low\tGemini (Low)\n") == [AIModel(id: "gemini-low", name: "Gemini (Low)")])
        #expect(AICommand.models(.codex, from: #"{"models":[{"slug":"a","display_name":"A","visibility":"list"},{"slug":"b","visibility":"hide"}]}"#) == [AIModel(id: "a", name: "A")])
    }

    @Test func readsBatch() throws {
        let answer = try AIFormat.decode(AIFormat.Batch.self, from: #"{"items":[{"n":2,"topics":[{"name":"swift","same_as":null}],"folder":1,"new_folder":null,"summary":"Текст"}]}"#)
        #expect(answer.items[0].n == 2 && answer.items[0].organized.topics?.first?.name == "swift" && answer.items[0].organized.folder == 1)
        let prompt = AIFormat.organizePrompt(folders: [], tags: [], examples: [], folderNames: [:], count: 7)
        #expect(prompt.contains("There are 7 bookmarks"))
        #expect(!AIFormat.organizePrompt(folders: [], tags: [], examples: [], folderNames: [:]).contains("bookmarks. Return"))
    }

    /// В английский ответ модель вставляла лишнее «ty», когда видела это правило.
    @Test func speaksInformallyOnlyWhereItCan() {
        func prompt(_ language: String) -> String { AIFormat.answerPrompt(language: AppLanguage.name(language), today: "", date: "") }
        #expect(prompt("ru").contains("as ты") && prompt("uk").contains("as ти"))
        #expect(!prompt("en").contains("informally") && !prompt("zh-Hans").contains("informally"))
    }
}
