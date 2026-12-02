import AppKit
import SwiftUI

/// A dictation trigger on a mouse button: the middle button or buttons 4 to 10 (the side
/// buttons on most mice). Left and right click are never allowed; they would make the mouse
/// unusable. Mouse events are watched with NSEvent monitors, which observe but cannot swallow
/// a click, so the app under the pointer still receives it.
struct MouseButtonTrigger: Equatable, Hashable, Sendable {
	/// `NSEvent.buttonNumber` values: 0 is left, 1 right, 2 middle, 3 and up the extra buttons.
	static let allowedButtonNumbers = 2...9
	private static let storedPrefix = "Mouse Button "

	/// Zero-based, as `NSEvent.buttonNumber` reports it.
	let buttonNumber: Int

	init?(buttonNumber: Int) {
		guard Self.allowedButtonNumbers.contains(buttonNumber) else { return nil }
		self.buttonNumber = buttonNumber
	}

	/// Reads "Mouse Button 3" (buttons count from 1, as mouse vendors label them) and "Middle Click".
	init?(stored: String) {
		let trimmed = stored.trimmingCharacters(in: .whitespaces)
		if trimmed.caseInsensitiveCompare("Middle Click") == .orderedSame {
			self.init(buttonNumber: 2)
			return
		}
		guard trimmed.lowercased().hasPrefix(Self.storedPrefix.lowercased()),
			let number = Int(trimmed.dropFirst(Self.storedPrefix.count).trimmingCharacters(in: .whitespaces))
		else { return nil }
		self.init(buttonNumber: number - 1)
	}

	var storedValue: String { "\(Self.storedPrefix)\(buttonNumber + 1)" }

	var displayName: String {
		buttonNumber == 2
			? String(localized: "Middle Click")
			: String(localized: "Mouse Button \(buttonNumber + 1)")
	}

	enum Edge: Equatable {
		case press
		case release
	}

	/// Whether an event is this trigger going down or coming up.
	func edge(eventType: NSEvent.EventType, buttonNumber: Int) -> Edge? {
		guard buttonNumber == self.buttonNumber else { return nil }
		switch eventType {
		case .otherMouseDown: return .press
		case .otherMouseUp: return .release
		default: return nil
		}
	}
}

/// What the "Click Mouse Button…" recorder does with one click.
enum MouseButtonRecording: Equatable {
	case record(MouseButtonTrigger)
	/// Left or right click: never a trigger, passed on untouched.
	case ignore

	init(buttonNumber: Int) {
		if let trigger = MouseButtonTrigger(buttonNumber: buttonNumber) {
			self = .record(trigger)
		} else {
			self = .ignore
		}
	}
}

/// Explains what a mouse button dictation trigger does, shown under the shortcut recorder.
struct MouseButtonShortcutNotes: View {
	let shortcut: String

	var body: some View {
		if let trigger = MouseButtonTrigger(stored: shortcut) {
			Text(
				"\(trigger.displayName) still reaches the app under the pointer, so pick a button that app ignores. Push to talk records while you hold it; toggle starts and stops with a click."
			)
			.font(.caption)
			.foregroundColor(.secondary)
			.fixedSize(horizontal: false, vertical: true)
		}
	}
}
