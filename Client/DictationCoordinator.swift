// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import Foundation
import SwiftUI
import WhisperaOpenAI

struct DictationResult: Equatable {
	let text: String
	let history: HistoryPostProcessing?
}

enum RecipeRunOutcome: Equatable, Sendable {
	case processed(String)
	case failed(String)
}

/// Glue between transcription and the recipe engine. Given transcribed text, it
/// runs the matching recipe (if any) and returns what should be pasted. With
/// recipes switched off, or no match, the raw transcription is returned
/// unchanged. See WHI-41.
@MainActor
@Observable
final class DictationCoordinator {
	static let shared = DictationCoordinator(
		cleanupLevel: { CleanupLevel.current(in: .standard) },
		llmServerConfigured: { CleanupLevel.llmServerConfigured(in: .standard) })

	private(set) var isRunning = false
	private(set) var runningRecipeName: String?

	private let store: RecipeStore
	private let health: RecipeRunHealth
	private let run: (Recipe, String) async throws -> String
	private let isEnabled: () -> Bool
	private let defaultCommandId: () -> String
	private let styleSettings: () -> AppStyleSettings
	private let cleanupLevel: () -> CleanupLevel
	private let llmServerConfigured: () -> Bool
	private let textContext: @MainActor (DictationAppContext?) -> DictationTextContext?
	private let contextSettings: () -> ContextAwarenessSettings
	private var currentTask: Task<DictationResult?, Never>?

	init(
		store: RecipeStore = .shared,
		health: RecipeRunHealth = .shared,
		isEnabled: @escaping () -> Bool = { WhisperaSettings.recipesEnabled },
		defaultCommandId: @escaping () -> String = { WhisperaSettings.defaultCommandId },
		styleSettings: @escaping () -> AppStyleSettings = { AppStyleSettingsStore().load() },
		cleanupLevel: @escaping () -> CleanupLevel = { .light },
		llmServerConfigured: @escaping () -> Bool = { false },
		textContext: @escaping @MainActor (DictationAppContext?) -> DictationTextContext? = {
			DictationContextStore.shared.context(for: $0)
		},
		contextSettings: @escaping () -> ContextAwarenessSettings = { ContextAwarenessSettings() },
		run: @escaping (Recipe, String) async throws -> String = { recipe, input in
			try await RecipeRouter.shared.run(recipe: recipe, input: input)
		}
	) {
		self.store = store
		self.health = health
		self.isEnabled = isEnabled
		self.defaultCommandId = defaultCommandId
		self.styleSettings = styleSettings
		self.cleanupLevel = cleanupLevel
		self.llmServerConfigured = llmServerConfigured
		self.textContext = textContext
		self.contextSettings = contextSettings
		self.run = run
	}

	/// The configured default command, if it still exists in the store. Runs on
	/// every dictation that doesn't match a trigger phrase. See WHI-49.
	private func defaultCommand() -> Recipe? {
		let id = defaultCommandId()
		guard !id.isEmpty else { return nil }
		return store.recipes.first { $0.id == id }
	}

	/// The recipe this dictation should run, if any. A dictation that asked for
	/// Clean up (its shortcut, or `toggle-post-process`) runs it whatever the
	/// switch says: that request is the opt-in. Otherwise nothing runs unless
	/// the user switched recipes on; then a trigger phrase wins over the default.
	/// Cleanup level Medium runs Clean up when nothing else was picked and an LLM server is set up;
	/// level None skips Clean up as the default command, since it asks for the raw text.
	private func selectRecipe(for transcription: String, cleanUp: Bool) -> (recipe: Recipe, input: String)? {
		let builtInCleanUp = store.recipes.first(where: CleanUpRecipe.isBuiltIn)
		if cleanUp, let builtInCleanUp {
			return (builtInCleanUp, transcription)
		}
		if isEnabled() {
			if let match = RecipeMatcher.match(text: transcription, recipes: store.recipes) {
				return (match.recipe, match.remainder)
			}
			if let command = defaultCommand() {
				if cleanupLevel() == .none, CleanUpRecipe.isBuiltIn(command) {
					return nil
				}
				return (command, transcription)
			}
		}
		if cleanupLevel().runsLLMCleanUp, llmServerConfigured(), let builtInCleanUp {
			return (builtInCleanUp, transcription)
		}
		return nil
	}

	/// Chat styles drop the final period (and Very casual the capital) without an LLM. Skipped
	/// for recipes that do not take app styles, whose output format is the user's own.
	private func styledText(
		_ text: String, recipe: Recipe?, context: DictationAppContext?
	) -> String {
		guard cleanupLevel().formatsText else { return text }
		if let recipe, !AppStyleComposer.qualifies(recipe) { return text }
		let settings = styleSettings()
		guard settings.enabled else { return text }
		let category = AppCategoryResolver.category(for: context?.bundleID, settings: settings)
		return SmartFormatter.applyStyle(text, style: settings.style(for: category))
	}

	/// Returns the text to paste, or `nil` if nothing should be pasted (empty
	/// dictation, or a superseded run). A new call cancels any in-flight recipe.
	func process(_ transcription: String) async -> String? {
		await processDictation(transcription, cleanUp: false)?.text
	}

	/// The text to paste plus what history should record about the recipe run,
	/// or `nil` if nothing should be pasted.
	///
	/// A recipe that fails — unreachable server, 401/403, 5xx, timeout, empty
	/// answer — pastes the raw transcription without a word on the HUD: a
	/// warning per dictation is noise the user can do nothing about mid-sentence.
	/// The reason goes to `RecipeRunHealth`, which Settings shows until the next
	/// run succeeds.
	func processDictation(_ transcription: String, cleanUp: Bool) async -> DictationResult? {
		await processDictation(transcription, cleanUp: cleanUp, context: nil)
	}

	/// `context` is the app the dictation started in; with "Match style to app" on, a recipe
	/// that qualifies is formatted for that app's category (nil counts as "other").
	func processDictation(
		_ spoken: String, cleanUp: Bool, context: DictationAppContext?
	) async -> DictationResult? {
		currentTask?.cancel()

		// Empty/whitespace dictation: do nothing — never spend a model call.
		guard !spoken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
			return nil
		}
		let settings = contextSettings()
		let surroundings = settings.isEnabled ? textContext(context) : nil
		let transcription = tagFiles(in: spoken, app: context, surroundings: surroundings, settings: settings)

		guard let selected = selectRecipe(for: transcription, cleanUp: cleanUp) else {
			return DictationResult(
				text: styledText(transcription, recipe: nil, context: context), history: nil)
		}
		let (selectedRecipe, input) = selected
		let (styledRecipe, style) = styled(selectedRecipe, context: context)
		let recipe = ContextCleanUpPrompt.apply(to: styledRecipe, context: surroundings)

		isRunning = true
		runningRecipeName = recipe.name
		defer {
			isRunning = false
			runningRecipeName = nil
		}

		let task = Task { () -> DictationResult? in
			guard let outcome = await execute(recipe, input: input) else { return nil }
			let history = HistoryPostProcessing(recipe: recipe, outcome: outcome, context: context, style: style)
			switch outcome {
			case .processed(let text):
				return DictationResult(
					text: self.styledText(text, recipe: selectedRecipe, context: context), history: history)
			case .failed:
				return DictationResult(
					text: self.styledText(transcription, recipe: nil, context: context), history: history)
			}
		}
		currentTask = task
		return await task.value
	}

	/// Runs Clean up once, outside the dictation flow (History's "Clean Up
	/// Again"), without cancelling a dictation that is still running.
	/// `context` is the app the original dictation went to, so the redo is formatted the same way.
	func cleanUpForHistory(_ transcript: String, context: DictationAppContext? = nil) async -> HistoryPostProcessing {
		let builtIn = store.recipes.first(where: CleanUpRecipe.isBuiltIn) ?? CleanUpRecipe.make()
		let (recipe, style) = styled(builtIn, context: context)
		guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
			let outcome = await execute(recipe, input: transcript)
		else { return HistoryPostProcessing(recipe: recipe, outcome: nil, context: context, style: style) }
		return HistoryPostProcessing(recipe: recipe, outcome: outcome, context: context, style: style)
	}

	/// "tag foo dot swift" → "@foo.swift" in Cursor and Windsurf (and, when switched on, VS Code
	/// and terminals), for files the window's project or the text near the cursor names.
	private func tagFiles(
		in transcription: String, app: DictationAppContext?, surroundings: DictationTextContext?,
		settings: ContextAwarenessSettings
	) -> String {
		guard let surroundings, settings.tagsFiles(in: CodingApp.kind(for: app?.bundleID)) else {
			return transcription
		}
		let tagged = FileTagger.tag(transcription, knownFiles: surroundings.knownFileNames)
		if tagged != transcription {
			AppLogger.shared.recipes.info("Tagged files in the dictation for \(app?.bundleID ?? "unknown")")
		}
		return tagged
	}

	/// The recipe with the app's style fragment, when styles are on and the recipe qualifies.
	private func styled(_ recipe: Recipe, context: DictationAppContext?) -> (Recipe, AppStyleApplication?) {
		guard let result = AppStyleComposer.apply(to: recipe, settings: styleSettings(), context: context) else {
			return (recipe, nil)
		}
		let app = context?.bundleID ?? "unknown"
		AppLogger.shared.recipes.info(
			"style category=\(result.application.category.rawValue) style=\(result.application.style.rawValue) app=\(app)")
		return (result.recipe, result.application)
	}

	/// `nil` when the run was cancelled; a failure is recorded for Settings.
	private func execute(_ recipe: Recipe, input: String) async -> RecipeRunOutcome? {
		do {
			let output = RecipeOutputText.clean(try await run(recipe, input))
			if Task.isCancelled { return nil }
			guard !output.isEmpty else {
				let reason = "The model returned an empty response."
				health.recordFailure(recipeName: recipe.name, reason: reason)
				return .failed(reason)
			}
			health.recordSuccess()
			return .processed(output)
		} catch is CancellationError {
			return nil
		} catch {
			if Task.isCancelled { return nil }
			let reason = RecipeRunHealth.condense(
				(error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
			AppLogger.shared.network.error("Recipe \"\(recipe.name)\" failed, pasted the raw transcript: \(reason)")
			health.recordFailure(recipeName: recipe.name, reason: reason)
			return .failed(reason)
		}
	}

	func cancel() {
		currentTask?.cancel()
		isRunning = false
		runningRecipeName = nil
	}
}

/// The outcome of the last recipe run, for Settings → Recipes. Only a failure
/// is kept: it is shown there once ("used the raw transcript") and cleared by
/// the next run that succeeds. Persisted so a failure from a dictation is still
/// there when the user gets round to opening Settings after a relaunch.
@MainActor
@Observable
final class RecipeRunHealth {
	static let shared = RecipeRunHealth()

	struct Failure: Equatable {
		let recipeName: String
		let reason: String
		let date: Date
	}

	private(set) var lastFailure: Failure?

	@ObservationIgnored private let defaults: UserDefaults

	private enum Key {
		static let recipeName = "whisperaRecipeLastFailureRecipe"
		static let reason = "whisperaRecipeLastFailureReason"
		static let date = "whisperaRecipeLastFailureDate"
	}

	/// Long server bodies (an HTML 503 page) would swamp a settings row.
	static let maxReasonLength = 200

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		if let reason = defaults.string(forKey: Key.reason) {
			lastFailure = Failure(
				recipeName: defaults.string(forKey: Key.recipeName) ?? "",
				reason: reason,
				date: defaults.object(forKey: Key.date) as? Date ?? Date())
		}
	}

	func recordFailure(recipeName: String, reason: String, at date: Date = Date()) {
		let failure = Failure(recipeName: recipeName, reason: Self.condense(reason), date: date)
		lastFailure = failure
		defaults.set(failure.recipeName, forKey: Key.recipeName)
		defaults.set(failure.reason, forKey: Key.reason)
		defaults.set(failure.date, forKey: Key.date)
	}

	func recordSuccess() {
		guard lastFailure != nil else { return }
		clear()
	}

	func clear() {
		lastFailure = nil
		defaults.removeObject(forKey: Key.recipeName)
		defaults.removeObject(forKey: Key.reason)
		defaults.removeObject(forKey: Key.date)
	}

	/// One line, capped and redacted: the row is a pointer to the problem, not
	/// a log viewer, and an unreachable-server reason quotes the base URL, which
	/// may carry a key in its query.
	static func condense(_ reason: String) -> String {
		let oneLine = OpenAIRedactor.redactSecrets(reason).split(whereSeparator: \.isNewline)
			.map { $0.trimmingCharacters(in: .whitespaces) }
			.filter { !$0.isEmpty }
			.joined(separator: " ")
		guard oneLine.count > maxReasonLength else { return oneLine }
		return String(oneLine.prefix(maxReasonLength - 1)) + "…"
	}
}
