import AppKit
import Foundation

/// Values for the dynamic tokens a snippet expansion may contain: {date}, {time}, {clipboard}.
struct SnippetTokenContext {
	var now: Date = Date()
	var locale: Locale = .current
	var timeZone: TimeZone = .current
	/// Read only when an expansion asks for it.
	var clipboard: () -> String? = { NSPasteboard.general.string(forType: .string) }

	func render(_ expansion: String) -> String {
		guard expansion.contains("{") else { return expansion }
		var result = expansion
		if result.contains("{date}") {
			result = result.replacingOccurrences(of: "{date}", with: format(date: .long, time: .none))
		}
		if result.contains("{time}") {
			result = result.replacingOccurrences(of: "{time}", with: format(date: .none, time: .short))
		}
		if result.contains("{clipboard}") {
			result = result.replacingOccurrences(of: "{clipboard}", with: clipboard() ?? "")
		}
		return result
	}

	private func format(date: DateFormatter.Style, time: DateFormatter.Style) -> String {
		let formatter = DateFormatter()
		formatter.locale = locale
		formatter.timeZone = timeZone
		formatter.dateStyle = date
		formatter.timeStyle = time
		return formatter.string(from: now)
	}
}

enum SnippetExpander {
	/// Expands every trigger in `text`. Usage is keyed by `DictionaryEntryKey`.
	///
	/// Punctuation the recognizer wrote right after a trigger is dropped when the whole dictation
	/// was the trigger ("My signature." becomes just the signature) or when the expansion already
	/// ends in punctuation or a line break, so the two never pile up; mid-sentence otherwise it stays.
	static func apply(
		_ text: String, snippets: [VoiceSnippet], tokens: SnippetTokenContext = SnippetTokenContext()
	) -> (text: String, usage: [String: Int]) {
		guard !snippets.isEmpty, !text.isEmpty else { return (text, [:]) }
		let result = PhraseMatcher.replace(in: text, phrases: snippets.map(\.trigger)) { index, context in
			let expansion = tokens.render(snippets[index].expansion)
			let endsClosed = expansion.last.map { $0.isPunctuation || $0.isWhitespace || $0.isNewline } ?? true
			return PhraseMatcher.Replacement(
				text: expansion, consumesTrailingPunctuation: context.isWholeText || endsClosed)
		}
		var usage: [String: Int] = [:]
		for (index, count) in result.counts {
			usage[DictionaryEntryKey.make(.snippet, snippets[index].trigger), default: 0] += count
		}
		let output = result.counts.isEmpty ? result.text : result.text.trimmingCharacters(in: .whitespaces)
		return (output, usage)
	}
}

extension TranscriptTextProcessor {
	/// Whole-word, case-insensitive replacement. The replacement is the user's spelling, except
	/// that a capitalized word at the start of a sentence keeps its capital.
	static func applyReplacementPairs(
		_ text: String, pairs: [ReplacementPair]
	) -> (text: String, usage: [String: Int]) {
		guard !pairs.isEmpty, !text.isEmpty else { return (text, [:]) }
		let result = PhraseMatcher.replace(in: text, phrases: pairs.map(\.word)) { index, context in
			var replacement = pairs[index].replacement
			if context.isSentenceStart, let first = context.matchedText.first, first.isUppercase,
				let replacementFirst = replacement.first, replacementFirst.isLowercase
			{
				replacement = replacementFirst.uppercased() + replacement.dropFirst()
			}
			return PhraseMatcher.Replacement(text: replacement, consumesTrailingPunctuation: false)
		}
		var usage: [String: Int] = [:]
		for (index, count) in result.counts {
			usage[DictionaryEntryKey.make(.pair, pairs[index].word), default: 0] += count
		}
		return (result.text, usage)
	}

	/// How often each custom word appears in the finished text, counted as a use.
	static func customWordUsage(in text: String, customWords: [String]) -> [String: Int] {
		guard !customWords.isEmpty, !text.isEmpty else { return [:] }
		var usage: [String: Int] = [:]
		for match in PhraseMatcher.matches(in: text, phrases: customWords) {
			usage[DictionaryEntryKey.make(.word, customWords[match.ruleIndex]), default: 0] += 1
		}
		return usage
	}
}

/// The last step of a dictation: snippets expand after the recognizer and after any LLM recipe,
/// so the model never sees (and never rewrites) the expansion, and the user's text is typed
/// exactly as saved.
enum VoiceSnippetStage {
	static func apply(to result: DictationResult, defaults: UserDefaults = .standard) -> DictationResult {
		let snippets = DictionaryStore.snippets(from: defaults)
		guard !snippets.isEmpty else { return result }
		let expanded = SnippetExpander.apply(result.text, snippets: snippets)
		guard !expanded.usage.isEmpty else { return result }
		DictionaryStore.recordUsage(expanded.usage, in: defaults)
		AppLogger.shared.transcriber.log(
			"Expanded \(expanded.usage.values.reduce(0, +)) voice snippet(s) in the dictation")
		return DictationResult(text: expanded.text, history: result.history)
	}
}
