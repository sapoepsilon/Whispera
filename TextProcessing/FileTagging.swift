// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import Foundation

/// Apps where a coding agent may read what is dictated.
enum CodingApp: Equatable, Sendable {
	/// Cursor and Windsurf, whose chat takes `@file` mentions.
	case aiEditor
	/// VS Code and its forks.
	case editor
	/// Terminals that may be running Claude Code or Codex; Whispera cannot tell which.
	case terminal

	static let aiEditorBundleIDs: Set<String> = [
		"com.todesktop.230313mzl4w4u92",  // Cursor
		"com.exafunction.windsurf",
	]
	static let editorBundleIDs: Set<String> = [
		"com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.vscodium", "com.visualstudio.code.oss",
	]
	static let terminalBundleIDs: Set<String> = [
		"com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.warp-stable",
		"dev.warp.warp", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
	]

	static func kind(for bundleID: String?) -> CodingApp? {
		guard let id = bundleID?.lowercased() else { return nil }
		if aiEditorBundleIDs.contains(id) { return .aiEditor }
		if editorBundleIDs.contains(id) { return .editor }
		if terminalBundleIDs.contains(id) { return .terminal }
		return nil
	}
}

/// Turns "at foo dot swift" or "tag foo.swift" into "@foo.swift", but only for a file that is
/// known to exist: an ordinary "look at this" is never touched.
enum FileTagger {
	private static let pattern = try! NSRegularExpression(
		pattern:
			"(?<![A-Za-z0-9_@])(?:at|tag)\\s+([A-Za-z0-9_-]+(?:\\s+[A-Za-z0-9_-]+){0,2}?)(?:\\s+dot\\s+|\\.)([A-Za-z0-9]{1,8})(?![A-Za-z0-9_])",
		options: [.caseInsensitive])

	static func tag(_ text: String, knownFiles: [String]) -> String {
		guard !knownFiles.isEmpty, !text.isEmpty else { return text }
		var byKey: [String: String] = [:]
		for file in knownFiles {
			let name = (file as NSString).lastPathComponent
			let key = normalized(name)
			if byKey[key] == nil { byKey[key] = name }
		}
		let ns = text as NSString
		var result = text
		// Back to front so earlier ranges stay valid.
		for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
			let base = ns.substring(with: match.range(at: 1))
			let ext = ns.substring(with: match.range(at: 2))
			guard let file = byKey[normalized(base + "." + ext)],
				let range = Range(match.range, in: result)
			else { continue }
			result.replaceSubrange(range, with: "@" + file)
		}
		return result
	}

	/// Case, spaces, underscores and hyphens are ignored, so "app delegate dot swift" finds
	/// AppDelegate.swift and "my component dot tsx" finds my-component.tsx.
	static func normalized(_ name: String) -> String {
		name.lowercased().filter { !$0.isWhitespace && $0 != "_" && $0 != "-" }
	}

	/// Project names a window title may carry: "AppDelegate.swift — whispera" in an editor,
	/// "whispera — claude — 80×24" or "~/Developer/whispera" in a terminal.
	static func projectNameCandidates(fromWindowTitle title: String?) -> [String] {
		guard let title else { return [] }
		let separators = [" — ", " – ", " - ", " | "]
		var parts = [title]
		for separator in separators {
			parts = parts.flatMap { $0.components(separatedBy: separator) }
		}
		var seen = Set<String>()
		return parts
			.map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "●•*"))) }
			.filter { part in
				guard !part.isEmpty, part.count <= 120 else { return false }
				if part.range(of: "^[0-9]+[x×][0-9]+$", options: .regularExpression) != nil { return false }
				if !ContextVocabulary.fileNames(in: part).isEmpty && !part.contains("/") { return false }
				return seen.insert(part).inserted
			}
	}
}
