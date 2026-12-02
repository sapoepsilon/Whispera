import Foundation

/// Finds user-defined phrases (snippet triggers, replacement-pair words) in a transcript as whole
/// phrases: case-insensitive, never inside a longer word, and tolerant of the commas and full stops
/// a recognizer puts between or after spoken words. Pure, so the rules are unit tested directly.
enum PhraseMatcher {
	struct Match: Equatable {
		let ruleIndex: Int
		/// The phrase as it appears in the text, without trailing punctuation.
		let range: NSRange
		/// Punctuation directly after the phrase ("." in "my address."), empty when there is none.
		let trailingPunctuation: NSRange
	}

	struct Context {
		let matchedText: String
		let trailingPunctuation: String
		/// Nothing but whitespace and the trailing punctuation surrounds the phrase: the whole
		/// dictation was the phrase.
		let isWholeText: Bool
		/// Only whitespace, or the end of a sentence, comes before the phrase.
		let isSentenceStart: Bool
	}

	struct Replacement {
		let text: String
		let consumesTrailingPunctuation: Bool
	}

	private static let wordCharacters = #"\p{L}\p{M}\p{N}_"#
	/// Characters that separate the spoken words of a phrase; the recognizer may write any of them
	/// (or plain spaces) between the words.
	private static let separatorCharacters = CharacterSet.whitespacesAndNewlines.union(
		CharacterSet(charactersIn: ",.;:!?-\u{2013}\u{2014}"))
	private static let separatorPattern = #"(?:\s*[,.;:!?\-\x{2013}\x{2014}]\s*|\s+)"#
	private static let trailingPattern = #"(?:([.,!?;:\x{2026}]+)(?![\p{L}\p{M}\p{N}_]))?"#

	/// The phrase broken into the words that must be spoken, lowercased and with its separators
	/// collapsed. Two phrases with the same key match the same speech.
	static func normalizedKey(_ phrase: String) -> String {
		tokens(of: phrase).joined(separator: " ").lowercased()
	}

	static func tokens(of phrase: String) -> [String] {
		phrase.components(separatedBy: separatorCharacters).filter { !$0.isEmpty }
	}

	static func regex(for phrase: String) -> NSRegularExpression? {
		let parts = tokens(of: phrase)
		guard !parts.isEmpty else { return nil }
		let body = parts.map(NSRegularExpression.escapedPattern(for:)).joined(separator: separatorPattern)
		let pattern = "(?<![\(wordCharacters)])(\(body))(?![\(wordCharacters)])\(trailingPattern)"
		return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
	}

	/// Every place a phrase occurs, without overlaps. Where two phrases overlap the longer one wins
	/// ("my home address" over "address"); equal lengths go to the earlier one.
	static func matches(in text: String, phrases: [String]) -> [Match] {
		guard !text.isEmpty else { return [] }
		let whole = NSRange(location: 0, length: (text as NSString).length)
		var candidates: [Match] = []
		for (index, phrase) in phrases.enumerated() {
			guard let regex = regex(for: phrase) else { continue }
			for result in regex.matches(in: text, range: whole) {
				let trailing = result.range(at: 2)
				candidates.append(
					Match(
						ruleIndex: index, range: result.range(at: 1),
						trailingPunctuation: trailing.location == NSNotFound
							? NSRange(location: NSMaxRange(result.range(at: 1)), length: 0) : trailing))
			}
		}
		candidates.sort {
			if $0.range.length != $1.range.length { return $0.range.length > $1.range.length }
			if $0.range.location != $1.range.location { return $0.range.location < $1.range.location }
			return $0.ruleIndex < $1.ruleIndex
		}
		var accepted: [Match] = []
		for candidate in candidates
		where !accepted.contains(where: { NSIntersectionRange($0.range, candidate.range).length > 0 }) {
			accepted.append(candidate)
		}
		return accepted.sorted { $0.range.location < $1.range.location }
	}

	/// Replaces every match in one pass, so a replacement is never scanned again. Returns the new
	/// text and how often each rule fired.
	static func replace(
		in text: String, phrases: [String], with transform: (_ ruleIndex: Int, _ context: Context) -> Replacement
	) -> (text: String, counts: [Int: Int]) {
		let found = matches(in: text, phrases: phrases)
		guard !found.isEmpty else { return (text, [:]) }
		let source = text as NSString
		let result = NSMutableString(string: text)
		var counts: [Int: Int] = [:]
		for match in found.reversed() {
			let full = NSUnionRange(match.range, match.trailingPunctuation)
			let outside =
				source.substring(to: full.location) + source.substring(from: NSMaxRange(full))
			let context = Context(
				matchedText: source.substring(with: match.range),
				trailingPunctuation: source.substring(with: match.trailingPunctuation),
				isWholeText: outside.allSatisfy(\.isWhitespace),
				isSentenceStart: source.substring(to: match.range.location).last(where: { !$0.isWhitespace })
					.map { ".!?\n".contains($0) } ?? true)
			let replacement = transform(match.ruleIndex, context)
			let target = replacement.consumesTrailingPunctuation ? full : match.range
			result.replaceCharacters(in: target, with: replacement.text)
			counts[match.ruleIndex, default: 0] += 1
		}
		return (result as String, counts)
	}
}
