// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import AppKit
import Foundation
import WhisperaRecipes

/// Command Mode: speak an instruction and Whispera rewrites the selected text, or writes new
/// text at the cursor. Also runs transforms (Polish and the user's own) on the selection.
///
/// A voice command is an ordinary text-mode dictation that the dictation processor hands
/// here instead of pasting: either because the Command shortcut started it ("armed"), or
/// because it begins with "Hey Whispera" while Command Mode is on.
@MainActor
@Observable
final class CommandModeController {
	static let shared = CommandModeController()

	enum Phase: Equatable {
		case idle
		/// The Command shortcut started a recording that has not been processed yet.
		case listening
		/// Waiting on the LLM; the string names what is running.
		case running(String)
	}

	enum AlertKind: String, Identifiable {
		case noServer
		var id: String { rawValue }
	}

	private(set) var phase: Phase = .idle
	/// Shown by the Command Mode settings section.
	var pendingAlert: AlertKind?

	@ObservationIgnored private let settings: CommandModeSettings
	@ObservationIgnored private let transformStore: CommandTransformStore
	@ObservationIgnored private let engine: CommandEngine
	@ObservationIgnored private let isServerConfigured: () -> Bool
	@ObservationIgnored private let openSettings: (SettingsDestination) -> Void
	@ObservationIgnored private weak var audioManager: AudioManager?
	@ObservationIgnored private var armed: ArmedCommand?
	@ObservationIgnored private var lastDictation: RecentDictation?
	@ObservationIgnored private var currentTask: Task<String?, Never>?
	@ObservationIgnored private var hotKeys: [CarbonHotKey] = []
	@ObservationIgnored private var installedSignature: String?
	@ObservationIgnored private var defaultsObserver: DefaultsKeyObserver?
	@ObservationIgnored private var recordingObserver: NSObjectProtocol?
	@ObservationIgnored private var escapeMonitor: CancelShortcutMonitor?
	@ObservationIgnored private var activation = ActivationStateMachine(
		mode: .toggle, holdThreshold: TimeInterval(RecordingControlSettings.defaultHoldThresholdMs) / 1000)
	@ObservationIgnored private let logger = AppLogger.shared.recipes

	private struct ArmedCommand {
		let context: DictationAppContext
		let selection: Task<CapturedSelection, Never>
	}

	init(
		settings: CommandModeSettings = CommandModeSettings(),
		transformStore: CommandTransformStore? = nil,
		engine: CommandEngine = CommandEngine(),
		isServerConfigured: @escaping () -> Bool = { WhisperaSettings.llmServer.url != nil },
		openSettings: @escaping (SettingsDestination) -> Void = { destination in
			NotificationCenter.default.post(
				name: .openSettingsRequested, object: nil,
				userInfo: SettingsRouting.userInfo(destination: destination))
		}
	) {
		self.openSettings = openSettings
		self.settings = settings
		self.transformStore = transformStore ?? .shared
		self.engine = engine
		self.isServerConfigured = isServerConfigured
	}

	var isEnabled: Bool { settings.isEnabled }

	var isRunning: Bool {
		if case .running = phase { return true }
		return false
	}

	// MARK: - Wiring

	func attach(audioManager: AudioManager) {
		self.audioManager = audioManager
		defaultsObserver = DefaultsKeyObserver(
			defaults: settings.defaults,
			keys: WhisperaShortcutRegistry.defaultsKeys + [RecordingControlSettings.Key.activationMode]
		) { [weak self] in
			self?.transformStore.reload()
			self?.reinstallIfChanged()
		}
		recordingObserver = NotificationCenter.default.addObserver(
			forName: NSNotification.Name("RecordingStateChanged"), object: nil, queue: .main
		) { [weak self] _ in
			MainActor.assumeIsolated { self?.dropArmedCommandIfSessionEnded() }
		}
		reinstallIfChanged()
	}

	/// A Command recording that was cancelled never reaches the processor; once the audio
	/// manager is idle again, the next dictation must not be taken for a command.
	private func dropArmedCommandIfSessionEnded() {
		guard armed != nil, let audioManager, !audioManager.isSessionActive, !audioManager.isTranscribing
		else { return }
		armed?.selection.cancel()
		armed = nil
		if phase == .listening { phase = .idle }
	}

	// MARK: - Hotkeys

	private func reinstallIfChanged() {
		let transforms = transformStore.all(settings: settings)
		let registered = WhisperaShortcutRegistry.entries(defaults: settings.defaults).map(\.shortcut)
		let signature =
			[
				"\(settings.isEnabled)", settings.shortcut,
				"\(RecordingControlSettings().activationMode.rawValue)",
			] + transforms.map { "\($0.id)=\($0.activeShortcut ?? "")" } + registered
		let joined = signature.joined(separator: "|")
		guard joined != installedSignature, audioManager != nil else { return }
		installedSignature = joined
		hotKeys.forEach { $0.unregister() }
		hotKeys = []
		activation.reset()
		guard settings.isEnabled else { return }

		register(
			settings.shortcut, owner: .commandMode, name: "Command",
			press: { [weak self] in
				self?.handleCommandPress()
			},
			release: { [weak self] in
				self?.handleCommandRelease()
			})
		for transform in transforms {
			guard let shortcut = transform.activeShortcut else { continue }
			let id = transform.id
			register(
				shortcut, owner: .transform(id), name: transform.name,
				press: { [weak self] in
					self?.runTransform(id: id)
				}, release: nil)
		}
	}

	private func register(
		_ shortcut: String, owner: WhisperaShortcutOwner, name: String, press: @escaping @MainActor () -> Void,
		release: (@MainActor () -> Void)?
	) {
		if let conflict = WhisperaShortcutRegistry.conflict(
			for: shortcut, assigningTo: owner, onlyHigherPriority: true, defaults: settings.defaults)
		{
			logger.error("Command Mode: \(name) shortcut is the same as \(conflict); not registered")
			return
		}
		guard let combo = ShortcutCombo(shortcut),
			let spec = CarbonHotKeyMapping.spec(keyCode: combo.keyCode, modifiers: combo.modifiers)
		else {
			logger.error("Command Mode: shortcut for \(name) cannot be registered")
			return
		}
		let hotKey = CarbonHotKey()
		hotKey.action = { MainActor.assumeIsolated { press() } }
		if let release {
			hotKey.releaseAction = { MainActor.assumeIsolated { release() } }
		}
		if hotKey.register(spec) {
			hotKeys.append(hotKey)
			logger.info("Command Mode: \(name) shortcut registered")
		} else {
			logger.error("Command Mode: \(name) shortcut is taken by another app")
		}
	}

	private func handleCommandPress() {
		guard let audioManager, !ShortcutRecorderGate.shared.isRecording else { return }
		let recording = RecordingControlSettings()
		activation.mode = recording.activationMode
		activation.holdThreshold = recording.holdThreshold
		let action = activation.keyDown(at: Date(), isRepeat: false, isSessionActive: audioManager.isSessionActive)
		perform(action, on: audioManager)
	}

	private func handleCommandRelease() {
		guard let audioManager else { return }
		let action = activation.keyUp(at: Date(), isSessionActive: audioManager.isSessionActive)
		perform(action, on: audioManager)
	}

	private func perform(_ action: ActivationAction, on audioManager: AudioManager) {
		switch action {
		case .start:
			startCommand(on: audioManager)
		case .stop:
			audioManager.requestStop()
		case .none:
			break
		}
	}

	/// The selection is read while the microphone starts, so a quick push-to-talk release
	/// is never lost behind the Command-C fallback.
	func startCommand(on audioManager: AudioManager) {
		guard settings.isEnabled, !audioManager.isSessionActive else { return }
		guard isServerConfigured() else {
			presentNoServerAlert()
			return
		}
		guard !SecureDictation.isSecureInputActive else {
			logger.info("Command Mode: Secure Input is on; not starting a command")
			audioManager.postNotice(Self.secureInputNotice, notifyWhenHidden: true)
			return
		}
		if isRunning { cancel() }
		arm(
			context: FrontmostAppContext.capture(),
			selection: Task { @MainActor in await SelectionCapture.capture() })
		logger.info("Command Mode: listening for an instruction")
		audioManager.startRecordingSession(forceTextMode: true)
	}

	/// The next finished dictation is this command's instruction.
	func arm(context: DictationAppContext, selection: Task<CapturedSelection, Never>) {
		armed = ArmedCommand(context: context, selection: selection)
		phase = .listening
	}

	static let secureInputNotice = String(
		localized: "Command cancelled: Secure Input is on, so nothing was typed or sent to the LLM.")

	/// Called for a dictation that finished while Secure Input is on, which never reaches the
	/// dictation processor. True when it was a Command recording: the spoken instruction must
	/// not be pasted into the secure field, so the command is dropped with a notice instead.
	func abandonArmedCommandUnderSecureInput() -> Bool {
		guard let armed else { return false }
		armed.selection.cancel()
		self.armed = nil
		if phase == .listening { phase = .idle }
		logger.info("Command Mode: Secure Input came on during the command; cancelled without pasting")
		audioManager?.postNotice(Self.secureInputNotice, notifyWhenHidden: true)
		return true
	}

	// MARK: - Dictation hook

	/// Called by the dictation processor for every text-mode dictation. True when the
	/// dictation was a command and was handled here, so nothing else may be pasted.
	func handleDictation(_ text: String, context: DictationAppContext?) async -> Bool {
		if let armed {
			self.armed = nil
			let selection = await armed.selection.value
			await runVoiceCommand(instruction: text, selection: selection, context: armed.context)
			return true
		}
		guard settings.isEnabled, let instruction = HeyWhisperaPrefix.instruction(in: text) else {
			return false
		}
		logger.info("Command Mode: dictation addressed to Whispera, running it as a command")
		guard !instruction.isEmpty else { return true }
		guard isServerConfigured() else {
			presentNoServerAlert()
			return true
		}
		let selection = await SelectionCapture.capture()
		await runVoiceCommand(instruction: instruction, selection: selection, context: context)
		return true
	}

	/// What the last ordinary dictation pasted, for a transform run with nothing selected.
	func noteDictation(_ text: String?, at date: Date = Date()) {
		guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
		lastDictation = RecentDictation(text: text, date: date)
	}

	private func runVoiceCommand(
		instruction: String, selection: CapturedSelection, context: DictationAppContext?
	) async {
		defer { if phase == .listening { phase = .idle } }
		let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			logger.info("Command Mode: empty instruction, nothing to do")
			return
		}
		let prompt = CommandPromptBuilder.voiceCommand(
			instruction: trimmed, selection: selection.hasSelection ? selection.text : nil,
			appName: context?.appName)
		guard let output = await execute(prompt, label: String(localized: "Thinking")) else { return }
		let action = CommandOutputPlanner.action(
			hasSelection: selection.hasSelection, hasEditableFocus: selection.isEditable)
		deliver(output, action: action)
	}

	// MARK: - Transforms

	func runTransform(id: String) {
		guard settings.isEnabled, !isRunning,
			let transform = transformStore.all(settings: settings).first(where: { $0.id == id })
		else { return }
		guard isServerConfigured() else {
			presentNoServerAlert()
			return
		}
		let context = FrontmostAppContext.capture()
		Task { @MainActor in
			let selection = await SelectionCapture.capture()
			guard
				let input = TransformInput.resolve(
					selection: selection.hasSelection ? selection.text : nil, lastDictation: lastDictation)
			else {
				report(CommandModeError.nothingToTransform)
				return
			}
			let prompt = CommandPromptBuilder.transform(transform, text: input.text, appName: context.appName)
			guard let output = await execute(prompt, label: transform.name) else { return }
			let action = CommandOutputPlanner.action(
				hasSelection: input.replacesSelection, hasEditableFocus: selection.isEditable)
			deliver(output, action: action)
		}
	}

	// MARK: - Running

	/// Nil when cancelled or failed; failures are reported here.
	private func execute(_ prompt: CommandPrompt, label: String) async -> String? {
		currentTask?.cancel()
		phase = .running(label)
		setEscapeMonitor(active: true)
		let engine = self.engine
		let task = Task<String?, Never> { @MainActor [weak self] in
			do {
				return try await engine.run(prompt)
			} catch is CancellationError {
				return nil
			} catch {
				if !Task.isCancelled { self?.report(error) }
				return nil
			}
		}
		currentTask = task
		let output = await task.value
		if currentTask == task {
			currentTask = nil
			phase = .idle
			setEscapeMonitor(active: false)
		}
		guard !task.isCancelled else {
			logger.info("Command Mode: \(label) cancelled")
			return nil
		}
		return output
	}

	func cancel() {
		guard let task = currentTask else { return }
		task.cancel()
		currentTask = nil
		phase = .idle
		setEscapeMonitor(active: false)
	}

	private func setEscapeMonitor(active: Bool) {
		if active, escapeMonitor == nil {
			escapeMonitor = CancelShortcutMonitor(binding: { .escape }) { [weak self] in
				self?.logger.info("Command Mode: Esc pressed")
				self?.cancel()
			}
		}
		escapeMonitor?.setActive(active)
	}

	private func deliver(_ output: String, action: CommandOutputAction) {
		switch action {
		case .replaceSelection, .insertAtCursor:
			logger.info("Command Mode: inserting result (\(action == .replaceSelection ? "replace" : "cursor"))")
			TextInserter.shared.insert(output, context: .commandOutput)
		case .copyToClipboard:
			ClipboardWriter.write(output, to: .general, transient: false)
			logger.info("Command Mode: no editable field, result left on the clipboard")
			audioManager?.postNotice(
				String(
					localized:
						"Command result copied to the clipboard. Click where it should go and press ⌘V."),
				notifyWhenHidden: true)
		}
	}

	private func report(_ error: Error) {
		if let error = error as? CommandModeError, error == .noServerConfigured {
			presentNoServerAlert()
			return
		}
		let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
		logger.error("Command Mode failed: \(reason)")
		audioManager?.postNotice(String(localized: "Command failed: \(reason)"), notifyWhenHidden: true)
	}

	/// The alert lives in the Command Mode settings section, which this opens.
	private func presentNoServerAlert() {
		logger.error("Command Mode: no LLM server configured")
		pendingAlert = .noServer
		openSettings(.recipes)
	}
}
