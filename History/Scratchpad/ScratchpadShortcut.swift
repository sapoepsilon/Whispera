import AppKit
import SwiftUI

/// The scratchpad hotkey. An empty stored string means the user turned it off.
struct ScratchpadShortcutSettings {
	static let key = "scratchpadShortcut"
	static let defaultShortcut = "⌥S"

	let defaults: UserDefaults

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
	}

	var shortcut: String {
		get { defaults.string(forKey: Self.key) ?? Self.defaultShortcut }
		nonmutating set { defaults.set(newValue, forKey: Self.key) }
	}

	var isEnabled: Bool { !shortcut.isEmpty }

	/// The other Whispera shortcut on the same key combination, if any. The scratchpad hotkey
	/// swallows its keystroke, so a clash would take over dictation or another shortcut.
	static func conflictingShortcut(for shortcut: String, defaults: UserDefaults = .standard) -> String? {
		guard let combo = ShortcutCombo(shortcut) else { return nil }
		var others = [ShortcutDefaults.dictation(in: defaults), ShortcutDefaults.fileSelection(in: defaults)]
		let cleanUp = CleanUpSettings(defaults: defaults)
		if cleanUp.isOnRequestEnabled { others.append(cleanUp.shortcut) }
		if let clash = others.first(where: { ShortcutCombo($0) == combo }) {
			return clash
		}
		let cancel = RecordingControlSettings(defaults: defaults).cancelShortcut
		return cancel.matches(keyCode: combo.keyCode, modifiers: combo.modifiers) ? cancel.display : nil
	}
}

/// Global hotkey that shows or hides the scratchpad. A tap toggles it; there is no hold mode
/// because the shortcut never records on its own.
final class ScratchpadShortcutMonitor {
	private var globalMonitor: Any?
	private var localMonitor: Any?
	private var defaultsObserver: DefaultsKeyObserver?
	private var installedSignature: String?
	private let carbonHotKey = CarbonHotKey()
	private let settings: ScratchpadShortcutSettings
	private let logger = AppLogger.shared.general
	private var isAttached = false

	init(settings: ScratchpadShortcutSettings = ScratchpadShortcutSettings()) {
		self.settings = settings
		defaultsObserver = DefaultsKeyObserver(
			defaults: settings.defaults,
			keys: [
				ScratchpadShortcutSettings.key, ShortcutDefaults.dictationKey, ShortcutDefaults.fileSelectionKey,
				CleanUpSettings.Key.shortcut, CleanUpSettings.Key.onRequestEnabled,
			]
		) { [weak self] in
			self?.reinstallIfChanged()
		}
	}

	deinit {
		removeMonitors()
	}

	func attach() {
		isAttached = true
		reinstall()
	}

	func reinstall() {
		installedSignature = nil
		reinstallIfChanged()
	}

	private func reinstallIfChanged() {
		guard isAttached else { return }
		let shortcut = settings.shortcut
		let conflict = ScratchpadShortcutSettings.conflictingShortcut(for: shortcut, defaults: settings.defaults)
		let signature = "\(shortcut)|\(AXIsProcessTrusted())|\(conflict ?? "")"
		guard signature != installedSignature else { return }
		installedSignature = signature
		removeMonitors()

		guard settings.isEnabled else {
			logger.info("Scratchpad shortcut is off")
			return
		}
		guard let combo = ShortcutCombo(shortcut) else {
			logger.error("Scratchpad shortcut '\(shortcut)' names an unknown key; not installed")
			return
		}
		if let conflict {
			logger.error("Scratchpad shortcut \(shortcut) is the same as \(conflict); not installed")
			return
		}

		if let spec = CarbonHotKeyMapping.spec(keyCode: combo.keyCode, modifiers: combo.modifiers) {
			carbonHotKey.action = { [weak self] in self?.handlePress() }
			if carbonHotKey.register(spec) {
				logger.info("Scratchpad shortcut registered as a system hotkey for \(shortcut)")
				return
			}
			logger.error("Scratchpad system hotkey unavailable, using event monitors")
		}

		let matches: (NSEvent) -> Bool = { event in
			event.keyCode == combo.keyCode && !event.isARepeat
				&& event.modifierFlags.intersection(ShortcutCombo.relevantModifiers) == combo.modifiers
		}
		globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard !SyntheticKeyEvent.isSelfPosted(event), matches(event) else { return }
			self?.handlePress()
		}
		localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard !SyntheticKeyEvent.isSelfPosted(event), matches(event) else { return event }
			self?.handlePress()
			return nil
		}
		logger.info("Scratchpad shortcut installed for \(shortcut)")
	}

	private func handlePress() {
		Task { @MainActor in
			guard !ShortcutRecorderGate.shared.isRecording else { return }
			ScratchpadWindowController.shared.toggle()
		}
	}

	private func removeMonitors() {
		if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
		if let localMonitor { NSEvent.removeMonitor(localMonitor) }
		globalMonitor = nil
		localMonitor = nil
		carbonHotKey.unregister()
	}
}

/// Settings control for the scratchpad shortcut: record a new combination or turn it off.
struct ScratchpadShortcutRecorder: View {
	@AppStorage(ScratchpadShortcutSettings.key) private var shortcut = ScratchpadShortcutSettings.defaultShortcut
	@State private var isRecording = false
	@State private var monitor: Any?
	@State private var recorderToken: UUID?
	@State private var rejection: String?

	var body: some View {
		HStack(spacing: 4) {
			Button {
				isRecording ? stopRecording() : startRecording()
			} label: {
				Text(
					isRecording
						? String(localized: "Press keys...")
						: (shortcut.isEmpty ? String(localized: "Off") : shortcut)
				)
				.font(.system(.body, design: .monospaced))
				.frame(minWidth: 80)
			}
			.buttonStyle(.bordered)
			.foregroundColor(isRecording ? .red : .primary)
			.accessibilityIdentifier("scratchpadShortcutRecorder")

			if !shortcut.isEmpty {
				Button {
					shortcut = ""
				} label: {
					Image(systemName: "xmark.circle")
				}
				.buttonStyle(.borderless)
				.help(String(localized: "Turn off the scratchpad shortcut"))
				.accessibilityIdentifier("scratchpadShortcutClear")
			} else {
				Button {
					shortcut = ScratchpadShortcutSettings.defaultShortcut
				} label: {
					Image(systemName: "arrow.uturn.backward")
				}
				.buttonStyle(.borderless)
				.help(String(localized: "Reset to ⌥S"))
			}
		}
		.onDisappear(perform: stopRecording)
		.alert(
			String(localized: "Shortcut not available"),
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
			if event.keyCode == 53, event.modifierFlags.intersection(ShortcutCombo.relevantModifiers).isEmpty {
				stopRecording()
				return nil
			}
			let modifiers = event.modifierFlags.intersection(ShortcutCombo.relevantModifiers)
			guard !modifiers.isEmpty else { return nil }
			stopRecording()
			guard let formatted = ShortcutDisplayFormatter.format(keyCode: event.keyCode, modifiers: modifiers) else {
				rejection = String(localized: "That key can't be used in a shortcut. Try a letter, number or F-key.")
				return nil
			}
			if let conflict = ScratchpadShortcutSettings.conflictingShortcut(for: formatted) {
				rejection = String(localized: "\(formatted) is already used by another Whispera shortcut (\(conflict)).")
				return nil
			}
			shortcut = formatted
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
