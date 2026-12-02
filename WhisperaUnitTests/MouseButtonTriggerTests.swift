import AppKit
import Testing

@testable import Whispera

struct MouseButtonTriggerTests {
	@Test func leftAndRightClickAreNeverTriggers() {
		#expect(MouseButtonTrigger(buttonNumber: 0) == nil)
		#expect(MouseButtonTrigger(buttonNumber: 1) == nil)
		#expect(MouseButtonTrigger(stored: "Mouse Button 1") == nil)
		#expect(MouseButtonTrigger(stored: "Mouse Button 2") == nil)
		#expect(MouseButtonRecording(buttonNumber: 0) == .ignore)
		#expect(MouseButtonRecording(buttonNumber: 1) == .ignore)
	}

	@Test func middleAndButtonsFourToTenAreAllowed() {
		for number in 2...9 {
			let trigger = MouseButtonTrigger(buttonNumber: number)
			#expect(trigger?.buttonNumber == number)
			#expect(MouseButtonRecording(buttonNumber: number) == .record(trigger!))
		}
		#expect(MouseButtonTrigger(buttonNumber: 10) == nil)
		#expect(MouseButtonTrigger(buttonNumber: -1) == nil)
	}

	@Test func storedValueRoundTrips() {
		for number in MouseButtonTrigger.allowedButtonNumbers {
			let trigger = MouseButtonTrigger(buttonNumber: number)!
			#expect(MouseButtonTrigger(stored: trigger.storedValue) == trigger)
		}
		#expect(MouseButtonTrigger(buttonNumber: 2)?.storedValue == "Mouse Button 3")
		#expect(MouseButtonTrigger(stored: "Middle Click")?.buttonNumber == 2)
		#expect(MouseButtonTrigger(stored: "mouse button 4")?.buttonNumber == 3)
	}

	@Test func keyboardShortcutsAreNotMouseTriggers() {
		#expect(MouseButtonTrigger(stored: "⌥⌘R") == nil)
		#expect(MouseButtonTrigger(stored: "Right Command") == nil)
		#expect(MouseButtonTrigger(stored: "Mouse Button") == nil)
		#expect(MouseButtonTrigger(stored: "Mouse Button X") == nil)
		#expect(ShortcutCombo("Mouse Button 3") == nil)
		#expect(ModifierOnlyShortcut(stored: "Mouse Button 3") == nil)
	}

	@Test func displayNames() {
		#expect(ShortcutDisplay.text(for: "Mouse Button 3") == MouseButtonTrigger(buttonNumber: 2)!.displayName)
		#expect(ShortcutDisplay.text(for: "Mouse Button 5") == MouseButtonTrigger(buttonNumber: 4)!.displayName)
		#expect(MouseButtonTrigger(buttonNumber: 4)!.displayName.contains("5"))
	}

	@Test func onlyTheBoundButtonPressesAndReleases() {
		let trigger = MouseButtonTrigger(buttonNumber: 3)!
		#expect(trigger.edge(eventType: .otherMouseDown, buttonNumber: 3) == .press)
		#expect(trigger.edge(eventType: .otherMouseUp, buttonNumber: 3) == .release)
		#expect(trigger.edge(eventType: .otherMouseDown, buttonNumber: 2) == nil)
		#expect(trigger.edge(eventType: .leftMouseDown, buttonNumber: 3) == nil)
		#expect(trigger.edge(eventType: .otherMouseDragged, buttonNumber: 3) == nil)
	}
}
