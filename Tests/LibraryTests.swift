import Foundation
import Testing

struct LibraryTests {
    private func make() throws -> Library {
        try Library(store: Store(directory: FileManager.default.temporaryDirectory.appending(path: "mewshelf-tests/\(UUID().uuidString)")))
    }

    /// То, что на экране, всегда должно совпадать с тем, что лежит в базе.
    private func expectSaved(_ library: Library) throws {
        let saved = try library.store.bookmarks()
        #expect(Set(saved.map(\.url)) == Set(library.bookmarks.map(\.url)))
        for b in saved {
            let shown = try #require(library.bookmark(b.id))
            #expect(shown.folderIDs == b.folderIDs && shown.tags == b.tags && shown.suggestion == b.suggestion)
        }
        #expect(Set(try library.store.folders()) == Set(library.folders))
    }

    @Test func importsIntoExistingFolders() throws {
        let library = try make()
        library.save(Folder(name: "дизайн"))
        library.add(["https://swift.org"], folderID: nil)
        library.importItems([
            .init(url: "https://a.com/", title: "A", path: ["Дизайн", "Иконки"], tags: ["svg"], summary: "", createdAt: nil),
            .init(url: "https://b.com/", title: "B", path: ["Дизайн", "Иконки"], tags: [], summary: "Своё", createdAt: nil),
            .init(url: "http://www.swift.org/", title: "Повтор", path: [], tags: [], summary: "", createdAt: nil),
        ])
        #expect(library.folders.map(\.name).sorted() == ["Иконки", "дизайн"])
        #expect(library.bookmarks.count == 3)
        let design = try #require(library.folders.first { $0.name == "дизайн" })
        #expect(library.count(in: design) == 2)
        #expect(library.existing("https://b.com")?.summaryLocked == true)
        try expectSaved(library)
    }

    @Test func undoesDeletion() throws {
        let library = try make()
        let outer = Folder(name: "Внешняя"), inner = Folder(parentID: outer.id, name: "Внутренняя")
        library.save(outer)
        library.save(inner)
        let b = library.add(["https://a.com"], folderID: inner.id, tag: "x").added[0]
        library.setPageText("текст", for: b.id)

        library.deleteFolder(outer.id)
        #expect(library.folders.isEmpty && library.unsortedCount == 1)
        try expectSaved(library)
        library.toast?.undo?()
        #expect(library.folders.count == 2 && library.bookmark(b.id)?.folderIDs == [inner.id])
        try expectSaved(library)

        library.delete([b.id])
        #expect(library.bookmarks.isEmpty)
        library.toast?.undo?()
        #expect(library.bookmark(b.id)?.tags == ["x"] && library.pageText(b.id) == "текст")
        try expectSaved(library)
    }

    @Test func undoAfterFolderIsGone() throws {
        let library = try make()
        let folder = Folder(name: "Папка")
        library.save(folder)
        let b = library.add(["https://a.com"], folderID: folder.id).added[0]
        library.delete([b.id])
        let undo = library.toast?.undo
        library.deleteFolder(folder.id)
        undo?()
        #expect(library.errorMessage == nil && library.bookmark(b.id)?.folderIDs == [])
        try expectSaved(library)
    }

    @Test func acceptsSuggestions() throws {
        let library = try make()
        let ids = library.add(["https://a.com", "https://b.com"], folderID: nil).added.map(\.id)
        library.update(ids) { $0.suggestion = Suggestion(tags: ["swift"], newFolder: "Код") }
        #expect(library.reviewCount == 2)
        library.accept(ids)
        #expect(library.folders.map(\.name) == ["Код"])
        #expect(library.bookmarks.allSatisfy { $0.tags == ["swift"] && $0.folderIDs == [library.folders[0].id] && $0.suggestion == nil })
        try expectSaved(library)
        library.toast?.undo?()
        #expect(library.reviewCount == 2 && library.tagCounts.isEmpty)
        try expectSaved(library)
    }

    @Test func mergesTags() throws {
        let library = try make()
        let ids = library.add(["https://a.com", "https://b.com"], folderID: nil).added.map(\.id)
        library.addTags(["js", "Web"], to: [ids[0]])
        library.addTags(["javascript"], to: ids)
        library.update([ids[1]]) { $0.suggestion = Suggestion(tags: ["js", "новый"]) }
        library.replaceTags([TagMerge(keep: "javascript", merge: ["js"], reason: "")], message: "")
        #expect(library.bookmark(ids[1])?.suggestion?.tags == ["новый"])
        #expect(library.tagCounts == ["javascript": 2, "web": 1])
        library.toast?.undo?()
        #expect(library.tagCounts == ["javascript": 2, "web": 1, "js": 1])
        try expectSaved(library)
    }

    @Test func keepsFolderTreeValid() throws {
        let library = try make()
        let a = Folder(name: "A"), b = Folder(parentID: a.id, name: "B")
        library.save(a)
        library.save(b)
        library.moveFolder(a.id, into: b.id)
        #expect(library.folder(a.id)?.parentID == nil)
        library.moveFolder(b.id, into: nil)
        #expect(library.rows().map(\.depth) == [0, 0])
        try expectSaved(library)
    }

    @Test func searchesInRussian() throws {
        let library = try make()
        library.importItems([.init(url: "https://a.com/", title: "Красивые Шрифты", path: [], tags: ["дизайн"], summary: "", createdAt: nil)])
        #expect(library.visible(.all, query: "шрифт ДИЗ").count == 1)
        #expect(library.visible(.all, query: "шрифт код").isEmpty)
        #expect(library.visible(.tag("дизайн"), query: "").count == 1)
    }
}
