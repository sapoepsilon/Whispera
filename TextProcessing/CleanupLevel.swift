import Foundation

/// How much Whispera tidies a dictation before pasting it.
/// None pastes what the speech model heard. Light removes filler words and applies the
/// offline formatting rules (`SmartFormatter`). Medium adds the LLM Clean up recipe on
/// every dictation when an LLM server is set up, and behaves like Light without one.
enum CleanupLevel: String, CaseIterable, Identifiable, Sendable {
	case none
	case light
	case medium

	static let defaultsKey = "cleanupLevel"
	static let defaultValue = CleanupLevel.light

	var id: String { rawValue }

	var removesFillerWords: Bool { self != .none }
	var formatsText: Bool { self != .none }
	var runsLLMCleanUp: Bool { self == .medium }

	var displayName: String {
		switch self {
		// Own keys: "Light" alone is already the appearance theme in the catalog
		case .none: return String(localized: "cleanupLevel.none", defaultValue: "None")
		case .light: return String(localized: "cleanupLevel.light", defaultValue: "Light")
		case .medium: return String(localized: "cleanupLevel.medium", defaultValue: "Medium")
		}
	}

	var summary: String {
		switch self {
		case .none:
			return String(
				localized:
					"Pastes exactly what was heard, filler words included. Clean up no longer runs as the default command; its shortcut and recipes you trigger by phrase still run."
			)
		case .light:
			return String(
				localized:
					"Removes filler words and formats on this Mac: spoken punctuation, \"new line\", \"scratch that\", lists, web addresses and emails."
			)
		case .medium:
			return String(
				localized:
					"Light, then the Clean up recipe on your LLM server. Without an LLM server it works like Light."
			)
		}
	}

	/// The stored level, or what the settings from before it existed amount to.
	static func current(in defaults: UserDefaults = .standard) -> CleanupLevel {
		if let raw = defaults.string(forKey: defaultsKey), let level = CleanupLevel(rawValue: raw) {
			return level
		}
		return legacyLevel(in: defaults)
	}

	/// Keeps `fillerWordRemovalEnabled` in step, which file transcription and the CLI read.
	static func set(_ level: CleanupLevel, in defaults: UserDefaults = .standard) {
		defaults.set(level.rawValue, forKey: defaultsKey)
		defaults.set(level.removesFillerWords, forKey: TextProcessingSettings.Keys.fillerWordRemovalEnabled)
	}

	/// Filler removal switched off means the user wanted raw text; Clean up as the default
	/// command on every dictation is Medium; everyone else gets the Light default.
	static func legacyLevel(in defaults: UserDefaults) -> CleanupLevel {
		if defaults.object(forKey: TextProcessingSettings.Keys.fillerWordRemovalEnabled) as? Bool == false {
			return .none
		}
		if defaults.bool(forKey: WhisperaSettings.recipesEnabledKey),
			defaults.string(forKey: WhisperaSettings.defaultCommandIdKey) == CleanUpRecipe.id
		{
			return .medium
		}
		return defaultValue
	}

	/// Whether the LLM server Clean up runs on has a usable URL.
	static func llmServerConfigured(in defaults: UserDefaults = .standard) -> Bool {
		ServerURLNormalizer.normalize(defaults.string(forKey: ServerEntry.Capability.llm.urlKey) ?? "") != nil
	}
}

/// Stores the level once for installs that predate it, so later changes to the legacy
/// settings it was derived from no longer move it.
enum CleanupLevelMigration {
	static func migrateIfNeeded(in defaults: UserDefaults) {
		guard defaults.string(forKey: CleanupLevel.defaultsKey) == nil else { return }
		let level = CleanupLevel.legacyLevel(in: defaults)
		CleanupLevel.set(level, in: defaults)
		AppLogger.shared.general.info("Cleanup level set to \(level.rawValue) from earlier settings")
	}
}
