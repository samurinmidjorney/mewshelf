import AVFoundation
import CryptoKit
import Foundation
import Testing

/// Диктовка без микрофона и без настоящей модели: текст, загрузка файлов, звук и то, что видит человек.
@MainActor @Suite struct DictationTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "mewshelf-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func dictation(_ change: (Library) -> Void = { _ in }) throws -> (Dictation, FakeMicrophone, Library) {
        let library = try Library(store: Store(directory: folder())), microphone = FakeMicrophone()
        change(library)
        let dictation = Dictation(library: library)
        (dictation.source, dictation.isAllowed, dictation.spoken) = (microphone, { true }, { ["ru", "en"] })
        return (dictation, microphone, library)
    }

    /// Пустые файлы вместо моделей: этого хватает, чтобы дойти до микрофона.
    private func fill(_ dictation: Dictation) throws {
        try FileManager.default.createDirectory(at: dictation.files.folder, withIntermediateDirectories: true)
        for file in SpeechFiles.needed(for: dictation.spoken()) { try Data("нет".utf8).write(to: dictation.files.path(file)) }
    }

    @Test func picksSpokenLanguages() {
        #expect(SpeechText.spoken(system: ["ru-RU", "en-RU"], keyboards: ["en", "ru"], app: "en") == ["ru", "en"])
        #expect(SpeechText.spoken(system: ["zh-Hans-CN"], keyboards: [], app: "zh-Hans") == ["zh"])
        #expect(SpeechText.spoken(system: ["fr-FR"], keyboards: ["de"], app: "en") == ["fr", "en", "de"] && SpeechText.spoken(system: ["ja-JP"], keyboards: [], app: "") == ["en"])
        // Кириллица или латиница в системе, пишем всё равно латиницей.
        #expect(SpeechText.spoken(system: ["sr-RS", "sr-Latn-RS"], keyboards: ["sr"], app: "sr-Latn") == ["sr-Latn"])
    }

    @Test func changesCloseLanguagesCarefully() {
        #expect(SpeechText.doubt(from: "ru", to: "uk") > 0.8 && SpeechText.doubt(from: "uk", to: "ru") > 0.8 && SpeechText.doubt(from: "ru", to: "en") < 0.7)
    }

    @Test func putsWordsTogether() {
        #expect(SpeechText.join(["Найди", " ", "ссылку,", "пожалуйста"]) == "Найди ссылку, пожалуйста")
        #expect(SpeechText.join(["打开", "设计", "Figma", "文件夹"]) == "打开设计Figma文件夹")
        #expect(SpeechText.clean("Найди ссылку... ") == "Найди ссылку" && SpeechText.clean("Что это…") == "Что это" && SpeechText.clean("Что это?") == "Что это?")
        #expect(SpeechText.clean("Создай папку.") == "Создай папку" && SpeechText.clean("Создай папку. Назови её Дом.") == "Создай папку. Назови её Дом." && SpeechText.clean("打开文件夹。") == "打开文件夹")
        #expect(SpeechText.append("про сад", to: "Найди") == "Найди про сад" && SpeechText.append("про сад", to: "Найди ") == "Найди про сад" && SpeechText.append("сад", to: "") == "сад")
    }

    @Test func hintsNamesButNeverLockedOnes() async throws {
        FolderLock.rounds = 50
        let (dictation, _, library) = try dictation {
            $0.save(Folder(id: "open", name: "Рецепты"))
            $0.save(Folder(id: "secret", name: "Личное"))
            $0.add(["https://a.test/1"], title: "Figma tips", folderID: "open")
            $0.add(["https://a.test/2"], title: "Zanzibar tickets", folderID: "secret")
        }
        #expect(dictation.hint.names.contains("Рецепты") && dictation.hint.brands.contains("Figma"))
        #expect(await library.lock("secret", password: "tulip river 42"))
        #expect(!dictation.hint.names.contains("Личное") && !dictation.hint.brands.contains("Zanzibar"), "закрытое паролем не попадает даже в подсказку")
    }

    @Test func downloadsOnlyWholeFiles() async throws {
        let place = try folder(), shelf = try folder(), text = Data(repeating: 65, count: 300_000)
        let plain = shelf.appending(path: "a.bin")
        try text.write(to: plain)
        let zip = Process()
        (zip.executableURL, zip.arguments) = (URL(filePath: "/usr/bin/gzip"), ["-k", plain.path])
        try zip.run(); zip.waitUntilExit()
        let packed = try Data(contentsOf: shelf.appending(path: "a.bin.gz")), sum = SHA256.hash(data: packed).map { String(format: "%02x", $0) }.joined()
        let files = SpeechFiles(folder: place.appending(path: "Speech"), source: shelf.appending(path: "/"))
        let good = SpeechFiles.File(name: "a.bin", size: packed.count, sum: sum), bad = SpeechFiles.File(name: "a.bin", size: packed.count, sum: "0")
        await #expect(throws: SpeechError.self) { try await files.download([bad]) { _ in } }
        #expect(files.size == 0, "испорченный файл не остаётся на диске")
        try await files.download([good]) { _ in }
        #expect(try Data(contentsOf: files.path(good)) == text && files.size == text.count)
        await #expect(throws: SpeechError.self) { try await files.download([.init(name: "b.bin", size: 1, sum: sum)]) { _ in } }
        try files.remove()
        #expect(files.size == 0)
        try files.remove()
    }

    @Test func asksForTheModelFirst() async throws {
        let (dictation, microphone, _) = try dictation()
        dictation.toggle(draft: "Найди") { _ in Issue.record("текст не меняется") }
        #expect(dictation.question == .model && dictation.stage == .idle && dictation.weight > 30_000_000)
        #expect(microphone.starts == 0, "без модели микрофон не включается")
    }

    @Test func asksForTheMicrophone() async throws {
        let (dictation, microphone, _) = try dictation()
        try fill(dictation)
        dictation.isAllowed = { false }
        dictation.toggle(draft: "") { _ in }
        #expect(dictation.isOn)
        #expect(await settled(dictation))
        #expect(dictation.question == .microphone && microphone.starts == 0)
    }

    @Test func survivesABrokenModel() async throws {
        let (dictation, microphone, library) = try dictation()
        try fill(dictation)
        dictation.toggle(draft: "") { _ in Issue.record("писать нечего") }
        #expect(await settled(dictation))
        #expect(microphone.starts == 1 && !microphone.isOn, "микрофон выключен")
        #expect(library.toast?.text.isEmpty == false)
        try dictation.removeModels()
        #expect(dictation.size == 0 && dictation.weight > 0)
    }

    @Test func cancelsBeforeItStarts() async throws {
        let (dictation, microphone, _) = try dictation()
        try fill(dictation)
        var text = "Найди"
        dictation.toggle(draft: text) { text = $0 }
        dictation.cancel(restoring: true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(dictation.stage == .idle && microphone.starts == 0 && text == "Найди")
        #expect(await dictation.finish() == false || dictation.stage == .idle)
    }

    @Test func turnsAnyMicrophoneIntoOneFormat() throws {
        for (rate, channels) in [(48_000.0, 1), (44_100.0, 2), (16_000.0, 1), (24_000.0, 1)] {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels))), resampler = try #require(Resampler(from: format))
            var all: [Float] = []
            for part in 0..<20 {
                let count = Int(rate / 10), buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
                buffer.frameLength = AVAudioFrameCount(count)
                for c in 0..<channels { for i in 0..<count { buffer.floatChannelData![c][i] = sin(Float(part * count + i) / Float(rate) * 440 * 2 * .pi) * 0.5 } }
                all += resampler.convert(buffer)
            }
            #expect(abs(all.count - 32_000) < 400, "две секунды звука остаются двумя секундами: \(rate), \(all.count)")
            let crossings = zip(all, all.dropFirst()).count { $0 < 0 && $1 >= 0 }
            #expect(abs(crossings - 880) < 12, "тон не меняется: \(rate), \(crossings)")
        }
    }

    private func settled(_ dictation: Dictation) async -> Bool {
        for _ in 0..<200 { if !dictation.isOn { return true }; try? await Task.sleep(for: .milliseconds(10)) }
        return false
    }
}

private final class FakeMicrophone: SpeechSource {
    var starts = 0, isOn = false
    func start(_ take: @escaping @Sendable ([Float]) -> Void, ended: @escaping @Sendable () -> Void) throws { (starts, isOn) = (starts + 1, true) }
    func stop() { isOn = false }
}
