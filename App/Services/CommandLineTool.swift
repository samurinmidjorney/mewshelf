import Foundation

/// Запускает программы, которые человек сам поставил и в которые сам вошёл. Их ключи и токены Mewshelf не читает.
enum CommandLineTool {
    struct Output { var status: Int32; var text: String; var errors: String }
    enum State: Equatable {
        case missing, signedOut, ready(String)
        var isReady: Bool { if case .ready = self { true } else { false } }
    }

    private static var knownPath: String?

    /// У приложения, открытого из Finder, путь поиска почти пустой, поэтому спрашиваем его у оболочки человека.
    private static func searchPath() async -> String {
        if let knownPath { return knownPath }
        let home = NSHomeDirectory(), mark = "__mewshelf__"
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let reply = try? await launch(URL(filePath: shell), ["-lic", "printf '\(mark)%s\(mark)' \"$PATH\""], path: nil, timeout: 6)
        let parts = (reply?.text ?? "").components(separatedBy: mark)
        let own = parts.count >= 3 ? parts[1].split(separator: ":").map(String.init) : []
        let usual = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.bun/bin", "\(home)/.volta/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let path = (own + usual.filter { !own.contains($0) }).joined(separator: ":")
        if !own.isEmpty { knownPath = path }
        return path
    }

    static func run(_ program: String, _ arguments: [String], input: String = "", directory: URL? = nil, timeout: Double) async throws -> Output {
        let path = await searchPath()
        let found = path.split(separator: ":").map { URL(filePath: String($0)).appending(path: program) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
        guard let found else { throw AIError(tr("\(program) не найден на этом Mac")) }
        return try await launch(found, arguments, input: input, directory: directory, path: path, timeout: timeout)
    }

    private static func launch(_ program: URL, _ arguments: [String], input: String = "", directory: URL? = nil, path: String?, timeout: Double) async throws -> Output {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "mewshelf-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: folder) }
        // Через файлы, а не каналы: длинный вывод не остановит программу.
        let inside = folder.appending(path: "in"), out = folder.appending(path: "out"), errors = folder.appending(path: "err")
        try Data(input.utf8).write(to: inside)
        for file in [out, errors] { try Data().write(to: file) }

        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.currentDirectoryURL = directory ?? folder
        if let path { process.environment = ProcessInfo.processInfo.environment.merging(["PATH": path]) { $1 } }
        process.standardInput = try FileHandle(forReadingFrom: inside)
        process.standardOutput = try FileHandle(forWritingTo: out)
        process.standardError = try FileHandle(forWritingTo: errors)

        var late = false
        let watchdog = Task {
            try await Task.sleep(for: .seconds(timeout))
            late = true
            process.terminate()
            try await Task.sleep(for: .seconds(3))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        defer { watchdog.cancel() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch {
                process.terminationHandler = nil
                done.resume(throwing: error)
            }
        }
        if late { throw AIError(tr("Модель не ответила вовремя")) }
        func read(_ file: URL) -> String { (try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
        return Output(status: process.terminationStatus, text: read(out), errors: read(errors))
    }

    // MARK: Модели

    static func state(of preset: AIPreset) async -> State {
        guard let version = try? await run(preset.program, ["--version"], timeout: 10), version.status == 0 else { return .missing }
        let number = version.text.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
        // У Antigravity нет отдельной проверки входа, но список моделей он показывает только после него.
        let check = try? await run(preset.program, preset == .codex ? ["login", "status"] : ["models"], timeout: 20)
        let signedIn = check?.status == 0 && (preset == .codex || !AICommand.models(preset, from: check?.text ?? "").isEmpty)
        return signedIn ? .ready(number) : .signedOut
    }

    static func models(_ preset: AIPreset) async throws -> [AIModel] {
        let output = try await run(preset.program, preset == .codex ? ["debug", "models"] : ["models"], timeout: 20)
        return AICommand.models(preset, from: output.text)
    }

    static func ask(_ preset: AIPreset, model: String, prompt: String, schema: [String: Any]) async throws -> String {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "mewshelf-\(UUID().uuidString)"), work = folder.appending(path: "work")
        try files.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: folder) }
        let schemaFile = folder.appending(path: "schema.json"), answerFile = folder.appending(path: "answer.json")
        try JSONSerialization.data(withJSONObject: schema, options: .sortedKeys).write(to: schemaFile)

        let command = AICommand.ask(preset, model: model, prompt: prompt, schema: schemaFile, answer: answerFile, directory: work)
        let output = try await run(preset.program, command.arguments, input: command.input, directory: work, timeout: 240)
        if preset == .codex {
            if output.status == 0, let text = try? String(contentsOf: answerFile, encoding: .utf8), !text.isEmpty { return text }
            let reason = AICommand.codexError(output.text, output.errors)
            throw AIError(reason.isEmpty ? tr("Модель вернула пустой ответ") : "\(preset.name): \(reason)")
        }
        let reply = AICommand.antigravityReply(output.text)
        if let conversation = reply?.conversation {
            // Разбор закладок не должен засорять список бесед в Antigravity: убираем только свою.
            Task { try? await run(preset.program, ["conversations", "clean", "--yes", conversation], timeout: 20) }
        }
        if let text = reply?.text, !text.isEmpty { return text }
        let reason = reply?.error ?? AICommand.lastLine(output.errors)
        throw AIError(reason.isEmpty ? tr("Модель вернула пустой ответ") : "\(preset.name): \(reason)")
    }
}
