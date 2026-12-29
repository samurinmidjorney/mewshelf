import CryptoKit
import Foundation
import os
import TinyASR
import zlib

nonisolated struct SpeechError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Файлы моделей TinyASR. В Mewshelf их нет: скачиваются при первой диктовке, всегда одной и той же проверенной версии.
nonisolated struct SpeechFiles: Sendable {
    struct File: Sendable, Equatable { let name: String, size: Int, sum: String }

    static let main = File(name: "en-ru-uk.tzf", size: 33_400_935, sum: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53")
    static let chinese = File(name: "zh.tzf", size: 37_248_441, sum: "5c381dab6ed388ac485c957835e3fe0d67edaebf00c98163b0666dabab478eea")
    static let spanish = File(name: "en-es-it-pt.tzf", size: 32_201_841, sum: "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20")
    static let germanFrench = File(name: "fr-de.tzf", size: 32_274_593, sum: "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226")
    static let serbian = File(name: "bg-sr-hr-bs-sl-mk.tzf", size: 36_792_926, sum: "633afa5ce0d5f8395bf340c40d74135e8c688e9039d7a29b2f3793ceb1fe55a9")
    static let pauses = File(name: "silero_vad.onnx", size: 1_936_861, sum: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13")
    static let languages = File(name: "tinylid.bin", size: 3_878_012, sum: "3c5a84e8ef21c8245f07a9fe1f3ea2c0bf1366b2a2db7ecc26668d491ecf8e79")

    let folder: URL
    var source = URL(string: "https://raw.githubusercontent.com/dkaraush/tinyasr/39021c5372df3d311c9968583c60331e03ab097b/models/")!

    /// Какой моделью слушать язык. Испанская модель знает и английский: кому русский и украинский не нужны, тому хватит её одной.
    static func model(for language: String, among spoken: [String]) -> File {
        switch language {
        case "en" where spoken.contains("es") && !spoken.contains("ru") && !spoken.contains("uk"): spanish
        case "zh": chinese
        case "es": spanish
        case "de", "fr": germanFrench
        case "sr-Latn": serbian
        default: main
        }
    }

    static func needed(for spoken: [String]) -> [File] {
        spoken.map { model(for: $0, among: spoken) }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } + [pauses, languages]
    }

    func path(_ file: File) -> URL { folder.appending(path: file.name) }
    func missing(for spoken: [String]) -> [File] { Self.needed(for: spoken).filter { !FileManager.default.fileExists(atPath: path($0).path(percentEncoded: false)) } }

    /// Сколько места занимают скачанные модели.
    var size: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    func remove() throws { if FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) { try FileManager.default.removeItem(at: folder) } }

    /// Скачивает недостающее. Файл появляется на своём месте только целым: сначала сверяем сумму, потом распаковываем.
    @concurrent func download(_ files: [File], progress: @escaping @Sendable (Double) -> Void) async throws {
        var place = folder
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        // Модель всегда можно скачать снова, в Time Machine она не нужна.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
        let session = URLSession(configuration: .ephemeral), all = Double(max(1, files.reduce(0) { $0 + $1.size }))
        defer { session.invalidateAndCancel() }
        var done = 0
        for file in files {
            let watcher = Watcher(), before = done
            let ticking = Task { while !Task.isCancelled { progress(min(1, Double(before + watcher.received) / all)); try? await Task.sleep(for: .milliseconds(100)) } }
            defer { ticking.cancel() }
            let packed: URL, response: URLResponse
            do { (packed, response) = try await session.download(from: source.appending(path: file.name + ".gz"), delegate: watcher) } catch {
                try Task.checkCancellation()
                throw SpeechError(tr("Не удалось скачать. Проверь интернет"))
            }
            defer { try? FileManager.default.removeItem(at: packed) }
            if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw SpeechError(tr("Не удалось скачать. Попробуй позже")) }
            guard Self.sum(of: packed) == file.sum else { throw SpeechError(tr("Файл скачался с ошибкой. Попробуй ещё раз")) }
            try unpack(packed, to: path(file))
            done += file.size
        }
        progress(1)
    }

    private static func sum(of file: URL) -> String? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func unpack(_ packed: URL, to place: URL) throws {
        let part = place.appendingPathExtension("part"), manager = FileManager.default
        defer { try? manager.removeItem(at: part) }
        guard let input = gzopen(packed.path(percentEncoded: false), "rb") else { throw SpeechError(tr("Файл скачался с ошибкой. Попробуй ещё раз")) }
        defer { gzclose(input) }
        guard manager.createFile(atPath: part.path(percentEncoded: false), contents: nil) else { throw SpeechError(tr("Не удалось записать файл на диск")) }
        let output = try FileHandle(forWritingTo: part)
        defer { try? output.close() }
        var buffer = [UInt8](repeating: 0, count: 1 << 18)
        while true {
            let count = gzread(input, &buffer, UInt32(buffer.count))
            guard count >= 0 else { throw SpeechError(tr("Файл скачался с ошибкой. Попробуй ещё раз")) }
            if count == 0 { break }
            do { try output.write(contentsOf: buffer[..<Int(count)]) } catch { throw SpeechError(tr("Не удалось записать файл на диск")) }
        }
        try? manager.removeItem(at: place)
        try manager.moveItem(at: part, to: place)
    }

    /// Сколько байт уже пришло: сам по себе async-вариант загрузки об этом не рассказывает.
    private final class Watcher: NSObject, URLSessionTaskDelegate, Sendable {
        private let task = OSAllocatedUnfairLock<URLSessionTask?>(uncheckedState: nil)
        var received: Int { task.withLockUnchecked { Int($0?.countOfBytesReceived ?? 0) } }
        func urlSession(_ session: URLSession, didCreateTask new: URLSessionTask) { task.withLockUnchecked { $0 = new } }
    }
}

/// Распознаёт речь на этом Mac. Звук живёт только в памяти и только до конца диктовки.
actor SpeechEngine {
    private let files: SpeechFiles, spoken: [String]
    private var models: [String: OpaquePointer] = [:]
    private var detector: OpaquePointer?
    private var session: OpaquePointer?
    private var audio: [Float] = []
    private var hint = (names: "", brands: "")
    /// Язык, на котором слушаем сейчас. С него же начнётся следующая диктовка.
    private(set) var language: String
    private var settled: [String] = [], open: [String] = []
    private var checked = 0
    private var failure = [CChar](repeating: 0, count: 512)

    static let rate = 16_000
    /// Сила подсказки. Подобрана на фразах для Mewshelf: слабее не помогает с названиями, сильнее портит обычные слова.
    private static let strength: Float = 2.5

    init(files: SpeechFiles, spoken: [String]) { (self.files, self.spoken, language) = (files, spoken, spoken.first ?? "en") }

    isolated deinit {
        tinyasr_session_free(session)
        models.values.forEach(tinyasr_free)
        tinylid_free(detector)
    }

    func start(names: String, brands: String) throws {
        hint = (names, brands)
        (audio, checked) = ([], 0)
        audio.reserveCapacity(Self.rate * 60)
        if detector == nil, spoken.count > 1 { try loadDetector() }
        try listen(in: language)
    }

    /// Новый кусок звука. Возвращает всё, что уже расслышано.
    func push(_ samples: [Float]) -> String {
        audio += samples
        take(samples.withUnsafeBufferPointer { tinyasr_session_push(session, $0.baseAddress, $0.count) })
        // Первые секунды язык ещё не ясен. Если угадали не тот, переслушиваем с начала: это доли секунды.
        if audio.count - checked >= Self.rate * 3 / 2, audio.count < Self.rate * 15 {
            checked = audio.count
            // Уже три секунды речи, а текста нет: язык точно не тот, верим самой осторожной догадке.
            let found = text.isEmpty && audio.count >= Self.rate * 3 ? guess()?.language : detect()
            if let found, found != language, (try? listen(in: found)) != nil { take(audio.withUnsafeBufferPointer { tinyasr_session_push(session, $0.baseAddress, $0.count) }) }
        }
        return text
    }

    /// Второй проход по всей записи точнее первого. Если он ничего не нашёл (совсем короткое слово), остаётся то, что было видно.
    func finish() -> String {
        take(tinyasr_session_finish(session))
        let live = text
        if let found = detect(), found != language, (try? model(for: found)) != nil { language = found }
        var final = (try? whole()) ?? ""
        if final.isEmpty, live.isEmpty { final = rescue() }
        forget()
        return final.isEmpty ? live : final
    }

    /// На чужом языке модель обычно молчит. Если речь была, а текста нет, пробуем остальные языки человека, чтобы фраза не пропала.
    private func rescue() -> String {
        guard let guess = guess()?.language else { return "" }
        let before = language
        for other in [guess] + spoken.filter({ $0 != guess }) where other != before {
            language = other
            if let text = try? whole(), !text.isEmpty { return text }
        }
        language = before
        return ""
    }

    func forget() {
        tinyasr_session_free(session)
        session = nil
        (audio, settled, open, hint) = ([], [], [], ("", ""))
    }

    /// Папки и теги человека вместе со словами самой Mewshelf на этом языке.
    private var names: String { [SpeechText.vocabulary[language] ?? "", hint.names].filter { !$0.isEmpty }.joined(separator: ", ") }

    private var text: String { SpeechText.clean(SpeechText.join(settled + open)) }

    private func listen(in language: String) throws {
        let model = try model(for: language)
        tinyasr_session_free(session)
        (session, settled, open) = (nil, [], [])
        guard let new = tinyasr_session_new(model, language, nil, 0, 0, &failure, failure.count) else { throw broken }
        (session, self.language) = (new, language)
        tinyasr_session_set_context(new, names, hint.brands, nil, Self.strength)
    }

    private func whole() throws -> String {
        guard !audio.isEmpty else { return "" }
        guard let file = tinyasr_file_new(try model(for: language), language, 0, &failure, failure.count) else { throw broken }
        defer { tinyasr_file_free(file) }
        tinyasr_file_set_context(file, names, hint.brands, nil, Self.strength)
        // Тишина по краям: без неё теряются слова в самом начале и в самом конце.
        let edge = [Float](repeating: 0, count: Self.rate / 2)
        for part in [edge, audio, edge] { part.withUnsafeBufferPointer { tinyasr_file_push(file, $0.baseAddress, $0.count) } }
        tinyasr_file_finish(file)
        var words: [String] = []
        while let piece = tinyasr_file_next(file) { words += Self.parse([Word].self, piece)?.map(\.text) ?? [] }
        return SpeechText.clean(SpeechText.join(words))
    }

    /// Язык записи, если в нём можно быть уверенными.
    private func detect() -> String? { guess().flatMap { $0.chance > SpeechText.doubt(from: language, to: $0.language) ? $0.language : nil } }

    /// Самый похожий из языков человека. nil, если речи в записи нет.
    private func guess() -> (language: String, chance: Float)? {
        guard spoken.count > 1, let detector else { return nil }
        var code = [CChar](repeating: 0, count: 32), chance: Float = 0
        let found = audio.withUnsafeBufferPointer { tinylid_detect(detector, $0.baseAddress, min($0.count, Self.rate * 60), spoken.joined(separator: ","), &code, code.count, &chance) }
        guard found == 1 else { return nil }
        return (String(decoding: code.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self), chance)
    }

    private func model(for language: String) throws -> OpaquePointer {
        let file = SpeechFiles.model(for: language, among: spoken)
        if let ready = models[file.name] { return ready }
        guard let new = tinyasr_load_file(files.path(file).path(percentEncoded: false), files.path(SpeechFiles.pauses).path(percentEncoded: false), &failure, failure.count) else { throw broken }
        var cores: Int32 = 0, size = MemoryLayout<Int32>.size
        sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0)
        tinyasr_set_threads(new, UInt32(min(4, max(1, cores))))
        models[file.name] = new
        return new
    }

    private func loadDetector() throws {
        let bytes = [UInt8](try Data(contentsOf: files.path(SpeechFiles.languages))), pauses = [UInt8](try Data(contentsOf: files.path(SpeechFiles.pauses)))
        guard let new = tinylid_load(bytes, bytes.count) else { throw broken }
        tinylid_set_vad(new, pauses, pauses.count)
        detector = new
    }

    private var broken: SpeechError { SpeechError(tr("Модель речи повреждена. Удали её в настройках и скачай снова")) }

    private struct Word: Decodable { let text: String }
    private struct Event: Decodable { let type: String; var words: [Word]?, open: [Word]?, tail: [Word]? }

    private static func parse<T: Decodable>(_ type: T.Type, _ json: UnsafePointer<CChar>?) -> T? { json.flatMap { try? JSONDecoder().decode(type, from: Data(String(cString: $0).utf8)) } }

    private func take(_ json: UnsafePointer<CChar>?) {
        for event in Self.parse([Event].self, json) ?? [] {
            switch event.type {
            case "commit": settled += (event.words ?? []).map(\.text)
            case "replace": settled = (event.words ?? []).map(\.text)
            case "partial": open = ((event.open ?? []) + (event.tail ?? [])).map(\.text)
            default: break
            }
        }
    }
}
