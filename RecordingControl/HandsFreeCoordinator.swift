import AppKit
import Foundation

/// Owns what hands-free dictation adds around a recording: the lock shown on the pill, the
/// session time limit, and the hands-free, paste-last and copy-last shortcuts.
@MainActor
@Observable
final class HandsFreeCoordinator {
	static let shared = HandsFreeCoordinator()

	/// The running recording keeps going without a held key.
	private(set) var isLocked = false
	/// Shown on the pill once the session nears its time limit.
	private(set) var limitWarning: String?

	@ObservationIgnored private weak var audioManager: AudioManager?
	@ObservationIgnored private var limitTracker: SessionLimitTracker
	@ObservationIgnored private var limitTask: Task<Void, Never>?
	@ObservationIgnored private var stateObserver: NSObjectProtocol?
	@ObservationIgnored private var defaultsObserver: DefaultsKeyObserver?
	@ObservationIgnored private var monitors: [ActionShortcutMonitor] = []
	@ObservationIgnored private let historyActions: RemoteHistoryActions
	@ObservationIgnored private let logger = AppLogger.shared.general

	init(clock: @escaping () -> Date = Date.init, historyActions: RemoteHistoryActions = .live) {
		limitTracker = SessionLimitTracker(clock: clock)
		self.historyActions = historyActions
	}

	func attach(audioManager: AudioManager) {
		guard self.audioManager !== audioManager else { return }
		self.audioManager = audioManager
		if stateObserver == nil {
			stateObserver = NotificationCenter.default.addObserver(
				forName: NSNotification.Name("RecordingStateChanged"), object: nil, queue: .main
			) { [weak self] _ in
				// Deferred so a flip from initializing to recording, which sets two flags in a
				// row, is seen once both are set rather than as a session that ended
				Task { @MainActor in self?.recordingStateChanged() }
			}
		}
		if monitors.isEmpty {
			monitors = [
				ActionShortcutMonitor(.handsFree) { [weak self] in self?.toggleHandsFree() },
				ActionShortcutMonitor(.pasteLastTranscript) { [weak self] in self?.pasteLastTranscript() },
				ActionShortcutMonitor(.copyLastTranscript) { [weak self] in self?.copyLastTranscript() },
			]
			var keys = ActionShortcut.allCases.map(\.defaultsKey)
			keys += [
				ShortcutDefaults.dictationKey, ShortcutDefaults.fileSelectionKey, CleanUpSettings.Key.shortcut,
				CleanUpSettings.Key.onRequestEnabled, RecordingControlSettings.CancelKey.keyCode,
			]
			defaultsObserver = DefaultsKeyObserver(keys: keys) { [weak self] in
				self?.monitors.forEach { $0.reinstall() }
			}
		}
		reinstallShortcuts()
	}

	func reinstallShortcuts() {
		monitors.forEach { $0.reinstall(force: true) }
	}

	func lock() {
		guard audioManager?.isSessionActive == true else { return }
		isLocked = true
	}

	/// The hands-free shortcut ignores the activation mode: it starts a locked session, or
	/// stops (and pastes) whatever session is running.
	func toggleHandsFree() {
		guard let audioManager else { return }
		if audioManager.isSessionActive {
			logger.info("Hands-free shortcut stopping the recording")
			audioManager.requestStop()
		} else {
			logger.info("Hands-free shortcut starting a locked recording")
			audioManager.startRecordingSession()
			isLocked = audioManager.isSessionActive
		}
	}

	/// The last transcript never includes a dictation made under Secure Input: those are
	/// neither remembered nor saved to history.
	func pasteLastTranscript() {
		guard let text = historyActions.lastTranscript(audioManager) else {
			audioManager?.postNotice(String(localized: "No transcript yet"), notifyWhenHidden: true)
			return
		}
		TextInserter.shared.insert(text, context: .repastedTranscript)
	}

	func copyLastTranscript() {
		guard let text = historyActions.lastTranscript(audioManager) else {
			audioManager?.postNotice(String(localized: "No transcript yet"), notifyWhenHidden: true)
			return
		}
		historyActions.copyToClipboard(text)
		audioManager?.postNotice(String(localized: "Copied the last transcript"))
	}

	private func recordingStateChanged() {
		guard let audioManager else { return }
		if !audioManager.isSessionActive {
			isLocked = false
		}
		if audioManager.isRecording {
			startLimitTimerIfNeeded()
		} else if !audioManager.isSessionActive {
			stopLimitTimer()
		}
	}

	private func startLimitTimerIfNeeded() {
		guard !limitTracker.isRunning else { return }
		limitTracker.begin()
		limitTask = Task { @MainActor [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: .seconds(1))
				guard !Task.isCancelled, let self else { return }
				self.handle(self.limitTracker.tick())
			}
		}
	}

	private func stopLimitTimer() {
		limitTask?.cancel()
		limitTask = nil
		limitTracker.end()
		limitWarning = nil
	}

	private func handle(_ event: SessionLimitTracker.Event) {
		switch event {
		case .none:
			break
		case .warn(let remaining):
			logger.info("Dictation nearing the \(Int(SessionLimitTracker.limit / 60)) minute limit")
			limitWarning = SessionLimitTracker.warningText(remaining: remaining)
		case .stop:
			logger.info("Dictation reached the \(Int(SessionLimitTracker.limit / 60)) minute limit; stopping")
			limitTask?.cancel()
			limitTask = nil
			limitWarning = nil
			// A normal stop, so what was said is still transcribed and inserted
			audioManager?.requestStop()
		}
	}
}
