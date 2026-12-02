import AppKit
import Foundation
import ServiceManagement
import SwiftUI

/// The parts of `SMAppService` launch at login needs, so tests can stand in for the system.
protocol LoginItemService {
	var status: SMAppService.Status { get }
	func register() throws
	func unregister() throws
}

extension SMAppService: LoginItemService {}

/// What to do the first time this build launches with the old hand-written launch agent around.
enum LegacyLaunchAgentMigration {
	enum Action: Equatable {
		case nothing
		/// Delete the old plist and register the app as a login item.
		case removeLegacyAndRegister
		/// The setting was on but nothing ever registered it (onboarding only stored the flag).
		case register
	}

	static func action(
		alreadyMigrated: Bool, legacyPlistExists: Bool, settingEnabled: Bool, status: SMAppService.Status
	) -> Action {
		guard !alreadyMigrated else { return .nothing }
		// The plist only exists when the user turned the setting on, so it carries their choice
		if legacyPlistExists { return .removeLegacyAndRegister }
		if settingEnabled, status == .notRegistered || status == .notFound { return .register }
		return .nothing
	}
}

/// Launch at login through `SMAppService.mainApp`, which shows Whispera by name in
/// System Settings > General > Login Items and lets macOS ask the user to approve it.
@MainActor
@Observable
final class LaunchAtLogin {
	static let shared = LaunchAtLogin()
	static let settingKey = "launchAtStartup"
	static let migrationKey = "launchAtLoginUsesLoginItems"

	private(set) var status: SMAppService.Status
	@ObservationIgnored private let service: LoginItemService
	@ObservationIgnored private let defaults: UserDefaults
	@ObservationIgnored private let legacyPlistURL: URL?
	@ObservationIgnored private let fileManager: FileManager

	init(
		service: LoginItemService = SMAppService.mainApp,
		defaults: UserDefaults = .standard,
		legacyPlistURL: URL? = LaunchAtLogin.defaultLegacyPlistURL(),
		fileManager: FileManager = .default
	) {
		self.service = service
		self.defaults = defaults
		self.legacyPlistURL = legacyPlistURL
		self.fileManager = fileManager
		self.status = service.status
	}

	nonisolated static func defaultLegacyPlistURL() -> URL? {
		guard let bundleIdentifier = Bundle.main.bundleIdentifier else { return nil }
		return FileManager.default.homeDirectoryForCurrentUser
			.appendingPathComponent("Library/LaunchAgents")
			.appendingPathComponent("\(bundleIdentifier).plist")
	}

	/// On, or waiting for the user to allow it in Login Items.
	var isOn: Bool { status == .enabled || status == .requiresApproval }
	var requiresApproval: Bool { status == .requiresApproval }

	/// Re-reads the status, which the user can change in System Settings at any time, and
	/// keeps the stored setting in step with it.
	func refresh() {
		status = service.status
		if defaults.bool(forKey: Self.settingKey) != isOn {
			defaults.set(isOn, forKey: Self.settingKey)
		}
	}

	/// Returns a message for the user when macOS refused the change.
	@discardableResult
	func setEnabled(_ enabled: Bool) -> String? {
		status = service.status
		guard enabled != isOn else { return nil }
		do {
			if enabled {
				try service.register()
			} else {
				try service.unregister()
			}
			AppLogger.shared.general.info("Launch at login \(enabled ? "enabled" : "disabled")")
		} catch {
			AppLogger.shared.general.error("Failed to change launch at login: \(error.localizedDescription)")
			status = service.status
			return String(localized: "Whispera couldn't change Launch at Login: \(error.localizedDescription)")
		}
		status = service.status
		return nil
	}

	/// Moves installs that used the hand-written LaunchAgents plist over to a login item, once.
	/// The plist is deleted but not unloaded: when this launch came from it, unloading the job
	/// would terminate Whispera, and a deleted plist is simply not loaded at the next login.
	func migrateIfNeeded() {
		let legacyExists = legacyPlistURL.map { fileManager.fileExists(atPath: $0.path) } ?? false
		let action = LegacyLaunchAgentMigration.action(
			alreadyMigrated: defaults.bool(forKey: Self.migrationKey), legacyPlistExists: legacyExists,
			settingEnabled: defaults.bool(forKey: Self.settingKey), status: service.status)
		defaults.set(true, forKey: Self.migrationKey)
		switch action {
		case .nothing:
			status = service.status
			return
		case .removeLegacyAndRegister:
			if let legacyPlistURL {
				do {
					try fileManager.removeItem(at: legacyPlistURL)
					AppLogger.shared.general.info("Removed the legacy launch agent plist")
				} catch {
					AppLogger.shared.general.error("Could not remove the legacy launch agent plist: \(error)")
				}
			}
			defaults.set(true, forKey: Self.settingKey)
		case .register:
			break
		}
		setEnabled(true)
		refresh()
	}

	func openLoginItemsSettings() {
		SMAppService.openSystemSettingsLoginItems()
	}
}

/// Shown under the Launch at Login toggle while macOS waits for the user to allow it.
struct LaunchAtLoginApprovalRow: View {
	let launchAtLogin: LaunchAtLogin

	var body: some View {
		Group {
			if launchAtLogin.requiresApproval {
				HStack(alignment: .top, spacing: 6) {
					Image(systemName: "exclamationmark.triangle.fill")
						.foregroundColor(.orange)
					Text("Whispera opens at login once you allow it in System Settings > General > Login Items.")
						.font(.caption)
						.fixedSize(horizontal: false, vertical: true)
					Spacer()
					Button("Open Login Items Settings") {
						launchAtLogin.openLoginItemsSettings()
					}
					.controlSize(.small)
				}
			}
		}
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
			launchAtLogin.refresh()
		}
	}
}
