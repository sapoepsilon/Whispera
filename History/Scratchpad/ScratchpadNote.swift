import Foundation

/// One quick voice note. The title is never stored: it is always the first line of the body,
/// so renaming a note is just editing its first line.
struct ScratchpadNote: Codable, Identifiable, Equatable, Sendable {
	var id: UUID
	var body: String
	var isPinned: Bool
	var createdAt: Date
	var updatedAt: Date

	init(id: UUID = UUID(), body: String = "", isPinned: Bool = false, createdAt: Date = Date(), updatedAt: Date? = nil) {
		self.id = id
		self.body = body
		self.isPinned = isPinned
		self.createdAt = createdAt
		self.updatedAt = updatedAt ?? createdAt
	}

	var title: String { ScratchpadText.title(for: body) }

	var isEmpty: Bool { body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Pure text rules for the scratchpad, kept apart from the store and the views so they can be tested.
enum ScratchpadText {
	static let maxTitleLength = 60
	static let untitled = String(localized: "New Note")

	/// The first line with text in it, without Markdown heading, list or quote markers.
	static func title(for body: String) -> String {
		let firstLine =
			body.split(whereSeparator: \.isNewline)
			.lazy
			.map { stripMarkdownPrefix(String($0)) }
			.first { !$0.isEmpty }
		guard let firstLine else { return untitled }
		guard firstLine.count > maxTitleLength else { return firstLine }
		return String(firstLine.prefix(maxTitleLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
	}

	private static func stripMarkdownPrefix(_ line: String) -> String {
		var text = line.trimmingCharacters(in: .whitespaces)
		// "#", "##", "- ", "* ", "> " and "- [ ] " prefixes are formatting, not title text
		while let first = text.first, "#>-*+".contains(first) {
			text.removeFirst()
			text = text.trimmingCharacters(in: .whitespaces)
		}
		for box in ["[ ]", "[x]", "[X]"] where text.hasPrefix(box) {
			text = String(text.dropFirst(box.count)).trimmingCharacters(in: .whitespaces)
		}
		return text
	}

	/// Appends a dictation to a note without gluing it to the previous word.
	static func appending(_ insertion: String, to existing: String) -> String {
		let addition = insertion.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !addition.isEmpty else { return existing }
		guard let last = existing.last else { return addition }
		return existing + (last.isWhitespace ? "" : " ") + addition
	}

	/// Pinned notes first, then the most recently edited.
	static func sorted(_ notes: [ScratchpadNote]) -> [ScratchpadNote] {
		notes.sorted { lhs, rhs in
			if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
			if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
			return lhs.id.uuidString < rhs.id.uuidString
		}
	}

	/// Notes whose title or body contains every word of the query, ignoring case and accents.
	static func filter(_ notes: [ScratchpadNote], query: String) -> [ScratchpadNote] {
		let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
		guard !terms.isEmpty else { return notes }
		return notes.filter { note in
			let haystack = note.title + "\n" + note.body
			return terms.allSatisfy {
				haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
			}
		}
	}

	/// The note as a Markdown file: its body, ending in exactly one newline.
	static func markdown(for note: ScratchpadNote) -> String {
		let trimmed = note.body.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
		return trimmed + "\n"
	}

	/// A file name for exporting the note, safe on every file system Finder writes to.
	static func exportFileName(for note: ScratchpadNote) -> String {
		let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
		let cleaned = note.title
			.components(separatedBy: illegal).joined(separator: " ")
			.replacingOccurrences(of: "…", with: "")
			.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
		let base = cleaned.isEmpty || note.isEmpty ? untitled : cleaned
		return base + ".md"
	}
}
