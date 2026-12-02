import AppKit
import Foundation

/// One keyboard shortcut Whispera binds. The order of `priority` decides which of two
/// shortcuts that already clash (stored before this check existed) keeps working.
enum WhisperaShortcutOwner: Hashable {
	case dictation
	case fileSelection
	case cancel
	case cleanUp
	case commandMode
	case transform(String)
	case action(ActionShortcut)
	case scratchpad

	var priority: Int {
		switch self {
		case .dictation: return 0
		case .fileSelection: return 1
		case .cancel: return 2
		case .cleanUp: return 3
		case .commandMode: return 4
		case .transform: return 5
		case .action(let shortcut): return 6 + (ActionShortcut.allCases.firstIndex(of: shortcut) ?? 0)
		case .scratchpad: return 6 + ActionShortcut.allCases.count
		}
	}
}

/// Every shortcut Whispera listens for, read from settings, so each recorder and hotkey
/// monitor checks one list instead of its own partial one. Most of these swallow their
/// keystroke, so two on one key combination would leave one of them dead.
enum WhisperaShortcutRegistry {
	struct Entry: Equatable {
		let owner: WhisperaShortcutOwner
		/// Stored symbol form ("⌥⌘R"), or a modifier-only key or mouse button for dictation.
		let shortcut: String
		/// Nil when the shortcut is not a key combination (Right ⌘ on its own, a mouse button).
		let combo: ShortcutCombo?
	}

	/// The shortcuts that are currently bound. Optional ones count only while they are on.
	/// `includingCommandMode` lists Command Mode's shortcuts even while it is off, so its own
	/// recorder keeps them apart before it is switched on.
	static func entries(defaults: UserDefaults = .standard, includingCommandMode: Bool = false) -> [Entry] {
		var entries: [Entry] = []
		func add(_ owner: WhisperaShortcutOwner, _ shortcut: String?) {
			guard let shortcut, !shortcut.trimmingCharacters(in: .whitespaces).isEmpty else { return }
			let isKeyCombo = ModifierOnlyShortcut(stored: shortcut) == nil && MouseButtonTrigger(stored: shortcut) == nil
			entries.append(Entry(owner: owner, shortcut: shortcut, combo: isKeyCombo ? ShortcutCombo(shortcut) : nil))
		}
		add(.dictation, ShortcutDefaults.dictation(in: defaults))
		add(.fileSelection, ShortcutDefaults.fileSelection(in: defaults))
		let cancel = RecordingControlSettings(defaults: defaults).cancelShortcut
		entries.append(
			Entry(
				owner: .cancel, shortcut: cancel.display,
				combo: ShortcutCombo(modifiers: cancel.modifiers, keyCode: cancel.keyCode)))
		let cleanUp = CleanUpSettings(defaults: defaults)
		if cleanUp.isOnRequestEnabled { add(.cleanUp, cleanUp.shortcut) }
		let commandMode = CommandModeSettings(defaults: defaults)
		if commandMode.isEnabled || includingCommandMode {
			add(.commandMode, commandMode.shortcut)
			let transforms =
				[CommandTransform.polish(shortcut: commandMode.polishShortcut)]
				+ CommandTransformStore.load(from: defaults)
			for transform in transforms {
				add(.transform(transform.id), transform.activeShortcut)
			}
		}
		for action in ActionShortcut.allCases {
			add(.action(action), action.stored(in: defaults))
		}
		add(.scratchpad, ScratchpadShortcutSettings(defaults: defaults).shortcut)
		return entries
	}

	/// The shortcut `owner` would collide with if it were set to `shortcut`, in display form.
	/// `onlyHigherPriority` is for hotkey monitors: of two shortcuts that already clash, the
	/// higher-priority one stays installed instead of both going dead.
	static func conflict(
		for shortcut: String, assigningTo owner: WhisperaShortcutOwner, onlyHigherPriority: Bool = false,
		defaults: UserDefaults = .standard
	) -> String? {
		let isKeyCombo = ModifierOnlyShortcut(stored: shortcut) == nil && MouseButtonTrigger(stored: shortcut) == nil
		let combo = isKeyCombo ? ShortcutCombo(shortcut) : nil
		return conflict(
			combo: combo, raw: shortcut, assigningTo: owner, onlyHigherPriority: onlyHigherPriority,
			defaults: defaults)
	}

	/// The same check for a key press that has no stored string yet, such as a cancel binding.
	static func conflict(
		modifiers: NSEvent.ModifierFlags, keyCode: UInt16, assigningTo owner: WhisperaShortcutOwner,
		defaults: UserDefaults = .standard
	) -> String? {
		conflict(
			combo: ShortcutCombo(modifiers: modifiers, keyCode: keyCode), raw: nil, assigningTo: owner,
			onlyHigherPriority: false, defaults: defaults)
	}

	private static func conflict(
		combo: ShortcutCombo?, raw: String?, assigningTo owner: WhisperaShortcutOwner, onlyHigherPriority: Bool,
		defaults: UserDefaults
	) -> String? {
		let isCommandModeShortcut: Bool
		switch owner {
		case .commandMode, .transform: isCommandModeShortcut = true
		default: isCommandModeShortcut = false
		}
		let clash = entries(defaults: defaults, includingCommandMode: isCommandModeShortcut).first { entry in
			guard entry.owner != owner else { return false }
			if onlyHigherPriority, entry.owner.priority >= owner.priority { return false }
			if let combo, let other = entry.combo { return combo == other }
			// Modifier-only keys and mouse buttons only clash with the very same trigger
			guard let raw, entry.combo == nil else { return false }
			return raw.caseInsensitiveCompare(entry.shortcut) == .orderedSame
		}
		return clash?.shortcut
	}

	/// Settings every shortcut in `entries` is read from; a monitor reinstalls when one changes.
	static let defaultsKeys: [String] =
		[
			ShortcutDefaults.dictationKey, ShortcutDefaults.fileSelectionKey, RecordingControlSettings.CancelKey.keyCode,
			RecordingControlSettings.CancelKey.modifiers, CleanUpSettings.Key.shortcut,
			CleanUpSettings.Key.onRequestEnabled, CommandModeSettings.Key.enabled, CommandModeSettings.Key.shortcut,
			CommandModeSettings.Key.polishShortcut, CommandModeSettings.Key.transforms, ScratchpadShortcutSettings.key,
		] + ActionShortcut.allCases.map(\.defaultsKey)
}
