import Foundation
import UniformTypeIdentifiers

enum DictionaryTransferFormat: String, CaseIterable {
	case json, csv

	init?(url: URL) {
		self.init(rawValue: url.pathExtension.lowercased())
	}

	var contentType: UTType {
		switch self {
		case .json: return .json
		case .csv: return .commaSeparatedText
		}
	}
}

struct DictionaryImportItem: Equatable {
	var word: String
	var replacement: String?
}

/// What an import did, for the alert that follows it.
struct DictionaryImportReport: Equatable {
	var added = 0
	var duplicates = 0
	var invalid = 0
	var overLimit = 0

	var message: String {
		var parts = [String(localized: "Added \(added).")]
		if duplicates > 0 { parts.append(String(localized: "Skipped \(duplicates) already in your lists.")) }
		if invalid > 0 { parts.append(String(localized: "Skipped \(invalid) empty or too long.")) }
		if overLimit > 0 {
			parts.append(String(localized: "Skipped \(overLimit) over the \(DictionaryLimits.maxItems)-item limit."))
		}
		return parts.joined(separator: " ")
	}
}

enum DictionaryTransferError: LocalizedError, Equatable {
	case unreadable
	case tooLarge
	case noEntries

	var errorDescription: String? {
		switch self {
		case .unreadable: return String(localized: "The file isn't valid JSON or CSV in the expected layout.")
		case .tooLarge: return String(localized: "The file is too large to import.")
		case .noEntries: return String(localized: "The file has no entries to import.")
		}
	}
}

/// Import and export of the dictionary (words and replacement pairs) and of snippets, as JSON or
/// CSV. Dictionary CSV rows are `word[,replacement]`; snippet CSV rows are `trigger,expansion`.
enum DictionaryTransfer {
	static let maxFileSize = 4 * 1024 * 1024

	// MARK: Parsing

	static func parseDictionary(_ data: Data, format: DictionaryTransferFormat) throws -> [DictionaryImportItem] {
		guard data.count <= maxFileSize else { throw DictionaryTransferError.tooLarge }
		let items: [DictionaryImportItem]
		switch format {
		case .csv:
			items = try csvRows(data, headers: ["word", "words", "phrase"]).map { row in
				DictionaryImportItem(word: row[0], replacement: row.count > 1 ? row[1] : nil)
			}
		case .json:
			let root = try jsonObject(data)
			let list = (root as? [String: Any])?["words"] ?? (root as? [String: Any])?["dictionary"] ?? root
			guard let array = list as? [Any] else { throw DictionaryTransferError.unreadable }
			items = array.compactMap { element in
				if let word = element as? String { return DictionaryImportItem(word: word) }
				guard let object = element as? [String: Any], let word = object["word"] as? String else { return nil }
				return DictionaryImportItem(word: word, replacement: object["replacement"] as? String)
			}
		}
		guard !items.isEmpty else { throw DictionaryTransferError.noEntries }
		return items
	}

	static func parseSnippets(_ data: Data, format: DictionaryTransferFormat) throws -> [VoiceSnippet] {
		guard data.count <= maxFileSize else { throw DictionaryTransferError.tooLarge }
		let items: [VoiceSnippet]
		switch format {
		case .csv:
			items = try csvRows(data, headers: ["trigger", "snippet"]).map { row in
				VoiceSnippet(trigger: row[0], expansion: row.count > 1 ? row[1] : "")
			}
		case .json:
			let root = try jsonObject(data)
			guard let array = ((root as? [String: Any])?["snippets"] ?? root) as? [Any] else {
				throw DictionaryTransferError.unreadable
			}
			items = array.compactMap { element in
				guard let object = element as? [String: Any], let trigger = object["trigger"] as? String else {
					return nil
				}
				return VoiceSnippet(trigger: trigger, expansion: object["expansion"] as? String ?? "")
			}
		}
		guard !items.isEmpty else { throw DictionaryTransferError.noEntries }
		return items
	}

	private static func jsonObject(_ data: Data) throws -> Any {
		do {
			return try JSONSerialization.jsonObject(with: data)
		} catch {
			throw DictionaryTransferError.unreadable
		}
	}

	/// Non-empty rows, without a header row whose first cell is one of `headers`.
	private static func csvRows(_ data: Data, headers: Set<String>) throws -> [[String]] {
		guard let text = String(data: data, encoding: .utf8) else { throw DictionaryTransferError.unreadable }
		var rows = parseCSV(text).filter { row in row.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
		if let first = rows.first?.first, headers.contains(first.trimmingCharacters(in: .whitespaces).lowercased()) {
			rows.removeFirst()
		}
		return rows
	}

	/// RFC 4180: quoted fields may hold commas, line breaks and doubled quotes.
	static func parseCSV(_ text: String) -> [[String]] {
		var rows: [[String]] = []
		var row: [String] = []
		var field = ""
		var inQuotes = false
		var iterator = Array(text.replacingOccurrences(of: "\u{FEFF}", with: "")).makeIterator()
		var pending: Character?

		func next() -> Character? {
			if let character = pending {
				pending = nil
				return character
			}
			return iterator.next()
		}

		while let character = next() {
			if inQuotes {
				if character == "\"" {
					if let following = next() {
						if following == "\"" {
							field.append("\"")
						} else {
							inQuotes = false
							pending = following
						}
					} else {
						inQuotes = false
					}
				} else {
					field.append(character)
				}
				continue
			}
			switch character {
			case "\"" where field.isEmpty:
				inQuotes = true
			case ",":
				row.append(field)
				field = ""
			case "\n", "\r\n", "\r":
				row.append(field)
				rows.append(row)
				row = []
				field = ""
			default:
				field.append(character)
			}
		}
		if !field.isEmpty || !row.isEmpty {
			row.append(field)
			rows.append(row)
		}
		return rows
	}

	// MARK: Merging

	/// Adds imported entries that are valid and new, up to the item limit. Existing entries win
	/// over imported ones, and the first of two imported duplicates wins.
	static func mergeDictionary(
		_ imported: [DictionaryImportItem], into namespace: DictionaryNamespace
	) -> (namespace: DictionaryNamespace, report: DictionaryImportReport) {
		var result = namespace
		var report = DictionaryImportReport()
		var keys = namespace.allKeys
		let shapeOnly = DictionaryNamespace(words: [], pairs: [], snippets: [])
		for item in imported {
			let word = item.word.trimmingCharacters(in: .whitespacesAndNewlines)
			let replacement = item.replacement?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			let key = PhraseMatcher.normalizedKey(word)
			if shapeOnly.validateEntry(word: word, replacement: replacement) != nil {
				report.invalid += 1
			} else if keys.contains(key) {
				report.duplicates += 1
			} else if result.dictionaryCount >= DictionaryLimits.maxItems {
				report.overLimit += 1
			} else {
				keys.insert(key)
				if replacement.isEmpty || replacement == word {
					result.words.append(word)
				} else {
					result.pairs.append(ReplacementPair(word: word, replacement: replacement))
				}
				report.added += 1
			}
		}
		return (result, report)
	}

	static func mergeSnippets(
		_ imported: [VoiceSnippet], into namespace: DictionaryNamespace
	) -> (namespace: DictionaryNamespace, report: DictionaryImportReport) {
		var result = namespace
		var report = DictionaryImportReport()
		var keys = namespace.allKeys
		let shapeOnly = DictionaryNamespace(words: [], pairs: [], snippets: [])
		for item in imported {
			let trigger = item.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
			let key = PhraseMatcher.normalizedKey(trigger)
			if shapeOnly.validateSnippet(trigger: trigger, expansion: item.expansion) != nil {
				report.invalid += 1
			} else if keys.contains(key) {
				report.duplicates += 1
			} else if result.snippets.count >= DictionaryLimits.maxItems {
				report.overLimit += 1
			} else {
				keys.insert(key)
				result.snippets.append(VoiceSnippet(trigger: trigger, expansion: item.expansion))
				report.added += 1
			}
		}
		return (result, report)
	}

	// MARK: Exporting

	static func exportDictionary(
		words: [String], pairs: [ReplacementPair], format: DictionaryTransferFormat
	) -> Data {
		switch format {
		case .csv:
			let rows = [["word", "replacement"]] + words.map { [$0, ""] } + pairs.map { [$0.word, $0.replacement] }
			return Data(csv(rows).utf8)
		case .json:
			let entries: [[String: String]] =
				words.map { ["word": $0] } + pairs.map { ["word": $0.word, "replacement": $0.replacement] }
			return json(["version": 1, "words": entries])
		}
	}

	static func exportSnippets(_ snippets: [VoiceSnippet], format: DictionaryTransferFormat) -> Data {
		switch format {
		case .csv:
			return Data(csv([["trigger", "expansion"]] + snippets.map { [$0.trigger, $0.expansion] }).utf8)
		case .json:
			let entries = snippets.map { ["trigger": $0.trigger, "expansion": $0.expansion] }
			return json(["version": 1, "snippets": entries])
		}
	}

	private static func json(_ object: [String: Any]) -> Data {
		(try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
	}

	static func csv(_ rows: [[String]]) -> String {
		rows.map { row in
			row.map { field in
				let needsQuotes = field.contains { $0 == "," || $0 == "\"" || $0.isNewline }
				return needsQuotes ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : field
			}.joined(separator: ",")
		}.joined(separator: "\n") + "\n"
	}
}
