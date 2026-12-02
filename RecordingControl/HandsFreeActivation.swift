import Foundation

enum HandsFreeAction: Equatable {
	case start
	case stop
	/// Keep the running session going after the key is released, until the next press or a cancel.
	case latch
	/// A short press in a release-driven mode: stop after `delay` unless a second tap latches
	/// first. Call `deferredStopElapsed(token:isSessionActive:)` once the delay has passed.
	case stopAfter(delay: TimeInterval, token: Int)
	case none
}

/// Adds the double-tap lock to `ActivationStateMachine`. In Push to Talk and Hold or Toggle a
/// second press within `doubleTapWindow` of the press that started the session latches it
/// hands-free instead of stopping it. Toggle mode passes straight through: a second press there
/// already means stop.
struct LatchingActivation {
	static let doubleTapWindow: TimeInterval = 0.5

	private var inner: ActivationStateMachine
	private(set) var isLatched = false
	private var sessionPressAt: Date?
	private var pendingStopToken: Int?
	private var tokenCounter = 0

	init(mode: ActivationMode, holdThreshold: TimeInterval) {
		inner = ActivationStateMachine(mode: mode, holdThreshold: holdThreshold)
	}

	var mode: ActivationMode {
		get { inner.mode }
		set { inner.mode = newValue }
	}

	var holdThreshold: TimeInterval {
		get { inner.holdThreshold }
		set { inner.holdThreshold = newValue }
	}

	var isPressed: Bool { inner.isPressed }

	mutating func keyDown(
		at time: Date, isRepeat: Bool, isSessionActive: Bool, source: ShortcutSource = .eventMonitor
	) -> HandsFreeAction {
		switch inner.keyDown(at: time, isRepeat: isRepeat, isSessionActive: isSessionActive, source: source) {
		case .none:
			return .none
		case .start:
			isLatched = false
			pendingStopToken = nil
			sessionPressAt = mode.needsKeyRelease ? time : nil
			return .start
		case .stop:
			if !isLatched, mode.needsKeyRelease, let first = sessionPressAt,
				time.timeIntervalSince(first) <= Self.doubleTapWindow
			{
				// The second tap's release must not end what it just latched
				inner.reset()
				return latch()
			}
			endSession()
			return .stop
		}
	}

	mutating func keyUp(at time: Date, isSessionActive: Bool) -> HandsFreeAction {
		guard inner.keyUp(at: time, isSessionActive: isSessionActive) == .stop, !isLatched else { return .none }
		if let first = sessionPressAt {
			let elapsed = time.timeIntervalSince(first)
			if elapsed < Self.doubleTapWindow {
				tokenCounter += 1
				pendingStopToken = tokenCounter
				return .stopAfter(delay: Self.doubleTapWindow - elapsed, token: tokenCounter)
			}
		}
		endSession()
		return .stop
	}

	mutating func deferredStopElapsed(token: Int, isSessionActive: Bool) -> HandsFreeAction {
		guard pendingStopToken == token else { return .none }
		pendingStopToken = nil
		sessionPressAt = nil
		return isSessionActive && !isLatched ? .stop : .none
	}

	/// Latches the running session, for a double tap recognized outside this machine (a
	/// single-key shortcut whose quick first tap never started a recording).
	mutating func latch() -> HandsFreeAction {
		isLatched = true
		pendingStopToken = nil
		sessionPressAt = nil
		return .latch
	}

	/// Forgets a press in flight. The latch and a pending deferred stop survive, so reinstalling
	/// the monitors mid-session neither unlocks nor strands a recording.
	mutating func reset() {
		inner.reset()
	}

	private mutating func endSession() {
		isLatched = false
		pendingStopToken = nil
		sessionPressAt = nil
	}
}

/// Caps one dictation at `limit`, warning shortly before. The clock is injected so tests
/// never wait.
struct SessionLimitTracker {
	static let warningAfter: TimeInterval = 19 * 60
	static let limit: TimeInterval = 20 * 60

	enum Event: Equatable {
		case none
		case warn(remaining: TimeInterval)
		case stop
	}

	private let clock: () -> Date
	private let warningAfter: TimeInterval
	private let limit: TimeInterval
	private(set) var startedAt: Date?
	private var warned = false
	private var stopped = false

	init(
		clock: @escaping () -> Date = Date.init, warningAfter: TimeInterval = Self.warningAfter,
		limit: TimeInterval = Self.limit
	) {
		self.clock = clock
		self.warningAfter = warningAfter
		self.limit = limit
	}

	var isRunning: Bool { startedAt != nil }

	mutating func begin() {
		startedAt = clock()
		warned = false
		stopped = false
	}

	mutating func end() {
		startedAt = nil
		warned = false
		stopped = false
	}

	/// Each event is reported once per session.
	mutating func tick() -> Event {
		guard let startedAt, !stopped else { return .none }
		let elapsed = clock().timeIntervalSince(startedAt)
		if elapsed >= limit {
			stopped = true
			return .stop
		}
		if elapsed >= warningAfter, !warned {
			warned = true
			return .warn(remaining: limit - elapsed)
		}
		return .none
	}

	static func warningText(remaining: TimeInterval) -> String {
		let minutes = max(1, Int((remaining / 60).rounded(.up)))
		return String(localized: "Stops in \(minutes) min")
	}
}
