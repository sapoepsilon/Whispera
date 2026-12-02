import Foundation
import Testing

@testable import Whispera

struct ScratchpadTitleTests {
	@Test func titleIsTheFirstLineWithText() {
		#expect(ScratchpadText.title(for: "\n\n  Groceries for Sunday  \nmilk\neggs") == "Groceries for Sunday")
	}

	@Test func emptyBodyIsUntitled() {
		#expect(ScratchpadText.title(for: "") == ScratchpadText.untitled)
		#expect(ScratchpadText.title(for: "  \n\t\n") == ScratchpadText.untitled)
	}

	@Test func markdownMarkersAreNotPartOfTheTitle() {
		#expect(ScratchpadText.title(for: "## Meeting notes") == "Meeting notes")
		#expect(ScratchpadText.title(for: "- [ ] call the bank") == "call the bank")
		#expect(ScratchpadText.title(for: "> quoted idea") == "quoted idea")
		#expect(ScratchpadText.title(for: "#\nreal title") == "real title")
	}

	@Test func longTitlesAreTruncatedWithAnEllipsis() {
		let title = ScratchpadText.title(for: String(repeating: "word ", count: 40))
		#expect(title.count <= ScratchpadText.maxTitleLength)
		#expect(title.hasSuffix("…"))
	}

	@Test func noteTitleFollowsItsBody() {
		var note = ScratchpadNote(body: "First idea")
		#expect(note.title == "First idea")
		note.body = "Renamed\nrest"
		#expect(note.title == "Renamed")
	}
}

struct ScratchpadTextTests {
	@Test func appendingAddsASpaceOnlyWhenNeeded() {
		#expect(ScratchpadText.appending("world", to: "hello") == "hello world")
		#expect(ScratchpadText.appending("world", to: "hello\n") == "hello\nworld")
		#expect(ScratchpadText.appending(" world ", to: "") == "world")
		#expect(ScratchpadText.appending("   ", to: "keep") == "keep")
	}

	@Test func markdownExportEndsInOneNewline() {
		let note = ScratchpadNote(body: "# Title\n\nbody\n\n\n")
		#expect(ScratchpadText.markdown(for: note) == "# Title\n\nbody\n")
	}

	@Test func exportFileNameIsSafe() {
		#expect(ScratchpadText.exportFileName(for: ScratchpadNote(body: "a/b: c?\nmore")) == "a b  c.md")
		#expect(ScratchpadText.exportFileName(for: ScratchpadNote(body: "")) == ScratchpadText.untitled + ".md")
	}
}

struct ScratchpadSearchTests {
	private let notes = [
		ScratchpadNote(body: "Groceries\nmilk, eggs, café au lait"),
		ScratchpadNote(body: "Project ideas\nvoice notes app"),
		ScratchpadNote(body: "Call mom"),
	]

	@Test func emptyQueryReturnsEverything() {
		#expect(ScratchpadText.filter(notes, query: "  ").count == 3)
	}

	@Test func matchesTitlesAndBodiesIgnoringCaseAndAccents() {
		#expect(ScratchpadText.filter(notes, query: "PROJECT").map(\.title) == ["Project ideas"])
		#expect(ScratchpadText.filter(notes, query: "cafe").map(\.title) == ["Groceries"])
		#expect(ScratchpadText.filter(notes, query: "voice").map(\.title) == ["Project ideas"])
	}

	@Test func everyWordMustMatch() {
		#expect(ScratchpadText.filter(notes, query: "milk eggs").map(\.title) == ["Groceries"])
		#expect(ScratchpadText.filter(notes, query: "milk mom").isEmpty)
	}

	@Test func pinnedNotesSortFirstThenMostRecent() {
		let old = Date(timeIntervalSince1970: 1_000)
		let new = Date(timeIntervalSince1970: 2_000)
		let a = ScratchpadNote(body: "a", createdAt: old)
		let b = ScratchpadNote(body: "b", createdAt: new)
		let c = ScratchpadNote(body: "c", isPinned: true, createdAt: old)
		#expect(ScratchpadText.sorted([a, b, c]).map(\.body) == ["c", "b", "a"])
	}
}

@MainActor
struct ScratchpadStoreTests {
	private func makeDirectory() -> URL {
		FileManager.default.temporaryDirectory
			.appendingPathComponent("ScratchpadStoreTests-\(UUID().uuidString)", isDirectory: true)
	}

	@Test func notesSurviveASaveAndReload() throws {
		let directory = makeDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }

		let store = ScratchpadStore(directory: directory)
		let first = store.create(body: "First note")
		let second = store.create(body: "Second")
		store.togglePin(id: second.id)
		store.append("more words", to: first.id)
		store.saveNow()

		let reloaded = ScratchpadStore(directory: directory)
		#expect(reloaded.notes.count == 2)
		#expect(reloaded.note(id: first.id)?.body == "First note more words")
		#expect(reloaded.note(id: second.id)?.isPinned == true)
		#expect(reloaded.sortedNotes.first?.id == second.id)
		#expect(reloaded.note(id: first.id)?.createdAt == store.note(id: first.id)?.createdAt)
	}

	@Test func deleteAndDiscardEmptyAreSaved() throws {
		let directory = makeDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }

		let store = ScratchpadStore(directory: directory)
		let keep = store.create(body: "keep")
		let gone = store.create(body: "gone")
		let blank = store.create()
		store.delete(id: gone.id)
		store.discardIfEmpty(id: blank.id)
		store.discardIfEmpty(id: keep.id)
		store.saveNow()

		#expect(ScratchpadStore(directory: directory).notes.map(\.id) == [keep.id])
	}

	@Test func autosaveWritesAfterEditsStop() async throws {
		let directory = makeDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }

		let store = ScratchpadStore(directory: directory, autosaveDelay: .milliseconds(20))
		let note = store.create(body: "draft")
		store.update(id: note.id, body: "final")
		for _ in 0..<100 where !FileManager.default.fileExists(atPath: store.fileURL.path) {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(ScratchpadStore(directory: directory).note(id: note.id)?.body == "final")
	}

	@Test func anUnreadableFileIsKeptAndReported() throws {
		let directory = makeDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		try Data("not json".utf8).write(to: directory.appendingPathComponent("notes.json"))

		let store = ScratchpadStore(directory: directory)
		#expect(store.notes.isEmpty)
		#expect(store.lastError != nil)
		#expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("notes.unreadable.json").path))
	}
}

struct ScratchpadShortcutTests {
	private func makeDefaults() -> UserDefaults {
		let suite = "ScratchpadShortcutTests-\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defaults.removePersistentDomain(forName: suite)
		return defaults
	}

	@Test func unsetByDefaultAndRecordable() {
		let settings = ScratchpadShortcutSettings(defaults: makeDefaults())
		#expect(settings.shortcut.isEmpty)
		#expect(!settings.isEnabled)
		settings.shortcut = "⌃⌥N"
		#expect(settings.isEnabled)
		settings.shortcut = ""
		#expect(!settings.isEnabled)
	}

	@Test func clashesWithOtherWhisperaShortcutsAreReported() {
		let defaults = makeDefaults()
		#expect(ScratchpadShortcutSettings.conflictingShortcut(for: "⌥S", defaults: defaults) == nil)
		#expect(ScratchpadShortcutSettings.conflictingShortcut(for: "⌥⌘R", defaults: defaults) == "⌥⌘R")
		defaults.set("⌥S", forKey: ShortcutDefaults.fileSelectionKey)
		#expect(ScratchpadShortcutSettings.conflictingShortcut(for: "⌥S", defaults: defaults) == "⌥S")
	}
}
