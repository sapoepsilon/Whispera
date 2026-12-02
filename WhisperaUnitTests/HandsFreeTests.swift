import AppKit
import Foundation
import Testing

@testable import Whispera

struct DoubleTapLatchTests {
	private let t0 = Date(timeIntervalSinceReferenceDate: 1000)

	private func machine(_ mode: ActivationMode, threshold: TimeInterval = 0.3) -> LatchingActivation {
		LatchingActivation(mode: mode, holdThreshold: threshold)
	}

	@Test func pushToTalkDoubleTapLatchesTheRecording() {
		var m = machine(.pushToTalk)
		#expect(m.keyDown(at: t0, isRepeat: false, isSessionActive: false) == .start)
		guard case .stopAfter(let delay, _) = m.keyUp(at: t0.addingTimeInterval(0.1), isSessionActive: true) else {
			Issue.record("A short first tap must defer its stop")
			return
		}
		#expect(abs(delay - 0.4) < 0.0001)
		#expect(m.keyDown(at: t0.addingTimeInterval(0.3), isRepeat: false, isSessionActive: true) == .latch)
		#expect(m.isLatched)
		// Releasing the second tap keeps recording
		#expect(m.keyUp(at: t0.addingTimeInterval(0.4), isSessionActive: true) == .none)
		// Pressing again stops and pastes
		#expect(m.keyDown(at: t0.addingTimeInterval(10), isRepeat: false, isSessionActive: true) == .stop)
		#expect(!m.isLatched)
		#expect(m.keyUp(at: t0.addingTimeInterval(10.1), isSessionActive: false) == .none)
	}

	@Test func theDeferredStopOfALatchedSessionDoesNothing() {
		var m = machine(.pushToTalk)
		_ = m.keyDown(at: t0, isRepeat: false, isSessionActive: false)
		guard case .stopAfter(_, let token) = m.keyUp(at: t0.addingTimeInterval(0.1), isSessionActive: true) else {
			Issue.record("Expected a deferred stop")
			return
		}
		_ = m.keyDown(at: t0.addingTimeInterval(0.3), isRepeat: false, isSessionActive: true)
		#expect(m.deferredStopElapsed(token: token, isSessionActive: true) == .none)
		#expect(m.isLatched)
	}

	@Test func aSingleShortTapStillStopsOnceTheWindowPasses() {
		var m = machine(.pushToTalk)
		_ = m.keyDown(at: t0, isRepeat: false, isSessionActive: false)
		guard case .stopAfter(_, let token) = m.keyUp(at: t0.addingTimeInterval(0.1), isSessionActive: true) else {
			Issue.record("Expected a deferred stop")
			return
		}
		#expect(m.deferredStopElapsed(token: token, isSessionActive: true) == .stop)
		#expect(m.deferredStopElapsed(token: token, isSessionActive: true) == .none)
	}

	@Test func aStaleDeferredStopNeverEndsALaterSession() {
		var m = machine(.pushToTalk)
		_ = m.keyDown(at: t0, isRepeat: false, isSessionActive: false)
		guard case .stopAfter(_, let first) = m.keyUp(at: t0.addingTimeInterval(0.1), isSessionActive: true) else {
			Issue.record("Expected a deferred stop")
			return
		}
		// The session was cancelled and a new one held down
		#expect(m.keyDown(at: t0.addingTimeInterval(5), isRepeat: false, isSessionActive: false) == .start)
		#expect(m.deferredStopElapsed(token: first, isSessionActive: true) == .none)
		#expect(m.keyUp(at: t0.addingTimeInterval(8), isSessionActive: true) == .stop)
	}

	@Test func aSecondTapAfterTheWindowStartsAFreshRecording() {
		var m = machine(.pushToTalk)
		_ = m.keyDown(at: t0, isRepeat: false, isSessionActive: false)
		guard case .stopAfter(_, let token) = m.keyUp(at: t0.addingTimeInterval(0.1), isSessionActive: true) else {
			Issue.record("Expected a deferred stop")
			return
		}
		#expect(m.deferredStopElapsed(token: token, isSessionActive: true) == .stop)
		#expect(m.keyDown(at: t0.addingTimeInterval(0.6), isRepeat: false, isSessionActive: false) == .start)
		#expect(!m.isLatched)
	}

	@Test func pushToTalkHoldStopsOnReleaseAsBefore() {
		var m = machine(.pushToTalk)
		#expect(m.keyDown(at: t0, isRepeat: false, isSessionActive: false) == .start)
		#expect(m.keyUp(at: t0.addingTimeInterval(3), isSessionActive: true) == .stop)
	}

	@Test func holdOrToggleDoubleTapLatches() {
		var m = machine(.holdOrToggle)
		#expect(m.keyDown(at: t0, isRepeat: false, isSessionActive: false) == .start)
		#expect(m.keyUp(at: t0.addingTimeInterval(0.08), isSessionActive: true) == .none)
		#expect(m.keyDown(at: t0.addingTimeInterval(0.25), isRepeat: false, isSessionActive: true) == .latch)
		#expect(m.keyUp(at: t0.addingTimeInterval(0.32), isSessionActive: true) == .none)
		#expect(m.keyDown(at: t0.addingTimeInterval(30), isRepeat: false, isSessionActive: true) == .stop)
	}

	@Test func holdOrToggleSecondTapAfterTheWindowStops() {
		var m = machine(.holdOrToggle)
		_ = m.keyDown(at: t0, isRepeat: false, isSessionActive: false)
		_ = m.keyUp(at: t0.addingTimeInterval(0.1), isSessionActive: true)
		#expect(m.keyDown(at: t0.addingTimeInterval(0.51), isRepeat: false, isSessionActive: true) == .stop)
		#expect(!m.isLatched)
	}

	@Test func toggleModeNeverLatches() {
		var m = machine(.toggle)
		#expect(m.keyDown(at: t0, isRepeat: false, isSessionActive: false) == .start)
		#expect(m.keyDown(at: t0.addingTimeInterval(0.35), isRepeat: false, isSessionActive: true) == .stop)
		#expect(!m.isLatched)
	}

	@Test func aDuplicatePressFromAnotherSourceIsNotADoubleTap() {
		var m = machine(.pushToTalk)
		_ = m.keyDown(at: t0, isRepeat: false, isSessionActive: false)
		#expect(
			m.keyDown(at: t0.addingTimeInterval(0.1), isRepeat: false, isSessionActive: true, source: .systemHotKey)
				== .none)
		#expect(!m.isLatched)
	}

	@Test func resetKeepsTheLatch() {
		var m = machine(.pushToTalk)
		_ = m.keyDown(at: t0, isRepeat: false, isSessionActive: false)
		_ = m.keyUp(at: t0.addingTimeInterval(0.1), isSessionActive: true)
		_ = m.keyDown(at: t0.addingTimeInterval(0.2), isRepeat: false, isSessionActive: true)
		m.reset()
		#expect(m.isLatched)
		#expect(m.keyDown(at: t0.addingTimeInterval(5), isRepeat: false, isSessionActive: true) == .stop)
	}

	@Test func anExternalLatchHoldsThroughTheRelease() {
		var m = machine(.pushToTalk)
		#expect(m.keyDown(at: t0, isRepeat: false, isSessionActive: false) == .start)
		#expect(m.latch() == .latch)
		m.reset()
		#expect(m.keyUp(at: t0.addingTimeInterval(0.1), isSessionActive: true) == .none)
		#expect(m.keyDown(at: t0.addingTimeInterval(4), isRepeat: false, isSessionActive: true) == .stop)
	}
}

struct SingleKeyDoubleTapTests {
	private let t0 = Date(timeIntervalSinceReferenceDate: 2000)

	@Test func pushToTalkQuickTapThenPressStartsLocked() {
		var router = ModifierOnlyPressRouter()
		_ = router.pressed(mode: .pushToTalk, isSessionActive: false, startDelay: 0.12, at: t0)
		#expect(router.released(at: t0.addingTimeInterval(0.05)) == [])
		#expect(
			router.pressed(mode: .pushToTalk, isSessionActive: false, startDelay: 0.12, at: t0.addingTimeInterval(0.3))
				== [.keyDown, .latch])
		#expect(router.released(at: t0.addingTimeInterval(0.4)) == [.keyUp])
	}

	@Test func aSlowSecondPressIsAnOrdinaryHold() {
		var router = ModifierOnlyPressRouter()
		_ = router.pressed(mode: .pushToTalk, isSessionActive: false, startDelay: 0.12, at: t0)
		_ = router.released(at: t0.addingTimeInterval(0.05))
		#expect(
			router.pressed(mode: .pushToTalk, isSessionActive: false, startDelay: 0.12, at: t0.addingTimeInterval(0.8))
				== [.scheduleStart(press: 2, delay: 0.12)])
	}

	@Test func withoutTimesNothingLatches() {
		var router = ModifierOnlyPressRouter()
		_ = router.pressed(mode: .pushToTalk, isSessionActive: false, startDelay: 0.12)
		_ = router.released()
		#expect(
			router.pressed(mode: .pushToTalk, isSessionActive: false, startDelay: 0.12)
				== [.scheduleStart(press: 2, delay: 0.12)])
	}
}

struct SessionLimitTrackerTests {
	private final class FakeClock: @unchecked Sendable {
		var now = Date(timeIntervalSinceReferenceDate: 5000)
		func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
	}

	@Test func limitsAre19And20Minutes() {
		#expect(SessionLimitTracker.warningAfter == 19 * 60)
		#expect(SessionLimitTracker.limit == 20 * 60)
	}

	@Test func warnsOnceAt19MinutesThenStopsAt20() {
		let clock = FakeClock()
		var tracker = SessionLimitTracker(clock: { clock.now })
		tracker.begin()
		clock.advance(60)
		#expect(tracker.tick() == .none)
		clock.advance(17 * 60 + 59)
		#expect(tracker.tick() == .none)
		clock.advance(1)
		#expect(tracker.tick() == .warn(remaining: 60))
		clock.advance(30)
		#expect(tracker.tick() == .none)
		clock.advance(30)
		#expect(tracker.tick() == .stop)
		clock.advance(30)
		#expect(tracker.tick() == .none)
	}

	@Test func aLateTickPastTheLimitStopsWithoutWarningFirst() {
		let clock = FakeClock()
		var tracker = SessionLimitTracker(clock: { clock.now })
		tracker.begin()
		clock.advance(25 * 60)
		#expect(tracker.tick() == .stop)
	}

	@Test func nothingHappensBeforeBeginOrAfterEnd() {
		let clock = FakeClock()
		var tracker = SessionLimitTracker(clock: { clock.now })
		clock.advance(30 * 60)
		#expect(tracker.tick() == .none)
		tracker.begin()
		tracker.end()
		clock.advance(30 * 60)
		#expect(tracker.tick() == .none)
		#expect(!tracker.isRunning)
	}

	@Test func aNewSessionStartsTheClockAgain() {
		let clock = FakeClock()
		var tracker = SessionLimitTracker(clock: { clock.now })
		tracker.begin()
		clock.advance(19 * 60)
		#expect(tracker.tick() == .warn(remaining: 60))
		tracker.end()
		tracker.begin()
		clock.advance(60)
		#expect(tracker.tick() == .none)
	}

	@Test func warningTextRoundsUpToWholeMinutes() {
		#expect(SessionLimitTracker.warningText(remaining: 60) == "Stops in 1 min")
		#expect(SessionLimitTracker.warningText(remaining: 59) == "Stops in 1 min")
		#expect(SessionLimitTracker.warningText(remaining: 61) == "Stops in 2 min")
	}
}

struct FocusedTextTargetTests {
	private func snapshot(
		_ lookup: FocusedElementSnapshot.Lookup, unreliable: Bool = false, own: Bool = false
	) -> FocusedElementSnapshot {
		FocusedElementSnapshot(lookup: lookup, appIsAXUnreliable: unreliable, isOwnApp: own)
	}

	@Test func textFieldsArePastedInto() {
		for role in ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"] {
			#expect(
				FocusedTextTarget.decide(snapshot(.element(role: role, isEditable: nil, isValueSettable: true)))
					== .paste)
		}
	}

	@Test func noFocusedElementCopiesInstead() {
		#expect(FocusedTextTarget.decide(snapshot(.noFocusedElement)) == .copyToClipboard)
	}

	@Test func clearlyNonTextRolesCopyInstead() {
		for role in ["AXButton", "AXList", "AXOutline", "AXImage", "AXCheckBox"] {
			#expect(
				FocusedTextTarget.decide(snapshot(.element(role: role, isEditable: nil, isValueSettable: false)))
					== .copyToClipboard)
		}
	}

	@Test func ambiguousRolesStillPaste() {
		for role in ["AXWebArea", "AXGroup", "AXScrollArea", "AXWindow", "AXUnknown", "AXTable"] {
			#expect(
				FocusedTextTarget.decide(snapshot(.element(role: role, isEditable: nil, isValueSettable: nil)))
					== .paste)
		}
		#expect(FocusedTextTarget.decide(snapshot(.element(role: nil, isEditable: nil, isValueSettable: nil))) == .paste)
	}

	@Test func anEditableElementPastesWhateverItsRole() {
		#expect(
			FocusedTextTarget.decide(snapshot(.element(role: "AXButton", isEditable: true, isValueSettable: nil)))
				== .paste)
		#expect(
			FocusedTextTarget.decide(snapshot(.element(role: "AXList", isEditable: nil, isValueSettable: true)))
				== .paste)
	}

	@Test func anUnavailableAnswerPastes() {
		#expect(FocusedTextTarget.decide(snapshot(.unavailable)) == .paste)
	}

	@Test func unreliableAppsAlwaysPaste() {
		#expect(FocusedTextTarget.decide(snapshot(.noFocusedElement, unreliable: true)) == .paste)
		#expect(
			FocusedTextTarget.decide(
				snapshot(.element(role: "AXButton", isEditable: nil, isValueSettable: nil), unreliable: true))
				== .paste)
	}

	@Test func whisperaItselfAlwaysPastes() {
		#expect(FocusedTextTarget.decide(snapshot(.noFocusedElement, own: true)) == .paste)
	}

	@Test func terminalsBrowsersAndElectronAppsAreUnreliable() {
		for id in ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "com.google.Chrome"] {
			#expect(FocusedTextTarget.isAXUnreliable(bundleID: id, embedsWebOrJavaRuntime: false))
		}
		#expect(FocusedTextTarget.isAXUnreliable(bundleID: "com.jetbrains.intellij", embedsWebOrJavaRuntime: false))
		#expect(FocusedTextTarget.isAXUnreliable(bundleID: "com.microsoft.VSCode", embedsWebOrJavaRuntime: false))
		#expect(FocusedTextTarget.isAXUnreliable(bundleID: "com.tinyspeck.slackmacgap", embedsWebOrJavaRuntime: true))
		#expect(FocusedTextTarget.isAXUnreliable(bundleID: nil, embedsWebOrJavaRuntime: false))
		#expect(!FocusedTextTarget.isAXUnreliable(bundleID: "com.apple.finder", embedsWebOrJavaRuntime: false))
		#expect(!FocusedTextTarget.isAXUnreliable(bundleID: "com.apple.TextEdit", embedsWebOrJavaRuntime: false))
	}
}

@MainActor
struct NoFocusedFieldFallbackTests {
	private func settings(_ method: PasteMethod) -> TextInsertionSettings {
		let defaults = UserDefaults(suiteName: "NoFocusedFieldFallbackTests.\(UUID().uuidString)")!
		defaults.set(method.rawValue, forKey: TextInsertionSettings.Keys.pasteMethod)
		return TextInsertionSettings(defaults: defaults)
	}

	private let nothingFocused = FocusedElementSnapshot(
		lookup: .noFocusedElement, appIsAXUnreliable: false, isOwnApp: false)

	@Test func copiesWhenNothingHasFocus() {
		let pasteboard = NSPasteboard.withUniqueName()
		defer { pasteboard.releaseGlobally() }
		let copied = NoFocusedFieldFallback.copyIfNoTextField(
			"hello", concealed: false, settings: settings(.commandV), snapshot: { nothingFocused },
			pasteboard: pasteboard)
		#expect(copied)
		#expect(pasteboard.string(forType: .string) == "hello")
	}

	@Test func neverCopiesASecret() {
		let pasteboard = NSPasteboard.withUniqueName()
		defer { pasteboard.releaseGlobally() }
		let copied = NoFocusedFieldFallback.copyIfNoTextField(
			"hunter2", concealed: true, settings: settings(.commandV), snapshot: { nothingFocused },
			pasteboard: pasteboard)
		#expect(!copied)
		#expect(pasteboard.string(forType: .string) == nil)
	}

	@Test func leavesCopyOnlyAndScriptsAlone() {
		for method in [PasteMethod.copyOnly, .externalScript] {
			let pasteboard = NSPasteboard.withUniqueName()
			defer { pasteboard.releaseGlobally() }
			#expect(
				!NoFocusedFieldFallback.copyIfNoTextField(
					"hello", concealed: false, settings: settings(method), snapshot: { nothingFocused },
					pasteboard: pasteboard))
		}
	}

	@Test func pastesWhenATextFieldHasFocus() {
		let pasteboard = NSPasteboard.withUniqueName()
		defer { pasteboard.releaseGlobally() }
		let field = FocusedElementSnapshot(
			lookup: .element(role: "AXTextArea", isEditable: nil, isValueSettable: true), appIsAXUnreliable: false,
			isOwnApp: false)
		#expect(
			!NoFocusedFieldFallback.copyIfNoTextField(
				"hello", concealed: false, settings: settings(.typeCharacters), snapshot: { field },
				pasteboard: pasteboard))
	}
}

struct ActionShortcutTests {
	private func makeDefaults() -> UserDefaults {
		UserDefaults(suiteName: "ActionShortcutTests.\(UUID().uuidString)")!
	}

	@Test func allUnsetByDefault() {
		let defaults = makeDefaults()
		for shortcut in ActionShortcut.allCases {
			#expect(shortcut.stored(in: defaults) == nil)
		}
		defaults.set("", forKey: ActionShortcut.pasteLastTranscript.defaultsKey)
		#expect(ActionShortcut.pasteLastTranscript.stored(in: defaults) == nil)
	}

	@Test func rejectsTheDictationShortcut() {
		let defaults = makeDefaults()
		#expect(
			ActionShortcut.conflict(for: ShortcutDefaults.dictation, assigningTo: .handsFree, defaults: defaults)
				== ShortcutDefaults.dictation)
	}

	@Test func rejectsAnotherActionShortcutButNotItself() {
		let defaults = makeDefaults()
		defaults.set("⌃⌥V", forKey: ActionShortcut.pasteLastTranscript.defaultsKey)
		#expect(ActionShortcut.conflict(for: "⌃⌥V", assigningTo: .copyLastTranscript, defaults: defaults) == "⌃⌥V")
		#expect(ActionShortcut.conflict(for: "⌃⌥V", assigningTo: .pasteLastTranscript, defaults: defaults) == nil)
		#expect(ActionShortcut.conflict(for: "⌃⌥C", assigningTo: .copyLastTranscript, defaults: defaults) == nil)
	}
}

struct RepastedTranscriptInsertionTests {
	@Test func pasteLastTranscriptNeverAutoSubmits() {
		var settings = TextInsertionSettings()
		settings.autoSubmit = true
		settings.appendTrailingSpace = true
		#expect(settings.shouldAutoSubmit(for: .finalTranscript))
		#expect(!settings.shouldAutoSubmit(for: .repastedTranscript))
		#expect(settings.preparedText("Hello", for: .repastedTranscript) == "Hello ")
	}
}
