import AppKit
import SwiftUI

/// Settings rows for the optional hands-free, paste-last and copy-last shortcuts.
struct ActionShortcutsSettingsRows: View {
	var body: some View {
		ForEach(ActionShortcut.allCases) { shortcut in
			SettingRow(shortcut.title, description: shortcut.summary) {
				ActionShortcutRecorder(shortcut: shortcut)
			}
		}
		Text(
			"In Push to Talk or Hold or Toggle, double-tap the dictation shortcut to keep recording hands-free; press it again to stop. Dictations stop after 20 minutes and are still transcribed."
		)
		.font(.caption)
		.foregroundColor(.secondary)
		.fixedSize(horizontal: false, vertical: true)
	}
}

private struct ActionShortcutRecorder: View {
	let shortcut: ActionShortcut
	@AppStorage private var stored: String
	@State private var isRecording = false
	@State private var monitor: Any?
	@State private var recorderToken: UUID?
	@State private var rejection: String?

	init(shortcut: ActionShortcut) {
		self.shortcut = shortcut
		_stored = AppStorage(wrappedValue: "", shortcut.defaultsKey)
	}

	var body: some View {
		HStack(spacing: 4) {
			Button {
				isRecording ? stopRecording() : startRecording()
			} label: {
				Group {
					if isRecording {
						Text("Press keys...")
					} else if stored.isEmpty {
						Text("Not Set")
					} else {
						Text(verbatim: stored)
					}
				}
				.font(.system(.body, design: .monospaced))
				.frame(minWidth: 80)
			}
			.buttonStyle(.bordered)
			.foregroundColor(isRecording ? .red : .primary)
			.accessibilityIdentifier("\(shortcut.rawValue)Recorder")

			if !stored.isEmpty {
				Button {
					stored = ""
				} label: {
					Image(systemName: "xmark.circle.fill")
				}
				.buttonStyle(.borderless)
				.help("Remove shortcut")
				.accessibilityLabel("Remove shortcut")
			}
		}
		.onDisappear(perform: stopRecording)
		.alert(
			"Shortcut not available",
			isPresented: Binding(get: { rejection != nil }, set: { if !$0 { rejection = nil } }),
			presenting: rejection
		) { _ in
			Button("OK", role: .cancel) {}
		} message: { message in
			Text(message)
		}
	}

	private func startRecording() {
		isRecording = true
		ShortcutRecorderGate.shared.end(recorderToken)
		recorderToken = ShortcutRecorderGate.shared.begin()
		monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
			guard isRecording else { return event }
			let modifiers = event.modifierFlags.intersection(ShortcutCombo.relevantModifiers)
			if event.keyCode == CancelShortcut.escapeKeyCode, modifiers.isEmpty {
				stopRecording()
				return nil
			}
			guard let formatted = DictationShortcutFormatter.format(keyCode: event.keyCode, modifiers: modifiers)
			else {
				// Typing keys need a modifier; keep listening for one
				return nil
			}
			stopRecording()
			if let conflict = ActionShortcut.conflict(for: formatted, assigningTo: shortcut) {
				rejection = String(localized: "\(formatted) is already used by another Whispera shortcut (\(conflict)).")
				return nil
			}
			stored = formatted
			AppLogger.shared.general.info("\(shortcut.rawValue) set to \(formatted)")
			return nil
		}
	}

	private func stopRecording() {
		isRecording = false
		ShortcutRecorderGate.shared.end(recorderToken)
		recorderToken = nil
		if let monitor { NSEvent.removeMonitor(monitor) }
		monitor = nil
	}
}
