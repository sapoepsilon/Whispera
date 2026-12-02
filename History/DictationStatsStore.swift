// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import Foundation

/// Insights' own record of dictations, in a JSON file next to (not inside) history, so
/// clearing history or its retention never resets the numbers. Only "Reset Insights" does.
@MainActor
@Observable
final class DictationStatsStore {
	static let shared = DictationStatsStore(fileURL: DictationStatsStore.defaultFileURL())

	private(set) var records: [DictationStatsRecord] = []

	@ObservationIgnored let fileURL: URL
	@ObservationIgnored private let now: () -> Date
	@ObservationIgnored private let styleSettings: () -> AppStyleSettings

	init(
		fileURL: URL, now: @escaping () -> Date = Date.init,
		styleSettings: @escaping () -> AppStyleSettings = { AppStyleSettingsStore().load() }
	) {
		self.fileURL = fileURL
		self.now = now
		self.styleSettings = styleSettings
		records = Self.load(from: fileURL)
	}

	static func defaultFileURL() -> URL {
		FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
			.appendingPathComponent("Whispera", isDirectory: true)
			.appendingPathComponent("Insights", isDirectory: true)
			.appendingPathComponent("dictation-stats.json")
	}

	/// Called once per finished dictation, whether or not history keeps it.
	func recordDictation(
		raw: String, delivered: String?, speechSeconds: Double, context: DictationAppContext?,
		style: AppStyleApplication?, secureInput: Bool
	) {
		let category =
			style?.category
			?? context?.bundleID.map { AppCategoryResolver.category(for: $0, settings: styleSettings()) }
		guard
			let record = DictationStatsRecord.make(
				raw: raw, delivered: delivered, speechSeconds: speechSeconds, appBundleID: context?.bundleID,
				appName: context?.appName, category: category, secureInput: secureInput, date: now())
		else { return }
		append(record)
	}

	func append(_ record: DictationStatsRecord) {
		records.append(record)
		save()
	}

	func reset() {
		records = []
		do {
			if FileManager.default.fileExists(atPath: fileURL.path) {
				try FileManager.default.removeItem(at: fileURL)
			}
			AppLogger.shared.database.info("Insights were reset")
		} catch {
			AppLogger.shared.database.error("Failed to delete the Insights file: \(error)")
		}
	}

	private func save() {
		do {
			try FileManager.default.createDirectory(
				at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
			let encoder = JSONEncoder()
			encoder.dateEncodingStrategy = .secondsSince1970
			try encoder.encode(records).write(to: fileURL, options: .atomic)
		} catch {
			AppLogger.shared.database.error("Failed to save Insights: \(error)")
		}
	}

	/// A file that will not decode is moved aside rather than overwritten, so a bad write
	/// or a newer format does not silently erase the user's numbers.
	static func load(from url: URL) -> [DictationStatsRecord] {
		guard let data = try? Data(contentsOf: url) else { return [] }
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .secondsSince1970
		do {
			return try decoder.decode([DictationStatsRecord].self, from: data)
		} catch {
			AppLogger.shared.database.error("Insights file could not be read, starting fresh: \(error)")
			let kept = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
			try? FileManager.default.moveItem(at: url, to: kept)
			return []
		}
	}
}
