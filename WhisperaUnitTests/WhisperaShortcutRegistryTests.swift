import AppKit
import Foundation
import Testing

@testable import Whispera

struct WhisperaShortcutRegistryTests {
	private func makeDefaults() -> UserDefaults {
		let suite = "WhisperaShortcutRegistryTests-\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defaults.removePersistentDomain(forName: suite)
		return defaults
	}

	@Test func everyOptionalShortcutRefusesEveryOther() {
		let defaults = makeDefaults()
		CleanUpSettings(defaults: defaults).isOnRequestEnabled = true
		CleanUpSettings(defaults: defaults).shortcut = "⌃⌥C"
		CommandModeSettings(defaults: defaults).isEnabled = true
		CommandModeSettings(defaults: defaults).shortcut = "⌃⌥K"
		CommandModeSettings(defaults: defaults).polishShortcut = "⌃⌥P"
		defaults.set("⌃⌥H", forKey: ActionShortcut.handsFree.defaultsKey)
		defaults.set("⌃⌥V", forKey: ActionShortcut.pasteLastTranscript.defaultsKey)
		defaults.set("⌃⌥Y", forKey: ActionShortcut.copyLastTranscript.defaultsKey)
		ScratchpadShortcutSettings(defaults: defaults).shortcut = "⌃⌥N"

		let owners: [(WhisperaShortcutOwner, String)] = [
			(.cleanUp, "⌃⌥C"), (.commandMode, "⌃⌥K"), (.transform(CommandTransform.polishID), "⌃⌥P"),
			(.action(.handsFree), "⌃⌥H"), (.action(.pasteLastTranscript), "⌃⌥V"),
			(.action(.copyLastTranscript), "⌃⌥Y"), (.scratchpad, "⌃⌥N"),
		]
		for (owner, own) in owners {
			#expect(WhisperaShortcutRegistry.conflict(for: own, assigningTo: owner, defaults: defaults) == nil)
			for (other, taken) in owners where other != owner {
				#expect(
					WhisperaShortcutRegistry.conflict(for: taken, assigningTo: owner, defaults: defaults) == taken,
					"\(owner) should refuse \(taken)")
			}
			#expect(
				WhisperaShortcutRegistry.conflict(for: ShortcutDefaults.dictation, assigningTo: owner, defaults: defaults)
					== ShortcutDefaults.dictation)
		}
	}

	@Test func dictationAndCancelRefuseOptionalShortcuts() {
		let defaults = makeDefaults()
		ScratchpadShortcutSettings(defaults: defaults).shortcut = "⌃⌥N"
		#expect(WhisperaShortcutRegistry.conflict(for: "⌃⌥N", assigningTo: .dictation, defaults: defaults) == "⌃⌥N")
		#expect(
			WhisperaShortcutRegistry.conflict(
				modifiers: [.control, .option], keyCode: 45, assigningTo: .cancel, defaults: defaults) == "⌃⌥N")
	}

	@Test func commandModeShortcutsCountOnlyWhileItIsOn() {
		let defaults = makeDefaults()
		CommandModeSettings(defaults: defaults).polishShortcut = "⌃⌥P"
		#expect(WhisperaShortcutRegistry.conflict(for: "⌃⌥P", assigningTo: .scratchpad, defaults: defaults) == nil)
		#expect(
			WhisperaShortcutRegistry.conflict(for: "⌃⌥P", assigningTo: .commandMode, defaults: defaults) == "⌃⌥P")
		CommandModeSettings(defaults: defaults).isEnabled = true
		#expect(WhisperaShortcutRegistry.conflict(for: "⌃⌥P", assigningTo: .scratchpad, defaults: defaults) == "⌃⌥P")
	}

	@Test func mouseAndModifierOnlyTriggersNeverMatchAKeyCombination() throws {
		let defaults = makeDefaults()
		defaults.set(ModifierOnlyShortcut.rightCommand.rawValue, forKey: ShortcutDefaults.dictationKey)
		#expect(WhisperaShortcutRegistry.conflict(for: "⌘R", assigningTo: .scratchpad, defaults: defaults) == nil)
		let mouse = try #require(MouseButtonTrigger(buttonNumber: 3))
		defaults.set(mouse.storedValue, forKey: ShortcutDefaults.dictationKey)
		#expect(WhisperaShortcutRegistry.conflict(for: "⌃⌥N", assigningTo: .scratchpad, defaults: defaults) == nil)
	}

	@Test func anExistingClashKeepsTheHigherPriorityShortcut() {
		let defaults = makeDefaults()
		defaults.set("⌃⌥V", forKey: ActionShortcut.pasteLastTranscript.defaultsKey)
		ScratchpadShortcutSettings(defaults: defaults).shortcut = "⌃⌥V"
		#expect(
			WhisperaShortcutRegistry.conflict(
				for: "⌃⌥V", assigningTo: .action(.pasteLastTranscript), onlyHigherPriority: true, defaults: defaults)
				== nil)
		#expect(
			WhisperaShortcutRegistry.conflict(
				for: "⌃⌥V", assigningTo: .scratchpad, onlyHigherPriority: true, defaults: defaults) == "⌃⌥V")
	}
}
