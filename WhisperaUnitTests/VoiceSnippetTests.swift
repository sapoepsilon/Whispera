import Foundation
import Testing

@testable import Whispera

struct PhraseMatcherTests {
	@Test func matchesCaseInsensitivelyAsAWholePhrase() {
		let matches = PhraseMatcher.matches(in: "Send it to My Address please", phrases: ["my address"])
		#expect(matches.count == 1)
		#expect((("Send it to My Address please") as NSString).substring(with: matches[0].range) == "My Address")
	}

	@Test func neverMatchesInsideALongerWordOrNextToDigitsOrUnderscores() {
		#expect(PhraseMatcher.matches(in: "the sigs are in", phrases: ["sig"]).isEmpty)
		#expect(PhraseMatcher.matches(in: "presig", phrases: ["sig"]).isEmpty)
		#expect(PhraseMatcher.matches(in: "sig2 and 2sig", phrases: ["sig"]).isEmpty)
		#expect(PhraseMatcher.matches(in: "my_sig sig_x", phrases: ["sig"]).isEmpty)
		#expect(PhraseMatcher.matches(in: "(sig)", phrases: ["sig"]).count == 1)
	}

	@Test func toleratesPunctuationTheRecognizerPutsBetweenWords() {
		#expect(PhraseMatcher.matches(in: "My, address.", phrases: ["my address"]).count == 1)
		#expect(PhraseMatcher.matches(in: "my  address", phrases: ["my address"]).count == 1)
		#expect(PhraseMatcher.matches(in: "my-address", phrases: ["my address"]).count == 1)
		#expect(PhraseMatcher.matches(in: "myaddress", phrases: ["my address"]).isEmpty)
	}

	@Test func longestMatchWinsAndShorterOverlapsAreDropped() {
		let text = "use my home address now"
		let matches = PhraseMatcher.matches(in: text, phrases: ["address", "my home address", "home"])
		#expect(matches.map(\.ruleIndex) == [1])
	}

	@Test func nonOverlappingPhrasesAllMatchInOrder() {
		let matches = PhraseMatcher.matches(in: "sig then addr then sig", phrases: ["addr", "sig"])
		#expect(matches.map(\.ruleIndex) == [1, 0, 1])
	}

	@Test func capturesTrailingPunctuationButNotDotsInsideWords() {
		let text = "my address. and my address.com"
		let matches = PhraseMatcher.matches(in: text, phrases: ["my address"])
		#expect(matches.count == 2)
		#expect(matches[0].trailingPunctuation.length == 1)
		#expect(matches[1].trailingPunctuation.length == 0)
	}

	@Test func normalizedKeyCollapsesCaseSpacingAndSeparators() {
		#expect(PhraseMatcher.normalizedKey("  My,  Address ") == "my address")
		#expect(PhraseMatcher.normalizedKey("...") == "")
	}

	@Test func matchesNonLatinPhrases() {
		#expect(PhraseMatcher.matches(in: "Мой адрес, пожалуйста", phrases: ["мой адрес"]).count == 1)
	}
}

struct SnippetExpanderTests {
	private let tokens = SnippetTokenContext(
		now: Date(timeIntervalSince1970: 0), locale: Locale(identifier: "en_US"),
		timeZone: TimeZone(identifier: "UTC")!, clipboard: { "copied" })

	@Test func wholeDictationTriggerBecomesTheExpansionWithoutTheRecognizersFullStop() {
		let snippets = [VoiceSnippet(trigger: "my signature", expansion: "Best,\nIzzy")]
		let result = SnippetExpander.apply("My signature.", snippets: snippets, tokens: tokens)
		#expect(result.text == "Best,\nIzzy")
		#expect(result.usage == ["snippet:my signature": 1])
	}

	@Test func midSentenceTriggerKeepsSentencePunctuation() {
		let snippets = [VoiceSnippet(trigger: "my email", expansion: "me@example.com")]
		let result = SnippetExpander.apply("Write to my email, thanks.", snippets: snippets, tokens: tokens)
		#expect(result.text == "Write to me@example.com, thanks.")
	}

	@Test func expansionEndingInPunctuationSwallowsTheRecognizersPunctuation() {
		let snippets = [VoiceSnippet(trigger: "thanks note", expansion: "Thanks so much!")]
		let result = SnippetExpander.apply("Hi. Thanks note.", snippets: snippets, tokens: tokens)
		#expect(result.text == "Hi. Thanks so much!")
	}

	@Test func longestTriggerWins() {
		let snippets = [
			VoiceSnippet(trigger: "address", expansion: "SHORT"),
			VoiceSnippet(trigger: "work address", expansion: "1 Infinite Loop"),
		]
		let result = SnippetExpander.apply("Ship to work address", snippets: snippets, tokens: tokens)
		#expect(result.text == "Ship to 1 Infinite Loop")
		#expect(result.usage == ["snippet:work address": 1])
	}

	@Test func expansionsAreNotExpandedAgain() {
		let snippets = [
			VoiceSnippet(trigger: "alpha", expansion: "beta"),
			VoiceSnippet(trigger: "beta", expansion: "gamma"),
		]
		#expect(SnippetExpander.apply("alpha", snippets: snippets, tokens: tokens).text == "beta")
	}

	@Test func countsEveryUse() {
		let snippets = [VoiceSnippet(trigger: "sig", expansion: "S")]
		let result = SnippetExpander.apply("sig and sig", snippets: snippets, tokens: tokens)
		#expect(result.text == "S and S")
		#expect(result.usage["snippet:sig"] == 2)
	}

	@Test func noTriggerLeavesTextUntouched() {
		let snippets = [VoiceSnippet(trigger: "sig", expansion: "S")]
		let result = SnippetExpander.apply("  nothing here ", snippets: snippets, tokens: tokens)
		#expect(result.text == "  nothing here ")
		#expect(result.usage.isEmpty)
	}

	@Test func rendersDynamicTokens() {
		let snippets = [VoiceSnippet(trigger: "stamp", expansion: "{date} {time} [{clipboard}] {other}")]
		let result = SnippetExpander.apply("stamp", snippets: snippets, tokens: tokens)
		#expect(result.text == "January 1, 1970 12:00\u{202F}AM [copied] {other}" || result.text == "January 1, 1970 12:00 AM [copied] {other}")
	}

	@Test func clipboardIsOnlyReadWhenAsked() {
		var reads = 0
		let counting = SnippetTokenContext(clipboard: {
			reads += 1
			return "x"
		})
		_ = counting.render("no tokens here {date}")
		#expect(reads == 0)
		#expect(counting.render("{clipboard}") == "x")
		#expect(reads == 1)
	}
}

struct ReplacementPairTests {
	@Test func replacesWholeWordsCaseInsensitively() {
		let pairs = [ReplacementPair(word: "teh", replacement: "the")]
		let result = TranscriptTextProcessor.applyReplacementPairs("Teh cat saw teh dog, not tehran.", pairs: pairs)
		#expect(result.text == "The cat saw the dog, not tehran.")
		#expect(result.usage == ["pair:teh": 2])
	}

	@Test func keepsTheUsersSpellingOtherwise() {
		let pairs = [ReplacementPair(word: "k eights", replacement: "k8s")]
		let result = TranscriptTextProcessor.applyReplacementPairs("Deploy to K eights.", pairs: pairs)
		#expect(result.text == "Deploy to k8s.")
	}

	@Test func processorAppliesPairsAfterCustomWordsAndReportsUsage() {
		var configuration = TextProcessingConfiguration()
		configuration.fillerWordRemovalEnabled = false
		configuration.customWords = ["Whispera"]
		configuration.replacementPairs = [ReplacementPair(word: "gonna", replacement: "going to")]
		let processor = TranscriptTextProcessor(configuration: configuration)
		let result = processor.processReportingUsage("Whispera is gonna win", language: .userSelected("en"))
		#expect(result.text == "Whispera is going to win")
		#expect(result.usage == ["word:whispera": 1, "pair:gonna": 1])
		#expect(processor.process("Whispera is gonna win", language: .userSelected("en")) == result.text)
	}
}

struct DictionaryValidationTests {
	private let namespace = DictionaryNamespace(
		words: ["Kubernetes"], pairs: [ReplacementPair(word: "teh", replacement: "the")],
		snippets: [VoiceSnippet(trigger: "my address", expansion: "1 Main St")])

	@Test func blocksDuplicatesAcrossAllLists() {
		#expect(namespace.validateSnippet(trigger: "KUBERNETES", expansion: "x") == .duplicate("KUBERNETES"))
		#expect(namespace.validateSnippet(trigger: "Teh", expansion: "x") == .duplicate("Teh"))
		#expect(namespace.validateSnippet(trigger: "My, Address", expansion: "x") == .duplicate("My, Address"))
		#expect(namespace.validateEntry(word: "my address", replacement: "") == .duplicate("my address"))
		#expect(namespace.validateEntry(word: "kubernetes", replacement: "k8s") == .duplicate("kubernetes"))
	}

	@Test func editingAnEntryMayKeepItsOwnText() {
		#expect(namespace.validateSnippet(trigger: "My Address", expansion: "2 Main St", editing: "my address") == nil)
		#expect(namespace.validateEntry(word: "Teh", replacement: "THE", editing: "teh") == nil)
	}

	@Test func enforcesLengthLimits() {
		let longTrigger = String(repeating: "a", count: DictionaryLimits.maxTriggerLength + 1)
		#expect(namespace.validateSnippet(trigger: longTrigger, expansion: "x") == .tooLong(limit: 60))
		#expect(
			namespace.validateSnippet(trigger: String(repeating: "a", count: 60), expansion: "x") == nil)
		let longExpansion = String(repeating: "b", count: DictionaryLimits.maxExpansionLength + 1)
		#expect(namespace.validateSnippet(trigger: "ok", expansion: longExpansion) == .expansionTooLong(limit: 4000))
		#expect(namespace.validateSnippet(trigger: "ok", expansion: "  \n") == .expansionEmpty)
		#expect(namespace.validateSnippet(trigger: " , ", expansion: "x") == .empty)
	}

	@Test func enforcesTheItemLimit() {
		let full = DictionaryNamespace(
			words: (0..<DictionaryLimits.maxItems).map { "w\($0)" }, pairs: [], snippets: [])
		#expect(full.validateEntry(word: "new", replacement: "") == .limitReached(1000))
	}
}

struct DictionaryTransferTests {
	private let empty = DictionaryNamespace(words: [], pairs: [], snippets: [])

	@Test func parsesQuotedCSVWithCommasNewlinesAndQuotes() {
		let rows = DictionaryTransfer.parseCSV("a,b\r\n\"x, y\",\"line1\nline2\"\n\"say \"\"hi\"\"\",\n")
		#expect(rows == [["a", "b"], ["x, y", "line1\nline2"], ["say \"hi\"", ""]])
	}

	@Test func dictionaryCSVSkipsTheHeaderAndReadsOptionalReplacements() throws {
		let csv = "word,replacement\nKubernetes\nteh,the\n\n"
		let items = try DictionaryTransfer.parseDictionary(Data(csv.utf8), format: .csv)
		#expect(items == [DictionaryImportItem(word: "Kubernetes"), DictionaryImportItem(word: "teh", replacement: "the")])
	}

	@Test func dictionaryJSONAcceptsStringsObjectsAndTheExportLayout() throws {
		let bare = #"["Grafana", {"word": "teh", "replacement": "the"}]"#
		#expect(
			try DictionaryTransfer.parseDictionary(Data(bare.utf8), format: .json) == [
				DictionaryImportItem(word: "Grafana"), DictionaryImportItem(word: "teh", replacement: "the"),
			])
		let exported = DictionaryTransfer.exportDictionary(
			words: ["Grafana"], pairs: [ReplacementPair(word: "teh", replacement: "the")], format: .json)
		#expect(
			try DictionaryTransfer.parseDictionary(exported, format: .json) == [
				DictionaryImportItem(word: "Grafana"), DictionaryImportItem(word: "teh", replacement: "the"),
			])
	}

	@Test func snippetsRoundTripThroughBothFormats() throws {
		let snippets = [
			VoiceSnippet(trigger: "sig", expansion: "Best,\n\"Izzy\""),
			VoiceSnippet(trigger: "addr", expansion: "1 Main St, Town"),
		]
		for format in DictionaryTransferFormat.allCases {
			let data = DictionaryTransfer.exportSnippets(snippets, format: format)
			#expect(try DictionaryTransfer.parseSnippets(data, format: format) == snippets)
		}
	}

	@Test func dictionaryCSVRoundTrips() throws {
		let data = DictionaryTransfer.exportDictionary(
			words: ["A, Inc."], pairs: [ReplacementPair(word: "teh", replacement: "the")], format: .csv)
		#expect(
			try DictionaryTransfer.parseDictionary(data, format: .csv) == [
				DictionaryImportItem(word: "A, Inc.", replacement: ""),
				DictionaryImportItem(word: "teh", replacement: "the"),
			])
	}

	@Test func rejectsUnreadableAndEmptyFiles() {
		#expect(throws: DictionaryTransferError.unreadable) {
			try DictionaryTransfer.parseDictionary(Data("{not json".utf8), format: .json)
		}
		#expect(throws: DictionaryTransferError.noEntries) {
			try DictionaryTransfer.parseSnippets(Data("trigger,expansion\n".utf8), format: .csv)
		}
		#expect(throws: DictionaryTransferError.tooLarge) {
			try DictionaryTransfer.parseDictionary(
				Data(count: DictionaryTransfer.maxFileSize + 1), format: .csv)
		}
	}

	@Test func mergeDedupesAgainstExistingEntriesAndWithinTheFile() {
		let existing = DictionaryNamespace(
			words: ["Grafana"], pairs: [], snippets: [VoiceSnippet(trigger: "sig", expansion: "S")])
		let items = [
			DictionaryImportItem(word: "grafana"),
			DictionaryImportItem(word: "Loki"),
			DictionaryImportItem(word: "LOKI", replacement: "x"),
			DictionaryImportItem(word: "SIG"),
			DictionaryImportItem(word: "teh", replacement: "the"),
			DictionaryImportItem(word: "  "),
			DictionaryImportItem(word: String(repeating: "z", count: 61)),
			DictionaryImportItem(word: "same", replacement: "same"),
		]
		let merged = DictionaryTransfer.mergeDictionary(items, into: existing)
		#expect(merged.namespace.words == ["Grafana", "Loki", "same"])
		#expect(merged.namespace.pairs == [ReplacementPair(word: "teh", replacement: "the")])
		#expect(merged.report == DictionaryImportReport(added: 3, duplicates: 3, invalid: 2, overLimit: 0))
	}

	@Test func mergeStopsAtTheItemLimit() {
		let existing = DictionaryNamespace(words: (0..<995).map { "w\($0)" }, pairs: [], snippets: [])
		let items = (0..<10).map { DictionaryImportItem(word: "new\($0)") }
		let merged = DictionaryTransfer.mergeDictionary(items, into: existing)
		#expect(merged.namespace.dictionaryCount == DictionaryLimits.maxItems)
		#expect(merged.report.added == 5)
		#expect(merged.report.overLimit == 5)
	}

	@Test func snippetMergeChecksTriggersAgainstDictionaryWords() {
		let existing = DictionaryNamespace(words: ["Grafana"], pairs: [], snippets: [])
		let merged = DictionaryTransfer.mergeSnippets(
			[
				VoiceSnippet(trigger: "grafana", expansion: "x"),
				VoiceSnippet(trigger: "sig", expansion: "S"),
				VoiceSnippet(trigger: "Sig", expansion: "T"),
				VoiceSnippet(trigger: "empty", expansion: ""),
			], into: existing)
		#expect(merged.namespace.snippets == [VoiceSnippet(trigger: "sig", expansion: "S")])
		#expect(merged.report == DictionaryImportReport(added: 1, duplicates: 2, invalid: 1, overLimit: 0))
	}

	@Test func importLargerThanTheLimitAddsOnlyUpToIt() throws {
		let csv = (0..<1200).map { "word\($0)" }.joined(separator: "\n")
		let items = try DictionaryTransfer.parseDictionary(Data(csv.utf8), format: .csv)
		let merged = DictionaryTransfer.mergeDictionary(items, into: empty)
		#expect(merged.report.added == 1000)
		#expect(merged.report.overLimit == 200)
	}
}

struct DictionaryStoreTests {
	private func makeDefaults(_ name: String = #function) -> (UserDefaults, String) {
		let suite = "DictionaryStoreTests.\(name).\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defaults.removePersistentDomain(forName: suite)
		return (defaults, suite)
	}

	@Test func persistsPairsSnippetsUsageAndStars() {
		let (defaults, suite) = makeDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		DictionaryStore.setReplacementPairs([ReplacementPair(word: "teh", replacement: "the")], in: defaults)
		DictionaryStore.setSnippets([VoiceSnippet(trigger: "sig", expansion: "S")], in: defaults)
		DictionaryStore.recordUsage(["pair:teh": 2], in: defaults)
		DictionaryStore.recordUsage(["pair:teh": 1, "snippet:sig": 0], in: defaults)
		DictionaryStore.toggleStar("snippet:sig", in: defaults)

		#expect(DictionaryStore.replacementPairs(from: defaults) == [ReplacementPair(word: "teh", replacement: "the")])
		#expect(DictionaryStore.snippets(from: defaults) == [VoiceSnippet(trigger: "sig", expansion: "S")])
		#expect(DictionaryStore.usageCounts(from: defaults) == ["pair:teh": 3])
		#expect(DictionaryStore.starred(from: defaults) == ["snippet:sig"])
		#expect(TextProcessingSettings.configuration(from: defaults).replacementPairs.count == 1)

		DictionaryStore.moveMetadata(from: "snippet:sig", to: "snippet:signature", in: defaults)
		#expect(DictionaryStore.starred(from: defaults) == ["snippet:signature"])
		DictionaryStore.moveMetadata(from: "pair:teh", to: "word:teh", in: defaults)
		#expect(DictionaryStore.usageCounts(from: defaults) == ["word:teh": 3])
		DictionaryStore.forget("word:teh", in: defaults)
		#expect(DictionaryStore.usageCounts(from: defaults).isEmpty)
	}

	@Test func snippetStageExpandsAndCountsTheFinalDictation() {
		let (defaults, suite) = makeDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		DictionaryStore.setSnippets([VoiceSnippet(trigger: "my email", expansion: "me@example.com")], in: defaults)
		let result = VoiceSnippetStage.apply(
			to: DictationResult(text: "My email.", history: nil), defaults: defaults)
		#expect(result.text == "me@example.com")
		#expect(DictionaryStore.usageCounts(from: defaults) == ["snippet:my email": 1])
	}

	@Test func listingPutsStarsFirstThenSortsByUsageOrName() {
		let rows = DictionaryListing.dictionaryRows(
			words: ["beta", "alpha", "gamma"], pairs: [ReplacementPair(word: "teh", replacement: "the")],
			usage: ["word:gamma": 5, "pair:teh": 2], starred: ["word:beta"], search: "", order: .mostUsed)
		#expect(rows.map(\.word) == ["beta", "gamma", "teh", "alpha"])
		let alphabetical = DictionaryListing.dictionaryRows(
			words: ["beta", "alpha"], pairs: [], usage: ["word:beta": 9], starred: [], search: "", order: .alphabetical)
		#expect(alphabetical.map(\.word) == ["alpha", "beta"])
		let searched = DictionaryListing.dictionaryRows(
			words: ["alpha"], pairs: [ReplacementPair(word: "teh", replacement: "the")], usage: [:], starred: [],
			search: "THE", order: .mostUsed)
		#expect(searched.map(\.word) == ["teh"])
	}

	@Test @MainActor func modelEditsKeepUsageAndConvertBetweenWordAndPair() {
		let (defaults, suite) = makeDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		TextProcessingSettings.setCustomWords(["Grafana", "teh"], in: defaults)
		DictionaryStore.recordUsage(["word:teh": 4], in: defaults)
		let model = DictionarySnippetsModel(defaults: defaults)
		let row = DictionaryRow(word: "teh", replacement: nil, usage: 4, isStarred: false)

		#expect(model.saveEntry(word: "grafana", replacement: "") == .duplicate("grafana"))
		#expect(model.saveEntry(word: "teh", replacement: "the", editing: row) == nil)
		#expect(TextProcessingSettings.customWords(from: defaults) == ["Grafana"])
		#expect(DictionaryStore.replacementPairs(from: defaults) == [ReplacementPair(word: "teh", replacement: "the")])
		#expect(DictionaryStore.usageCounts(from: defaults) == ["pair:teh": 4])

		#expect(model.saveSnippet(trigger: "Grafana", expansion: "x") == .duplicate("Grafana"))
		#expect(model.saveSnippet(trigger: "sig", expansion: "S") == nil)
		#expect(model.saveSnippet(trigger: "signature", expansion: "S2", editing: model.snippets[0]) == nil)
		#expect(model.snippets == [VoiceSnippet(trigger: "signature", expansion: "S2")])
		model.deleteSnippet(model.snippets[0])
		#expect(DictionaryStore.snippets(from: defaults).isEmpty)
	}
}
