import AppKit
import Foundation

/// Optional one-press shortcuts beside the dictation shortcut. All are unset by default, so
/// none of them takes a key from an app until the user records one.
enum ActionShortcut: String, CaseIterable, Identifiable {
	case handsFree = "handsFreeShortcut"
	case pasteLastTranscript = "pasteLastTranscriptShortcut"
	case copyLastTranscript = "copyLastTranscriptShortcut"

	var id: String { rawValue }
	var defaultsKey: String { rawValue }

	var title: String {
		switch self {
		case .handsFree: return String(localized: "Hands-free Shortcut")
		case .pasteLastTranscript: return String(localized: "Paste Last Transcript")
		case .copyLastTranscript: return String(localized: "Copy Last Transcript")
		}
	}

	var summary: String {
		switch self {
		case .handsFree:
			return String(
				localized: "Starts a dictation that keeps recording without holding a key; press it again to stop and paste")
		case .pasteLastTranscript: return String(localized: "Pastes your most recent dictation again")
		case .copyLastTranscript: return String(localized: "Copies your most recent dictation to the clipboard")
		}
	}

	func stored(in defaults: UserDefaults = .standard) -> String? {
		guard let value = defaults.string(forKey: defaultsKey), !value.isEmpty else { return nil }
		return value
	}

	/// The other Whispera shortcut that is the same key combination, if any. These shortcuts
	/// swallow their keystroke, so a clash would take over the other one.
	static func conflict(
		for shortcut: String, assigningTo target: ActionShortcut?, defaults: UserDefaults = .standard
	) -> String? {
		guard let combo = ShortcutCombo(shortcut) else { return nil }
		var others = [ShortcutDefaults.dictation(in: defaults), ShortcutDefaults.fileSelection(in: defaults)]
		let cleanUp = CleanUpSettings(defaults: defaults)
		if cleanUp.isOnRequestEnabled { others.append(cleanUp.shortcut) }
		others += allCases.filter { $0 != target }.compactMap { $0.stored(in: defaults) }
		if let clash = others.first(where: { ShortcutCombo($0) == combo }) {
			return clash
		}
		let cancel = RecordingControlSettings(defaults: defaults).cancelShortcut
		return cancel.matches(keyCode: combo.keyCode, modifiers: combo.modifiers) ? cancel.display : nil
	}
}

/// Listens for one `ActionShortcut` and runs `action` on each press. Registered as a system
/// hotkey when possible so the keystroke never also reaches the focused app.
final class ActionShortcutMonitor {
	let shortcut: ActionShortcut
	private let action: @MainActor () -> Void
	private var globalMonitor: Any?
	private var localMonitor: Any?
	private let carbonHotKey = CarbonHotKey()
	private var installedSignature: String?
	private let logger = AppLogger.shared.general

	init(_ shortcut: ActionShortcut, action: @escaping @MainActor () -> Void) {
		self.shortcut = shortcut
		self.action = action
	}

	deinit {
		removeMonitors()
	}

	/// Global monitors installed before Accessibility is granted stay deaf, so `force` rebuilds
	/// them even when the stored shortcut is unchanged.
	func reinstall(force: Bool = false) {
		let stored = shortcut.stored()
		let conflict = stored.flatMap { ActionShortcut.conflict(for: $0, assigningTo: shortcut) }
		let signature = "\(stored ?? "")|\(conflict ?? "")|\(AXIsProcessTrusted())"
		guard force || signature != installedSignature else { return }
		installedSignature = signature
		removeMonitors()

		guard let stored else { return }
		guard let combo = ShortcutCombo(stored) else {
			logger.error("\(shortcut.rawValue) '\(stored)' names an unknown key; not installed")
			return
		}
		if let conflict {
			logger.error("\(shortcut.rawValue) \(stored) is the same as \(conflict); not installed")
			return
		}
		let (modifiers, keyCode) = (combo.modifiers, combo.keyCode)

		if let spec = CarbonHotKeyMapping.spec(keyCode: keyCode, modifiers: modifiers) {
			carbonHotKey.action = { [weak self] in self?.handlePress() }
			if carbonHotKey.register(spec) {
				logger.info("\(shortcut.rawValue) registered as a system hotkey for \(stored)")
				return
			}
			logger.error("\(shortcut.rawValue) system hotkey unavailable, using event monitors")
		}

		let matches: (NSEvent) -> Bool = { event in
			event.keyCode == keyCode
				&& event.modifierFlags.intersection(ShortcutCombo.relevantModifiers) == modifiers
		}
		globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard !SyntheticKeyEvent.isSelfPosted(event), !event.isARepeat, matches(event) else { return }
			self?.handlePress()
		}
		localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard !SyntheticKeyEvent.isSelfPosted(event), matches(event) else { return event }
			if !event.isARepeat { self?.handlePress() }
			return nil
		}
		logger.info("\(shortcut.rawValue) installed for \(stored)")
	}

	private func handlePress() {
		Task { @MainActor [weak self] in
			guard let self, !ShortcutRecorderGate.shared.isRecording else { return }
			self.logger.info("\(self.shortcut.rawValue) pressed")
			self.action()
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
