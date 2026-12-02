// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import AppKit
import ApplicationServices

/// What the focused app had selected when a command or transform started.
struct CapturedSelection: Equatable, Sendable {
	/// Nil or empty when nothing was selected.
	let text: String?
	/// Nil when Accessibility could not tell whether the focused element takes text.
	let isEditable: Bool?

	var hasSelection: Bool {
		guard let text else { return false }
		return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	static let none = CapturedSelection(text: nil, isEditable: nil)
}

/// Reads the selection from the frontmost app. Accessibility first (no side effects); apps
/// that do not expose `kAXSelectedTextAttribute` (Electron, many web views) get a synthetic
/// Command-C with the clipboard snapshotted before and restored after.
@MainActor
enum SelectionCapture {
	private static let logger = AppLogger.shared.general

	static func capture(
		pasteboard: NSPasteboard = .general, keyPoster: KeyEventPosting = CGKeyEventPoster()
	) async -> CapturedSelection {
		guard AXIsProcessTrusted() else {
			logger.info("Command Mode: Accessibility is off, no selection read")
			return .none
		}
		let focused = focusedElement()
		let editable = focused.flatMap(isEditable)
		if let focused, let text = axSelectedText(of: focused), !text.isEmpty {
			logger.debug("Command Mode: selection read through Accessibility (\(text.count) chars)")
			return CapturedSelection(text: text, isEditable: editable)
		}
		let copied = await copySelection(pasteboard: pasteboard, keyPoster: keyPoster)
		if let copied {
			logger.debug("Command Mode: selection read through Command-C (\(copied.count) chars)")
		}
		return CapturedSelection(text: copied, isEditable: editable)
	}

	static func focusedElement() -> AXUIElement? {
		let system = AXUIElementCreateSystemWide()
		var focused: CFTypeRef?
		guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
			let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
		else { return nil }
		return (focused as! AXUIElement)
	}

	static func axSelectedText(of element: AXUIElement) -> String? {
		var value: CFTypeRef?
		guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success
		else { return nil }
		return value as? String
	}

	/// True for text fields and areas whose value can be set; false for an element that
	/// answers but is not editable; nil when it says nothing useful.
	static func isEditable(_ element: AXUIElement) -> Bool? {
		var settable: DarwinBoolean = false
		if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success,
			settable.boolValue
		{
			return true
		}
		var role: CFTypeRef?
		guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
			let role = role as? String
		else { return nil }
		let textRoles: Set<String> = [
			kAXTextFieldRole as String, kAXTextAreaRole as String, kAXComboBoxRole as String, "AXSearchField",
		]
		if textRoles.contains(role) { return true }
		// Web content reports AXWebArea or AXGroup for contenteditable regions, so only a role
		// that is certainly not text-taking counts as "not editable".
		let nonText: Set<String> = [
			kAXButtonRole as String, kAXImageRole as String, kAXMenuItemRole as String,
			kAXStaticTextRole as String,
			kAXListRole as String, kAXTableRole as String, kAXOutlineRole as String, kAXWindowRole as String,
		]
		return nonText.contains(role) ? false : nil
	}

	/// Copies the selection with Command-C and puts the user's clipboard back. Skipped when
	/// the clipboard holds something that could not be restored faithfully (a concealed
	/// password, a huge image), since the user's clipboard matters more than the fallback.
	static func copySelection(pasteboard: NSPasteboard, keyPoster: KeyEventPosting) async -> String? {
		guard keyPoster.canPostEvents else { return nil }
		let capture = await ClipboardSnapshot.inspectInBackground(pasteboard)
		guard case .captured(let snapshot) = capture else {
			logger.info("Command Mode: clipboard could not be snapshotted, skipping the Command-C fallback")
			return nil
		}
		await waitForHotkeyModifiersReleased()
		let before = pasteboard.changeCount
		keyPoster.postKey(KeyCode.c, flags: .maskCommand)
		var copied: String?
		for _ in 0..<15 {
			try? await Task.sleep(nanoseconds: 20_000_000)
			if pasteboard.changeCount != before {
				copied = pasteboard.string(forType: .string)
				break
			}
		}
		if pasteboard.changeCount != before {
			snapshot.restore(to: pasteboard)
		}
		return copied
	}

	/// The command hotkey's Control and Option would otherwise turn the synthetic Command-C
	/// into another shortcut in some apps; waits briefly for the user to let go.
	private static func waitForHotkeyModifiersReleased() async {
		let mask: CGEventFlags = [.maskAlternate, .maskControl, .maskShift]
		for _ in 0..<20 {
			if CGEventSource.flagsState(.hidSystemState).intersection(mask).isEmpty { return }
			try? await Task.sleep(nanoseconds: 20_000_000)
		}
	}
}

extension KeyCode {
	static let c: CGKeyCode = 0x08
}
