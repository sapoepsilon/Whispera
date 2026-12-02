// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import Foundation

/// One finished dictation, as counts only. Kept apart from history so Insights survive
/// history retention, deletes and history being turned off; it never holds transcript text.
struct DictationStatsRecord: Codable, Equatable, Sendable {
	var date: Date
	var words: Int
	/// Recording length after Skip Silence trimmed it, else the whole recording.
	var speechSeconds: Double
	var appBundleID: String?
	var appName: String?
	/// `AppCategory` raw value; nil when the app is unknown.
	var category: String?
	/// Words Clean up removed or changed between the transcript and what was pasted.
	var fixes: Int
	var secureInput: Bool

	init(
		date: Date, words: Int, speechSeconds: Double, appBundleID: String? = nil, appName: String? = nil,
		category: String? = nil, fixes: Int = 0, secureInput: Bool = false
	) {
		self.date = date
		self.words = words
		self.speechSeconds = speechSeconds
		self.appBundleID = appBundleID
		self.appName = appName
		self.category = category
		self.fixes = fixes
		self.secureInput = secureInput
	}

	/// A dictation into a secure field keeps its counts but not which app it went to.
	/// Returns nil when there were no words to count.
	static func make(
		raw: String, delivered: String?, speechSeconds: Double, appBundleID: String?, appName: String?,
		category: AppCategory?, secureInput: Bool, date: Date
	) -> DictationStatsRecord? {
		let finalText = delivered ?? raw
		let words = DictationStatsMath.wordCount(finalText.isEmpty ? raw : finalText)
		guard words > 0 else { return nil }
		return DictationStatsRecord(
			date: date,
			words: words,
			speechSeconds: max(0, speechSeconds.isFinite ? speechSeconds : 0),
			appBundleID: secureInput ? nil : appBundleID,
			appName: secureInput ? nil : appName,
			category: secureInput ? nil : category?.rawValue,
			fixes: DictationStatsMath.fixCount(raw: raw, processed: delivered),
			secureInput: secureInput)
	}
}

// MARK: - Pure computations

struct AppUsage: Equatable, Identifiable {
	var id: String { key }
	let key: String
	let name: String
	let words: Int
	let dictations: Int
}

struct CategoryUsage: Equatable, Identifiable {
	var id: String { key }
	/// `AppCategory` raw value, or "unknown".
	let key: String
	let words: Int
}

struct HeatmapDay: Equatable, Identifiable {
	var id: Date { date }
	let date: Date
	let words: Int
	let dictations: Int
	/// After today: drawn empty so the last column still lines up by weekday.
	let isFuture: Bool
}

struct InsightsSummary: Equatable {
	var dictations = 0
	var totalWords = 0
	var wordsThisWeek = 0
	var speechSeconds: Double = 0
	var averageWPM: Double?
	var timeSavedSeconds: Double = 0
	var currentStreak = 0
	var longestStreak = 0
	var fixes = 0
	var topApps: [AppUsage] = []
	var categories: [CategoryUsage] = []

	var isEmpty: Bool { dictations == 0 }
}

enum DictationStatsMath {
	static let typingWPM: Double = 40
	static let unknownCategoryKey = "unknown"

	static func words(in text: String) -> [String] {
		var words: [String] = []
		text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .localized]) { word, _, _, _ in
			if let word { words.append(word) }
		}
		return words
	}

	static func wordCount(_ text: String) -> Int {
		words(in: text).count
	}

	/// Transcript words that did not survive into the pasted text (fillers dropped, words
	/// corrected). Case and punctuation changes alone are not fixes.
	static func fixCount(raw: String, processed: String?) -> Int {
		guard let processed, processed != raw else { return 0 }
		let before = words(in: raw).map { $0.lowercased() }
		let after = words(in: processed).map { $0.lowercased() }
		return after.difference(from: before).removals.count
	}

	/// nil until there is at least a second of speech, so one short clip does not show 900 WPM.
	static func averageWPM(words: Int, speechSeconds: Double) -> Double? {
		guard words > 0, speechSeconds >= 1 else { return nil }
		return Double(words) / (speechSeconds / 60)
	}

	/// Typing the same words at `typingWPM`, minus the time spent speaking them.
	static func timeSaved(words: Int, speechSeconds: Double, typingWPM: Double = typingWPM) -> Double {
		guard typingWPM > 0 else { return 0 }
		return max(0, Double(words) / typingWPM * 60 - speechSeconds)
	}

	static func activeDays(_ dates: [Date], calendar: Calendar) -> Set<Date> {
		Set(dates.map { calendar.startOfDay(for: $0) })
	}

	/// The current streak still counts when today has no dictation yet but yesterday did; it
	/// only breaks once a whole day passes without one.
	static func streaks(activeDays: Set<Date>, today: Date, calendar: Calendar) -> (current: Int, longest: Int) {
		guard !activeDays.isEmpty else { return (0, 0) }

		let sorted = activeDays.sorted()
		var longest = 1
		var run = 1
		for (previous, day) in zip(sorted, sorted.dropFirst()) {
			if calendar.date(byAdding: .day, value: 1, to: previous) == day {
				run += 1
			} else {
				run = 1
			}
			longest = max(longest, run)
		}

		let todayStart = calendar.startOfDay(for: today)
		var cursor: Date
		if activeDays.contains(todayStart) {
			cursor = todayStart
		} else if let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart),
			activeDays.contains(yesterday)
		{
			cursor = yesterday
		} else {
			return (0, longest)
		}
		var current = 0
		while activeDays.contains(cursor) {
			current += 1
			guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
			cursor = previous
		}
		return (current, max(longest, current))
	}

	static func startOfWeek(containing date: Date, calendar: Calendar) -> Date {
		calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
	}

	/// `weeks` columns of 7 days, oldest first, each starting on the calendar's first weekday;
	/// the last column holds today.
	static func heatmap(
		_ records: [DictationStatsRecord], weeks: Int, now: Date, calendar: Calendar
	) -> [[HeatmapDay]] {
		guard weeks > 0 else { return [] }
		var wordsByDay: [Date: (words: Int, count: Int)] = [:]
		for record in records {
			let day = calendar.startOfDay(for: record.date)
			let existing = wordsByDay[day] ?? (0, 0)
			wordsByDay[day] = (existing.words + record.words, existing.count + 1)
		}

		let today = calendar.startOfDay(for: now)
		let thisWeek = startOfWeek(containing: today, calendar: calendar)
		guard let first = calendar.date(byAdding: .weekOfYear, value: -(weeks - 1), to: thisWeek) else {
			return []
		}
		var columns: [[HeatmapDay]] = []
		var day = first
		for _ in 0..<weeks {
			var column: [HeatmapDay] = []
			for _ in 0..<7 {
				let usage = wordsByDay[day]
				column.append(
					HeatmapDay(
						date: day, words: usage?.words ?? 0, dictations: usage?.count ?? 0, isFuture: day > today))
				day = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
			}
			columns.append(column)
		}
		return columns
	}

	/// 0 for no words, then 1...4 in quarters of the busiest day.
	static func intensity(words: Int, maxWords: Int) -> Int {
		guard words > 0, maxWords > 0 else { return 0 }
		let fraction = Double(words) / Double(maxWords)
		return min(4, max(1, Int((fraction * 4).rounded(.up))))
	}

	static func summarize(
		_ records: [DictationStatsRecord], now: Date, calendar: Calendar, topAppCount: Int = 5
	) -> InsightsSummary {
		var summary = InsightsSummary()
		guard !records.isEmpty else { return summary }

		let weekStart = startOfWeek(containing: now, calendar: calendar)
		var apps: [String: (name: String, words: Int, count: Int)] = [:]
		var categories: [String: Int] = [:]
		for record in records {
			summary.dictations += 1
			summary.totalWords += record.words
			summary.speechSeconds += record.speechSeconds
			summary.fixes += record.fixes
			if record.date >= weekStart, record.date <= now {
				summary.wordsThisWeek += record.words
			}
			if let key = record.appBundleID ?? record.appName {
				let existing = apps[key] ?? (record.appName ?? key, 0, 0)
				apps[key] = (record.appName ?? existing.name, existing.words + record.words, existing.count + 1)
			}
			categories[record.category ?? unknownCategoryKey, default: 0] += record.words
		}
		summary.averageWPM = averageWPM(words: summary.totalWords, speechSeconds: summary.speechSeconds)
		summary.timeSavedSeconds = timeSaved(words: summary.totalWords, speechSeconds: summary.speechSeconds)
		let streak = streaks(
			activeDays: activeDays(records.map(\.date), calendar: calendar), today: now, calendar: calendar)
		summary.currentStreak = streak.current
		summary.longestStreak = streak.longest
		summary.topApps = apps
			.map { AppUsage(key: $0.key, name: $0.value.name, words: $0.value.words, dictations: $0.value.count) }
			.sorted { ($0.words, $1.name) > ($1.words, $0.name) }
			.prefix(topAppCount)
			.map { $0 }
		summary.categories = categories
			.map { CategoryUsage(key: $0.key, words: $0.value) }
			.sorted { ($0.words, $1.key) > ($1.words, $0.key) }
		return summary
	}
}
