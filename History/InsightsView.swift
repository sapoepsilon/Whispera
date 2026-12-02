// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import Charts
import SwiftUI

struct InsightsView: View {
	static let heatmapWeeks = 20

	@State private var store = DictationStatsStore.shared
	@State private var confirmingReset = false

	var body: some View {
		let calendar = Calendar.current
		let now = Date()
		let summary = DictationStatsMath.summarize(store.records, now: now, calendar: calendar)

		Form {
			if summary.isEmpty {
				Section {
					ContentUnavailableView {
						Label("No dictations yet", systemImage: "chart.bar.xaxis")
					} description: {
						Text("Dictate anywhere and your words, speed and streaks show up here.")
					}
					.frame(maxWidth: .infinity)
					.padding(.vertical, 24)
				}
			} else {
				Section("Overview") {
					overview(summary)
				}
				Section("Activity") {
					InsightsHeatmap(
						columns: DictationStatsMath.heatmap(
							store.records, weeks: Self.heatmapWeeks, now: now, calendar: calendar))
				}
				if !summary.topApps.isEmpty {
					Section("Top Apps") {
						topApps(summary.topApps)
					}
				}
				Section("By Category") {
					categories(summary.categories)
				}
			}

			Section {
				HStack {
					Text(
						"Time saved compares speaking with typing at 40 words per minute. Insights stay on this Mac, separate from history."
					)
					.font(.caption)
					.foregroundStyle(.secondary)
					Spacer()
					Button("Reset Insights…", role: .destructive) { confirmingReset = true }
						.disabled(summary.isEmpty)
						.accessibilityIdentifier("insightsResetButton")
				}
			}
		}
		.formStyle(.grouped)
		.alert("Reset Insights?", isPresented: $confirmingReset) {
			Button("Reset", role: .destructive) { store.reset() }
			Button("Cancel", role: .cancel) {}
		} message: {
			Text("This permanently deletes your Insights. Transcription history is not affected.")
		}
	}

	private func overview(_ summary: InsightsSummary) -> some View {
		LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
			StatTile(value: summary.totalWords.formatted(), caption: "Total words", systemImage: "text.word.spacing")
			StatTile(value: summary.wordsThisWeek.formatted(), caption: "This week", systemImage: "calendar")
			StatTile(
				value: summary.averageWPM.map { Int($0.rounded()).formatted() } ?? "–", caption: "Words per minute",
				systemImage: "speedometer")
			StatTile(
				value: Self.duration(summary.timeSavedSeconds), caption: "Time saved", systemImage: "hourglass")
			StatTile(value: summary.currentStreak.formatted(), caption: "Day streak", systemImage: "flame")
			StatTile(value: summary.longestStreak.formatted(), caption: "Best streak", systemImage: "trophy")
			StatTile(value: summary.dictations.formatted(), caption: "Dictations", systemImage: "mic")
			StatTile(value: summary.fixes.formatted(), caption: "Fixes", systemImage: "wand.and.stars")
		}
		.padding(.vertical, 4)
	}

	private func topApps(_ apps: [AppUsage]) -> some View {
		Chart(apps) { app in
			BarMark(x: .value("Words", app.words), y: .value("App", app.name))
				.foregroundStyle(Color.accentColor.gradient)
				.annotation(position: .trailing) {
					Text(app.words.formatted()).font(.caption).foregroundStyle(.secondary)
				}
		}
		.chartXAxis(.hidden)
		.frame(height: CGFloat(apps.count) * 28 + 8)
		.padding(.vertical, 4)
	}

	private func categories(_ usage: [CategoryUsage]) -> some View {
		Chart(usage) { item in
			BarMark(x: .value("Words", item.words), y: .value("Category", Self.categoryName(item.key)))
				.foregroundStyle(by: .value("Category", Self.categoryName(item.key)))
				.annotation(position: .trailing) {
					Text(item.words.formatted()).font(.caption).foregroundStyle(.secondary)
				}
		}
		.chartLegend(.hidden)
		.chartXAxis(.hidden)
		.frame(height: CGFloat(usage.count) * 28 + 8)
		.padding(.vertical, 4)
	}

	static func categoryName(_ key: String) -> String {
		AppCategory(rawValue: key)?.displayName ?? String(localized: "Unknown app")
	}

	static func duration(_ seconds: Double) -> String {
		let formatter = DateComponentsFormatter()
		formatter.unitsStyle = .abbreviated
		formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
		formatter.maximumUnitCount = 2
		return formatter.string(from: seconds.rounded()) ?? "0"
	}
}

private struct StatTile: View {
	let value: String
	let caption: LocalizedStringKey
	let systemImage: String

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			Image(systemName: systemImage)
				.foregroundStyle(.tint)
				.accessibilityHidden(true)
			Text(verbatim: value)
				.font(.title2.weight(.semibold))
				.monospacedDigit()
				.lineLimit(1)
				.minimumScaleFactor(0.7)
			Text(caption)
				.font(.caption)
				.foregroundStyle(.secondary)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(10)
		.background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
		.accessibilityElement(children: .combine)
	}
}

/// A GitHub-style grid: one column per week, oldest on the left, rows by weekday.
private struct InsightsHeatmap: View {
	let columns: [[HeatmapDay]]
	private let cell: CGFloat = 11
	private let gap: CGFloat = 3

	var body: some View {
		let maxWords = columns.joined().map(\.words).max() ?? 0
		VStack(alignment: .leading, spacing: 6) {
			HStack(alignment: .top, spacing: gap) {
				ForEach(columns.indices, id: \.self) { index in
					VStack(spacing: gap) {
						ForEach(columns[index]) { day in
							RoundedRectangle(cornerRadius: 2)
								.fill(color(for: day, maxWords: maxWords))
								.frame(width: cell, height: cell)
								.help(tooltip(for: day))
						}
					}
				}
			}
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(Text("Last 20 weeks"))
			HStack(spacing: 4) {
				Text("Last 20 weeks")
				Spacer()
				Text("Less")
				ForEach(0..<5) { level in
					RoundedRectangle(cornerRadius: 2)
						.fill(Self.fill(level: level))
						.frame(width: cell, height: cell)
				}
				Text("More")
			}
			.font(.caption)
			.foregroundStyle(.secondary)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(.vertical, 4)
	}

	private func color(for day: HeatmapDay, maxWords: Int) -> Color {
		day.isFuture ? .clear : Self.fill(level: DictationStatsMath.intensity(words: day.words, maxWords: maxWords))
	}

	static func fill(level: Int) -> Color {
		level == 0 ? Color.secondary.opacity(0.15) : Color.accentColor.opacity(0.1 + 0.225 * Double(level))
	}

	private func tooltip(for day: HeatmapDay) -> String {
		let date = day.date.formatted(date: .abbreviated, time: .omitted)
		return "\(date) · " + String(localized: "Words: \(day.words)")
	}
}
