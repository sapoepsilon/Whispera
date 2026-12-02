// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import Foundation
import Testing

@testable import Whispera

private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
	let suite = "CommandModeTests.\(name).\(UUID().uuidString)"
	let defaults = UserDefaults(suiteName: suite)!
	defaults.removePersistentDomain(forName: suite)
	return defaults
}

private final class MockLLMClient: CommandLLMClient, @unchecked Sendable {
	private let lock = NSLock()
	private var _calls: [(system: String, prompt: String)] = []
	let result: Result<String, Error>
	let delayNanoseconds: UInt64

	init(_ result: Result<String, Error>, delayNanoseconds: UInt64 = 0) {
		self.result = result
		self.delayNanoseconds = delayNanoseconds
	}

	var calls: [(system: String, prompt: String)] {
		lock.lock()
		defer { lock.unlock() }
		return _calls
	}

	private func record(system: String, prompt: String) {
		lock.withLock { _calls.append((system, prompt)) }
	}

	func complete(system: String, prompt: String) async throws -> String {
		record(system: system, prompt: prompt)
		if delayNanoseconds > 0 { try await Task.sleep(nanoseconds: delayNanoseconds) }
		return try result.get()
	}
}

private struct ServerDown: LocalizedError {
	var errorDescription: String? { "Could not connect to the server." }
}

struct HeyWhisperaPrefixTests {
	@Test(arguments: [
		("Hey Whispera, make this more formal", "make this more formal"),
		("hey whispera make this more formal", "make this more formal"),
		("Hey, Whispera: translate to French.", "translate to French."),
		("HEY WHISPERA... shorten it", "shorten it"),
		("  Hey Whisper a, write a haiku", "write a haiku"),
		("Hey Wispera write a haiku", "write a haiku"),
		("Hey Whispera.", ""),
	])
	func detectsPrefix(text: String, expected: String) {
		#expect(HeyWhisperaPrefix.instruction(in: text) == expected)
	}

	@Test(arguments: [
		"Hey there, make this more formal",
		"I said hey whispera earlier",
		"Hey Whisperazzi do this",
		"Whispera, make this formal",
		"",
	])
	func ignoresOtherText(text: String) {
		#expect(HeyWhisperaPrefix.instruction(in: text) == nil)
	}
}

struct CommandPromptBuilderTests {
	@Test func selectionPromptAsksForReplacementOnly() {
		let prompt = CommandPromptBuilder.voiceCommand(
			instruction: "make it formal", selection: "hey whats up", appName: "Mail")
		#expect(prompt.system.contains("Return only the replacement text"))
		#expect(prompt.system.contains("in Mail"))
		#expect(prompt.user.contains("<instruction>\nmake it formal\n</instruction>"))
		#expect(prompt.user.contains("<selected_text>\nhey whats up\n</selected_text>"))
	}

	@Test func noSelectionDraftsText() {
		let prompt = CommandPromptBuilder.voiceCommand(
			instruction: "write a thank you note", selection: nil, appName: nil)
		#expect(prompt.system.contains("Write exactly the text they asked for"))
		#expect(!prompt.user.contains("selected_text"))
		#expect(prompt.user.contains("write a thank you note"))
	}

	@Test func emptySelectionCountsAsNone() {
		let prompt = CommandPromptBuilder.voiceCommand(instruction: "draft", selection: "", appName: nil)
		#expect(!prompt.user.contains("selected_text"))
	}

	@Test func transformPromptCarriesInstructionsAndText() {
		let polish = CommandTransform.polish(shortcut: nil)
		let prompt = CommandPromptBuilder.transform(polish, text: "um so basically yeah", appName: "Slack")
		#expect(prompt.user.contains(CommandTransform.polishPrompt))
		#expect(prompt.user.contains("<text>\num so basically yeah\n</text>"))
		#expect(prompt.system.contains("Slack"))
	}
}

struct CommandOutputPlannerTests {
	@Test func selectionInEditableFieldIsReplaced() {
		#expect(CommandOutputPlanner.action(hasSelection: true, hasEditableFocus: true) == .replaceSelection)
	}

	@Test func noSelectionInEditableFieldInsertsAtCursor() {
		#expect(CommandOutputPlanner.action(hasSelection: false, hasEditableFocus: true) == .insertAtCursor)
	}

	@Test func nothingEditableGoesToClipboard() {
		#expect(CommandOutputPlanner.action(hasSelection: false, hasEditableFocus: false) == .copyToClipboard)
		#expect(CommandOutputPlanner.action(hasSelection: true, hasEditableFocus: false) == .copyToClipboard)
	}

	@Test func unknownFocusIsTreatedAsEditable() {
		#expect(CommandOutputPlanner.action(hasSelection: true, hasEditableFocus: nil) == .replaceSelection)
		#expect(CommandOutputPlanner.action(hasSelection: false, hasEditableFocus: nil) == .insertAtCursor)
	}
}

struct TransformInputTests {
	let now = Date(timeIntervalSince1970: 1_000_000)

	@Test func selectionWinsAndReplaces() {
		let input = TransformInput.resolve(
			selection: "selected", lastDictation: RecentDictation(text: "dictated", date: now), now: now)
		#expect(input == TransformInput(text: "selected", replacesSelection: true))
	}

	@Test func recentDictationIsUsedWithoutReplacing() {
		let input = TransformInput.resolve(
			selection: "  ", lastDictation: RecentDictation(text: "dictated", date: now.addingTimeInterval(-30)),
			now: now)
		#expect(input == TransformInput(text: "dictated", replacesSelection: false))
	}

	@Test func staleDictationIsIgnored() {
		let input = TransformInput.resolve(
			selection: nil, lastDictation: RecentDictation(text: "dictated", date: now.addingTimeInterval(-61)),
			now: now)
		#expect(input == nil)
	}

	@Test func nothingAtAll() {
		#expect(TransformInput.resolve(selection: nil, lastDictation: nil, now: now) == nil)
	}
}

struct CommandEngineTests {
	@Test func returnsCleanedOutput() async throws {
		let client = MockLLMClient(.success("<think>hmm</think>\n  Dear team,\u{200B} hello.  "))
		let output = try await CommandEngine(client: client).run(CommandPrompt(system: "S", user: "U"))
		#expect(output == "Dear team, hello.")
		#expect(client.calls.count == 1)
		#expect(client.calls.first?.system == "S")
		#expect(client.calls.first?.prompt == "U")
	}

	@Test func stripsCodeFence() async throws {
		let client = MockLLMClient(.success("```text\nfirst line\nsecond line\n```"))
		let output = try await CommandEngine(client: client).run(CommandPrompt(system: "", user: ""))
		#expect(output == "first line\nsecond line")
	}

	@Test func emptyAnswerIsAnError() async {
		let client = MockLLMClient(.success("   "))
		await #expect(throws: CommandModeError.emptyResponse) {
			try await CommandEngine(client: client).run(CommandPrompt(system: "", user: ""))
		}
	}

	@Test func missingServerIsReportedAsSuch() async {
		let client = MockLLMClient(.failure(RecipeRouterError.noServerConfigured))
		await #expect(throws: CommandModeError.noServerConfigured) {
			try await CommandEngine(client: client).run(CommandPrompt(system: "", user: ""))
		}
	}

	@Test func otherFailuresCarryTheReason() async {
		let client = MockLLMClient(.failure(ServerDown()))
		await #expect(throws: CommandModeError.failed("Could not connect to the server.")) {
			try await CommandEngine(client: client).run(CommandPrompt(system: "", user: ""))
		}
	}

	@Test func cancellationStopsTheRun() async {
		let client = MockLLMClient(.success("late"), delayNanoseconds: 2_000_000_000)
		let task = Task { try await CommandEngine(client: client).run(CommandPrompt(system: "", user: "")) }
		try? await Task.sleep(nanoseconds: 50_000_000)
		task.cancel()
		let result = await task.result
		#expect(throws: CancellationError.self) { try result.get() }
	}
}

@MainActor
struct CommandTransformStoreTests {
	@Test func persistsAndReloads() {
		let defaults = isolatedDefaults()
		let store = CommandTransformStore(defaults: defaults)
		#expect(store.add(CommandTransform(name: "Formal", prompt: "Make it formal", shortcut: "⌥2")))
		let reloaded = CommandTransformStore(defaults: defaults)
		#expect(reloaded.transforms.map(\.name) == ["Formal"])
		#expect(reloaded.transforms.first?.shortcut == "⌥2")
	}

	@Test func capsAtEight() {
		let store = CommandTransformStore(defaults: isolatedDefaults())
		for index in 0..<CommandTransformStore.maxUserTransforms {
			#expect(store.add(CommandTransform(name: "T\(index)", prompt: "p")))
		}
		#expect(!store.canAdd)
		#expect(!store.add(CommandTransform(name: "Ninth", prompt: "p")))
		#expect(store.transforms.count == 8)
	}

	@Test func polishIsAlwaysFirstAndUsesItsSetting() {
		let defaults = isolatedDefaults()
		let settings = CommandModeSettings(defaults: defaults)
		let store = CommandTransformStore(defaults: defaults)
		store.add(CommandTransform(name: "Formal", prompt: "p"))
		#expect(store.all(settings: settings).map(\.id).first == CommandTransform.polishID)
		#expect(store.all(settings: settings).first?.activeShortcut == "⌥1")
		settings.polishShortcut = ""
		#expect(store.all(settings: settings).first?.activeShortcut == nil)
	}

	@Test func updateAndDelete() {
		let store = CommandTransformStore(defaults: isolatedDefaults())
		var transform = CommandTransform(name: "A", prompt: "p")
		store.add(transform)
		transform.name = "B"
		store.update(transform)
		#expect(store.transforms.map(\.name) == ["B"])
		store.delete(id: transform.id)
		#expect(store.transforms.isEmpty)
	}
}

struct CommandModeSettingsTests {
	@Test func defaults() {
		let settings = CommandModeSettings(defaults: isolatedDefaults())
		#expect(!settings.isEnabled)
		#expect(settings.shortcut == "⌘⌥⌃Space")
		#expect(ShortcutCombo(settings.shortcut) != nil)
		#expect(settings.polishShortcut == "⌥1")
	}

	@Test func defaultShortcutDoesNotCollideWithBuiltIns() {
		let defaults = isolatedDefaults()
		CleanUpSettings(defaults: defaults).isOnRequestEnabled = true
		#expect(
			WhisperaShortcutRegistry.conflict(
				for: CommandModeSettings.defaultShortcut, assigningTo: .commandMode, defaults: defaults) == nil)
	}

	@Test func detectsConflicts() {
		let defaults = isolatedDefaults()
		#expect(
			WhisperaShortcutRegistry.conflict(
				for: ShortcutDefaults.dictation, assigningTo: .commandMode, defaults: defaults)
				== ShortcutDefaults.dictation)
		CommandModeSettings(defaults: defaults).polishShortcut = "⌥9"
		#expect(
			WhisperaShortcutRegistry.conflict(for: "⌥9", assigningTo: .transform("mine"), defaults: defaults) == "⌥9")
		#expect(
			WhisperaShortcutRegistry.conflict(
				for: "⌥9", assigningTo: .transform(CommandTransform.polishID), defaults: defaults) == nil)
		#expect(
			WhisperaShortcutRegistry.conflict(for: "⌥8", assigningTo: .transform("mine"), defaults: defaults) == nil)
	}
}

struct CommandOutputInsertionTests {
	@Test func commandOutputNeverAutoSubmitsOrGetsATrailingSpace() {
		var settings = TextInsertionSettings()
		settings.autoSubmit = true
		settings.appendTrailingSpace = true
		#expect(!settings.shouldAutoSubmit(for: .commandOutput))
		#expect(settings.preparedText("Done", for: .commandOutput) == "Done")
	}

	@Test func commandOutputIsAlwaysPasted() {
		var settings = TextInsertionSettings()
		settings.pasteMethod = .copyOnly
		#expect(settings.effectiveMethod(for: .commandOutput) == .commandV)
		settings.pasteMethod = .externalScript
		#expect(settings.effectiveMethod(for: .commandOutput) == .commandV)
	}
}

@MainActor
struct CommandModeControllerDictationTests {
	@Test func ordinaryDictationIsNotACommand() async {
		let defaults = isolatedDefaults()
		CommandModeSettings(defaults: defaults).isEnabled = true
		let client = MockLLMClient(.success("x"))
		let controller = CommandModeController(
			settings: CommandModeSettings(defaults: defaults),
			transformStore: CommandTransformStore(defaults: defaults),
			engine: CommandEngine(client: client), isServerConfigured: { true }, openSettings: { _ in })
		let handled = await controller.handleDictation("Just a normal sentence.", context: nil)
		#expect(!handled)
		#expect(client.calls.isEmpty)
	}

	@Test func heyWhisperaIsIgnoredWhileCommandModeIsOff() async {
		let defaults = isolatedDefaults()
		let client = MockLLMClient(.success("x"))
		let controller = CommandModeController(
			settings: CommandModeSettings(defaults: defaults),
			transformStore: CommandTransformStore(defaults: defaults),
			engine: CommandEngine(client: client), isServerConfigured: { true }, openSettings: { _ in })
		let handled = await controller.handleDictation("Hey Whispera, write a haiku", context: nil)
		#expect(!handled)
		#expect(client.calls.isEmpty)
	}

	@Test func bareHeyWhisperaIsSwallowed() async {
		let defaults = isolatedDefaults()
		CommandModeSettings(defaults: defaults).isEnabled = true
		let client = MockLLMClient(.success("x"))
		let controller = CommandModeController(
			settings: CommandModeSettings(defaults: defaults),
			transformStore: CommandTransformStore(defaults: defaults),
			engine: CommandEngine(client: client), isServerConfigured: { true }, openSettings: { _ in })
		let handled = await controller.handleDictation("Hey Whispera.", context: nil)
		#expect(handled)
		#expect(client.calls.isEmpty)
	}

	@Test func heyWhisperaWithoutServerRaisesTheAlert() async {
		let defaults = isolatedDefaults()
		CommandModeSettings(defaults: defaults).isEnabled = true
		let client = MockLLMClient(.success("x"))
		let controller = CommandModeController(
			settings: CommandModeSettings(defaults: defaults),
			transformStore: CommandTransformStore(defaults: defaults),
			engine: CommandEngine(client: client), isServerConfigured: { false }, openSettings: { _ in })
		let handled = await controller.handleDictation("Hey Whispera, write a haiku", context: nil)
		#expect(handled)
		#expect(client.calls.isEmpty)
		#expect(controller.pendingAlert == .noServer)
	}

	@Test func commandUnderSecureInputIsDroppedNotPasted() async {
		let defaults = isolatedDefaults()
		CommandModeSettings(defaults: defaults).isEnabled = true
		let client = MockLLMClient(.success("x"))
		let controller = CommandModeController(
			settings: CommandModeSettings(defaults: defaults),
			transformStore: CommandTransformStore(defaults: defaults),
			engine: CommandEngine(client: client), isServerConfigured: { true }, openSettings: { _ in })
		#expect(!controller.abandonArmedCommandUnderSecureInput())
		controller.arm(
			context: DictationAppContext(bundleID: "com.example.app", platform: .mac),
			selection: Task { CapturedSelection(text: nil, isEditable: true) })
		#expect(controller.phase == .listening)
		#expect(controller.abandonArmedCommandUnderSecureInput())
		#expect(controller.phase == .idle)
		// The next ordinary dictation is not taken for the dropped command
		let handled = await controller.handleDictation("Just a normal sentence.", context: nil)
		#expect(!handled)
		#expect(client.calls.isEmpty)
	}
}
