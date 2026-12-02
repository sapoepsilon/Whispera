import Foundation

/// A spoken trigger that expands into longer text, such as "my address" into a postal address.
struct VoiceSnippet: Codable, Equatable, Hashable, Identifiable {
	var trigger: String
	var expansion: String

	var id: String { PhraseMatcher.normalizedKey(trigger) }
}

/// "Correct a misspelling": every whole-word `word` in a transcript becomes `replacement`.
struct ReplacementPair: Codable, Equatable, Hashable, Identifiable {
	var word: String
	var replacement: String

	var id: String { PhraseMatcher.normalizedKey(word) }
}

enum DictionaryLimits {
	static let maxTriggerLength = 60
	static let maxExpansionLength = 4000
	static let maxWordLength = 60
	static let maxReplacementLength = 200
	/// Per list: dictionary words plus replacement pairs, and snippets.
	static let maxItems = 1000
}

enum DictionaryEntryKind: String {
	case word, pair, snippet
}

/// Identifies an entry for usage counts and stars across renames of its spelling case.
enum DictionaryEntryKey {
	static func make(_ kind: DictionaryEntryKind, _ text: String) -> String {
		"\(kind.rawValue):\(PhraseMatcher.normalizedKey(text))"
	}
}

enum DictionaryValidationError: Error, Equatable, Identifiable {
	case empty
	case tooLong(limit: Int)
	case expansionEmpty
	case expansionTooLong(limit: Int)
	case duplicate(String)
	case limitReached(Int)

	var id: String { message }

	var message: String {
		switch self {
		case .empty:
			return String(localized: "Enter a word or phrase.")
		case .tooLong(let limit):
			return String(localized: "Keep it to \(limit) characters or fewer.")
		case .expansionEmpty:
			return String(localized: "Enter the text the snippet should type.")
		case .expansionTooLong(let limit):
			return String(localized: "The text can be at most \(limit) characters.")
		case .duplicate(let text):
			return String(localized: "\"\(text)\" is already in your dictionary or snippets.")
		case .limitReached(let limit):
			return String(localized: "The list is full: it holds at most \(limit) items.")
		}
	}
}

/// Persistence for replacement pairs, snippets, usage counts and stars. Custom words stay in
/// `TextProcessingSettings` (the CLI, links and Raycast write them there).
enum DictionaryStore {
	enum Keys {
		static let replacementPairs = "dictionaryReplacementPairs"
		static let voiceSnippets = "voiceSnippets"
		static let usageCounts = "dictionaryUsageCounts"
		static let starred = "dictionaryStarredEntries"
	}

	static let observedKeys = [
		TextProcessingSettings.Keys.customWords, Keys.replacementPairs, Keys.voiceSnippets, Keys.usageCounts,
		Keys.starred,
	]

	static func replacementPairs(from defaults: UserDefaults = .standard) -> [ReplacementPair] {
		decode([ReplacementPair].self, defaults.data(forKey: Keys.replacementPairs)) ?? []
	}

	static func setReplacementPairs(_ pairs: [ReplacementPair], in defaults: UserDefaults = .standard) {
		defaults.set(try? JSONEncoder().encode(pairs), forKey: Keys.replacementPairs)
	}

	static func snippets(from defaults: UserDefaults = .standard) -> [VoiceSnippet] {
		decode([VoiceSnippet].self, defaults.data(forKey: Keys.voiceSnippets)) ?? []
	}

	static func setSnippets(_ snippets: [VoiceSnippet], in defaults: UserDefaults = .standard) {
		defaults.set(try? JSONEncoder().encode(snippets), forKey: Keys.voiceSnippets)
	}

	static func usageCounts(from defaults: UserDefaults = .standard) -> [String: Int] {
		defaults.dictionary(forKey: Keys.usageCounts) as? [String: Int] ?? [:]
	}

	static func recordUsage(_ counts: [String: Int], in defaults: UserDefaults = .standard) {
		guard counts.values.contains(where: { $0 > 0 }) else { return }
		var stored = usageCounts(from: defaults)
		for (key, count) in counts where count > 0 {
			stored[key, default: 0] += count
		}
		defaults.set(stored, forKey: Keys.usageCounts)
	}

	/// Keeps an entry's count and star when its spelling changes.
	static func moveMetadata(from oldKey: String, to newKey: String, in defaults: UserDefaults = .standard) {
		guard oldKey != newKey else { return }
		var counts = usageCounts(from: defaults)
		if let count = counts.removeValue(forKey: oldKey) {
			counts[newKey, default: 0] += count
			defaults.set(counts, forKey: Keys.usageCounts)
		}
		var stars = starred(from: defaults)
		if stars.remove(oldKey) != nil {
			stars.insert(newKey)
			defaults.set(stars.sorted(), forKey: Keys.starred)
		}
	}

	static func forget(_ key: String, in defaults: UserDefaults = .standard) {
		var counts = usageCounts(from: defaults)
		if counts.removeValue(forKey: key) != nil { defaults.set(counts, forKey: Keys.usageCounts) }
		var stars = starred(from: defaults)
		if stars.remove(key) != nil { defaults.set(stars.sorted(), forKey: Keys.starred) }
	}

	static func starred(from defaults: UserDefaults = .standard) -> Set<String> {
		Set(defaults.stringArray(forKey: Keys.starred) ?? [])
	}

	static func toggleStar(_ key: String, in defaults: UserDefaults = .standard) {
		var stars = starred(from: defaults)
		if stars.remove(key) == nil { stars.insert(key) }
		defaults.set(stars.sorted(), forKey: Keys.starred)
	}

	private static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
		guard let data else { return nil }
		return try? JSONDecoder().decode(type, from: data)
	}
}

// MARK: - Validation

/// Every trigger and word already in use, so a new entry never matches the same speech as
/// another one.
struct DictionaryNamespace {
	var words: [String]
	var pairs: [ReplacementPair]
	var snippets: [VoiceSnippet]

	func contains(_ text: String, excluding excludedKey: String? = nil) -> Bool {
		let key = PhraseMatcher.normalizedKey(text)
		guard !key.isEmpty, key != excludedKey else { return false }
		return words.contains { PhraseMatcher.normalizedKey($0) == key }
			|| pairs.contains { $0.id == key }
			|| snippets.contains { $0.id == key }
	}

	var dictionaryCount: Int { words.count + pairs.count }

	var allKeys: Set<String> {
		Set(words.map(PhraseMatcher.normalizedKey) + pairs.map(\.id) + snippets.map(\.id))
	}

	/// `editing` is the normalized key of the entry being changed, which may keep its own text.
	func validateEntry(word: String, replacement: String, editing: String? = nil) -> DictionaryValidationError? {
		let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
		let replacement = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !PhraseMatcher.normalizedKey(word).isEmpty else { return .empty }
		guard word.count <= DictionaryLimits.maxWordLength else {
			return .tooLong(limit: DictionaryLimits.maxWordLength)
		}
		guard replacement.count <= DictionaryLimits.maxReplacementLength else {
			return .expansionTooLong(limit: DictionaryLimits.maxReplacementLength)
		}
		if contains(word, excluding: editing) { return .duplicate(word) }
		if editing == nil, dictionaryCount >= DictionaryLimits.maxItems { return .limitReached(DictionaryLimits.maxItems) }
		return nil
	}

	func validateSnippet(trigger: String, expansion: String, editing: String? = nil) -> DictionaryValidationError? {
		let trigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !PhraseMatcher.normalizedKey(trigger).isEmpty else { return .empty }
		guard trigger.count <= DictionaryLimits.maxTriggerLength else {
			return .tooLong(limit: DictionaryLimits.maxTriggerLength)
		}
		guard !expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .expansionEmpty }
		guard expansion.count <= DictionaryLimits.maxExpansionLength else {
			return .expansionTooLong(limit: DictionaryLimits.maxExpansionLength)
		}
		if contains(trigger, excluding: editing) { return .duplicate(trigger) }
		if editing == nil, snippets.count >= DictionaryLimits.maxItems { return .limitReached(DictionaryLimits.maxItems) }
		return nil
	}
}
