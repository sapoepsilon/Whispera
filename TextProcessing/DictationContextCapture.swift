// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import AppKit
import ApplicationServices
import Foundation

/// Reads the focused text field of another app through Accessibility. Every call runs off the
/// main thread and is abandoned when it takes longer than its deadline, because a hung app can
/// block an AX call for seconds.
enum FocusedTextReader {
	static let timeout: Duration = .milliseconds(100)

	static func capture(
		pid: pid_t, bundleID: String?, appName: String?, timeout: Duration = timeout
	) async -> DictationTextContext? {
		await withDeadline(timeout) { read(pid: pid, bundleID: bundleID, appName: appName) }
	}

	/// nil for a secure field, or when nothing could be read.
	static func read(pid: pid_t, bundleID: String?, appName: String?) -> DictationTextContext? {
		guard AXIsProcessTrusted() else { return nil }
		let app = AXUIElementCreateApplication(pid)
		AXUIElementSetMessagingTimeout(app, 0.08)

		var context = DictationTextContext(bundleID: bundleID, appName: appName)
		if let window = element(app, kAXFocusedWindowAttribute) {
			context.windowTitle = string(window, kAXTitleAttribute)
			if let document = string(window, kAXDocumentAttribute) {
				context.documentPath = URL(string: document)?.path ?? document
			}
		}

		guard let focused = element(app, kAXFocusedUIElementAttribute) else { return context }
		let role = string(focused, kAXRoleAttribute)
		let subrole = string(focused, kAXSubroleAttribute)
		if ContextCapturePolicy.isSecureField(role: role, subrole: subrole) { return nil }

		readText(around: focused, into: &context)
		if ContextCapturePolicy.isBrowser(bundleID) {
			context.pageTitle = webAreaTitle(above: focused)
		}
		return context
	}

	private static func readText(around element: AXUIElement, into context: inout DictationTextContext) {
		let limit = ContextCapturePolicy.charactersPerSide
		if let selected = string(element, kAXSelectedTextAttribute) {
			context.selectedText = String(selected.prefix(limit))
		}
		guard let selection = selectedRange(element) else { return }
		var countRef: CFTypeRef?
		let total: Int
		if AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &countRef) == .success,
			let count = countRef as? Int
		{
			total = count
		} else if let value = string(element, kAXValueAttribute) {
			// Some fields only expose their whole value; huge documents are skipped.
			let ns = value as NSString
			guard ns.length <= 200_000 else { return }
			let ranges = ContextCapturePolicy.surroundingRanges(
				selectionLocation: selection.location, selectionLength: selection.length, total: ns.length)
			context.textBeforeCaret = ns.substring(with: NSRange(ranges.before))
			context.textAfterCaret = ns.substring(with: NSRange(ranges.after))
			return
		} else {
			return
		}
		let ranges = ContextCapturePolicy.surroundingRanges(
			selectionLocation: selection.location, selectionLength: selection.length, total: total)
		context.textBeforeCaret = substring(element, ranges.before) ?? ""
		context.textAfterCaret = substring(element, ranges.after) ?? ""
	}

	private static func selectedRange(_ element: AXUIElement) -> CFRange? {
		var ref: CFTypeRef?
		guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &ref) == .success,
			let ref, CFGetTypeID(ref) == AXValueGetTypeID()
		else { return nil }
		var range = CFRange()
		guard AXValueGetValue(ref as! AXValue, .cfRange, &range) else { return nil }
		return range
	}

	private static func substring(_ element: AXUIElement, _ range: Range<Int>) -> String? {
		guard !range.isEmpty else { return nil }
		var cfRange = CFRange(location: range.lowerBound, length: range.count)
		guard let value = AXValueCreate(.cfRange, &cfRange) else { return nil }
		var ref: CFTypeRef?
		guard
			AXUIElementCopyParameterizedAttributeValue(
				element, kAXStringForRangeParameterizedAttribute as CFString, value, &ref) == .success
		else { return nil }
		return ref as? String
	}

	private static func webAreaTitle(above element: AXUIElement) -> String? {
		var current: AXUIElement? = element
		for _ in 0..<40 {
			guard let node = current else { return nil }
			if string(node, kAXRoleAttribute) == "AXWebArea" {
				return string(node, kAXTitleAttribute).flatMap { $0.isEmpty ? nil : $0 }
			}
			current = Self.element(node, kAXParentAttribute)
		}
		return nil
	}

	private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
		var ref: CFTypeRef?
		guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success, let ref,
			CFGetTypeID(ref) == AXUIElementGetTypeID()
		else { return nil }
		return (ref as! AXUIElement)
	}

	private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
		var ref: CFTypeRef?
		guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success else { return nil }
		if let url = ref as? URL { return url.absoluteString }
		return ref as? String
	}
}

/// File names in the project a coding window belongs to, so "tag foo dot swift" can be checked
/// against files that exist. Bounded in entries and time, and never walks folders macOS guards
/// with a privacy prompt (Desktop, Documents, Downloads, iCloud Drive).
enum ProjectFileIndex {
	static let maxFiles = 3000
	static let maxVisited = 20_000
	static let timeout: Duration = .milliseconds(300)

	private static let skippedDirectories: Set<String> = [
		"node_modules", "build", "DerivedData", "Pods", "dist", "target", "vendor", "out", "coverage",
		"__pycache__", "venv", "Carthage",
	]
	private static let projectParents = ["Developer", "Projects", "projects", "Code", "code", "src", "dev", "repos", "GitHub"]

	static func files(for context: DictationTextContext, timeout: Duration = timeout) async -> [String] {
		await withDeadline(timeout) { () -> [String]? in
			guard let root = projectRoot(for: context) else { return nil }
			return list(root: root, deadline: Date().addingTimeInterval(0.25))
		} ?? []
	}

	static func projectRoot(for context: DictationTextContext, home: URL = FileManager.default.homeDirectoryForCurrentUser)
		-> URL?
	{
		let fm = FileManager.default
		if let document = context.documentPath, document.hasPrefix("/") {
			var url = URL(fileURLWithPath: document).deletingLastPathComponent()
			for _ in 0..<8 {
				guard url.path != home.path, url.path != "/" else { break }
				if fm.fileExists(atPath: url.appendingPathComponent(".git").path) {
					return isAllowed(url, home: home) ? url : nil
				}
				url.deleteLastPathComponent()
			}
			let folder = URL(fileURLWithPath: document).deletingLastPathComponent()
			return isAllowed(folder, home: home) && folder.path != home.path ? folder : nil
		}
		for name in FileTagger.projectNameCandidates(fromWindowTitle: context.windowTitle) {
			if name.hasPrefix("/") || name.hasPrefix("~/") {
				let url = URL(fileURLWithPath: (name as NSString).expandingTildeInPath)
				if isDirectory(url), url.path != home.path, isAllowed(url, home: home) { return url }
				continue
			}
			guard !name.contains("/"), !name.contains(" ") else { continue }
			for parent in projectParents {
				let url = home.appendingPathComponent(parent).appendingPathComponent(name)
				if isDirectory(url) { return url }
			}
		}
		return nil
	}

	static func isAllowed(_ url: URL, home: URL) -> Bool {
		let guarded = ["Desktop", "Documents", "Downloads", "Library"].map { home.appendingPathComponent($0).path }
		let path = url.standardizedFileURL.path
		return !guarded.contains { path == $0 || path.hasPrefix($0 + "/") }
	}

	private static func isDirectory(_ url: URL) -> Bool {
		var isDir: ObjCBool = false
		return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
	}

	private static func list(root: URL, deadline: Date) -> [String] {
		guard
			let enumerator = FileManager.default.enumerator(
				at: root, includingPropertiesForKeys: [.isDirectoryKey],
				options: [.skipsHiddenFiles, .skipsPackageDescendants])
		else { return [] }
		var names: [String] = []
		var visited = 0
		while let url = enumerator.nextObject() as? URL {
			visited += 1
			if visited > maxVisited || names.count >= maxFiles || (visited % 200 == 0 && Date() > deadline) { break }
			let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
			if isDir {
				if skippedDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants() }
				continue
			}
			names.append(url.lastPathComponent)
		}
		return names
	}
}

private final class DeadlineOnce: @unchecked Sendable {
	private let lock = NSLock()
	private var done = false

	func claim() -> Bool {
		lock.lock()
		defer { lock.unlock() }
		guard !done else { return false }
		done = true
		return true
	}
}

/// Runs blocking work on a background queue and answers nil once `timeout` passes. The work is
/// not interrupted, only ignored.
private func withDeadline<T: Sendable>(_ timeout: Duration, _ work: @escaping @Sendable () -> T?) async -> T? {
	let once = DeadlineOnce()
	let components = timeout.components
	let milliseconds = Int(components.seconds) * 1000 + Int(components.attoseconds / 1_000_000_000_000_000)
	return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
		DispatchQueue.global(qos: .userInitiated).async {
			let value = work()
			if once.claim() { continuation.resume(returning: value) }
		}
		DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(milliseconds)) {
			if once.claim() { continuation.resume(returning: nil) }
		}
	}
}

/// The context of the dictation being recorded or transcribed now. Capture starts with the
/// recording and finishes in the background; the decoder prompt and Clean up pick it up when
/// it is ready, and it is dropped once that dictation is done.
@MainActor
final class DictationContextStore {
	static let shared = DictationContextStore()

	private(set) var current: DictationTextContext?
	private(set) var promptWords: [String] = []
	private var owner: Int?
	private var task: Task<Void, Never>?

	/// Receives the words to add to the decoder prompt (empty to clear them).
	var onPromptWordsChanged: (([String]) -> Void)?

	private let settings: ContextAwarenessSettings
	private let isSecureInputActive: () -> Bool

	init(
		settings: ContextAwarenessSettings = ContextAwarenessSettings(),
		isSecureInputActive: @escaping () -> Bool = { SecureDictation.isSecureInputActive }
	) {
		self.settings = settings
		self.isSecureInputActive = isSecureInputActive
	}

	/// Starts reading the frontmost app for dictation `sessionID`, replacing any earlier context.
	func begin(sessionID: Int, frontmost: NSRunningApplication? = NSWorkspace.shared.frontmostApplication) {
		task?.cancel()
		owner = sessionID
		set(context: nil, words: [])
		guard settings.isEnabled, let app = frontmost, !isSecureInputActive(),
			ContextCapturePolicy.mayCapture(bundleID: app.bundleIdentifier)
		else { return }
		let pid = app.processIdentifier
		let bundleID = app.bundleIdentifier
		let appName = app.localizedName
		let tagging = settings.tagsFiles(in: CodingApp.kind(for: bundleID))
		task = Task { [weak self] in
			let started = ContinuousClock.now
			guard var context = await FocusedTextReader.capture(pid: pid, bundleID: bundleID, appName: appName),
				!Task.isCancelled
			else { return }
			let words = ContextVocabulary.candidates(in: context.allText)
			self?.apply(context: context, words: words, sessionID: sessionID)
			AppLogger.shared.general.debug(
				"Context captured in \(ContinuousClock.now - started): \(context.textBeforeCaret.count + context.textAfterCaret.count) chars, \(words.count) words"
			)
			guard tagging else { return }
			context.projectFiles = await ProjectFileIndex.files(for: context)
			guard !Task.isCancelled else { return }
			self?.apply(context: context, words: words, sessionID: sessionID)
			AppLogger.shared.general.debug("Project index for file tagging: \(context.projectFiles.count) files")
		}
	}

	/// Drops the context once dictation `sessionID` is finished, unless a newer one owns it.
	func end(sessionID: Int?) {
		guard sessionID == nil || sessionID == owner else { return }
		task?.cancel()
		task = nil
		owner = nil
		set(context: nil, words: [])
	}

	/// The context for a dictation going to `app`; nil when it was captured for another app.
	func context(for app: DictationAppContext?) -> DictationTextContext? {
		guard let current, let bundleID = app?.bundleID, current.bundleID == bundleID else { return nil }
		return current
	}

	private func apply(context: DictationTextContext, words: [String], sessionID: Int) {
		guard owner == sessionID else { return }
		set(context: context, words: words)
	}

	private func set(context: DictationTextContext?, words: [String]) {
		current = context
		guard words != promptWords else { return }
		promptWords = words
		onPromptWordsChanged?(words)
	}
}
