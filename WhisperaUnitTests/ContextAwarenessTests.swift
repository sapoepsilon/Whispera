// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import Foundation
import Testing
import WhisperaRecipes

@testable import Whispera

private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
	let suite = "ContextAwarenessTests.\(name).\(UUID().uuidString)"
	let defaults = UserDefaults(suiteName: suite)!
	defaults.removePersistentDomain(forName: suite)
	return defaults
}

struct ContextCapturePolicyTests {
	@Test func passwordManagersBankingAndWhisperaAreNeverRead() {
		#expect(!ContextCapturePolicy.mayCapture(bundleID: "com.1password.1password", ownBundleID: "com.macwhisper.app"))
		#expect(!ContextCapturePolicy.mayCapture(bundleID: "com.bitwarden.desktop", ownBundleID: "com.macwhisper.app"))
		#expect(!ContextCapturePolicy.mayCapture(bundleID: "com.apple.Passwords", ownBundleID: "com.macwhisper.app"))
		#expect(!ContextCapturePolicy.mayCapture(bundleID: "com.example.MyBankApp", ownBundleID: "com.macwhisper.app"))
		#expect(!ContextCapturePolicy.mayCapture(bundleID: "com.macwhisper.app", ownBundleID: "com.macwhisper.app"))
		#expect(!ContextCapturePolicy.mayCapture(bundleID: "com.macwhisper.app.linkhelper", ownBundleID: "com.macwhisper.app"))
		#expect(!ContextCapturePolicy.mayCapture(bundleID: nil, ownBundleID: "com.macwhisper.app"))
		#expect(!ContextCapturePolicy.mayCapture(bundleID: "  ", ownBundleID: "com.macwhisper.app"))
	}

	@Test func ordinaryAppsAreRead() {
		#expect(ContextCapturePolicy.mayCapture(bundleID: "com.apple.TextEdit", ownBundleID: "com.macwhisper.app"))
		#expect(ContextCapturePolicy.mayCapture(bundleID: "com.todesktop.230313mzl4w4u92", ownBundleID: "com.macwhisper.app"))
		#expect(ContextCapturePolicy.mayCapture(bundleID: "com.tinyspeck.slackmacgap", ownBundleID: "com.macwhisper.app"))
	}

	@Test func secureFieldsAreDetectedByRoleOrSubrole() {
		#expect(ContextCapturePolicy.isSecureField(role: "AXTextField", subrole: "AXSecureTextField"))
		#expect(ContextCapturePolicy.isSecureField(role: "AXSecureTextField", subrole: nil))
		#expect(!ContextCapturePolicy.isSecureField(role: "AXTextField", subrole: nil))
		#expect(!ContextCapturePolicy.isSecureField(role: "AXTextArea", subrole: "AXSearchField"))
	}

	@Test func surroundingRangesAreClampedToTheField() {
		let middle = ContextCapturePolicy.surroundingRanges(
			selectionLocation: 5000, selectionLength: 10, total: 10_000, limit: 1000)
		#expect(middle.before == 4000..<5000)
		#expect(middle.after == 5010..<6010)

		let start = ContextCapturePolicy.surroundingRanges(
			selectionLocation: 20, selectionLength: 0, total: 50, limit: 1000)
		#expect(start.before == 0..<20)
		#expect(start.after == 20..<50)

		let pastEnd = ContextCapturePolicy.surroundingRanges(
			selectionLocation: 80, selectionLength: 5, total: 50, limit: 1000)
		#expect(pastEnd.before == 0..<50)
		#expect(pastEnd.after.isEmpty)
	}
}

struct ContextVocabularyTests {
	@Test func extractsIdentifiersAndNamesButNotSentenceStarters() {
		let text = """
			Hi Priya, the fetchUserProfile call in session_manager is flaky. Ask Priya about Kubernetes.
			The build uses WhisperKit and the API key. Tomorrow we ship.
			"""
		let words = ContextVocabulary.candidates(in: text)
		#expect(words.contains("fetchUserProfile"))
		#expect(words.contains("session_manager"))
		#expect(words.contains("WhisperKit"))
		#expect(words.contains("Priya"))
		#expect(words.contains("Kubernetes"))
		#expect(words.contains("API"))
		#expect(!words.contains("The"))
		#expect(!words.contains("Tomorrow"))
		#expect(!words.contains("Ask"))
		#expect(!words.contains("build"))
	}

	@Test func identifiersRankAheadAndTheListIsCapped() {
		let letters = Array("abcdefghijklmnopqrstuvwxyz")
		let names = (0..<40).map { "Name\(letters[$0 / 26])\(letters[$0 % 26])" }
		let text = "see " + names.joined(separator: " and ") + " plus myVariable myVariable"
		let words = ContextVocabulary.candidates(in: text, limit: 30)
		#expect(words.count == 30)
		#expect(words.first == "myVariable")
		#expect(ContextVocabulary.candidates(in: text, limit: 0).isEmpty)
	}

	@Test func identifierShapes() {
		#expect(ContextVocabulary.isIdentifier("camelCase"))
		#expect(ContextVocabulary.isIdentifier("PascalCase"))
		#expect(ContextVocabulary.isIdentifier("snake_case"))
		#expect(ContextVocabulary.isIdentifier("HTTP"))
		#expect(!ContextVocabulary.isIdentifier("Hello"))
		#expect(!ContextVocabulary.isIdentifier("hello"))
	}

	@Test func findsFileNames() {
		let files = ContextVocabulary.fileNames(in: "Edit AppDelegate.swift and package.json, not v1.2 or e.g. this")
		#expect(files == ["AppDelegate.swift", "package.json"])
	}
}

struct ContextDecoderPromptTests {
	@Test func fitsWordsIntoTheBudgetAndSkipsCustomDuplicates() {
		let words = ["Alpha", "Bravo", "Charlie", "Delta", "alpha"]
		let fitted = ContextDecoderPrompt.fit(words, excluding: ["bravo"], budget: 5) { _ in 2 }
		#expect(fitted == ["Alpha", "Charlie"])
	}

	@Test func zeroBudgetAddsNothing() {
		#expect(ContextDecoderPrompt.fit(["Alpha"], budget: 0) { _ in 1 }.isEmpty)
	}

	@Test func mergesContextBeforeCustomWords() {
		#expect(ContextDecoderPrompt.merged(contextWords: ["Priya", "fooBar"], customPrompt: " Whispera") == " Priya, fooBar, Whispera")
		#expect(ContextDecoderPrompt.merged(contextWords: [], customPrompt: " Whispera") == " Whispera")
		#expect(ContextDecoderPrompt.merged(contextWords: ["Priya"], customPrompt: nil) == " Priya")
		#expect(ContextDecoderPrompt.merged(contextWords: [], customPrompt: nil) == nil)
	}
}

struct FileTaggerTests {
	private let files = ["AppDelegate.swift", "Sources/DictationCoordinator.swift", "package.json", "my-component.tsx"]

	@Test func spokenDotBecomesATag() {
		#expect(FileTagger.tag("look at app delegate dot swift please", knownFiles: files) == "look @AppDelegate.swift please")
		#expect(FileTagger.tag("fix tag dictation coordinator dot swift.", knownFiles: files) == "fix @DictationCoordinator.swift.")
		#expect(FileTagger.tag("At package dot json", knownFiles: files) == "@package.json")
		#expect(FileTagger.tag("open at my component dot tsx", knownFiles: files) == "open @my-component.tsx")
	}

	@Test func writtenFileNamesBecomeTags() {
		#expect(FileTagger.tag("tag AppDelegate.swift now", knownFiles: files) == "@AppDelegate.swift now")
	}

	@Test func unknownFilesAndOrdinarySpeechAreLeftAlone() {
		#expect(FileTagger.tag("look at main dot swift", knownFiles: files) == "look at main dot swift")
		#expect(FileTagger.tag("meet at the cafe at noon", knownFiles: files) == "meet at the cafe at noon")
		#expect(FileTagger.tag("look at the app delegate dot swift", knownFiles: files) == "look at the app delegate dot swift")
		#expect(FileTagger.tag("look at app delegate dot swift", knownFiles: []) == "look at app delegate dot swift")
		#expect(FileTagger.tag("email me at bob.smith", knownFiles: files) == "email me at bob.smith")
	}

	@Test func codingAppsAreRecognized() {
		#expect(CodingApp.kind(for: "com.todesktop.230313mzl4w4u92") == .aiEditor)
		#expect(CodingApp.kind(for: "com.exafunction.windsurf") == .aiEditor)
		#expect(CodingApp.kind(for: "com.microsoft.VSCode") == .editor)
		#expect(CodingApp.kind(for: "com.mitchellh.ghostty") == .terminal)
		#expect(CodingApp.kind(for: "dev.warp.Warp-Stable") == .terminal)
		#expect(CodingApp.kind(for: "com.apple.TextEdit") == nil)
	}

	@Test func projectNamesComeFromWindowTitles() {
		#expect(FileTagger.projectNameCandidates(fromWindowTitle: "● AppDelegate.swift — whispera") == ["whispera"])
		#expect(FileTagger.projectNameCandidates(fromWindowTitle: "whispera — claude — 80×24") == ["whispera", "claude"])
		#expect(FileTagger.projectNameCandidates(fromWindowTitle: "~/Developer/whispera") == ["~/Developer/whispera"])
		#expect(FileTagger.projectNameCandidates(fromWindowTitle: nil).isEmpty)
	}
}

struct ContextAwarenessSettingsTests {
	@Test func defaultsTagOnlyInAIEditors() {
		let settings = ContextAwarenessSettings(defaults: isolatedDefaults())
		#expect(settings.isEnabled)
		#expect(settings.tagsFiles(in: .aiEditor))
		#expect(!settings.tagsFiles(in: .editor))
		#expect(!settings.tagsFiles(in: .terminal))
		#expect(!settings.tagsFiles(in: nil))
	}

	@Test func turningContextOffTurnsTaggingOff() {
		let settings = ContextAwarenessSettings(defaults: isolatedDefaults())
		settings.tagFilesInOtherCodingApps = true
		#expect(settings.tagsFiles(in: .terminal))
		settings.isEnabled = false
		#expect(!settings.tagsFiles(in: .aiEditor))
		#expect(!settings.tagsFiles(in: .terminal))
	}

	@Test func projectRootSkipsPrivacyGuardedFolders() {
		let home = URL(fileURLWithPath: "/Users/someone")
		#expect(!ProjectFileIndex.isAllowed(home.appendingPathComponent("Documents/app"), home: home))
		#expect(!ProjectFileIndex.isAllowed(home.appendingPathComponent("Desktop"), home: home))
		#expect(ProjectFileIndex.isAllowed(home.appendingPathComponent("Developer/app"), home: home))
		#expect(ProjectFileIndex.isAllowed(home.appendingPathComponent("DocumentsArchive"), home: home))
	}
}

struct ContextCleanUpPromptTests {
	private let context = DictationTextContext(
		bundleID: "com.tinyspeck.slackmacgap", appName: "Slack", windowTitle: "general",
		textBeforeCaret: "Thanks   Priya,\nthe Kubernetes rollout", textAfterCaret: "see you")

	@Test func cleanUpGetsACompactContextBlock() throws {
		let recipe = ContextCleanUpPrompt.apply(to: CleanUpRecipe.make(), context: context)
		let system = try #require(recipe.steps.last?.config.systemPrompt)
		#expect(system.contains("Text near the cursor in the app Slack (window: general):"))
		#expect(system.contains("Before the cursor: …Thanks Priya, the Kubernetes rollout"))
		#expect(system.contains("After the cursor: see you…"))
		#expect(system.contains("Do not include it in your output"))
		#expect(recipe.steps.last?.config.prompt == CleanUpRecipe.defaultPrompt)
	}

	@Test func otherRecipesAndEmptyContextAreUnchanged() {
		let other = Recipe(name: "Translate", steps: [RecipeStep(config: LLMStepConfig(prompt: "{{input}}"))])
		#expect(ContextCleanUpPrompt.apply(to: other, context: context) == other)
		#expect(ContextCleanUpPrompt.apply(to: CleanUpRecipe.make(), context: nil) == CleanUpRecipe.make())
		#expect(
			ContextCleanUpPrompt.apply(to: CleanUpRecipe.make(), context: DictationTextContext(windowTitle: "x"))
				== CleanUpRecipe.make())
	}

	@Test func keepsAnExistingSystemPrompt() throws {
		var recipe = CleanUpRecipe.make()
		recipe.steps[0].config.systemPrompt = "Be casual."
		let system = try #require(ContextCleanUpPrompt.apply(to: recipe, context: context).steps.last?.config.systemPrompt)
		#expect(system.hasPrefix("Be casual.\n\nText near the cursor"))
	}
}

@MainActor
private final class RecipeCapture {
	var recipes: [Recipe] = []
	var inputs: [String] = []
}

@MainActor
@Suite(.serialized)
struct DictationCoordinatorContextTests {
	private let cursor = DictationAppContext(bundleID: "com.todesktop.230313mzl4w4u92", appName: "Cursor", platform: .mac)

	private func coordinator(
		context: DictationTextContext?, defaults: UserDefaults, capture: RecipeCapture
	) async -> DictationCoordinator {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("recipes-\(UUID().uuidString).json")
		let store = Whispera.RecipeStore(fileURL: url)
		await store.create(CleanUpRecipe.make())
		return DictationCoordinator(
			store: store, health: RecipeRunHealth(defaults: defaults), isEnabled: { false },
			defaultCommandId: { "" }, styleSettings: { .defaults },
			textContext: { app in app?.bundleID == context?.bundleID ? context : nil },
			contextSettings: { ContextAwarenessSettings(defaults: defaults) }
		) { recipe, input in
			capture.recipes.append(recipe)
			capture.inputs.append(input)
			return input
		}
	}

	private var cursorContext: DictationTextContext {
		DictationTextContext(
			bundleID: "com.todesktop.230313mzl4w4u92", appName: "Cursor", windowTitle: "AppDelegate.swift — whispera",
			textBeforeCaret: "We call fetchUserProfile from SessionStore.swift", projectFiles: ["DictationCoordinator.swift"])
	}

	@Test func tagsFilesInCursorWithoutARecipe() async {
		let capture = RecipeCapture()
		let coordinator = await coordinator(context: cursorContext, defaults: isolatedDefaults(), capture: capture)
		let result = await coordinator.processDictation(
			"check tag session store dot swift and at dictation coordinator dot swift", cleanUp: false, context: cursor)
		#expect(result?.text == "check @SessionStore.swift and @DictationCoordinator.swift")
		#expect(capture.recipes.isEmpty)
	}

	@Test func contextOffLeavesTextAndCleanUpAlone() async throws {
		let defaults = isolatedDefaults()
		ContextAwarenessSettings(defaults: defaults).isEnabled = false
		let capture = RecipeCapture()
		let coordinator = await coordinator(context: cursorContext, defaults: defaults, capture: capture)
		let result = await coordinator.processDictation("tag session store dot swift", cleanUp: true, context: cursor)
		#expect(result?.text == "tag session store dot swift")
		#expect(capture.recipes.first?.steps.last?.config.systemPrompt == nil)
	}

	@Test func cleanUpGetsTheContextBlock() async throws {
		let capture = RecipeCapture()
		let coordinator = await coordinator(context: cursorContext, defaults: isolatedDefaults(), capture: capture)
		_ = await coordinator.processDictation("call fetch user profile", cleanUp: true, context: cursor)
		let system = try #require(capture.recipes.first?.steps.last?.config.systemPrompt)
		#expect(system.contains("fetchUserProfile"))
	}

	@Test func otherAppsAreNotTagged() async {
		let capture = RecipeCapture()
		let notes = DictationAppContext(bundleID: "com.apple.Notes", appName: "Notes", platform: .mac)
		var context = cursorContext
		context.bundleID = "com.apple.Notes"
		let coordinator = await coordinator(context: context, defaults: isolatedDefaults(), capture: capture)
		let result = await coordinator.processDictation("tag session store dot swift", cleanUp: false, context: notes)
		#expect(result?.text == "tag session store dot swift")
	}
}
