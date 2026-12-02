import Foundation

enum ScratchpadStoreError: LocalizedError {
	case unreadable(String)
	case unwritable(String)

	var errorDescription: String? {
		switch self {
		case .unreadable(let reason):
			return String(localized: "Your notes could not be read: \(reason)")
		case .unwritable(let reason):
			return String(localized: "Your notes could not be saved: \(reason)")
		}
	}
}

/// Scratchpad notes, kept as one JSON file in Application Support/Whispera/Notes. Edits are
/// saved shortly after they stop so typing never writes the file on every keystroke.
@MainActor
@Observable
final class ScratchpadStore {
	static let shared = ScratchpadStore(directory: ScratchpadStore.defaultDirectory())

	static func defaultDirectory() -> URL {
		FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
			.appendingPathComponent("Whispera", isDirectory: true)
			.appendingPathComponent("Notes", isDirectory: true)
	}

	private(set) var notes: [ScratchpadNote] = []
	/// The last load or save failure, for the scratchpad window to show once.
	var lastError: ScratchpadStoreError?

	@ObservationIgnored let fileURL: URL
	@ObservationIgnored private let directory: URL
	@ObservationIgnored private let now: () -> Date
	@ObservationIgnored private let autosaveDelay: Duration
	@ObservationIgnored private var autosaveTask: Task<Void, Never>?
	@ObservationIgnored private let logger = AppLogger.shared.general

	init(directory: URL, now: @escaping () -> Date = Date.init, autosaveDelay: Duration = .milliseconds(600)) {
		self.directory = directory
		self.fileURL = directory.appendingPathComponent("notes.json")
		self.now = now
		self.autosaveDelay = autosaveDelay
		load()
	}

	var sortedNotes: [ScratchpadNote] { ScratchpadText.sorted(notes) }

	func note(id: UUID) -> ScratchpadNote? {
		notes.first { $0.id == id }
	}

	@discardableResult
	func create(body: String = "") -> ScratchpadNote {
		let note = ScratchpadNote(body: body, createdAt: now())
		notes.append(note)
		scheduleSave()
		return note
	}

	func update(id: UUID, body: String) {
		guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].body != body else { return }
		notes[index].body = body
		notes[index].updatedAt = now()
		scheduleSave()
	}

	func append(_ text: String, to id: UUID) {
		guard let note = note(id: id) else { return }
		update(id: id, body: ScratchpadText.appending(text, to: note.body))
	}

	func togglePin(id: UUID) {
		guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
		notes[index].isPinned.toggle()
		scheduleSave()
	}

	func delete(id: UUID) {
		notes.removeAll { $0.id == id }
		scheduleSave()
	}

	/// Drops notes that were opened but never written in, so the list does not fill with blanks.
	func discardIfEmpty(id: UUID) {
		guard let note = note(id: id), note.isEmpty else { return }
		delete(id: id)
	}

	func load() {
		guard FileManager.default.fileExists(atPath: fileURL.path) else {
			notes = []
			return
		}
		do {
			let data = try Data(contentsOf: fileURL)
			notes = try JSONDecoder().decode([ScratchpadNote].self, from: data)
		} catch {
			logger.error("Scratchpad notes could not be read: \(error.localizedDescription)")
			// Keep the unreadable file so a later save never overwrites notes we failed to parse
			let backup = fileURL.deletingPathExtension().appendingPathExtension("unreadable.json")
			try? FileManager.default.removeItem(at: backup)
			try? FileManager.default.copyItem(at: fileURL, to: backup)
			lastError = .unreadable(error.localizedDescription)
			notes = []
		}
	}

	/// Writes pending edits now, e.g. when the window closes or the app quits.
	func saveNow() {
		autosaveTask?.cancel()
		autosaveTask = nil
		do {
			try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
			let encoder = JSONEncoder()
			encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
			try encoder.encode(notes).write(to: fileURL, options: .atomic)
		} catch {
			logger.error("Scratchpad notes could not be saved: \(error.localizedDescription)")
			lastError = .unwritable(error.localizedDescription)
		}
	}

	private func scheduleSave() {
		autosaveTask?.cancel()
		let delay = autosaveDelay
		autosaveTask = Task { @MainActor [weak self] in
			try? await Task.sleep(for: delay)
			guard !Task.isCancelled else { return }
			self?.saveNow()
		}
	}
}
