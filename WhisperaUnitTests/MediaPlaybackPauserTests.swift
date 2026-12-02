import Foundation
import Testing

@testable import Whispera

@MainActor
private final class FakeMediaControl: MediaPlaybackControl {
	var mediaRemoteAvailable = true
	var mediaRemoteRestricted = false
	var mediaRemoteAnswer: Bool? = false
	var playingApp: ScriptableMediaApp?
	var commandsSucceed = true
	var onQuery: (() -> Void)?
	private(set) var log: [String] = []

	func mediaRemoteIsPlaying() async -> Bool? {
		log.append("mr.query")
		onQuery?()
		return mediaRemoteAnswer
	}
	func mediaRemotePause() -> Bool {
		log.append("mr.pause")
		return commandsSucceed
	}
	func mediaRemotePlay() -> Bool {
		log.append("mr.play")
		return commandsSucceed
	}
	func playingScriptableApp() async -> ScriptableMediaApp? {
		log.append("script.query")
		return playingApp
	}
	func scriptPause(_ app: ScriptableMediaApp) async -> Bool {
		log.append("script.pause.\(app.rawValue)")
		return commandsSucceed
	}
	func scriptPlay(_ app: ScriptableMediaApp) async -> Bool {
		log.append("script.play.\(app.rawValue)")
		return commandsSucceed
	}
}

@MainActor
struct MediaPlaybackPauserTests {
	private func makeDefaults(_ name: String) throws -> (UserDefaults, String) {
		let suite = "MediaPlaybackPauserTests.\(name).\(UUID().uuidString)"
		return (try #require(UserDefaults(suiteName: suite)), suite)
	}

	@Test func offByDefault() throws {
		let (defaults, suite) = try makeDefaults("off")
		defer { defaults.removePersistentDomain(forName: suite) }
		let pauser = MediaPlaybackPauser(control: FakeMediaControl(), defaults: defaults)
		#expect(pauser.isEnabled == false)
	}

	@Test func pausesPlayingMediaAndResumesIt() async throws {
		let (defaults, suite) = try makeDefaults("pause")
		defer { defaults.removePersistentDomain(forName: suite) }
		let control = FakeMediaControl()
		control.mediaRemoteAnswer = true
		let pauser = MediaPlaybackPauser(control: control, defaults: defaults)

		await pauser.pause()
		#expect(pauser.pausedRoute == .mediaRemote)
		await pauser.resumeNow()

		#expect(control.log == ["mr.query", "mr.pause", "mr.play"])
		#expect(pauser.pausedRoute == nil)
	}

	@Test func doesNotResumeMediaItDidNotPause() async throws {
		let (defaults, suite) = try makeDefaults("idle")
		defer { defaults.removePersistentDomain(forName: suite) }
		let control = FakeMediaControl()
		control.mediaRemoteAnswer = false
		let pauser = MediaPlaybackPauser(control: control, defaults: defaults)

		await pauser.pause()
		await pauser.resumeNow()

		#expect(control.log == ["mr.query"])
	}

	@Test func restrictedMediaRemoteFallsBackToAppleScript() async throws {
		let (defaults, suite) = try makeDefaults("restricted")
		defer { defaults.removePersistentDomain(forName: suite) }
		let control = FakeMediaControl()
		control.mediaRemoteRestricted = true
		control.mediaRemoteAnswer = false
		control.playingApp = .spotify
		let pauser = MediaPlaybackPauser(control: control, defaults: defaults)

		await pauser.pause()
		#expect(pauser.pausedRoute == .appleScript(.spotify))
		await pauser.resumeNow()

		#expect(
			control.log == [
				"mr.query", "script.query", "script.pause.com.spotify.client", "script.play.com.spotify.client",
			])
	}

	@Test func missingMediaRemoteUsesAppleScript() async throws {
		let (defaults, suite) = try makeDefaults("missing")
		defer { defaults.removePersistentDomain(forName: suite) }
		let control = FakeMediaControl()
		control.mediaRemoteAvailable = false
		control.playingApp = .music
		let pauser = MediaPlaybackPauser(control: control, defaults: defaults)

		await pauser.pause()

		#expect(pauser.pausedRoute == .appleScript(.music))
		#expect(control.log == ["script.query", "script.pause.com.apple.Music"])
	}

	@Test func failedPauseIsNotResumedLater() async throws {
		let (defaults, suite) = try makeDefaults("failed")
		defer { defaults.removePersistentDomain(forName: suite) }
		let control = FakeMediaControl()
		control.mediaRemoteAnswer = true
		control.commandsSucceed = false
		let pauser = MediaPlaybackPauser(control: control, defaults: defaults)

		await pauser.pause()
		await pauser.resumeNow()

		#expect(pauser.pausedRoute == nil)
		#expect(control.log == ["mr.query", "mr.pause"])
	}

	@Test func recordingThatEndsDuringDetectionNeverPauses() async throws {
		let (defaults, suite) = try makeDefaults("race")
		defer { defaults.removePersistentDomain(forName: suite) }
		let control = FakeMediaControl()
		control.mediaRemoteAnswer = true
		let pauser = MediaPlaybackPauser(control: control, defaults: defaults)
		control.onQuery = { pauser.resume() }

		await pauser.pause()

		#expect(pauser.pausedRoute == nil)
		#expect(control.log == ["mr.query"])
	}

	@Test func secondPauseKeepsTheFirstRoute() async throws {
		let (defaults, suite) = try makeDefaults("twice")
		defer { defaults.removePersistentDomain(forName: suite) }
		let control = FakeMediaControl()
		control.mediaRemoteAnswer = true
		let pauser = MediaPlaybackPauser(control: control, defaults: defaults)

		await pauser.pause()
		await pauser.pause()

		#expect(control.log == ["mr.query", "mr.pause"])
	}

	@Test(arguments: [
		(true, false, Bool?.some(true), false),
		(true, false, Bool?.some(false), false),
		(true, true, Bool?.some(false), true),
		(true, true, Bool?.some(true), false),
		(true, false, Bool?.none, true),
		(false, false, Bool?.none, true),
	])
	func appleScriptFallbackDecision(available: Bool, restricted: Bool, answer: Bool?, expected: Bool) {
		#expect(
			MediaPauseDecision.shouldTryAppleScript(
				mediaRemoteAvailable: available, restricted: restricted, answer: answer) == expected)
	}

	@Test func mediaRemoteIsRestrictedFromMacOS15_4() {
		#expect(!MediaPauseDecision.isMediaRemoteRestricted(.init(majorVersion: 14, minorVersion: 7, patchVersion: 0)))
		#expect(!MediaPauseDecision.isMediaRemoteRestricted(.init(majorVersion: 15, minorVersion: 3, patchVersion: 2)))
		#expect(MediaPauseDecision.isMediaRemoteRestricted(.init(majorVersion: 15, minorVersion: 4, patchVersion: 0)))
		#expect(MediaPauseDecision.isMediaRemoteRestricted(.init(majorVersion: 26, minorVersion: 0, patchVersion: 0)))
	}
}
