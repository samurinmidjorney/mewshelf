import AppKit
import CryptoKit

/// Папка, которую открыли паролем. Живёт только в памяти и исчезает, когда её закрывают.
struct OpenFolder {
    let key: SymmetricKey
    var items: [LockedItem]
}

/// Папки с паролем. Их закладки лежат в базе зашифрованными, отдельно от обычных, поэтому остальная Mewshelf о них не знает.
extension Library {
    enum Attempt: Equatable {
        case opened
        /// Пароль не подошёл. Сколько попыток осталось.
        case wrong(left: Int)
        /// Такого пароля не бывает: в нём не латинские буквы. Попытка не потрачена.
        case letters
        /// Пятая ошибка: папки больше нет.
        case deleted
        /// Проверить не получилось, это не ошибка человека.
        case failed
    }

    func isOpen(_ folder: String) -> Bool { openFolders[folder] != nil }
    func lockedItem(_ id: String, in folder: String) -> LockedItem? { openFolders[folder]?.items.first { $0.id == id } }

    // MARK: Замок

    /// Можно ли закрыть папку паролем: внутри неё не должно быть других папок, даже скрытых.
    func canLock(_ id: String) -> Bool { allFolders.first { $0.id == id }?.isPlain == true && !allFolders.contains { $0.parentID == id } }

    /// Закрывает обычную папку: её закладки шифруются и исчезают из всех списков. Сама папка остаётся открытой, пока её не закроют.
    func lock(_ id: String, password: String) async -> Bool {
        guard canLock(id), FolderLock.isAllowed(password), checking == nil else { return false }
        checking = id
        defer { checking = nil }
        let key = SymmetricKey(size: .bits256), closings = closings
        do {
            let lock = try await FolderLock.make(id, password: password, key: key, rounds: FolderLock.rounds)
            let items = try await hide(key: key, in: id, lock: lock) { [self] in canLock(id) ? allBookmarks.filter { $0.folderIDs.contains(id) } : nil }
            locks[id] = lock
            // Пока закладки шифровались, Mac мог уснуть: тогда папка сразу закрыта.
            if closings == self.closings { openFolders[id] = OpenFolder(key: key, items: Self.sorted(items)) }
            if let i = allFolders.firstIndex(where: { $0.id == id }) { allFolders[i].isLocked = true }
            // Папка из прежних версий пряталась по Touch ID. Двух замков на ней не нужно.
            if var folder = allFolders.first(where: { $0.id == id }), folder.isHidden { folder.isHidden = false; save(folder) }
            onLocked(Self.unseen(items), id)
            scrub()
            return true
        } catch {
            errorMessage = tr("Не удалось закрыть папку паролем. \(error.localizedDescription)")
            return false
        }
    }

    /// Проверяет пароль. Ошибку записываем до проверки: перезапуск Mewshelf посреди неё не даёт лишних попыток.
    func open(_ id: String, password: String) async -> Attempt {
        guard let lock = locks[id], !password.isEmpty, checking == nil else { return .failed }
        if isOpen(id) { return .opened }
        guard FolderLock.isTypable(password) else { return .letters }
        checking = id
        defer { checking = nil }
        let mistakes = lock.mistakes + 1, closings = closings
        guard write({ try store.setMistakes(mistakes, id) }) else { return .failed }
        let key: SymmetricKey?
        do { key = try await lock.open(password) } catch {
            setMistakes(lock.mistakes, id)
            errorMessage = tr("Не удалось проверить пароль. \(error.localizedDescription)")
            return .failed
        }
        guard locks[id] != nil else { return .failed }
        guard let key else {
            // Удаляем только сразу после настоящей ошибки, а не по одному числу в базе.
            locks[id]?.mistakes = mistakes
            guard mistakes >= FolderLock.limit else { return .wrong(left: FolderLock.limit - mistakes) }
            let name = allFolders.first { $0.id == id }?.name ?? ""
            guard destroy(id) else { return .failed }
            show(tr("Пароль не подошёл пять раз. Папка «\(name)» удалена вместе со ссылками"), seconds: 12)
            return .deleted
        }
        setMistakes(0, id)
        // Пока пароль проверялся, Mac уснул или человек всё закрыл.
        guard closings == self.closings else { return .failed }
        var sealed: [Store.Sealed] = []
        guard write({ sealed = try store.lockedItems(in: id) }) else { return .failed }
        let items = sealed.compactMap { row in (try? Seal.open(row.data, key, row.id)).flatMap { try? JSONDecoder().decode(LockedItem.self, from: $0) } }
        openFolders[id] = OpenFolder(key: key, items: Self.sorted(items))
        if items.count < sealed.count { errorMessage = tr("Часть закладок в этой папке не прочиталась: \(sealed.count - items.count). Они остались в базе как были.") }
        conceal(items)
        onLocked(Self.unseen(items), id)
        return .opened
    }

    private func setMistakes(_ count: Int, _ id: String) {
        if write({ try store.setMistakes(count, id) }) { locks[id]?.mistakes = count }
    }

    /// Закрывает одну папку или все сразу. Ключ и расшифрованные закладки исчезают из памяти.
    func closeFolders(_ id: String? = nil) {
        closings += 1
        guard !openFolders.isEmpty else { return }
        if let id { openFolders[id] = nil } else { openFolders = [:] }
        lockedImages.removeAllObjects()
        // За кнопкой «Отменить» могла стоять закладка из этой папки.
        dismissToast()
    }

    /// Удаляет папку с паролем вместе с закладками. Вернуть их нельзя: из копий Mewshelf они тоже уходят.
    @discardableResult
    func destroy(_ id: String) -> Bool {
        guard locks[id] != nil, write({ _ = try store.destroy(id) }) else { return false }
        openFolders[id] = nil
        locks[id] = nil
        lockedImages.removeAllObjects()
        dismissToast()
        allFolders.removeAll { $0.id == id }
        scrub()
        return true
    }

    /// Снимает пароль с открытой папки: закладки снова становятся обычными.
    func removeLock(_ id: String) async -> Bool {
        guard let open = openFolders[id], checking == nil else { return false }
        guard (try? store.lockedItems(in: id).count) == open.items.count else {
            errorMessage = tr("Пароль убрать нельзя: часть закладок в этой папке не прочиталась, и они бы пропали.")
            return false
        }
        checking = id
        defer { checking = nil }
        guard await reveal(open.items.map(\.id), of: id, to: id, removesLock: true) else { return false }
        locks[id] = nil
        openFolders[id] = nil
        lockedImages.removeAllObjects()
        if let i = allFolders.firstIndex(where: { $0.id == id }) { allFolders[i].isLocked = false }
        show(tr("Пароль убран, закладки снова обычные"))
        return true
    }

    /// Вычищает закрытое и удалённое из копий Mewshelf. Если прервать, продолжится при следующем запуске.
    func scrub(quietly: Bool = false) {
        Task {
            if await !store.scrub(), !quietly { errorMessage = tr("Папка в порядке, но вычистить её закладки из старых копий не получилось. Mewshelf попробует снова при следующем запуске. Копии лежат в папке Backups.") }
        }
    }

    /// Обмен с браузерами мог запомнить эти адреса, когда они лежали снаружи. Если такая закладка снаружи есть и сейчас, это память о ней.
    private func conceal(_ items: [LockedItem]) {
        var found = false
        if write({ found = try store.conceal(items.map(\.bookmark.url).filter { existing($0) == nil }) }), found { scrub() }
    }

    /// Ключи адресов из открытых сейчас папок. По ним обмен с браузерами видит, что такая закладка не новая.
    var openKeys: Set<String> { Set(openFolders.values.flatMap(\.items).map { URLTools.key($0.bookmark.url) }) }

    // MARK: Закладки внутри

    private static func sorted(_ items: [LockedItem]) -> [LockedItem] { items.sorted { $0.bookmark.createdAt > $1.bookmark.createdAt } }
    private static func unseen(_ items: [LockedItem]) -> [String] { items.filter { $0.bookmark.screenshot == nil && $0.bookmark.captureError == nil }.map(\.id) }

    private static func seal(_ item: LockedItem, _ key: SymmetricKey) throws -> Store.Sealed { (item.id, try Seal.close(JSONEncoder().encode(item), key, item.id)) }

    /// Шифрует обычные закладки и убирает их из базы. choose возвращает nil, если папка изменилась и закрывать её уже нельзя.
    private func hide(key: SymmetricKey, in folder: String, lock: FolderLock? = nil, _ choose: () -> [Bookmark]?) async throws -> [LockedItem] {
        func files(_ b: Bookmark) -> [Seal.File] {
            [(screenshotURL(b), "jpg"), (copyURL(b), "pdf")].compactMap { url, kind in
                url.flatMap { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) ? Seal.File(from: $0, to: store.lockedFile(b.id, kind), name: "\(b.id)-\(kind)") : nil }
            }
        }
        var ready: [String: [String]] = [:]
        do {
            // Пока файлы шифруются, у закладки мог появиться новый снимок. Тогда повторяем для неё.
            while true {
                guard let chosen = choose() else { throw CocoaError(.featureUnsupported) }
                let rest = chosen.filter { b in ready[b.id] != files(b).map(\.from.path) }
                if rest.isEmpty { break }
                try await Seal.close(rest.flatMap(files), key)
                for b in rest { ready[b.id] = files(b).map(\.from.path) }
            }
            let chosen = choose() ?? []
            let items = chosen.map { b in
                var hidden = b
                hidden.folderIDs.removeAll { $0 == folder }
                let kinds = files(b).map(\.name)
                hidden.screenshot = kinds.contains("\(b.id)-jpg") ? "jpg" : nil
                hidden.copy = kinds.contains("\(b.id)-pdf") ? "pdf" : nil
                return LockedItem(bookmark: hidden, text: pageText(b.id), materials: materials(b.id) ?? [])
            }
            let messages = quoting(chosen)
            try store.hide(items.map { try Self.seal($0, key) }, in: folder, lock: lock, messages: messages)
            let ids = Set(items.map(\.id))
            // Отмена прежнего действия вернула бы закладку в общий список.
            dismissToast()
            allBookmarks.removeAll { ids.contains($0.id) }
            store.removePlainFiles(ids)
            onHidden(items.map(\.id), messages)
            return items
        } catch {
            for id in ready.keys { store.removeLockedFiles(id) }
            throw error
        }
    }

    /// Перекладывает обычные закладки в открытую папку с паролем.
    func putAway(_ ids: [String], in folder: String) {
        guard let name = self.folder(folder)?.name else { return }
        guard let open = openFolders[folder] else { show(tr("Сначала открой папку «\(name)», потом переложи в неё закладки"), seconds: 5); return }
        let ids = ids.filter { bookmark($0) != nil }
        guard !ids.isEmpty else { return }
        Task {
            do {
                let items = try await hide(key: open.key, in: folder) { [self] in ids.compactMap(stored) }
                if isOpen(folder) { openFolders[folder]!.items = Self.sorted(openFolders[folder]!.items + items) }
                onLocked(Self.unseen(items), folder)
                scrub()
                show(items.count == 1 ? tr("Перемещено в «\(name)»") : tr("Перемещено в «\(name)»: \(items.count)"))
            } catch { errorMessage = tr("Не удалось сохранить изменения. \(error.localizedDescription)") }
        }
    }

    /// Достаёт закладки из открытой папки с паролем в обычную или в «Без папки».
    @discardableResult
    func takeOut(_ ids: [String], of folder: String, to target: String?) async -> Bool {
        guard isOpen(folder), checking == nil, target == nil || self.folder(target)?.isPlain == true else { return false }
        checking = folder
        defer { checking = nil }
        let count = ids.count
        guard await reveal(ids, of: folder, to: target, removesLock: false) else { return false }
        let name = self.folder(target)?.name ?? tr("Без папки")
        show(count == 1 ? tr("Перемещено в «\(name)»") : tr("Перемещено в «\(name)»: \(count)"))
        return true
    }

    private func reveal(_ ids: [String], of folder: String, to target: String?, removesLock: Bool) async -> Bool {
        guard let open = openFolders[folder] else { return false }
        let items = open.items.filter { ids.contains($0.id) }
        var names: [String: String] = [:], files: [Seal.File] = []
        for item in items {
            for (kind, there, isKept) in [("jpg", store.screenshots, item.bookmark.screenshot != nil), ("pdf", store.copies, item.bookmark.copy != nil)] where isKept {
                let from = store.lockedFile(item.id, kind), name = "\(item.id)-\(UUID().uuidString.prefix(8)).\(kind)"
                guard FileManager.default.fileExists(atPath: from.path(percentEncoded: false)) else { continue }
                names["\(item.id)-\(kind)"] = name
                files.append(Seal.File(from: from, to: there.appending(path: name), name: "\(item.id)-\(kind)"))
            }
        }
        func undo() { for file in files { try? FileManager.default.removeItem(at: file.to) } }
        do {
            try await Seal.open(files, open.key)
            // Папку успели закрыть или удалить: её закладки не должны оказаться снаружи.
            guard let now = openFolders[folder]?.items else { undo(); return false }
            // Пока файлы расшифровывались, в папку что-то добавили: вместе с замком оно бы пропало.
            if removesLock, Set(now.map(\.id)) != Set(ids) { undo(); return await reveal(now.map(\.id), of: folder, to: target, removesLock: true) }
            let known = Set(allFolders.filter(\.isPlain).map(\.id))
            var result: [String: Bookmark] = [:], texts: [String: String] = [:], materials: [String: [Material]] = [:]
            for item in items {
                var b = item.bookmark
                (b.screenshot, b.copy) = (names["\(b.id)-jpg"], names["\(b.id)-pdf"])
                b.folderIDs = (target.map { [$0] } ?? []) + (removesLock ? b.folderIDs.filter { known.contains($0) && $0 != target } : [])
                let key = URLTools.key(b.url)
                // Такой адрес уже есть среди обычных закладок: складываем две в одну, чтобы ничего не потерять.
                if let old = result[key] ?? existing(b.url) { result[key] = Self.merged(old, b) } else {
                    result[key] = b
                    if !item.text.isEmpty { texts[b.id] = item.text }
                    if !item.materials.isEmpty { materials[b.id] = item.materials }
                }
            }
            let bookmarks = Array(result.values)
            try store.reveal(items.map(\.id), as: bookmarks, texts: texts, materials: materials, folder: folder, removesLock: removesLock)
            let changed = Set(bookmarks.map(\.id)), used = Set(bookmarks.flatMap { [$0.screenshot, $0.copy].compactMap { $0 } })
            for file in files where !used.contains(file.to.lastPathComponent) { try? FileManager.default.removeItem(at: file.to) }
            for item in items { store.removeLockedFiles(item.id) }
            openFolders[folder]?.items.removeAll { ids.contains($0.id) }
            allBookmarks = (allBookmarks.filter { !changed.contains($0.id) } + bookmarks).sorted { $0.createdAt > $1.createdAt }
            return true
        } catch {
            undo()
            errorMessage = tr("Не удалось сохранить изменения. \(error.localizedDescription)")
            return false
        }
    }

    private static func merged(_ old: Bookmark, _ new: Bookmark) -> Bookmark {
        var b = old
        b.folderIDs += new.folderIDs.filter { !b.folderIDs.contains($0) }
        b.tags += new.tags.filter { !b.tags.contains($0) }
        if !new.note.isEmpty, !b.note.contains(new.note) { b.note = b.note.isEmpty ? new.note : b.note + "\n\n" + new.note }
        b.highlights += new.highlights.filter { h in !b.highlights.contains { $0.text == h.text } }
        if b.summary.isEmpty { b.summary = new.summary }
        b.screenshot = b.screenshot ?? new.screenshot
        b.copy = b.copy ?? new.copy
        b.remindAt = b.remindAt ?? new.remindAt
        return b
    }

    func addLocked(_ urls: [String], title: String?, to folder: String) -> (added: [Bookmark], known: [Bookmark]) {
        guard let open = openFolders[folder] else {
            show(tr("Сначала открой папку «\(self.folder(folder)?.name ?? "")», потом добавь ссылку"), seconds: 5)
            return ([], [])
        }
        var added: [LockedItem] = [], known: [Bookmark] = [], seen = Set<String>()
        for url in urls.compactMap(URLTools.normalize) where seen.insert(URLTools.key(url)).inserted {
            if let old = open.items.first(where: { URLTools.key($0.bookmark.url) == URLTools.key(url) }) { known.append(old.bookmark); continue }
            added.append(LockedItem(bookmark: Bookmark(url: url, title: title ?? URLTools.host(url))))
        }
        if !added.isEmpty {
            guard write({ try store.saveLocked(added.map { try Self.seal($0, open.key) }, in: folder) }) else { return ([], known) }
            openFolders[folder]!.items.insert(contentsOf: added, at: 0)
            conceal(added)
            onLocked(added.map(\.id), folder)
        }
        switch (added.count, known.count) {
        case (1, 0): show(tr("Закладка сохранена"))
        case (0, 1): show(tr("Такая закладка уже есть"))
        case (let a, let k) where a + k > 0: show(k > 0 ? tr("Сохранено: \(a), уже были: \(k)") : tr("Сохранено: \(a)"))
        default: show(tr("Не нашёл ссылку"))
        }
        return (added.map(\.bookmark), known)
    }

    /// Дополняет закладку в открытой папке. Если папку уже закрыли, ничего не делает: снимок сделаем в следующий раз.
    func fill(_ id: String, in folder: String, files: [String: Data] = [:], _ change: (inout LockedItem) -> Void) {
        guard let open = openFolders[folder], let i = open.items.firstIndex(where: { $0.id == id }) else { return }
        var item = open.items[i]
        change(&item)
        for (kind, data) in files {
            guard (try? Seal.close(data, open.key, "\(id)-\(kind)").write(to: store.lockedFile(id, kind), options: .atomic)) != nil else { continue }
            if kind == "jpg" { item.bookmark.screenshot = kind } else { item.bookmark.copy = kind }
        }
        guard write({ try store.saveLocked([Self.seal(item, open.key)], in: folder) }) else { return }
        if files["jpg"] != nil { lockedImages.removeAllObjects() }
        openFolders[folder]!.items[i] = item
    }

    func openLocked(_ id: String, in folder: String) {
        guard let item = lockedItem(id, in: folder), let url = URL(string: item.bookmark.url) else { return }
        NSWorkspace.shared.open(url)
        fill(id, in: folder) { $0.bookmark.openedAt = .now }
    }

    func deleteLocked(_ id: String, in folder: String) {
        guard let open = openFolders[folder], let item = lockedItem(id, in: folder) else { return }
        // Файлы держим зашифрованными, пока можно отменить.
        let files = ["jpg", "pdf"].compactMap { kind in (try? Data(contentsOf: store.lockedFile(id, kind))).map { (kind, $0) } }
        guard write({ try store.deleteLocked([id]) }) else { return }
        store.removeLockedFiles(id)
        openFolders[folder]!.items.removeAll { $0.id == id }
        show(tr("Закладка удалена")) { [self] in
            guard isOpen(folder), write({ try store.saveLocked([Self.seal(item, open.key)], in: folder) }) else { return }
            for (kind, data) in files { try? data.write(to: store.lockedFile(id, kind), options: .atomic) }
            openFolders[folder]!.items = Self.sorted(openFolders[folder]!.items + [item])
        }
    }

    /// Каждое слово должно найтись в названии, адресе, тегах, заметках или в тексте страницы.
    func lockedItems(in folder: String, query: String) -> [LockedItem] {
        let items = openFolders[folder]?.items ?? [], words = SearchTools.words(query)
        guard !words.isEmpty else { return items }
        return items.filter { item in
            let b = item.bookmark, texts = [b.title, b.url, b.summary, b.note, item.text] + b.tags + b.highlights.map(\.text)
            return words.allSatisfy { word in texts.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }
        }
    }

    /// Расшифрованный снимок или копия страницы. На диск он не попадает.
    func lockedData(_ id: String, _ kind: String, in folder: String) async -> Data? {
        guard let key = openFolders[folder]?.key else { return nil }
        let data = await Seal.read(store.lockedFile(id, kind), key, "\(id)-\(kind)")
        return isOpen(folder) ? data : nil
    }

    func lockedImage(_ id: String, in folder: String) async -> NSImage? {
        if let ready = lockedImages.object(forKey: id as NSString) { return ready }
        guard let data = await lockedData(id, "jpg", in: folder), let image = await Self.shrink(data), isOpen(folder) else { return nil }
        let result = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        lockedImages.setObject(result, forKey: id as NSString)
        return result
    }

    @concurrent nonisolated private static func shrink(_ data: Data) async -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 800, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }
    }
}
