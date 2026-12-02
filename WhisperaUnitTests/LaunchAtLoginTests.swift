import Foundation
import ServiceManagement
import Testing

@testable import Whispera

private final class FakeLoginItemService: LoginItemService {
	var status: SMAppService.Status = .notRegistered
	var statusAfterRegister: SMAppService.Status = .enabled
	var registerError: Error?
	private(set) var calls: [String] = []

	func register() throws {
		calls.append("register")
		if let registerError { throw registerError }
		status = statusAfterRegister
	}

	func unregister() throws {
		calls.append("unregister")
		status = .notRegistered
	}
}

@MainActor
struct LaunchAtLoginTests {
	private struct Env {
		let defaults: UserDefaults
		let suite: String
		let directory: URL
		var plist: URL { directory.appendingPathComponent("com.example.whispera-test.plist") }

		func cleanUp() {
			defaults.removePersistentDomain(forName: suite)
			try? FileManager.default.removeItem(at: directory)
		}
	}

	private func makeEnv(_ name: String) throws -> Env {
		let suite = "LaunchAtLoginTests.\(name).\(UUID().uuidString)"
		let directory = FileManager.default.temporaryDirectory
			.appendingPathComponent("LaunchAtLoginTests-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		return Env(defaults: try #require(UserDefaults(suiteName: suite)), suite: suite, directory: directory)
	}

	@Test(arguments: [
		(false, true, false, SMAppService.Status.notRegistered, LegacyLaunchAgentMigration.Action.removeLegacyAndRegister),
		(false, true, true, SMAppService.Status.enabled, LegacyLaunchAgentMigration.Action.removeLegacyAndRegister),
		(false, false, true, SMAppService.Status.notRegistered, LegacyLaunchAgentMigration.Action.register),
		(false, false, true, SMAppService.Status.enabled, LegacyLaunchAgentMigration.Action.nothing),
		(false, false, true, SMAppService.Status.requiresApproval, LegacyLaunchAgentMigration.Action.nothing),
		(false, false, false, SMAppService.Status.notRegistered, LegacyLaunchAgentMigration.Action.nothing),
		(true, true, true, SMAppService.Status.notRegistered, LegacyLaunchAgentMigration.Action.nothing),
	])
	func migrationDecision(
		migrated: Bool, legacy: Bool, enabled: Bool, status: SMAppService.Status,
		expected: LegacyLaunchAgentMigration.Action
	) {
		#expect(
			LegacyLaunchAgentMigration.action(
				alreadyMigrated: migrated, legacyPlistExists: legacy, settingEnabled: enabled, status: status)
				== expected)
	}

	@Test func legacyPlistIsRemovedAndReplacedByALoginItemOnce() throws {
		let env = try makeEnv("legacy")
		defer { env.cleanUp() }
		try Data("<plist/>".utf8).write(to: env.plist)
		let service = FakeLoginItemService()
		let manager = LaunchAtLogin(service: service, defaults: env.defaults, legacyPlistURL: env.plist)

		manager.migrateIfNeeded()

		#expect(!FileManager.default.fileExists(atPath: env.plist.path))
		#expect(service.calls == ["register"])
		#expect(env.defaults.bool(forKey: LaunchAtLogin.settingKey))
		#expect(manager.status == .enabled)

		try Data("<plist/>".utf8).write(to: env.plist)
		manager.migrateIfNeeded()
		#expect(service.calls == ["register"])
	}

	@Test func noLegacyPlistAndSettingOffDoesNothing() throws {
		let env = try makeEnv("clean")
		defer { env.cleanUp() }
		let service = FakeLoginItemService()
		let manager = LaunchAtLogin(service: service, defaults: env.defaults, legacyPlistURL: env.plist)

		manager.migrateIfNeeded()

		#expect(service.calls.isEmpty)
		#expect(env.defaults.bool(forKey: LaunchAtLogin.migrationKey))
	}

	@Test func requiresApprovalCountsAsOn() throws {
		let env = try makeEnv("approval")
		defer { env.cleanUp() }
		let service = FakeLoginItemService()
		service.statusAfterRegister = .requiresApproval
		let manager = LaunchAtLogin(service: service, defaults: env.defaults, legacyPlistURL: env.plist)

		#expect(manager.setEnabled(true) == nil)
		manager.refresh()

		#expect(manager.requiresApproval)
		#expect(manager.isOn)
		#expect(env.defaults.bool(forKey: LaunchAtLogin.settingKey))
	}

	@Test func refusedRegistrationReportsAndTurnsTheSettingOff() throws {
		let env = try makeEnv("refused")
		defer { env.cleanUp() }
		let service = FakeLoginItemService()
		service.registerError = NSError(domain: "SMAppServiceErrorDomain", code: 1)
		env.defaults.set(true, forKey: LaunchAtLogin.settingKey)
		let manager = LaunchAtLogin(service: service, defaults: env.defaults, legacyPlistURL: env.plist)

		#expect(manager.setEnabled(true) != nil)
		manager.refresh()

		#expect(env.defaults.bool(forKey: LaunchAtLogin.settingKey) == false)
	}

	@Test func settingAlreadyMatchingStatusSkipsTheSystemCall() throws {
		let env = try makeEnv("noop")
		defer { env.cleanUp() }
		let service = FakeLoginItemService()
		service.status = .enabled
		let manager = LaunchAtLogin(service: service, defaults: env.defaults, legacyPlistURL: env.plist)

		manager.setEnabled(true)
		manager.setEnabled(false)

		#expect(service.calls == ["unregister"])
	}
}
