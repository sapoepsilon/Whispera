import AppKit
import SwiftUI

/// Owns the scratchpad window and decides where a dictation goes while it is open.
///
/// Dictation reaches the focused field through `TextInserter`. When the scratchpad editor is
/// that field, or a dictation was started from the scratchpad's own Dictate button, the text is
/// put into the note directly instead of going through the clipboard and a synthetic ⌘V.
@MainActor
@Observable
final class ScratchpadWindowController: NSObject, NSWindowDelegate {
	static let shared = ScratchpadWindowController(store: .shared)

	static let floatsKey = "scratchpadFloats"

	let store: ScratchpadStore
	var selectedNoteID: UUID?
	/// The note a Dictate-button dictation is written into, even if the window loses focus.
	private(set) var dictationTargetID: UUID?
	var isFloating: Bool {
		didSet {
			UserDefaults.standard.set(isFloating, forKey: Self.floatsKey)
			window?.level = isFloating ? .floating : .normal
		}
	}

	@ObservationIgnored private var window: NSWindow?
	@ObservationIgnored weak var audioManager: AudioManager?
	@ObservationIgnored weak var editor: NSTextView?
	@ObservationIgnored private var recordingObserver: NSObjectProtocol?
	@ObservationIgnored private var sawTargetSessionActive = false
	@ObservationIgnored private let logger = AppLogger.shared.general

	init(store: ScratchpadStore) {
		self.store = store
		self.isFloating = UserDefaults.standard.bool(forKey: Self.floatsKey)
		super.init()
	}

	var isWindowVisible: Bool { window?.isVisible == true }

	/// Connects the scratchpad to dictation. Called once the audio manager exists.
	func attach(audioManager: AudioManager) {
		self.audioManager = audioManager
		TextInserter.shared.directInsertion = { [weak self] text, context in
			self?.consumeDictation(text, context: context) ?? false
		}
		recordingObserver = NotificationCenter.default.addObserver(
			forName: NSNotification.Name("RecordingStateChanged"), object: nil, queue: .main
		) { [weak self] _ in
			MainActor.assumeIsolated { self?.recordingStateChanged() }
		}
	}

	// MARK: - Window

	func toggle() {
		if let window, window.isVisible, window.isKeyWindow, NSApp.isActive {
			hide()
		} else {
			show()
		}
	}

	func show() {
		if selectedNoteID.flatMap(store.note(id:)) == nil {
			selectedNoteID = store.sortedNotes.first?.id
		}
		let window = self.window ?? makeWindow()
		self.window = window
		NSApp.activate(ignoringOtherApps: true)
		window.makeKeyAndOrderFront(nil)
		if let editor { window.makeFirstResponder(editor) }
	}

	func hide() {
		store.saveNow()
		window?.orderOut(nil)
		// An accessory app keeps focus after its last window goes away; hand it back
		let otherWindows = NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) }
		if otherWindows.isEmpty { NSApp.hide(nil) }
	}

	private func makeWindow() -> NSWindow {
		let window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 720, height: 480),
			styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
			backing: .buffered,
			defer: false
		)
		let hostingView = NSHostingView(rootView: ScratchpadView(controller: self))
		hostingView.sizingOptions = []
		window.contentView = hostingView
		window.title = String(localized: "Scratchpad")
		window.contentMinSize = NSSize(width: 520, height: 320)
		window.isReleasedWhenClosed = false
		window.delegate = self
		window.level = isFloating ? .floating : .normal
		window.setFrameAutosaveName("WhisperaScratchpad")
		if !window.setFrameUsingName("WhisperaScratchpad") { window.center() }
		return window
	}

	func windowWillClose(_ notification: Notification) {
		if let id = selectedNoteID { store.discardIfEmpty(id: id) }
		store.saveNow()
	}

	// MARK: - Notes

	@discardableResult
	func newNote(body: String = "") -> ScratchpadNote {
		if let id = selectedNoteID { store.discardIfEmpty(id: id) }
		let note = store.create(body: body)
		selectedNoteID = note.id
		return note
	}

	/// The most recent transcript, from history or this launch's last dictation.
	func lastDictation() -> String? {
		RemoteHistoryActions.live.lastTranscript(audioManager)
	}

	/// Returns false when there is no dictation to make a note from.
	@discardableResult
	func newNoteFromLastDictation() -> Bool {
		guard let text = lastDictation()?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
			return false
		}
		newNote(body: text)
		show()
		return true
	}

	// MARK: - Dictation

	var isDictating: Bool {
		dictationTargetID != nil && (audioManager?.isSessionActive == true || audioManager?.isTranscribing == true)
	}

	/// Starts a dictation into the selected note (a new one if none), or stops the one running.
	func toggleDictation() {
		guard let audioManager else { return }
		if audioManager.isSessionActive {
			audioManager.requestStop()
			return
		}
		let id = selectedNoteID.flatMap(store.note(id:))?.id ?? newNote().id
		dictationTargetID = id
		sawTargetSessionActive = false
		audioManager.startRecordingSession()
	}

	/// Puts a dictation into the scratchpad when it is the destination. Returning false lets
	/// `TextInserter` paste into whatever app is focused, as usual.
	func consumeDictation(_ text: String, context: InsertionContext) -> Bool {
		if let target = dictationTargetID, store.note(id: target) != nil {
			if let editor, selectedNoteID == target, editor.window?.isVisible == true {
				insertAtCaret(text, in: editor)
			} else {
				store.append(text, to: target)
			}
			if context == .finalTranscript { dictationTargetID = nil }
			logger.info("Scratchpad received a \(text.count)-character dictation")
			return true
		}
		guard let window, window.isKeyWindow, NSApp.isActive, let editor, window.firstResponder === editor else {
			return false
		}
		insertAtCaret(text, in: editor)
		logger.info("Scratchpad editor received a \(text.count)-character dictation")
		return true
	}

	private func insertAtCaret(_ text: String, in editor: NSTextView) {
		let range = editor.selectedRange()
		let before = (editor.string as NSString).substring(to: min(range.location, (editor.string as NSString).length))
		var insertion = text
		if let last = before.last, !last.isWhitespace, insertion.first?.isWhitespace == false {
			insertion = " " + insertion
		}
		// insertText goes through the text view's own editing path, so undo and the binding follow
		editor.insertText(insertion, replacementRange: range)
	}

	private func recordingStateChanged() {
		guard dictationTargetID != nil, let audioManager else { return }
		if audioManager.isSessionActive || audioManager.isTranscribing {
			sawTargetSessionActive = true
			return
		}
		guard sawTargetSessionActive else { return }
		// The transcript is inserted just after transcribing ends; give it time before letting go
		DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
			guard let self, let audioManager = self.audioManager,
				!audioManager.isSessionActive, !audioManager.isTranscribing
			else { return }
			self.dictationTargetID = nil
		}
	}
}
