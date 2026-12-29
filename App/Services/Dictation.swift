import AppKit
import AVFoundation
@preconcurrency import Carbon
import Observation

/// Откуда идёт звук: 16 кГц, один канал, кусками примерно по 0,1 с. Проверки подставляют сюда запись вместо микрофона.
protocol SpeechSource: AnyObject {
    func start(_ take: @escaping @Sendable ([Float]) -> Void, ended: @escaping @Sendable () -> Void) throws
    func stop()
}

/// Диктовка в чат: слушает микрофон, показывает текст по ходу речи, а в конце заменяет его более точным.
@Observable
final class Dictation {
    enum Stage: Equatable { case idle, downloading(Double), starting, listening, finishing }
    /// Что нужно от человека, прежде чем диктовка заработает.
    enum Question { case model, microphone }

    private(set) var stage = Stage.idle
    /// Громкость от 0 до 1: по ней видно, что Mewshelf слышит.
    private(set) var level: CGFloat = 0
    private(set) var problem: String?
    var question: Question?
    /// Последний текст, который поставила диктовка. Если в поле другой, значит человек печатает сам.
    @ObservationIgnored private(set) var written = ""
    @ObservationIgnored let files: SpeechFiles
    @ObservationIgnored var source: any SpeechSource = Microphone()
    @ObservationIgnored var isAllowed: () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) }
    @ObservationIgnored var spoken: () -> [String] = { SpeechText.spoken(system: Locale.preferredLanguages, keyboards: Microphone.keyboards, app: AppLanguage.current) }
    @ObservationIgnored private let library: Library
    @ObservationIgnored private var engine: SpeechEngine?
    /// Сколько места занимает скачанная модель.
    private(set) var size = 0
    @ObservationIgnored private var draft = ""
    @ObservationIgnored private var write: (String) -> Void = { _ in }
    @ObservationIgnored private var feed: AsyncStream<[Float]>.Continuation?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var resting: Task<Void, Never>?

    /// Сколько секунд тишины ждать, прежде чем выключить микрофон самим, и сколько длится самая долгая диктовка.
    private static let patience = 6.0, firstPatience = 10.0, longest = 300.0

    init(library: Library, files: SpeechFiles? = nil) {
        self.library = library
        self.files = files ?? SpeechFiles(folder: library.store.directory.appending(path: "Speech"))
        size = self.files.size
    }

    var isOn: Bool { stage == .starting || stage == .listening || stage == .finishing }
    var isDownloading: Bool { if case .downloading = stage { true } else { false } }
    /// Сколько придётся скачать.
    var weight: Int { files.missing(for: spoken()).reduce(0) { $0 + $1.size } }

    func toggle(draft: String, write: @escaping (String) -> Void) {
        switch stage {
        case .idle: start(draft, write)
        case .downloading: question = .model
        case .starting: cancel()
        case .listening: Task { await finish() }
        case .finishing: break
        }
    }

    private func start(_ draft: String, _ write: @escaping (String) -> Void) {
        (self.draft, self.write, written, problem) = (draft, write, draft, nil)
        guard weight == 0 else { question = .model; return }
        stage = .starting
        resting?.cancel()
        let previous = task
        task = Task { await previous?.value; if !Task.isCancelled { await listen() } }
    }

    private func listen() async {
        guard await isAllowed() else {
            if !Task.isCancelled { (stage, question) = (.idle, .microphone) }
            return
        }
        guard !Task.isCancelled else { return }
        let (sound, feed) = AsyncStream.makeStream(of: [Float].self), engine = engine ?? SpeechEngine(files: files, spoken: spoken())
        (self.feed, self.engine) = (feed, engine)
        do {
            // Микрофон включаем раньше модели, чтобы не потерять первое слово.
            try source.start({ feed.yield($0) }, ended: { feed.finish() })
            stage = .listening
            let hint = hint
            try await engine.start(names: hint.names, brands: hint.brands)
        } catch {
            guard !Task.isCancelled else { return }
            close()
            self.engine = nil
            stage = .idle
            library.show(error.localizedDescription)
            return
        }
        var said = "", heard = 0.0, quiet = 0.0
        for await samples in sound {
            let text = await engine.push(samples), seconds = Double(samples.count) / Double(SpeechEngine.rate)
            if Task.isCancelled { break }
            if stage == .listening { level = Self.level(samples) }
            (heard, quiet) = (heard + seconds, text == said ? quiet + seconds : 0)
            if text != said { said = text; put(text) }
            if quiet > (said.isEmpty ? Self.firstPatience : Self.patience) || heard > Self.longest { close() }
        }
        guard !Task.isCancelled else { await engine.forget(); return }
        close()
        stage = .finishing
        let text = await engine.finish()
        guard !Task.isCancelled else { return }
        if text.isEmpty { if heard > 1.5 { library.show(tr("Ничего не слышно. Проверь микрофон")) } } else { put(text) }
        stage = .idle
        rest()
    }

    private func put(_ text: String) {
        written = text.isEmpty ? draft : SpeechText.append(text, to: draft)
        write(written)
    }

    /// Человек договорил. Возвращается, когда в поле уже окончательный текст. false значит, что диктовку отменили.
    @discardableResult
    func finish() async -> Bool {
        if stage == .starting { cancel(); return true }
        let current = task
        if stage == .listening {
            stage = .finishing
            // Конец последнего слова ещё в пути от микрофона.
            try? await Task.sleep(for: .milliseconds(150))
            close()
        }
        await current?.value
        return current?.isCancelled != true
    }

    /// Выключает микрофон, не дожидаясь текста. По Esc поле становится таким, каким было до диктовки.
    func cancel(restoring: Bool = false) {
        guard isOn else { return }
        task?.cancel()
        close()
        stage = .idle
        if restoring { written = draft; write(draft) }
        rest()
    }

    private func close() {
        source.stop()
        feed?.finish()
        (feed, level) = (nil, 0)
    }

    /// Каждая модель занимает около 50 МБ памяти. Через три минуты без диктовки отпускаем её.
    private func rest() {
        resting?.cancel()
        resting = Task { try? await Task.sleep(for: .seconds(180)); if !Task.isCancelled, !isOn { engine = nil } }
    }

    /// Из настроек модель просто скачивается. Из чата после загрузки сразу начинается диктовка.
    func download() {
        guard stage == .idle else { return }
        let isAsked = question == .model
        (stage, problem) = (.downloading(0), nil)
        loading = Task {
            do {
                try await files.download(files.missing(for: spoken())) { part in Task { @MainActor in if self.isDownloading { self.stage = .downloading(part) } } }
                (stage, size) = (.idle, files.size)
                // Окошко ещё открыто: человек ждёт, чтобы начать говорить.
                if question == .model { question = nil; start(draft, write) }
            } catch {
                (stage, size) = (.idle, files.size)
                if !Task.isCancelled { problem = error.localizedDescription; if isAsked { question = .model } }
            }
        }
    }

    func stopDownload() { loading?.cancel() }

    func removeModels() throws {
        guard stage == .idle else { return }
        engine = nil
        try files.remove()
        size = files.size
    }

    /// Закрытые и скрытые папки не попадают даже сюда.
    var hint: (names: String, brands: String) {
        SpeechText.hint(folders: library.folders.filter { !library.isSecret(folder: $0.id) }.map(\.name),
                        tags: library.shareableTags.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key),
                        titles: library.shareable.sorted { $0.createdAt > $1.createdAt }.prefix(300).map(\.title))
    }

    private static func level(_ samples: [Float]) -> CGFloat {
        guard !samples.isEmpty else { return 0 }
        let power = samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)
        return CGFloat(min(1, max(0, (10 * log10(max(power, 1e-9)) + 52) / 36)))
    }
}

/// Микрофон Mac. Приводит звук к виду, который понимает модель.
final class Microphone: SpeechSource {
    private var engine: AVAudioEngine?
    private var watching: [any NSObjectProtocol] = []
    private var restarts = 0

    func start(_ take: @escaping @Sendable ([Float]) -> Void, ended: @escaping @Sendable () -> Void) throws {
        restarts = 0
        try begin(take, ended)
    }

    private func begin(_ take: @escaping @Sendable ([Float]) -> Void, _ ended: @escaping @Sendable () -> Void) throws {
        stop()
        guard AVCaptureDevice.default(for: .audio) != nil else { throw SpeechError(tr("Микрофон не найден")) }
        let engine = AVAudioEngine(), format = engine.inputNode.outputFormat(forBus: 0)
        guard let resampler = Resampler(from: format) else { throw SpeechError(tr("Микрофон не найден")) }
        Self.tap(engine.inputNode, format, resampler, take)
        engine.prepare()
        do { try engine.start() } catch { throw SpeechError(tr("Микрофон не включился. Попробуй ещё раз")) }
        self.engine = engine
        // Беспроводные наушники при включении меняют формат звука, а отключённые уступают место другому микрофону: начинаем слушать заново.
        // Если не вышло или Mac засыпает, заканчиваем с тем, что успели услышать.
        watching = [NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.engine != nil else { return }
                self.restarts += 1
                if self.restarts > 3 || (try? self.begin(take, ended)) == nil { self.stop(); ended() }
            }
        },
                    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { _ in ended() }]
    }

    func stop() {
        watching.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        watching = []
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    /// Звук приходит в своём потоке, поэтому замыкание не должно принадлежать главному.
    nonisolated private static func tap(_ node: AVAudioInputNode, _ format: AVAudioFormat, _ resampler: Resampler, _ take: @escaping @Sendable ([Float]) -> Void) {
        node.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) { buffer, _ in
            let samples = resampler.convert(buffer)
            if !samples.isEmpty { take(samples) }
        }
    }

    /// Основные языки включённых раскладок клавиатуры.
    static var keyboards: [String] {
        let kind = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource] as CFDictionary
        let list = TISCreateInputSourceList(kind, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        return list.compactMap { source in
            guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return nil }
            return (Unmanaged<CFArray>.fromOpaque(raw).takeUnretainedValue() as? [String])?.first
        }
    }
}

/// Любой формат микрофона → 16 кГц, один канал. Живёт в одном потоке, потоке звука.
nonisolated final class Resampler: @unchecked Sendable {
    private let converter: AVAudioConverter, mono: AVAudioFormat, target: AVAudioFormat

    init?(from format: AVAudioFormat) {
        guard format.sampleRate > 0, format.channelCount > 0, let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
              let target = AVAudioFormat(standardFormatWithSampleRate: Double(SpeechEngine.rate), channels: 1), let converter = AVAudioConverter(from: mono, to: target) else { return nil }
        (self.mono, self.target, self.converter) = (mono, target, converter)
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let count = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        guard count > 0, let input = buffer.floatChannelData, let flat = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength), let one = flat.floatChannelData?[0] else { return [] }
        flat.frameLength = buffer.frameLength
        // У звуковых карт микрофон может быть в любом канале, поэтому складываем все.
        for i in 0..<count {
            var sum: Float = 0
            for c in 0..<channels { sum += buffer.format.isInterleaved ? input[0][i * channels + c] : input[c][i] }
            one[i] = sum / Float(channels)
        }
        let room = AVAudioFrameCount(Double(count) * target.sampleRate / mono.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: room) else { return [] }
        nonisolated(unsafe) var rest: AVAudioPCMBuffer? = flat
        converter.convert(to: output, error: nil) { _, status in
            status.pointee = rest == nil ? .noDataNow : .haveData
            defer { rest = nil }
            return rest
        }
        return output.floatChannelData.map { Array(UnsafeBufferPointer(start: $0[0], count: Int(output.frameLength))) } ?? []
    }
}
