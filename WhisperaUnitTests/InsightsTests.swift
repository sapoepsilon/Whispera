// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import Foundation
import Testing

@testable import Whispera

private func calendar(_ zone: String, firstWeekday: Int = 1) -> Calendar {
	var calendar = Calendar(identifier: .gregorian)
	calendar.timeZone = TimeZone(identifier: zone)!
	calendar.firstWeekday = firstWeekday
	return calendar
}

private func date(_ text: String, _ zone: String = "UTC") -> Date {
	let formatter = DateFormatter()
	formatter.locale = Locale(identifier: "en_US_POSIX")
	formatter.timeZone = TimeZone(identifier: zone)
	formatter.dateFormat = "yyyy-MM-dd HH:mm"
	return formatter.date(from: text)!
}

private func record(_ when: String, _ zone: String = "UTC", words: Int = 10, seconds: Double = 5) -> DictationStatsRecord
{
	DictationStatsRecord(date: date(when, zone), words: words, speechSeconds: seconds)
}

struct InsightsWordAndFixTests {
	@Test func countsWordsIgnoringPunctuationAndSpacing() {
		#expect(DictationStatsMath.wordCount("Hello, world!  How's it going?") == 5)
		#expect(DictationStatsMath.wordCount("   ") == 0)
		#expect(DictationStatsMath.wordCount("") == 0)
	}

	@Test func fixesCountRemovedOrChangedWords() {
		#expect(DictationStatsMath.fixCount(raw: "um so I I think we should go", processed: "So I think we should go.") == 2)
		#expect(DictationStatsMath.fixCount(raw: "meet at three thirty", processed: "Meet at 3:30") == 2)
	}

	@Test func caseAndPunctuationAloneAreNotFixes() {
		#expect(DictationStatsMath.fixCount(raw: "hello world", processed: "Hello, world.") == 0)
		#expect(DictationStatsMath.fixCount(raw: "hello world", processed: nil) == 0)
	}

	@Test func recordUsesDeliveredTextAndHidesAppForSecureInput() throws {
		let normal = try #require(
			DictationStatsRecord.make(
				raw: "um hello there", delivered: "Hello there.", speechSeconds: 2, appBundleID: "com.apple.mail",
				appName: "Mail", category: .email, secureInput: false, date: .now))
		#expect(normal.words == 2)
		#expect(normal.fixes == 1)
		#expect(normal.appBundleID == "com.apple.mail")
		#expect(normal.category == "email")

		let secure = try #require(
			DictationStatsRecord.make(
				raw: "hunter two", delivered: nil, speechSeconds: 1, appBundleID: "com.example.vault",
				appName: "Vault", category: .other, secureInput: true, date: .now))
		#expect(secure.words == 2)
		#expect(secure.appBundleID == nil)
		#expect(secure.appName == nil)
		#expect(secure.category == nil)
		#expect(secure.secureInput)
	}

	@Test func emptyDictationIsNotRecorded() {
		#expect(
			DictationStatsRecord.make(
				raw: "  ", delivered: nil, speechSeconds: 1, appBundleID: nil, appName: nil, category: nil,
				secureInput: false, date: .now) == nil)
	}

	@Test func recordsNeverStoreTranscriptText() throws {
		let record = try #require(
			DictationStatsRecord.make(
				raw: "a very secret sentence", delivered: nil, speechSeconds: 1, appBundleID: nil, appName: nil,
				category: nil, secureInput: false, date: .now))
		let json = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
		#expect(!json.contains("secret"))
	}
}

struct InsightsRateTests {
	@Test func wordsPerMinuteUsesSpeechTime() {
		#expect(DictationStatsMath.averageWPM(words: 150, speechSeconds: 60) == 150)
		#expect(DictationStatsMath.averageWPM(words: 50, speechSeconds: 20) == 150)
	}

	@Test func wordsPerMinuteNeedsAtLeastASecondOfSpeech() {
		#expect(DictationStatsMath.averageWPM(words: 10, speechSeconds: 0) == nil)
		#expect(DictationStatsMath.averageWPM(words: 10, speechSeconds: 0.5) == nil)
		#expect(DictationStatsMath.averageWPM(words: 0, speechSeconds: 30) == nil)
	}

	@Test func timeSavedComparesWithTypingAtFortyWPM() {
		// 400 words: 10 min typing, 3 min speaking
		#expect(DictationStatsMath.timeSaved(words: 400, speechSeconds: 180) == 420)
		#expect(DictationStatsMath.timeSaved(words: 1, speechSeconds: 60) == 0)
	}
}

struct InsightsStreakTests {
	let utc = calendar("UTC")

	private func days(_ values: [String]) -> Set<Date> {
		DictationStatsMath.activeDays(values.map { date("\($0) 12:00") }, calendar: utc)
	}

	@Test func noDaysMeansNoStreak() {
		let streak = DictationStatsMath.streaks(activeDays: [], today: date("2026-03-10 12:00"), calendar: utc)
		#expect(streak.current == 0 && streak.longest == 0)
	}

	@Test func currentStreakEndsToday() {
		let streak = DictationStatsMath.streaks(
			activeDays: days(["2026-03-08", "2026-03-09", "2026-03-10"]), today: date("2026-03-10 18:00"),
			calendar: utc)
		#expect(streak.current == 3)
		#expect(streak.longest == 3)
	}

	@Test func streakSurvivesUntilTodayIsOver() {
		let streak = DictationStatsMath.streaks(
			activeDays: days(["2026-03-08", "2026-03-09"]), today: date("2026-03-10 08:00"), calendar: utc)
		#expect(streak.current == 2)
	}

	@Test func aMissedDayBreaksTheStreakButKeepsTheLongest() {
		let streak = DictationStatsMath.streaks(
			activeDays: days(["2026-03-01", "2026-03-02", "2026-03-03", "2026-03-04", "2026-03-07"]),
			today: date("2026-03-09 08:00"), calendar: utc)
		#expect(streak.current == 0)
		#expect(streak.longest == 4)
	}

	@Test func dayBoundariesFollowTheLocalTimeZone() {
		// 23:30 and 00:30 local in Tokyo are two days, though the same UTC day
		let tokyo = calendar("Asia/Tokyo")
		let active = DictationStatsMath.activeDays(
			[date("2026-03-09 23:30", "Asia/Tokyo"), date("2026-03-10 00:30", "Asia/Tokyo")], calendar: tokyo)
		#expect(active.count == 2)
		let streak = DictationStatsMath.streaks(
			activeDays: active, today: date("2026-03-10 09:00", "Asia/Tokyo"), calendar: tokyo)
		#expect(streak.current == 2)
		let sameUTCDay = DictationStatsMath.activeDays(
			[date("2026-03-09 23:30", "Asia/Tokyo"), date("2026-03-10 00:30", "Asia/Tokyo")], calendar: utc)
		#expect(sameUTCDay.count == 1)
	}

	@Test func streakCrossesDaylightSavingChange() {
		// US clocks jumped forward on 2026-03-08, a 23-hour day
		let newYork = calendar("America/New_York")
		let active = DictationStatsMath.activeDays(
			["2026-03-07 22:00", "2026-03-08 22:00", "2026-03-09 22:00"].map { date($0, "America/New_York") },
			calendar: newYork)
		let streak = DictationStatsMath.streaks(
			activeDays: active, today: date("2026-03-09 23:00", "America/New_York"), calendar: newYork)
		#expect(streak.current == 3)
		#expect(streak.longest == 3)
	}
}

struct InsightsHeatmapTests {
	@Test func gridHasWeekColumnsEndingInTheCurrentWeek() {
		let utc = calendar("UTC")
		let now = date("2026-12-02 10:00")  // a Wednesday
		let grid = DictationStatsMath.heatmap([], weeks: 20, now: now, calendar: utc)
		#expect(grid.count == 20)
		#expect(grid.allSatisfy { $0.count == 7 })
		let last = grid[19]
		#expect(last[0].date == date("2026-11-29 00:00"))  // Sunday starts the week
		#expect(last[3].date == date("2026-12-02 00:00"))
		#expect(!last[3].isFuture)
		#expect(last[4].isFuture)
		#expect(grid[0][0].date == date("2026-07-19 00:00"))
	}

	@Test func mondayFirstCalendarsStartColumnsOnMonday() {
		let utc = calendar("UTC", firstWeekday: 2)
		let grid = DictationStatsMath.heatmap([], weeks: 2, now: date("2026-12-02 10:00"), calendar: utc)
		#expect(grid[1][0].date == date("2026-11-30 00:00"))
		#expect(grid[0][0].date == date("2026-11-23 00:00"))
	}

	@Test func dictationsLandOnTheirLocalDay() {
		let la = calendar("America/Los_Angeles")
		// 2026-12-02 06:00 UTC is still Dec 1 in Los Angeles
		let records = [
			record("2026-12-02 06:00", words: 12), record("2026-12-01 09:00", "America/Los_Angeles", words: 3),
			record("2026-01-01 09:00", words: 99),
		]
		let grid = DictationStatsMath.heatmap(records, weeks: 1, now: date("2026-12-02 20:00"), calendar: la)
		let december1 = grid[0].first { la.isDate($0.date, equalTo: date("2026-12-01 12:00", "America/Los_Angeles"), toGranularity: .day) }
		#expect(december1?.words == 15)
		#expect(december1?.dictations == 2)
		#expect(grid.joined().map(\.words).reduce(0, +) == 15)
	}

	@Test func intensityIsQuartersOfTheBusiestDay() {
		#expect(DictationStatsMath.intensity(words: 0, maxWords: 100) == 0)
		#expect(DictationStatsMath.intensity(words: 1, maxWords: 100) == 1)
		#expect(DictationStatsMath.intensity(words: 25, maxWords: 100) == 1)
		#expect(DictationStatsMath.intensity(words: 26, maxWords: 100) == 2)
		#expect(DictationStatsMath.intensity(words: 75, maxWords: 100) == 3)
		#expect(DictationStatsMath.intensity(words: 100, maxWords: 100) == 4)
	}
}

struct InsightsSummaryTests {
	@Test func emptyRecordsGiveAnEmptySummary() {
		let summary = DictationStatsMath.summarize([], now: .now, calendar: calendar("UTC"))
		#expect(summary.isEmpty)
		#expect(summary.averageWPM == nil)
	}

	@Test func summarizesTotalsWeekAppsAndCategories() {
		let utc = calendar("UTC")
		let now = date("2026-12-02 10:00")
		var records = [
			DictationStatsRecord(
				date: date("2026-12-01 09:00"), words: 100, speechSeconds: 40, appBundleID: "com.apple.mail",
				appName: "Mail", category: "email", fixes: 2),
			DictationStatsRecord(
				date: date("2026-12-02 09:00"), words: 50, speechSeconds: 20, appBundleID: "com.apple.mail",
				appName: "Mail", category: "email", fixes: 1),
			DictationStatsRecord(
				date: date("2026-11-20 09:00"), words: 30, speechSeconds: 12, appBundleID: "com.tinyspeck.slackmacgap",
				appName: "Slack", category: "work"),
			DictationStatsRecord(date: date("2026-11-21 09:00"), words: 20, speechSeconds: 8, secureInput: true),
		]
		for index in 0..<6 {
			records.append(
				DictationStatsRecord(
					date: date("2026-10-0\(index + 1) 09:00"), words: 1, speechSeconds: 0, appBundleID: "app.\(index)",
					appName: "App \(index)"))
		}
		let summary = DictationStatsMath.summarize(records, now: now, calendar: utc)
		#expect(summary.dictations == 10)
		#expect(summary.totalWords == 206)
		#expect(summary.wordsThisWeek == 150)
		#expect(summary.fixes == 3)
		#expect(summary.currentStreak == 2)
		#expect(summary.longestStreak == 6)
		#expect(summary.averageWPM == 206 / (80.0 / 60))
		#expect(summary.topApps.count == 5)
		#expect(summary.topApps.map(\.name).prefix(3) == ["Mail", "Slack", "App 0"])
		#expect(summary.topApps[0].dictations == 2)
		#expect(summary.categories.first == CategoryUsage(key: "email", words: 150))
		#expect(summary.categories.contains(CategoryUsage(key: DictationStatsMath.unknownCategoryKey, words: 26)))
	}
}

@MainActor
struct DictationStatsStoreTests {
	private func tempURL() -> URL {
		FileManager.default.temporaryDirectory
			.appendingPathComponent("InsightsTests-\(UUID().uuidString)", isDirectory: true)
			.appendingPathComponent("dictation-stats.json")
	}

	@Test func recordsPersistAcrossLaunchesAndResetDeletesThem() {
		let url = tempURL()
		defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
		let store = DictationStatsStore(
			fileURL: url, now: { date("2026-12-01 10:00") }, styleSettings: { AppStyleSettings.defaults })
		store.recordDictation(
			raw: "hello there friend", delivered: nil, speechSeconds: 2,
			context: DictationAppContext(bundleID: "com.apple.mail", appName: "Mail", platform: .mac), style: nil,
			secureInput: false)
		#expect(store.records.count == 1)
		#expect(store.records[0].category == "email")

		let reopened = DictationStatsStore(fileURL: url)
		#expect(reopened.records == store.records)

		reopened.reset()
		#expect(reopened.records.isEmpty)
		#expect(DictationStatsStore(fileURL: url).records.isEmpty)
	}

	@Test func styleCategoryBeatsTheResolver() {
		let url = tempURL()
		defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
		let store = DictationStatsStore(fileURL: url, styleSettings: { AppStyleSettings.defaults })
		store.recordDictation(
			raw: "hey", delivered: "Hey!", speechSeconds: 1,
			context: DictationAppContext(bundleID: "com.apple.mail", appName: "Mail", platform: .mac),
			style: AppStyleApplication(category: .personal, style: .casual, fragmentAdded: true), secureInput: false)
		#expect(store.records.first?.category == "personal")
	}

	@Test func unreadableFileIsSetAsideNotOverwritten() throws {
		let url = tempURL()
		let folder = url.deletingLastPathComponent()
		defer { try? FileManager.default.removeItem(at: folder) }
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		try Data("not json".utf8).write(to: url)
		let store = DictationStatsStore(fileURL: url)
		#expect(store.records.isEmpty)
		let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path)
		#expect(kept.contains { $0.contains("unreadable") })
	}
}
