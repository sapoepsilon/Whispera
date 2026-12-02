// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import AppKit
import SwiftUI

/// Settings → Recipes → Command Mode and Transforms. Lives in the Recipes pane because it
/// runs on the same LLM server as every recipe.
struct CommandModeSettingsSection: View {
	@State private var controller = CommandModeController.shared
	@State private var store = CommandTransformStore.shared
	@AppStorage(CommandModeSettings.Key.enabled) private var isEnabled = false
	@AppStorage(CommandModeSettings.Key.shortcut) private var shortcut = CommandModeSettings.defaultShortcut
	@AppStorage(CommandModeSettings.Key.polishShortcut) private var polishShortcut =
		CommandModeSettings.defaultPolishShortcut
	@AppStorage(ServerEntry.Capability.llm.urlKey) private var llmServerURL = ""
	@State private var alert: CommandModeSettingsAlert?
	@State private var editing: CommandTransform?
	@State private var recordingTarget: String?
	@State private var recorderMonitor: Any?
	@State private var recorderToken: UUID?
	@Environment(\.settingsPaneIsActive) private var isActivePane

	private static let commandTarget = "command"

	private var hasServer: Bool { ServerURLNormalizer.normalize(llmServerURL) != nil }

	var body: some View {
		Group {
			commandSection
			transformsSection
		}
		.onChange(of: isActivePane) { _, active in
			if !active { stopRecording() }
		}
		.onDisappear(perform: stopRecording)
		.onChange(of: isEnabled) { _, enabled in
			if enabled && !hasServer { alert = .noServer }
		}
		.onChange(of: controller.pendingAlert) { _, pending in
			guard pending == .noServer else { return }
			controller.pendingAlert = nil
			alert = .noServer
		}
		.onAppear {
			if controller.pendingAlert == .noServer {
				controller.pendingAlert = nil
				alert = .noServer
			}
		}
		.alert(
			alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } }),
			presenting: alert
		) { alert in
			if alert == .noServer {
				Button("Open Servers") {
					NotificationCenter.default.post(
						name: .openSettingsRequested, object: nil,
						userInfo: SettingsRouting.userInfo(destination: .servers))
				}
				Button("Cancel", role: .cancel) {}
			} else {
				Button("OK", role: .cancel) {}
			}
		} message: { alert in
			Text(alert.message)
		}
		.sheet(item: $editing) { transform in
			CommandTransformEditor(transform: transform) { saved in
				if store.transforms.contains(where: { $0.id == saved.id }) {
					store.update(saved)
				} else {
					store.add(saved)
				}
			}
		}
	}

	private var commandSection: some View {
		Section {
			Toggle(isOn: $isEnabled) {
				VStack(alignment: .leading, spacing: 2) {
					Text("Command Mode")
					Text(
						"Press the shortcut and speak an instruction: Whispera rewrites the selected text, or writes new text at the cursor. Starting a dictation with \u{201C}Hey Whispera\u{201D} works too. Esc cancels."
					)
					.font(.caption)
					.foregroundStyle(.secondary)
				}
			}
			.toggleStyle(.switch)
			.accessibilityIdentifier("commandModeToggle")
			LabeledContent("Shortcut") {
				recorderButton(target: Self.commandTarget, current: shortcut)
					.disabled(!isEnabled)
					.accessibilityIdentifier("commandModeShortcutButton")
			}
			if isEnabled && !hasServer {
				HStack {
					Label("Command Mode needs an LLM server.", systemImage: "exclamationmark.triangle.fill")
						.font(.caption)
						.foregroundStyle(.orange)
					Spacer()
					Button("Open Servers") {
						NotificationCenter.default.post(
							name: .openSettingsRequested, object: nil,
							userInfo: SettingsRouting.userInfo(destination: .servers))
					}
					.controlSize(.small)
				}
			}
		} header: {
			Text("Command Mode")
		}
	}

	private var transformsSection: some View {
		Section {
			Text(
				"A transform rewrites the selected text in place. With nothing selected it runs on your last dictation from the past minute and pastes the result."
			)
			.font(.caption)
			.foregroundStyle(.secondary)
			transformRow(CommandTransform.polish(shortcut: polishShortcut), shortcut: polishShortcut)
			ForEach(store.transforms) { transform in
				transformRow(transform, shortcut: transform.shortcut ?? "")
			}
		} header: {
			HStack {
				Text("Transforms")
				Spacer()
				Button {
					editing = CommandTransform(name: "", prompt: "")
				} label: {
					Label("New", systemImage: "plus")
				}
				.controlSize(.small)
				.disabled(!store.canAdd)
				.help(
					store.canAdd
						? String(localized: "Add a transform")
						: String(localized: "Up to \(CommandTransformStore.maxUserTransforms) transforms")
				)
				.accessibilityIdentifier("commandTransformNewButton")
			}
		}
		.disabled(!isEnabled)
	}

	private func transformRow(_ transform: CommandTransform, shortcut: String) -> some View {
		HStack {
			VStack(alignment: .leading, spacing: 2) {
				HStack(spacing: 6) {
					Text(verbatim: transform.name.isEmpty ? String(localized: "Untitled") : transform.name)
					if transform.isBuiltIn {
						Text("Built-in")
							.font(.caption2)
							.foregroundStyle(.secondary)
					}
				}
				Text(verbatim: transform.prompt)
					.font(.caption)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
			Spacer()
			recorderButton(target: transform.id, current: shortcut)
			if !shortcut.isEmpty {
				Button {
					setShortcut("", for: transform.id)
				} label: {
					Image(systemName: "xmark.circle.fill")
				}
				.buttonStyle(.borderless)
				.help(String(localized: "Remove shortcut"))
				.accessibilityLabel("Remove shortcut")
			}
			if !transform.isBuiltIn {
				Button("Edit") { editing = transform }
					.controlSize(.small)
				Button(role: .destructive) {
					store.delete(id: transform.id)
				} label: {
					Image(systemName: "trash")
				}
				.buttonStyle(.borderless)
				.accessibilityLabel("Delete transform")
			}
		}
	}

	private func recorderButton(target: String, current: String) -> some View {
		Button(
			recordingTarget == target
				? String(localized: "Press keys...")
				: (current.isEmpty ? String(localized: "Set Shortcut") : current)
		) {
			recordingTarget == target ? stopRecording() : startRecording(target)
		}
	}

	private func startRecording(_ target: String) {
		stopRecording()
		recordingTarget = target
		recorderToken = ShortcutRecorderGate.shared.begin()
		recorderMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
			guard recordingTarget == target else { return event }
			if event.keyCode == CancelShortcut.escapeKeyCode
				&& event.modifierFlags.intersection(ShortcutCombo.relevantModifiers).isEmpty
			{
				stopRecording()
				return nil
			}
			let modifiers = event.modifierFlags.intersection(ShortcutCombo.relevantModifiers)
			guard !modifiers.isEmpty else { return nil }
			stopRecording()
			guard let formatted = ShortcutDisplayFormatter.format(keyCode: event.keyCode, modifiers: modifiers)
			else {
				alert = .unusableKey
				return nil
			}
			let taken = CommandModeShortcuts.takenShortcuts(
				excludingTransformID: target == Self.commandTarget ? nil : target,
				excludingCommand: target == Self.commandTarget,
				transforms: store.all(settings: CommandModeSettings()))
			if let conflict = CommandModeShortcuts.conflict(for: formatted, among: taken) {
				alert = .conflict(formatted, conflict)
				return nil
			}
			setShortcut(formatted, for: target)
			return nil
		}
	}

	private func setShortcut(_ value: String, for target: String) {
		if target == Self.commandTarget {
			shortcut = value
		} else if target == CommandTransform.polishID {
			polishShortcut = value
		} else if var transform = store.transforms.first(where: { $0.id == target }) {
			transform.shortcut = value.isEmpty ? nil : value
			store.update(transform)
		}
	}

	private func stopRecording() {
		recordingTarget = nil
		ShortcutRecorderGate.shared.end(recorderToken)
		recorderToken = nil
		if let recorderMonitor { NSEvent.removeMonitor(recorderMonitor) }
		recorderMonitor = nil
	}
}

enum CommandModeSettingsAlert: Equatable, Identifiable {
	case noServer
	case unusableKey
	case conflict(String, String)

	var id: String { title + message }

	var title: String {
		switch self {
		case .noServer: return String(localized: "No LLM server")
		case .unusableKey, .conflict: return String(localized: "Shortcut not available")
		}
	}

	var message: String {
		switch self {
		case .noServer:
			return String(
				localized:
					"Command Mode and transforms send your instruction and the selected text to the LLM server. Add one in Settings > Servers."
			)
		case .unusableKey:
			return String(localized: "That key can't be used in a shortcut. Try a letter, number or F-key.")
		case .conflict(let shortcut, let other):
			return String(localized: "\(shortcut) is already used by another Whispera shortcut (\(other)).")
		}
	}
}

/// Name and prompt of one of the user's transforms.
struct CommandTransformEditor: View {
	@State private var draft: CommandTransform
	let onSave: (CommandTransform) -> Void
	@Environment(\.dismiss) private var dismiss

	init(transform: CommandTransform, onSave: @escaping (CommandTransform) -> Void) {
		_draft = State(initialValue: transform)
		self.onSave = onSave
	}

	private var canSave: Bool {
		!draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			&& !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text("Transform")
				.font(.headline)
			TextField("Name", text: $draft.name, prompt: Text("Make it formal"))
				.textFieldStyle(.roundedBorder)
				.accessibilityIdentifier("commandTransformName")
			Text("Instructions")
				.font(.subheadline)
			TextEditor(text: $draft.prompt)
				.font(.body)
				.frame(minHeight: 120)
				.overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
				.accessibilityIdentifier("commandTransformPrompt")
			Text(
				"Describe how to rewrite the selected text, for example \u{201C}Rewrite this as a formal email.\u{201D}"
			)
			.font(.caption)
			.foregroundStyle(.secondary)
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.keyboardShortcut(.cancelAction)
				Button("Save") {
					draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
					onSave(draft)
					dismiss()
				}
				.keyboardShortcut(.defaultAction)
				.disabled(!canSave)
			}
		}
		.padding(20)
		.frame(width: 420)
	}
}
