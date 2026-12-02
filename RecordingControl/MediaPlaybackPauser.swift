import AppKit
import Foundation

/// A player Whispera can drive through AppleScript when MediaRemote is not available.
enum ScriptableMediaApp: String, CaseIterable, Sendable {
	case music = "com.apple.Music"
	case spotify = "com.spotify.client"
}

/// Who paused the media, so the same route resumes it.
enum MediaPauseRoute: Equatable, Sendable {
	case mediaRemote
	case appleScript(ScriptableMediaApp)
}

/// System media control, behind a protocol so the pause/resume bookkeeping can be tested
/// without touching whatever is playing on this Mac.
@MainActor
protocol MediaPlaybackControl: AnyObject {
	/// MediaRemote loaded and exposes the functions Whispera needs.
	var mediaRemoteAvailable: Bool { get }
	/// macOS 15.4 and later answer "not playing" to processes Apple has not entitled, so a
	/// negative answer there means nothing and the AppleScript route is tried as well.
	var mediaRemoteRestricted: Bool { get }
	/// nil when MediaRemote gave no answer in time.
	func mediaRemoteIsPlaying() async -> Bool?
	func mediaRemotePause() -> Bool
	func mediaRemotePlay() -> Bool
	/// The first running scriptable player that is playing. Never launches a player.
	func playingScriptableApp() async -> ScriptableMediaApp?
	func scriptPause(_ app: ScriptableMediaApp) async -> Bool
	func scriptPlay(_ app: ScriptableMediaApp) async -> Bool
}

enum MediaPauseDecision {
	/// Whether the AppleScript players are worth asking after MediaRemote answered `answer`.
	/// A "playing" answer is always trusted. A "not playing" answer is trusted only where
	/// MediaRemote still reports the truth to third-party apps.
	static func shouldTryAppleScript(mediaRemoteAvailable: Bool, restricted: Bool, answer: Bool?) -> Bool {
		guard mediaRemoteAvailable else { return true }
		switch answer {
		case .some(true): return false
		case .some(false): return restricted
		case .none: return true
		}
	}

	/// macOS 15.4 restricted MediaRemote's now-playing state to Apple-entitled processes.
	static func isMediaRemoteRestricted(_ version: OperatingSystemVersion) -> Bool {
		(version.majorVersion, version.minorVersion) >= (15, 4)
	}
}

/// Pauses whatever is playing when a recording starts and resumes it afterwards, only when
/// Whispera was the one that paused it.
@MainActor
final class MediaPlaybackPauser {
	static let shared = MediaPlaybackPauser()
	static let settingKey = "pauseMediaWhileRecording"

	private let control: MediaPlaybackControl
	private let defaults: UserDefaults
	private(set) var pausedRoute: MediaPauseRoute?
	/// Bumped by every pause and resume, so a detection that finishes after the recording
	/// already ended does not pause media nobody will resume.
	private var generation = 0
	private var pendingPause: Task<Void, Never>?

	init(control: MediaPlaybackControl? = nil, defaults: UserDefaults = .standard) {
		self.control = control ?? SystemMediaPlaybackControl()
		self.defaults = defaults
	}

	var isEnabled: Bool { defaults.bool(forKey: Self.settingKey) }

	func pauseIfEnabled() {
		guard isEnabled else { return }
		pendingPause?.cancel()
		pendingPause = Task { [weak self] in await self?.pause() }
	}

	func pause() async {
		guard pausedRoute == nil else { return }
		generation += 1
		let attempt = generation
		guard let route = await detectPlayingRoute(), attempt == generation else { return }

		let paused: Bool
		switch route {
		case .mediaRemote: paused = control.mediaRemotePause()
		case .appleScript(let app): paused = await control.scriptPause(app)
		}
		guard paused else {
			AppLogger.shared.audioManager.error("Could not pause media playback")
			return
		}
		if attempt == generation {
			pausedRoute = route
			AppLogger.shared.audioManager.info("Paused media playback while recording (\(String(describing: route)))")
		} else {
			// The recording ended while the pause was in flight
			await play(route)
		}
	}

	func resume() {
		generation += 1
		pendingPause?.cancel()
		pendingPause = nil
		guard let route = pausedRoute else { return }
		pausedRoute = nil
		Task { [weak self] in
			await self?.play(route)
			AppLogger.shared.audioManager.info("Resumed media playback after recording")
		}
	}

	/// Resumes and waits for the command to go out; for callers that need it done.
	func resumeNow() async {
		generation += 1
		pendingPause?.cancel()
		pendingPause = nil
		guard let route = pausedRoute else { return }
		pausedRoute = nil
		await play(route)
	}

	private func play(_ route: MediaPauseRoute) async {
		switch route {
		case .mediaRemote: _ = control.mediaRemotePlay()
		case .appleScript(let app): _ = await control.scriptPlay(app)
		}
	}

	private func detectPlayingRoute() async -> MediaPauseRoute? {
		var answer: Bool?
		if control.mediaRemoteAvailable {
			answer = await control.mediaRemoteIsPlaying()
			if answer == true { return .mediaRemote }
		}
		guard
			MediaPauseDecision.shouldTryAppleScript(
				mediaRemoteAvailable: control.mediaRemoteAvailable,
				restricted: control.mediaRemoteRestricted, answer: answer)
		else { return nil }
		return await control.playingScriptableApp().map { .appleScript($0) }
	}
}

/// MediaRemote is a private framework, so it is loaded at runtime and every missing symbol
/// turns the feature into a no-op instead of a crash.
@MainActor
final class SystemMediaPlaybackControl: MediaPlaybackControl {
	private typealias IsPlayingFunction = @convention(c) (
		DispatchQueue, @escaping @convention(block) (Bool) -> Void
	) -> Void
	private typealias SendCommandFunction = @convention(c) (UInt32, CFDictionary?) -> Bool

	private static let playCommand: UInt32 = 0
	private static let pauseCommand: UInt32 = 1
	private static let answerTimeout: TimeInterval = 0.5

	private let isPlayingFunction: IsPlayingFunction?
	private let sendCommandFunction: SendCommandFunction?
	private let scriptQueue = DispatchQueue(label: "com.whispera.media-pause.applescript")
	let mediaRemoteRestricted = MediaPauseDecision.isMediaRemoteRestricted(
		ProcessInfo.processInfo.operatingSystemVersion)

	init() {
		let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)
		isPlayingFunction = handle.flatMap { dlsym($0, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") }
			.map { unsafeBitCast($0, to: IsPlayingFunction.self) }
		sendCommandFunction = handle.flatMap { dlsym($0, "MRMediaRemoteSendCommand") }
			.map { unsafeBitCast($0, to: SendCommandFunction.self) }
		if handle == nil {
			AppLogger.shared.audioManager.info("MediaRemote is unavailable; media pausing uses AppleScript")
		}
	}

	var mediaRemoteAvailable: Bool { isPlayingFunction != nil && sendCommandFunction != nil }

	func mediaRemoteIsPlaying() async -> Bool? {
		guard let isPlayingFunction else { return nil }
		let once = OnceContinuation()
		return await withCheckedContinuation { (continuation: CheckedContinuation<Bool?, Never>) in
			once.set(continuation)
			isPlayingFunction(DispatchQueue.global(qos: .userInitiated)) { playing in
				once.resume(playing)
			}
			DispatchQueue.global().asyncAfter(deadline: .now() + Self.answerTimeout) {
				once.resume(nil)
			}
		}
	}

	func mediaRemotePause() -> Bool { sendCommandFunction?(Self.pauseCommand, nil) ?? false }
	func mediaRemotePlay() -> Bool { sendCommandFunction?(Self.playCommand, nil) ?? false }

	func playingScriptableApp() async -> ScriptableMediaApp? {
		for app in ScriptableMediaApp.allCases
		where !NSRunningApplication.runningApplications(withBundleIdentifier: app.rawValue).isEmpty {
			let state = await runScript("tell application id \"\(app.rawValue)\" to player state as string")
			if state == "playing" { return app }
		}
		return nil
	}

	func scriptPause(_ app: ScriptableMediaApp) async -> Bool {
		await runScript("tell application id \"\(app.rawValue)\" to pause") != nil
	}

	func scriptPlay(_ app: ScriptableMediaApp) async -> Bool {
		guard !NSRunningApplication.runningApplications(withBundleIdentifier: app.rawValue).isEmpty else {
			return false
		}
		return await runScript("tell application id \"\(app.rawValue)\" to play") != nil
	}

	/// Runs off the main thread: the first call can wait on the Automation permission prompt.
	private func runScript(_ source: String) async -> String? {
		await withCheckedContinuation { continuation in
			scriptQueue.async {
				var error: NSDictionary?
				let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
				if let error {
					AppLogger.shared.audioManager.error("Media AppleScript failed: \(error)")
					continuation.resume(returning: nil)
				} else {
					continuation.resume(returning: result?.stringValue ?? "")
				}
			}
		}
	}
}

/// Resumes a continuation once, whichever of the answer or the timeout comes first.
private final class OnceContinuation: @unchecked Sendable {
	private let lock = NSLock()
	private var continuation: CheckedContinuation<Bool?, Never>?

	func set(_ continuation: CheckedContinuation<Bool?, Never>) {
		lock.lock()
		self.continuation = continuation
		lock.unlock()
	}

	func resume(_ value: Bool?) {
		lock.lock()
		let pending = continuation
		continuation = nil
		lock.unlock()
		pending?.resume(returning: value)
	}
}
