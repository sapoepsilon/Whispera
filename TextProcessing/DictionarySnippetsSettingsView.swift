import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One row of the Dictionary list: a custom word, or a word with a replacement.
struct DictionaryRow: Identifiable, Equatable {
	let word: String
	let replacement: String?
	let usage: Int
	let isStarred: Bool

	var kind: DictionaryEntryKind { replacement == nil ? .word : .pair }
	var key: String { DictionaryEntryKey.make(kind, word) }
	var id: String { key }
}

struct SnippetRow: Identifiable, Equatable {
	let snippet: VoiceSnippet
	let usage: Int
	let isStarred: Bool

	var key: String { DictionaryEntryKey.make(.snippet, snippet.trigger) }
	var id: String { key }
}

enum DictionarySortOrder: String, CaseIterable, Identifiable {
	case mostUsed, alphabetical

	var id: String { rawValue }

	var title: String {
		switch self {
		case .mostUsed: return String(localized: "Most Used")
		case .alphabetical: return String(localized: "A–Z")
		}
	}
}

/// Search and sort for both lists: starred entries first, then the chosen order.
enum DictionaryListing {
	static func dictionaryRows(
		words: [String], pairs: [ReplacementPair], usage: [String: Int], starred: Set<String>,
		search: String, order: DictionarySortOrder
	) -> [DictionaryRow] {
		let rows =
			words.map { word in
				let key = DictionaryEntryKey.make(.word, word)
				return DictionaryRow(word: word, replacement: nil, usage: usage[key] ?? 0, isStarred: starred.contains(key))
			}
			+ pairs.map { pair in
				let key = DictionaryEntryKey.make(.pair, pair.word)
				return DictionaryRow(
					word: pair.word, replacement: pair.replacement, usage: usage[key] ?? 0,
					isStarred: starred.contains(key))
			}
		let query = search.trimmingCharacters(in: .whitespaces)
		let filtered =
			query.isEmpty
			? rows
			: rows.filter {
				$0.word.localizedCaseInsensitiveContains(query)
					|| ($0.replacement?.localizedCaseInsensitiveContains(query) ?? false)
			}
		return sorted(filtered, order: order, starred: \.isStarred, usage: \.usage, title: \.word)
	}

	static func snippetRows(
		snippets: [VoiceSnippet], usage: [String: Int], starred: Set<String>, search: String,
		order: DictionarySortOrder
	) -> [SnippetRow] {
		let rows = snippets.map { snippet in
			let key = DictionaryEntryKey.make(.snippet, snippet.trigger)
			return SnippetRow(snippet: snippet, usage: usage[key] ?? 0, isStarred: starred.contains(key))
		}
		let query = search.trimmingCharacters(in: .whitespaces)
		let filtered =
			query.isEmpty
			? rows
			: rows.filter {
				$0.snippet.trigger.localizedCaseInsensitiveContains(query)
					|| $0.snippet.expansion.localizedCaseInsensitiveContains(query)
			}
		return sorted(filtered, order: order, starred: \.isStarred, usage: \.usage, title: \.snippet.trigger)
	}

	private static func sorted<Row>(
		_ rows: [Row], order: DictionarySortOrder, starred: KeyPath<Row, Bool>, usage: KeyPath<Row, Int>,
		title: KeyPath<Row, String>
	) -> [Row] {
		rows.sorted { lhs, rhs in
			if lhs[keyPath: starred] != rhs[keyPath: starred] { return lhs[keyPath: starred] }
			if order == .mostUsed, lhs[keyPath: usage] != rhs[keyPath: usage] {
				return lhs[keyPath: usage] > rhs[keyPath: usage]
			}
			return lhs[keyPath: title].localizedCaseInsensitiveCompare(rhs[keyPath: title]) == .orderedAscending
		}
	}
}

/// The stored dictionary, replacement pairs and snippets, kept in step with writes from elsewhere
/// (links, the CLI, dictations counting usage).
@MainActor
@Observable
final class DictionarySnippetsModel {
	private(set) var words: [String] = []
	private(set) var pairs: [ReplacementPair] = []
	private(set) var snippets: [VoiceSnippet] = []
	private(set) var usage: [String: Int] = [:]
	private(set) var starred: Set<String> = []
	@ObservationIgnored let defaults: UserDefaults
	@ObservationIgnored private var observer: DefaultsKeyObserver?

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		reload()
		observer = DefaultsKeyObserver(defaults: defaults, keys: DictionaryStore.observedKeys) { [weak self] in
			self?.reload()
		}
	}

	var namespace: DictionaryNamespace {
		DictionaryNamespace(words: words, pairs: pairs, snippets: snippets)
	}

	func reload() {
		let storedWords = TextProcessingSettings.customWords(from: defaults)
		if storedWords != words { words = storedWords }
		let storedPairs = DictionaryStore.replacementPairs(from: defaults)
		if storedPairs != pairs { pairs = storedPairs }
		let storedSnippets = DictionaryStore.snippets(from: defaults)
		if storedSnippets != snippets { snippets = storedSnippets }
		let storedUsage = DictionaryStore.usageCounts(from: defaults)
		if storedUsage != usage { usage = storedUsage }
		let storedStars = DictionaryStore.starred(from: defaults)
		if storedStars != starred { starred = storedStars }
	}

	/// Adds, or with `editing` replaces, a dictionary entry. An empty replacement makes it a
	/// custom word, which also biases recognition; otherwise it is a replacement pair.
	@discardableResult
	func saveEntry(word: String, replacement: String, editing: DictionaryRow? = nil) -> DictionaryValidationError? {
		reload()
		let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
		let replacement = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
		if let error = namespace.validateEntry(
			word: word, replacement: replacement, editing: editing.map { PhraseMatcher.normalizedKey($0.word) })
		{
			return error
		}
		var newWords = words
		var newPairs = pairs
		if let editing {
			newWords.removeAll { $0 == editing.word && editing.replacement == nil }
			newPairs.removeAll { $0.word == editing.word && editing.replacement != nil }
		}
		let isWord = replacement.isEmpty || replacement == word
		if isWord {
			if let editing, editing.replacement == nil, let index = words.firstIndex(of: editing.word) {
				newWords.insert(word, at: min(index, newWords.count))
			} else {
				newWords.append(word)
			}
		} else {
			let pair = ReplacementPair(word: word, replacement: replacement)
			if let editing, editing.replacement != nil, let index = pairs.firstIndex(where: { $0.word == editing.word }) {
				newPairs.insert(pair, at: min(index, newPairs.count))
			} else {
				newPairs.append(pair)
			}
		}
		if let editing {
			DictionaryStore.moveMetadata(
				from: editing.key, to: DictionaryEntryKey.make(isWord ? .word : .pair, word), in: defaults)
		}
		TextProcessingSettings.setCustomWords(newWords, in: defaults)
		DictionaryStore.setReplacementPairs(newPairs, in: defaults)
		reload()
		return nil
	}

	func deleteEntry(_ row: DictionaryRow) {
		if row.replacement == nil {
			TextProcessingSettings.removeCustomWord(row.word, in: defaults)
		} else {
			DictionaryStore.setReplacementPairs(pairs.filter { $0.word != row.word }, in: defaults)
		}
		DictionaryStore.forget(row.key, in: defaults)
		reload()
	}

	@discardableResult
	func saveSnippet(trigger: String, expansion: String, editing: VoiceSnippet? = nil) -> DictionaryValidationError? {
		reload()
		let trigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
		if let error = namespace.validateSnippet(trigger: trigger, expansion: expansion, editing: editing?.id) {
			return error
		}
		let snippet = VoiceSnippet(trigger: trigger, expansion: expansion)
		var updated = snippets
		if let editing, let index = updated.firstIndex(where: { $0.id == editing.id }) {
			updated[index] = snippet
			DictionaryStore.moveMetadata(
				from: DictionaryEntryKey.make(.snippet, editing.trigger),
				to: DictionaryEntryKey.make(.snippet, trigger), in: defaults)
		} else {
			updated.append(snippet)
		}
		DictionaryStore.setSnippets(updated, in: defaults)
		reload()
		return nil
	}

	func deleteSnippet(_ snippet: VoiceSnippet) {
		DictionaryStore.setSnippets(snippets.filter { $0.id != snippet.id }, in: defaults)
		DictionaryStore.forget(DictionaryEntryKey.make(.snippet, snippet.trigger), in: defaults)
		reload()
	}

	func toggleStar(_ key: String) {
		DictionaryStore.toggleStar(key, in: defaults)
		reload()
	}

	func importDictionary(_ data: Data, format: DictionaryTransferFormat) throws -> DictionaryImportReport {
		let items = try DictionaryTransfer.parseDictionary(data, format: format)
		reload()
		let merged = DictionaryTransfer.mergeDictionary(items, into: namespace)
		TextProcessingSettings.setCustomWords(merged.namespace.words, in: defaults)
		DictionaryStore.setReplacementPairs(merged.namespace.pairs, in: defaults)
		reload()
		return merged.report
	}

	func importSnippets(_ data: Data, format: DictionaryTransferFormat) throws -> DictionaryImportReport {
		let items = try DictionaryTransfer.parseSnippets(data, format: format)
		reload()
		let merged = DictionaryTransfer.mergeSnippets(items, into: namespace)
		DictionaryStore.setSnippets(merged.namespace.snippets, in: defaults)
		reload()
		return merged.report
	}
}

struct DictionarySnippetsSettingsSection: View {
	enum Tab: String, CaseIterable, Identifiable {
		case dictionary, snippets
		var id: String { rawValue }
	}

	enum Editor: Identifiable {
		case entry(DictionaryRow?)
		case snippet(VoiceSnippet?)

		var id: String {
			switch self {
			case .entry(let row): return "entry:" + (row?.id ?? "new")
			case .snippet(let snippet): return "snippet:" + (snippet?.id ?? "new")
			}
		}
	}

	struct Notice: Identifiable {
		let id = UUID()
		let title: String
		let message: String
	}

	@State private var model = DictionarySnippetsModel()
	@State private var tab: Tab = .dictionary
	@State private var search = ""
	@AppStorage("dictionarySortOrder") private var sortOrderRaw = DictionarySortOrder.mostUsed.rawValue
	@State private var newWord = ""
	@State private var newReplacement = ""
	@State private var editor: Editor?
	@State private var notice: Notice?

	private var sortOrder: DictionarySortOrder { DictionarySortOrder(rawValue: sortOrderRaw) ?? .mostUsed }

	var body: some View {
		SettingsSection("Dictionary & Snippets") {
			Picker("List", selection: $tab) {
				Text("Dictionary").tag(Tab.dictionary)
				Text("Snippets").tag(Tab.snippets)
			}
			.pickerStyle(.segmented)
			.labelsHidden()

			HStack(spacing: 6) {
				TextField("Search", text: $search)
					.textFieldStyle(.roundedBorder)
				Picker("Sort", selection: $sortOrderRaw) {
					ForEach(DictionarySortOrder.allCases) { order in
						Text(order.title).tag(order.rawValue)
					}
				}
				.labelsHidden()
				.frame(width: 110)
				transferMenu
			}

			switch tab {
			case .dictionary: dictionaryList
			case .snippets: snippetList
			}
		}
		.sheet(item: $editor) { editor in
			switch editor {
			case .entry(let row):
				DictionaryEntryEditor(row: row) { word, replacement in
					model.saveEntry(word: word, replacement: replacement, editing: row)
				}
			case .snippet(let snippet):
				SnippetEditor(snippet: snippet) { trigger, expansion in
					model.saveSnippet(trigger: trigger, expansion: expansion, editing: snippet)
				}
			}
		}
		.alert(
			notice?.title ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } }),
			presenting: notice
		) { _ in
			Button("OK", role: .cancel) {}
		} message: { notice in
			Text(notice.message)
		}
	}

	// MARK: Dictionary

	@ViewBuilder
	private var dictionaryList: some View {
		SettingRow(
			"Add to Dictionary",
			description: "Words Whisper should spell your way. Add a replacement to always correct a misspelling."
		) {
			HStack(spacing: 6) {
				TextField("Word", text: $newWord)
					.textFieldStyle(.roundedBorder)
					.frame(width: 120)
					.onSubmit(addEntry)
					.accessibilityIdentifier("customWordField")
				TextField("Replace with (optional)", text: $newReplacement)
					.textFieldStyle(.roundedBorder)
					.frame(width: 150)
					.onSubmit(addEntry)
				Button("Add", action: addEntry)
					.disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
			}
		}

		let rows = DictionaryListing.dictionaryRows(
			words: model.words, pairs: model.pairs, usage: model.usage, starred: model.starred, search: search,
			order: sortOrder)
		if rows.isEmpty {
			Text(search.isEmpty ? "No dictionary entries yet." : "No matches.")
				.font(.caption)
				.foregroundColor(.secondary)
		} else {
			entryScroller {
				ForEach(rows) { row in
					EntryRowView(
						title: row.word, detail: row.replacement.map { "→ \($0)" }, usage: row.usage,
						isStarred: row.isStarred,
						onStar: { model.toggleStar(row.key) },
						onEdit: { editor = .entry(row) },
						onDelete: { model.deleteEntry(row) })
				}
			}
		}
	}

	private func addEntry() {
		if let error = model.saveEntry(word: newWord, replacement: newReplacement) {
			notice = Notice(title: String(localized: "Couldn't Add Entry"), message: error.message)
			return
		}
		newWord = ""
		newReplacement = ""
	}

	// MARK: Snippets

	@ViewBuilder
	private var snippetList: some View {
		SettingRow(
			"Snippets",
			description:
				"Say a trigger phrase to type saved text. Expansions can use {date}, {time} and {clipboard}."
		) {
			Button("Add Snippet…") { editor = .snippet(nil) }
		}

		let rows = DictionaryListing.snippetRows(
			snippets: model.snippets, usage: model.usage, starred: model.starred, search: search, order: sortOrder)
		if rows.isEmpty {
			Text(search.isEmpty ? "No snippets yet." : "No matches.")
				.font(.caption)
				.foregroundColor(.secondary)
		} else {
			entryScroller {
				ForEach(rows) { row in
					EntryRowView(
						title: row.snippet.trigger,
						detail: row.snippet.expansion.replacingOccurrences(of: "\n", with: " ⏎ "),
						usage: row.usage, isStarred: row.isStarred,
						onStar: { model.toggleStar(row.key) },
						onEdit: { editor = .snippet(row.snippet) },
						onDelete: { model.deleteSnippet(row.snippet) })
				}
			}
		}
	}

	private func entryScroller<Content: View>(@ViewBuilder content: () -> Content) -> some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 2) {
				content()
			}
		}
		.frame(minHeight: 60, maxHeight: 240)
	}

	// MARK: Import & export

	private var transferMenu: some View {
		Menu {
			Button("Import…", action: importList)
			Divider()
			Button("Export as JSON…") { exportList(.json) }
			Button("Export as CSV…") { exportList(.csv) }
		} label: {
			Image(systemName: "square.and.arrow.up.on.square")
		}
		.menuStyle(.borderlessButton)
		.fixedSize()
		.accessibilityLabel("Import or Export")
	}

	private func importList() {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = DictionaryTransferFormat.allCases.map(\.contentType)
		panel.allowsMultipleSelection = false
		panel.canChooseDirectories = false
		panel.message =
			tab == .dictionary
			? String(localized: "Choose a JSON file, or a CSV file with rows of word[,replacement].")
			: String(localized: "Choose a JSON file, or a CSV file with rows of trigger,expansion.")
		guard panel.runModal() == .OK, let url = panel.url else { return }
		do {
			guard let format = DictionaryTransferFormat(url: url) else { throw DictionaryTransferError.unreadable }
			let data = try Data(contentsOf: url)
			let report =
				tab == .dictionary
				? try model.importDictionary(data, format: format)
				: try model.importSnippets(data, format: format)
			AppLogger.shared.ui.info(
				"Imported \(report.added) \(tab.rawValue) entries, skipped \(report.duplicates + report.invalid + report.overLimit)")
			notice = Notice(title: String(localized: "Import Finished"), message: report.message)
		} catch {
			AppLogger.shared.ui.error("Dictionary import failed: \(error.localizedDescription)")
			notice = Notice(title: String(localized: "Couldn't Import"), message: error.localizedDescription)
		}
	}

	private func exportList(_ format: DictionaryTransferFormat) {
		let panel = NSSavePanel()
		panel.allowedContentTypes = [format.contentType]
		let base = tab == .dictionary ? "Whispera Dictionary" : "Whispera Snippets"
		panel.nameFieldStringValue = "\(base).\(format.rawValue)"
		guard panel.runModal() == .OK, let url = panel.url else { return }
		let data =
			tab == .dictionary
			? DictionaryTransfer.exportDictionary(words: model.words, pairs: model.pairs, format: format)
			: DictionaryTransfer.exportSnippets(model.snippets, format: format)
		do {
			try data.write(to: url, options: .atomic)
			let count = tab == .dictionary ? model.words.count + model.pairs.count : model.snippets.count
			notice = Notice(
				title: String(localized: "Export Finished"),
				message: String(localized: "Exported \(count) entries to \(url.lastPathComponent)."))
		} catch {
			AppLogger.shared.ui.error("Dictionary export failed: \(error.localizedDescription)")
			notice = Notice(title: String(localized: "Couldn't Export"), message: error.localizedDescription)
		}
	}
}

private struct EntryRowView: View {
	let title: String
	let detail: String?
	let usage: Int
	let isStarred: Bool
	let onStar: () -> Void
	let onEdit: () -> Void
	let onDelete: () -> Void

	var body: some View {
		HStack(spacing: 8) {
			Button(action: onStar) {
				Image(systemName: isStarred ? "star.fill" : "star")
					.foregroundColor(isStarred ? .yellow : .secondary)
			}
			.buttonStyle(.plain)
			.accessibilityLabel(isStarred ? "Unstar \(title)" : "Star \(title)")
			VStack(alignment: .leading, spacing: 1) {
				Text(verbatim: title)
					.lineLimit(1)
				if let detail {
					Text(verbatim: detail)
						.font(.caption)
						.foregroundColor(.secondary)
						.lineLimit(1)
						.truncationMode(.tail)
				}
			}
			Spacer(minLength: 4)
			if usage > 0 {
				Text("\(usage)×")
					.font(.caption.monospacedDigit())
					.foregroundColor(.secondary)
					.help("Times used")
			}
			Button(action: onEdit) { Image(systemName: "pencil") }
				.buttonStyle(.plain)
				.accessibilityLabel("Edit \(title)")
			Button(action: onDelete) { Image(systemName: "trash") }
				.buttonStyle(.plain)
				.foregroundColor(.secondary)
				.accessibilityLabel("Delete \(title)")
		}
		.padding(.vertical, 3)
		.padding(.horizontal, 4)
	}
}

private struct DictionaryEntryEditor: View {
	let row: DictionaryRow?
	let onSave: (String, String) -> DictionaryValidationError?
	@State private var word: String
	@State private var replacement: String
	@State private var error: DictionaryValidationError?
	@Environment(\.dismiss) private var dismiss

	init(row: DictionaryRow?, onSave: @escaping (String, String) -> DictionaryValidationError?) {
		self.row = row
		self.onSave = onSave
		_word = State(initialValue: row?.word ?? "")
		_replacement = State(initialValue: row?.replacement ?? "")
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text(row == nil ? "Add Dictionary Entry" : "Edit Dictionary Entry")
				.font(.headline)
			TextField("Word or phrase", text: $word)
				.textFieldStyle(.roundedBorder)
			TextField("Replace with (optional)", text: $replacement)
				.textFieldStyle(.roundedBorder)
			Text("Leave the replacement empty for a word Whisper should learn to spell.")
				.font(.caption)
				.foregroundColor(.secondary)
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.keyboardShortcut(.cancelAction)
				Button("Save") {
					if let failure = onSave(word, replacement) { error = failure } else { dismiss() }
				}
				.keyboardShortcut(.defaultAction)
				.disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
			}
		}
		.padding(20)
		.frame(width: 380)
		.alert("Couldn't Save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } }), presenting: error) { _ in
			Button("OK", role: .cancel) {}
		} message: { error in
			Text(error.message)
		}
	}
}

private struct SnippetEditor: View {
	let snippet: VoiceSnippet?
	let onSave: (String, String) -> DictionaryValidationError?
	@State private var trigger: String
	@State private var expansion: String
	@State private var error: DictionaryValidationError?
	@Environment(\.dismiss) private var dismiss

	init(snippet: VoiceSnippet?, onSave: @escaping (String, String) -> DictionaryValidationError?) {
		self.snippet = snippet
		self.onSave = onSave
		_trigger = State(initialValue: snippet?.trigger ?? "")
		_expansion = State(initialValue: snippet?.expansion ?? "")
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			Text(snippet == nil ? "Add Snippet" : "Edit Snippet")
				.font(.headline)
			Text("Trigger phrase")
				.font(.caption)
			TextField("e.g. my calendar link", text: $trigger)
				.textFieldStyle(.roundedBorder)
			Text("\(trigger.count)/\(DictionaryLimits.maxTriggerLength)")
				.font(.caption2.monospacedDigit())
				.foregroundColor(trigger.count > DictionaryLimits.maxTriggerLength ? .red : .secondary)
			Text("Expands to")
				.font(.caption)
			TextEditor(text: $expansion)
				.font(.body)
				.frame(minHeight: 120)
				.overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
			HStack {
				Text("Tokens: {date} {time} {clipboard}")
					.font(.caption)
					.foregroundColor(.secondary)
				Spacer()
				Text("\(expansion.count)/\(DictionaryLimits.maxExpansionLength)")
					.font(.caption2.monospacedDigit())
					.foregroundColor(expansion.count > DictionaryLimits.maxExpansionLength ? .red : .secondary)
			}
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.keyboardShortcut(.cancelAction)
				Button("Save") {
					if let failure = onSave(trigger, expansion) { error = failure } else { dismiss() }
				}
				.keyboardShortcut(.defaultAction)
			}
		}
		.padding(20)
		.frame(width: 440)
		.alert("Couldn't Save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } }), presenting: error) { _ in
			Button("OK", role: .cancel) {}
		} message: { error in
			Text(error.message)
		}
	}
}
