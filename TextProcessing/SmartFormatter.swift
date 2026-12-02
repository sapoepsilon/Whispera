import Foundation

/// Deterministic, offline formatting of a dictation: spoken punctuation and line breaks,
/// backtracking ("scratch that", "at 2 actually 3"), spoken numbered lists, and spoken
/// web addresses and emails. English only; every rule fails closed so ordinary prose
/// passes through untouched. Pure and synchronous for unit tests.
enum SmartFormatter {
	static func format(_ text: String, language: OutputLanguageEvidence) -> String {
		guard language.baseLanguageCode == "en", !text.isEmpty else { return text }
		var result = applySpokenPunctuation(text)
		result = applyBacktracking(result)
		result = applySelfCorrections(result)
		result = applySpokenLists(result)
		result = applyLiterals(result)
		return result
	}
}

// MARK: - Spoken punctuation

extension SmartFormatter {
	enum Command: Equatable {
		case mark(String, terminal: Bool)
		case lineBreaks(Int)
		case openQuote
		case closeQuote
		case emDash
	}

	/// Longest phrases first so "new paragraph" wins over a shorter prefix.
	static let commands: [([String], Command)] = [
		(["exclamation", "point"], .mark("!", terminal: true)),
		(["exclamation", "mark"], .mark("!", terminal: true)),
		(["question", "mark"], .mark("?", terminal: true)),
		(["full", "stop"], .mark(".", terminal: true)),
		(["semi", "colon"], .mark(";", terminal: false)),
		(["em", "dash"], .emDash),
		(["new", "paragraph"], .lineBreaks(2)),
		(["new", "line"], .lineBreaks(1)),
		(["next", "line"], .lineBreaks(1)),
		(["line", "break"], .lineBreaks(1)),
		(["open", "quote"], .openQuote),
		(["close", "quote"], .closeQuote),
		(["end", "quote"], .closeQuote),
		(["period"], .mark(".", terminal: true)),
		(["comma"], .mark(",", terminal: false)),
		(["colon"], .mark(":", terminal: false)),
		(["semicolon"], .mark(";", terminal: false)),
		(["unquote"], .closeQuote),
	]

	/// A command word right after one of these is being talked about, not dictated
	/// ("the comma is wrong", "a new line of products", "my period").
	static let nounMarkers: Set<String> = [
		"the", "a", "an", "word", "this", "that", "each", "every", "another", "extra", "missing", "no",
		"my", "your", "his", "her", "our", "their", "its", "any", "single", "double",
	]

	/// "trial period", "grace period" and friends.
	static let periodQualifiers: Set<String> = [
		"trial", "grace", "waiting", "time", "cooling", "notice", "probation", "probationary", "holiday",
		"transition", "transitional", "long", "short", "same", "whole", "given", "certain", "free", "billing",
		"reporting", "rental", "incubation", "test", "testing", "evaluation", "review", "study", "early", "late",
	]

	/// A command word followed by one of these is a noun ("period of time", "comma splice").
	static let nounFollowers: Set<String> = [
		"of", "key", "keys", "sign", "symbol", "splice", "button", "character", "characters", "item", "items",
		"manager", "number", "numbers", "segment",
	]

	private struct Token {
		let text: String
		let leading: Substring
		let core: Substring
		let trailing: Substring
		var lower: String { core.lowercased() }
	}

	private static let edgePunctuation = CharacterSet(charactersIn: ".,!?;:\"“”‘’()…")

	private static func tokenize(_ text: String) -> [Token] {
		text.split(whereSeparator: \.isWhitespace).map { piece in
			let scalars = piece.unicodeScalars
			let start =
				scalars.firstIndex { !edgePunctuation.contains($0) } ?? scalars.endIndex
			let end =
				scalars[start...].lastIndex { !edgePunctuation.contains($0) }.map { scalars.index(after: $0) }
				?? start
			return Token(
				text: String(piece), leading: Substring(scalars[..<start]),
				core: Substring(scalars[start..<end]),
				trailing: Substring(scalars[end...]))
		}
	}

	private static func isNoun(_ command: [String], tokens: [Token], at index: Int) -> Bool {
		if index > 0 {
			let previous = tokens[index - 1]
			// "Use the. Period" style splits are not a reference to the word
			if previous.trailing.isEmpty {
				if nounMarkers.contains(previous.lower) { return true }
				if command == ["period"], periodQualifiers.contains(previous.lower) { return true }
			}
		}
		let last = tokens[index + command.count - 1]
		if last.trailing.isEmpty, index + command.count < tokens.count,
			nounFollowers.contains(tokens[index + command.count].lower)
		{
			return true
		}
		return false
	}

	private static func match(tokens: [Token], at index: Int) -> ([String], Command)? {
		for (phrase, command) in commands where index + phrase.count <= tokens.count {
			let matches = phrase.indices.allSatisfy { offset in
				let token = tokens[index + offset]
				// Only the last word of a phrase may carry punctuation ("question mark?")
				if offset < phrase.count - 1, !token.trailing.isEmpty { return false }
				return token.lower == phrase[offset]
			}
			if matches { return (phrase, command) }
		}
		return nil
	}

	static func applySpokenPunctuation(_ text: String) -> String {
		let tokens = tokenize(text)
		guard !tokens.isEmpty else { return text }
		var out = ""
		var capitalizeNext = false
		var lowercaseNext = false
		var joinNext = false
		var changed = false
		var index = 0

		func stripTrailing(_ characters: String) {
			while let last = out.last, last == " " || characters.contains(last) {
				out.removeLast()
			}
		}

		while index < tokens.count {
			if let (phrase, command) = match(tokens: tokens, at: index),
				!isNoun(phrase, tokens: tokens, at: index)
			{
				let commandTrailing = tokens[index + phrase.count - 1].trailing
				let whisperEndedSentence = commandTrailing.contains { ".?!".contains($0) }
				switch command {
				case .mark(let symbol, let terminal):
					// Nothing to punctuate yet: "Period." on its own is a word
					guard !out.isEmpty, out.last != "\n" else { break }
					stripTrailing(".,;:!?")
					out += symbol
					capitalizeNext = terminal
					lowercaseNext = !terminal && whisperEndedSentence
					joinNext = false
					changed = true
					index += phrase.count
					continue
				case .lineBreaks(let count):
					guard !out.isEmpty else {
						index += phrase.count
						changed = true
						continue
					}
					stripTrailing("")
					out += String(repeating: "\n", count: count)
					capitalizeNext = true
					lowercaseNext = false
					joinNext = true
					changed = true
					index += phrase.count
					continue
				case .openQuote:
					if !out.isEmpty, out.last != "\n" { out += " " }
					out += "\""
					joinNext = true
					changed = true
					index += phrase.count
					continue
				case .closeQuote:
					guard !out.isEmpty else { break }
					stripTrailing(",")
					out += "\""
					if let terminal = commandTrailing.last(where: { ".?!".contains($0) }) {
						out.append(terminal)
					}
					joinNext = false
					changed = true
					index += phrase.count
					continue
				case .emDash:
					guard !out.isEmpty, out.last != "\n" else { break }
					stripTrailing(",")
					out += "—"
					joinNext = true
					lowercaseNext = whisperEndedSentence
					changed = true
					index += phrase.count
					continue
				}
			}

			let token = tokens[index]
			if !out.isEmpty, !joinNext, out.last != "\n" { out += " " }
			var word = token.text
			if capitalizeNext {
				word = capitalizingFirstLetter(word)
				changed = changed || word != token.text
			} else if lowercaseNext {
				word = lowercasingFirstLetterIfSafe(word)
			}
			out += word
			capitalizeNext = false
			lowercaseNext = false
			joinNext = false
			index += 1
		}
		guard changed else { return text }
		if text.first?.isUppercase == true { out = capitalizingFirstLetter(out) }
		return out
	}
}

// MARK: - Backtracking

extension SmartFormatter {
	/// Before "scratch that" these mean the phrase is the action itself ("I can't scratch that",
	/// "please delete that").
	static let backtrackBlockers: Set<String> = [
		"to", "can", "can't", "cannot", "could", "couldn't", "will", "won't", "would", "wouldn't", "should",
		"shouldn't", "must", "might", "may", "did", "didn't", "do", "don't", "does", "doesn't", "i", "you",
		"we", "they", "he", "she", "it", "please", "and", "or", "just", "i'll", "we'll", "you'll", "let's",
	]

	private static let backtrackRegex = try! NSRegularExpression(
		pattern: #"\b(scratch that|delete that|never ?mind)(?:[.,!?;:]+|(?=\s*$))"#, options: [.caseInsensitive])

	static func applyBacktracking(_ text: String) -> String {
		var result = text
		var searchStart = result.startIndex
		for _ in 0..<20 {
			let range = NSRange(searchStart..., in: result)
			guard let match = backtrackRegex.firstMatch(in: result, range: range),
				let matchRange = Range(match.range, in: result)
			else { break }
			let prefix = result[..<matchRange.lowerBound]
			let previousWord = prefix.split(whereSeparator: \.isWhitespace).last.map {
				$0.trimmingCharacters(in: .punctuationCharacters).lowercased()
			}
			let trimmedPrefix = prefix.trimmingCharacters(in: .whitespaces)
			let prefixEndsClause = trimmedPrefix.last.map { ".,;:!?\n".contains($0) } ?? false
			if trimmedPrefix.isEmpty || (!prefixEndsClause && backtrackBlockers.contains(previousWord ?? "")) {
				searchStart = matchRange.upperBound
				continue
			}
			result = removeClause(before: matchRange, in: result)
			searchStart = result.startIndex
		}
		return result
	}

	private static func removeClause(before phrase: Range<String.Index>, in text: String) -> String {
		var kept = String(text[..<phrase.lowerBound])
		while let last = kept.last, last == " " || ",;:.!?".contains(last) { kept.removeLast() }
		if let boundary = kept.lastIndex(where: { ".?!\n,;:".contains($0) }) {
			kept = String(kept[...boundary])
		} else {
			kept = ""
		}
		var rest = String(text[phrase.upperBound...])
		while let first = rest.first, first == " " || ",;:.".contains(first) { rest.removeFirst() }

		if rest.isEmpty {
			while let last = kept.last, last == " " || ",;:".contains(last) { kept.removeLast() }
			return kept
		}
		guard let last = kept.last else { return capitalizingFirstLetter(rest) }
		if last == "\n" { return kept + capitalizingFirstLetter(rest) }
		if ".?!".contains(last) { return kept + " " + capitalizingFirstLetter(rest) }
		return kept + " " + lowercasingFirstLetterIfSafe(rest)
	}

	private static let numberWords =
		"one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred"
	private static let numberPattern =
		#"(?:\$?\d{1,6}(?:[:.,]\d+)?%?(?:\s?(?:am|pm|a\.m\.|p\.m\.|o'clock))?|(?:"# + numberWords
		+ #")(?:\s?(?:am|pm|o'clock))?)"#
	private static let weekdayPattern = "(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)"
	private static let monthPattern =
		"(?:january|february|march|april|june|july|august|september|october|november|december)"

	private static let correctionRegexes: [NSRegularExpression] = [numberPattern, weekdayPattern, monthPattern]
		.map { kind in
			try! NSRegularExpression(
				pattern: #"(?<![\w$])"# + kind + #"(?![\w])(?:,|\.(?=\s))?\s+(?:no,?\s+)?actually,?\s+("# + kind
					+ #")(?![\w])"#,
				options: [.caseInsensitive])
		}

	/// "at 2 actually 3" -> "at 3": the correction replaces a value of the same kind.
	/// "I actually enjoyed it" has nothing of a kind on either side and is left alone.
	static func applySelfCorrections(_ text: String) -> String {
		var result = text
		for regex in correctionRegexes {
			result = regex.stringByReplacingMatches(
				in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "$1")
		}
		return result
	}
}

// MARK: - Spoken lists

extension SmartFormatter {
	private enum MarkerFamily { case cardinal, digit, ordinal, ordinalAdverb }

	private static let cardinals = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
	private static let ordinals = [
		"first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
	]
	private static let ordinalAdverbs = [
		"firstly", "secondly", "thirdly", "fourthly", "fifthly", "sixthly", "seventhly", "eighthly", "ninthly",
		"tenthly",
	]

	private struct Marker {
		let family: MarkerFamily
		let value: Int
		let range: Range<String.Index>
	}

	private static let markerRegex = try! NSRegularExpression(
		pattern: #"(?:^|(?<=[.,:;!?\n]))[ ]*([A-Za-z]+|\d{1,2})[,.:)](?=\s|$)"#, options: [])

	private static func marker(_ word: String) -> (MarkerFamily, Int)? {
		let lower = word.lowercased()
		if let value = Int(lower) { return (.digit, value) }
		if let index = cardinals.firstIndex(of: lower) { return (.cardinal, index + 1) }
		if let index = ordinals.firstIndex(of: lower) { return (.ordinal, index + 1) }
		if let index = ordinalAdverbs.firstIndex(of: lower) { return (.ordinalAdverb, index + 1) }
		return nil
	}

	/// "Groceries: one, eggs. Two, milk. Three, bread." becomes a numbered list. Markers count
	/// only at the start of a clause and with punctuation after them, so "I have one dog and
	/// two cats" stays prose.
	static func applySpokenLists(_ text: String) -> String {
		let candidates: [Marker] = markerRegex.matches(in: text, range: NSRange(text.startIndex..., in: text))
			.compactMap { match in
				guard let wordRange = Range(match.range(at: 1), in: text),
					let wholeRange = Range(match.range, in: text),
					let (family, value) = marker(String(text[wordRange]))
				else { return nil }
				return Marker(family: family, value: value, range: wordRange.lowerBound..<wholeRange.upperBound)
			}

		for (startIndex, first) in candidates.enumerated() where first.value == 1 {
			var chain = [first]
			for candidate in candidates[(startIndex + 1)...]
			where candidate.family == first.family && candidate.value == chain.count + 1 {
				chain.append(candidate)
			}
			guard chain.count >= 2, let list = renderList(chain, in: text) else { continue }
			return list
		}
		return text
	}

	private static func renderList(_ chain: [Marker], in text: String) -> String? {
		var items: [String] = []
		var remainder = ""
		for (offset, marker) in chain.enumerated() {
			let end = offset + 1 < chain.count ? chain[offset + 1].range.lowerBound : text.endIndex
			var body = String(text[marker.range.upperBound..<end])
			if offset == chain.count - 1, let stop = body.firstIndex(where: { ".?!".contains($0) }) {
				remainder = String(body[body.index(after: stop)...]).trimmingCharacters(in: .whitespaces)
				body = String(body[...stop])
			}
			body = body.trimmingCharacters(in: .whitespaces)
			while let last = body.last, ".,;:".contains(last) { body.removeLast() }
			body = body.trimmingCharacters(in: .whitespaces)
			if body.lowercased().hasSuffix(" and") { body = String(body.dropLast(4)) }
			if body.lowercased().hasSuffix(", and") { body = String(body.dropLast(5)) }
			while let last = body.last, ",;".contains(last) { body.removeLast() }
			guard !body.isEmpty else { return nil }
			items.append("\(offset + 1). \(capitalizingFirstLetter(body))")
		}
		var preamble = String(text[..<chain[0].range.lowerBound]).trimmingCharacters(in: .whitespaces)
		while let last = preamble.last, ",;".contains(last) { preamble.removeLast() }
		if let last = preamble.last, !".:?!\n".contains(last) { preamble += ":" }
		var lines = preamble.isEmpty ? [] : [preamble.trimmingCharacters(in: .newlines)]
		lines.append(contentsOf: items)
		if !remainder.isEmpty { lines.append(capitalizingFirstLetter(remainder)) }
		return lines.joined(separator: "\n")
	}
}

// MARK: - Literals

extension SmartFormatter {
	/// Top-level domains a spoken address may end in. Words that are also common English
	/// ("is", "it", "in", "me") are left out so "the dot is red" stays prose.
	static let topLevelDomains: Set<String> = [
		"com", "net", "org", "io", "dev", "co", "edu", "gov", "ai", "app", "uk", "de", "fr", "ca", "au", "jp",
		"info", "biz", "xyz", "tech", "sh", "gg", "tv", "fm", "ly", "es", "nl", "ru", "ch", "se", "eu",
	]

	/// Words that precede "at" in prose ("I'll be at example dot com", "meet at ...").
	static let emailUserBlockers: Set<String> = [
		"be", "am", "is", "are", "was", "were", "been", "me", "us", "them", "him", "her", "you", "it", "we",
		"they", "i", "look", "looking", "meet", "see", "arrive", "arrived", "stay", "staying", "work",
		"working", "live", "lives", "living", "sign", "signed", "log", "logged", "go", "going", "get", "got",
		"reach", "reached", "there", "here", "now", "then", "only", "just", "also", "still", "best", "least",
		"most", "available", "found", "find", "hosted", "listed", "posted", "online", "or", "and", "out", "up",
		"back", "home", "site",
	]

	private static let domainStarterBlockers: Set<String> = [
		"the", "a", "an", "this", "that", "my", "your", "our", "their", "his", "her", "polka",
	]

	private static let spokenDomainRegex = try! NSRegularExpression(
		pattern:
			#"(?<![\w.'@/])([A-Za-z0-9][A-Za-z0-9-]*(?:\s+dot\s+[A-Za-z0-9][A-Za-z0-9-]*)+)((?:\s+slash\s+[A-Za-z0-9_-]+)*)(?![\w])"#,
		options: [.caseInsensitive])

	private static let literalDomainSlashRegex = try! NSRegularExpression(
		pattern: #"(?<![\w.'@/])([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)((?:\s+slash\s+[A-Za-z0-9_-]+)+)(?![\w])"#,
		options: [.caseInsensitive])

	private static let emailRegex = try! NSRegularExpression(
		pattern: #"(?<![\w.'@/])([A-Za-z0-9][A-Za-z0-9._-]*)\s+at\s+([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)(?![\w@])"#,
		options: [.caseInsensitive])

	private static func isDomain(_ labels: [String]) -> Bool {
		guard labels.count >= 2, let tld = labels.last?.lowercased(), topLevelDomains.contains(tld),
			let first = labels.first?.lowercased(), !domainStarterBlockers.contains(first)
		else { return false }
		return true
	}

	/// "example dot com slash docs" -> "example.com/docs", "john at example dot com" ->
	/// "john@example.com". Only addresses that end in a known top-level domain change.
	static func applyLiterals(_ text: String) -> String {
		var result = replaceMatches(of: spokenDomainRegex, in: text) { groups in
			let labels = groups[0].components(separatedBy: .whitespaces).filter {
				!$0.isEmpty && $0.lowercased() != "dot"
			}
			guard isDomain(labels) else { return nil }
			return labels.joined(separator: ".").lowercased() + slashPath(groups[1])
		}
		result = replaceMatches(of: literalDomainSlashRegex, in: result) { groups in
			guard isDomain(groups[0].components(separatedBy: ".")) else { return nil }
			return groups[0].lowercased() + slashPath(groups[1])
		}
		result = replaceMatches(of: emailRegex, in: result) { groups in
			guard !emailUserBlockers.contains(groups[0].lowercased()),
				isDomain(groups[1].components(separatedBy: "."))
			else { return nil }
			return (groups[0] + "@" + groups[1]).lowercased()
		}
		return result
	}

	private static func slashPath(_ spoken: String) -> String {
		spoken.components(separatedBy: .whitespaces)
			.filter { !$0.isEmpty && $0.lowercased() != "slash" }
			.map { "/" + $0.lowercased() }
			.joined()
	}

	private static func replaceMatches(
		of regex: NSRegularExpression, in text: String, _ transform: ([String]) -> String?
	) -> String {
		var result = text
		for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
			guard let whole = Range(match.range, in: result) else { continue }
			let groups = (1..<match.numberOfRanges).map { index -> String in
				Range(match.range(at: index), in: result).map { String(result[$0]) } ?? ""
			}
			if let replacement = transform(groups) {
				result.replaceSubrange(whole, with: replacement)
			}
		}
		return result
	}
}

// MARK: - App style

extension SmartFormatter {
	static let casualTrailingPeriodSentenceLimit = 10

	/// Abbreviations whose final period is part of the word.
	private static let periodAbbreviations: Set<String> = [
		"etc.", "a.m.", "p.m.", "e.g.", "i.e.", "inc.", "jr.", "sr.", "vs.", "ltd.", "co.", "st.", "dr.", "mr.",
		"mrs.", "ms.",
	]

	/// Chat styles drop the final period the way people type in messages: Casual for short
	/// messages, Very casual always, and Very casual also starts in lowercase.
	static func applyStyle(_ text: String, style: DictationStyle) -> String {
		switch style {
		case .casual:
			guard sentenceCount(text) <= casualTrailingPeriodSentenceLimit else { return text }
			return removingTrailingPeriod(text)
		case .veryCasual:
			return lowercasingFirstLetterIfSafe(removingTrailingPeriod(text))
		case .formal, .excited, .verbatim:
			return text
		}
	}

	static func sentenceCount(_ text: String) -> Int {
		var count = 0
		text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .substringNotRequired]) {
			_, _, _, _ in count += 1
		}
		return count
	}

	static func removingTrailingPeriod(_ text: String) -> String {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.hasSuffix("."), !trimmed.hasSuffix(".."),
			!(trimmed.split(whereSeparator: \.isWhitespace).last.map {
				periodAbbreviations.contains($0.lowercased())
			} ?? false)
		else { return text }
		return String(trimmed.dropLast())
	}
}

// MARK: - Casing helpers

extension SmartFormatter {
	static func capitalizingFirstLetter(_ text: String) -> String {
		guard let index = text.firstIndex(where: \.isLetter), text[index].isLowercase else { return text }
		return text.replacingCharacters(in: index...index, with: text[index].uppercased())
	}

	/// Leaves "I", "I'm" and acronyms ("NASA") alone.
	static func lowercasingFirstLetterIfSafe(_ text: String) -> String {
		guard let index = text.firstIndex(where: \.isLetter), text[index].isUppercase else { return text }
		let word = text[index...].prefix { $0.isLetter || $0 == "'" || $0 == "’" }
		if word == "I" || word.hasPrefix("I'") || word.hasPrefix("I’") { return text }
		let letters = word.filter(\.isLetter)
		if letters.count > 1, letters.allSatisfy(\.isUppercase) { return text }
		return text.replacingCharacters(in: index...index, with: text[index].lowercased())
	}
}
