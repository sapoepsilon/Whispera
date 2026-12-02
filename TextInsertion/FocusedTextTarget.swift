import AppKit
import ApplicationServices

/// What Accessibility reports about keyboard focus when a dictation is about to be pasted.
struct FocusedElementSnapshot: Equatable, Sendable {
	enum Lookup: Equatable, Sendable {
		case element(role: String?, isEditable: Bool?, isValueSettable: Bool?)
		/// The focused app answered and said nothing has keyboard focus.
		case noFocusedElement
		/// No trustworthy answer: no permission, a timeout, an unsupported attribute.
		case unavailable
	}

	var lookup: Lookup
	/// Terminals, Electron/Chromium, Java and Office apps often report focus wrongly or not at all.
	var appIsAXUnreliable: Bool
	var isOwnApp: Bool
}

enum FocusedTextTarget {
	enum Decision: Equatable {
		case paste
		case copyToClipboard
	}

	/// Roles that never take typed text. Anything not listed here (groups, web areas, scroll
	/// areas, windows, tables) may be hosting a text editor, so it is pasted into as before.
	static let nonTextRoles: Set<String> = [
		"AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXImage",
		"AXList", "AXOutline", "AXBrowser", "AXMenu", "AXMenuBar", "AXMenuBarItem", "AXMenuItem",
		"AXSlider", "AXIncrementor", "AXDisclosureTriangle", "AXDockItem", "AXToolbar", "AXTabGroup",
		"AXColorWell", "AXProgressIndicator", "AXLevelIndicator", "AXSplitter",
	]

	/// Falls back to the clipboard only when Accessibility positively says there is nowhere to
	/// type. When the answer is missing, or comes from an app whose Accessibility is unreliable,
	/// the paste goes ahead as it always has.
	static func decide(_ snapshot: FocusedElementSnapshot) -> Decision {
		if snapshot.isOwnApp || snapshot.appIsAXUnreliable { return .paste }
		switch snapshot.lookup {
		case .unavailable:
			return .paste
		case .noFocusedElement:
			return .copyToClipboard
		case .element(let role, let isEditable, let isValueSettable):
			if isEditable == true || isValueSettable == true { return .paste }
			guard let role, nonTextRoles.contains(role) else { return .paste }
			return .copyToClipboard
		}
	}

	static let unreliableBundleIDs: Set<String> = [
		"com.apple.Terminal", "com.googlecode.iterm2", "io.alacritty", "org.alacritty", "net.kovidgoyal.kitty",
		"com.github.wez.wezterm", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "co.zeit.hyper",
		"com.google.Chrome", "com.google.Chrome.canary", "com.brave.Browser", "com.microsoft.edgemac",
		"company.thebrowser.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "org.mozilla.firefox",
		"org.libreoffice.script", "com.sublimetext.4", "org.vim.MacVim", "org.gnu.Emacs",
	]

	static let unreliableBundlePrefixes = ["com.jetbrains.", "com.microsoft.", "com.google.android.studio"]

	static func isAXUnreliable(bundleID: String?, embedsWebOrJavaRuntime: Bool) -> Bool {
		if embedsWebOrJavaRuntime { return true }
		guard let bundleID else { return true }
		return unreliableBundleIDs.contains(bundleID)
			|| unreliableBundlePrefixes.contains(where: { bundleID.hasPrefix($0) })
	}

	static func embedsWebOrJavaRuntime(bundleURL: URL?) -> Bool {
		guard let contents = bundleURL?.appendingPathComponent("Contents") else { return false }
		let markers = [
			"Frameworks/Electron Framework.framework", "Frameworks/Chromium Embedded Framework.framework",
			"jbr", "PlugIns/jdk",
		]
		return markers.contains { FileManager.default.fileExists(atPath: contents.appendingPathComponent($0).path) }
	}
}

extension AccessibilityHelper {
	/// Reads keyboard focus system-wide, so a panel such as Spotlight that has focus without
	/// being the frontmost app is still seen as the target.
	static func focusedElementSnapshot() -> FocusedElementSnapshot {
		let unavailable = FocusedElementSnapshot(lookup: .unavailable, appIsAXUnreliable: true, isOwnApp: false)
		guard AXIsProcessTrusted() else { return unavailable }
		// Timeouts are set per element: one set on the system-wide element would apply to every
		// Accessibility call Whispera makes
		let system = AXUIElementCreateSystemWide()
		var appRef: CFTypeRef?
		guard AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &appRef) == .success,
			let appRef, CFGetTypeID(appRef) == AXUIElementGetTypeID()
		else { return unavailable }
		let app = appRef as! AXUIElement
		AXUIElementSetMessagingTimeout(app, 0.25)

		var pid: pid_t = 0
		AXUIElementGetPid(app, &pid)
		let running = NSRunningApplication(processIdentifier: pid)
		let isOwnApp = pid == ProcessInfo.processInfo.processIdentifier
		let unreliable = FocusedTextTarget.isAXUnreliable(
			bundleID: running?.bundleIdentifier,
			embedsWebOrJavaRuntime: FocusedTextTarget.embedsWebOrJavaRuntime(bundleURL: running?.bundleURL))

		var focusedRef: CFTypeRef?
		let result = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focusedRef)
		let lookup: FocusedElementSnapshot.Lookup
		switch result {
		case .success:
			guard let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
				lookup = .unavailable
				break
			}
			let element = focusedRef as! AXUIElement
			AXUIElementSetMessagingTimeout(element, 0.25)
			var roleRef: CFTypeRef?
			AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
			var editableRef: CFTypeRef?
			AXUIElementCopyAttributeValue(element, "AXEditable" as CFString, &editableRef)
			var settable: DarwinBoolean = false
			let settableResult = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable)
			lookup = .element(
				role: roleRef as? String, isEditable: editableRef as? Bool,
				isValueSettable: settableResult == .success ? settable.boolValue : nil)
		case .noValue:
			lookup = .noFocusedElement
		default:
			lookup = .unavailable
		}
		return FocusedElementSnapshot(lookup: lookup, appIsAXUnreliable: unreliable, isOwnApp: isOwnApp)
	}
}

/// Puts a finished dictation on the clipboard instead of pasting it into nothing.
@MainActor
enum NoFocusedFieldFallback {
	static var notice: String { String(localized: "Copied — no text field focused") }

	/// True when the text was copied instead of pasted. Never for a secret, and only for the
	/// insertion methods that send keystrokes to whatever has focus.
	static func copyIfNoTextField(
		_ text: String, concealed: Bool, settings: TextInsertionSettings = .current,
		snapshot: (() -> FocusedElementSnapshot)? = nil,
		pasteboard: NSPasteboard = .general
	) -> Bool {
		guard !concealed, !text.isEmpty else { return false }
		let method = settings.effectiveMethod(for: .finalTranscript)
		guard method == .commandV || method == .typeCharacters else { return false }
		let focus = snapshot?() ?? AccessibilityHelper.focusedElementSnapshot()
		guard FocusedTextTarget.decide(focus) == .copyToClipboard else { return false }
		ClipboardWriter.write(text, to: pasteboard, transient: false)
		AppLogger.shared.general.info("No text field has focus (\(String(describing: focus.lookup))); transcript copied")
		return true
	}
}
