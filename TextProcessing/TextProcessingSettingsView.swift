import SwiftUI

struct TextProcessingSettingsSection: View {
	@AppStorage(TextProcessingSettings.Keys.fillerWordRemovalEnabled) private var fillerWordRemovalEnabled = true
	@AppStorage(TextProcessingSettings.Keys.biasDecodingWithCustomWords) private var biasDecoding =
		TextProcessingSettings.biasDecodingDefault
	@AppStorage(TextProcessingSettings.Keys.wordCorrectionThreshold) private var wordCorrectionThreshold =
		TextProcessingConfiguration.defaultWordCorrectionThreshold
	@AppStorage(TextProcessingSettings.Keys.chineseScriptConversion) private var chineseScriptRaw =
		ChineseScriptPreference.defaultValue.rawValue

	@State private var customFillerWordsText = TextProcessingSettings.customFillerWords().joined(
		separator: ", ")

	var body: some View {
		SettingsSection("Recognition & Cleanup") {
			SettingRow(
				"Bias Recognition",
				description: "Pass custom words to Whisper as a prompt so it prefers those spellings"
			) {
				Toggle("Bias Recognition", isOn: $biasDecoding)
					.labelsHidden()
			}

			SettingRow(
				"Correction Tolerance",
				description: "Higher also fixes looser mishearings; lower only fixes near-exact ones"
			) {
				HStack(spacing: 6) {
					Slider(
						value: $wordCorrectionThreshold,
						in: TextProcessingSettings.wordCorrectionThresholdRange
					)
					.frame(width: 120)
					Text(String(format: "%.2f", wordCorrectionThreshold))
						.font(.caption.monospacedDigit())
						.foregroundColor(.secondary)
				}
			}

			SettingRow(
				"Remove Filler Words",
				description: "Drop um, uh, hmm and repeated stutters, and squeeze extra spaces, in dictation and file transcripts. Dictation also joins line breaks into spaces; file transcripts keep them."
			) {
				Toggle("Remove Filler Words", isOn: $fillerWordRemovalEnabled)
					.labelsHidden()
					.accessibilityIdentifier("fillerWordRemovalToggle")
			}

			if fillerWordRemovalEnabled {
				SettingRow(
					"Extra Filler Words",
					description: "Comma-separated words to remove in every language"
				) {
					TextField("like, you know", text: $customFillerWordsText)
						.textFieldStyle(.roundedBorder)
						.frame(width: 180)
						.onChange(of: customFillerWordsText) { _, newValue in
							TextProcessingSettings.setCustomFillerWords(
								TextProcessingSettings.parseList(newValue))
						}
				}
			}

			SettingRow(
				"Chinese Output",
				description:
					"Convert Chinese transcripts to Simplified or Traditional characters. Match My Languages uses the Chinese variant in your macOS language list"
			) {
				Picker("Chinese Output", selection: $chineseScriptRaw) {
					ForEach(ChineseScriptPreference.allCases) { preference in
						Text(preference.displayName).tag(preference.rawValue)
					}
				}
				.labelsHidden()
				.frame(width: 150, alignment: .trailing)
			}
		}
	}
}

/// The Custom Words list shown in Settings. It follows the stored list instead of caching it,
/// because links, the CLI, Raycast and the App Intent add words while Settings stays open.
@MainActor
@Observable
final class CustomWordsModel {
	private(set) var words: [String]
	@ObservationIgnored private let defaults: UserDefaults
	@ObservationIgnored private var observer: DefaultsKeyObserver?

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		words = TextProcessingSettings.customWords(from: defaults)
		observer = DefaultsKeyObserver(defaults: defaults, keys: [TextProcessingSettings.Keys.customWords]) {
			[weak self] in
			self?.reload()
		}
	}

	func add(_ input: String) {
		TextProcessingSettings.addCustomWords(TextProcessingSettings.parseList(input), in: defaults)
		reload()
	}

	func remove(_ word: String) {
		TextProcessingSettings.removeCustomWord(word, in: defaults)
		reload()
	}

	func reload() {
		let stored = TextProcessingSettings.customWords(from: defaults)
		if stored != words { words = stored }
	}
}
