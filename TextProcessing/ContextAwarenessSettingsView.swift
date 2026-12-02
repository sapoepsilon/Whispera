// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import SwiftUI

struct ContextAwarenessSettingsSection: View {
	@AppStorage(ContextAwarenessSettings.Key.enabled) private var contextAwareness = true
	@AppStorage(ContextAwarenessSettings.Key.tagFilesInAIEditors) private var tagInAIEditors = true
	@AppStorage(ContextAwarenessSettings.Key.tagFilesInOtherCodingApps) private var tagInOtherApps = false

	var body: some View {
		SettingsSection("Privacy") {
			SettingRow(
				"Context Awareness",
				description: "When you start dictating, Whispera reads up to 1,000 characters around the cursor and the window title so names and code identifiers are spelled correctly. It stays on this Mac unless Clean up sends it to your LLM server, and is discarded after the dictation. Password fields, password managers and banking apps are never read."
			) {
				Toggle("Context Awareness", isOn: $contextAwareness)
					.labelsHidden()
					.accessibilityIdentifier("contextAwarenessToggle")
			}

			SettingRow(
				"Tag Files in Cursor and Windsurf",
				description: "Saying \"at\" or \"tag\" before a file name, like \"tag app delegate dot swift\", types @AppDelegate.swift when that file is in the open project"
			) {
				Toggle("Tag Files in Cursor and Windsurf", isOn: $tagInAIEditors)
					.labelsHidden()
					.accessibilityIdentifier("fileTaggingAIEditorsToggle")
			}
			.disabled(!contextAwareness)

			SettingRow(
				"Also Tag Files in VS Code and Terminals",
				description: "For coding agents such as Claude Code or Codex running in VS Code, Terminal, iTerm, Ghostty or Warp"
			) {
				Toggle("Also Tag Files in VS Code and Terminals", isOn: $tagInOtherApps)
					.labelsHidden()
					.accessibilityIdentifier("fileTaggingOtherAppsToggle")
			}
			.disabled(!contextAwareness)
		}
	}
}
