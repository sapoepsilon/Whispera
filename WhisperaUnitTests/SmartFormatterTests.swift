import Foundation
import Testing

@testable import Whispera

struct SmartFormatterPunctuationTests {
	private func format(_ text: String) -> String {
		SmartFormatter.format(text, language: .userSelected("en"))
	}

	@Test func periodAndComma() {
		#expect(format("hello comma how are you period") == "hello, how are you.")
	}

	@Test func questionAndExclamation() {
		#expect(format("Are you coming question mark") == "Are you coming?")
		#expect(format("That is great exclamation point") == "That is great!")
		#expect(format("Wow exclamation mark") == "Wow!")
	}

	@Test func capitalizesAfterTerminalMarks() {
		#expect(format("I am here period see you soon") == "I am here. See you soon")
		#expect(format("done question mark yes") == "done? Yes")
	}

	@Test func fullStopColonSemicolon() {
		#expect(format("Note colon bring snacks full stop") == "Note: bring snacks.")
		#expect(format("I came semicolon I saw") == "I came; I saw")
	}

	@Test func replacesPunctuationWhisperAlreadyAdded() {
		#expect(format("Hello, comma, how are you? Question mark.") == "Hello, how are you?")
		#expect(format("Thanks period.") == "Thanks.")
	}

	@Test func lowercasesAfterWhisperSentenceBreakOnComma() {
		#expect(format("Hello comma. How are you") == "Hello, how are you")
		#expect(format("Hello comma. I think so") == "Hello, I think so")
	}

	@Test func newLineAndParagraph() {
		#expect(format("Hi John new line thanks for the update") == "Hi John\nThanks for the update")
		#expect(format("First part new paragraph second part") == "First part\n\nSecond part")
		#expect(format("Buy milk next line buy eggs") == "Buy milk\nBuy eggs")
		#expect(format("Hello comma line break see you") == "Hello,\nSee you")
	}

	@Test func quotesAndEmDash() {
		#expect(format("He said open quote hello close quote") == "He said \"hello\"")
		#expect(format("wait em dash really") == "wait—really")
	}

	@Test func keepsNounUses() {
		#expect(format("the comma is wrong") == "the comma is wrong")
		#expect(format("Add a question mark here") == "Add a question mark here")
		#expect(format("Type the word period") == "Type the word period")
		#expect(format("a new line of products") == "a new line of products")
		#expect(format("The trial period ends Friday") == "The trial period ends Friday")
		#expect(format("over a period of time") == "over a period of time")
		#expect(format("my colon hurts") == "my colon hurts")
	}

	@Test func leadingCommandIsNotPunctuation() {
		#expect(format("Period.") == "Period.")
	}

	@Test func plainTextIsUntouched() {
		let text = "This is a completely normal sentence, with nothing to do."
		#expect(format(text) == text)
	}

	@Test func otherLanguagesAreUntouched() {
		let text = "hola comma qué tal period"
		#expect(SmartFormatter.format(text, language: .userSelected("es")) == text)
		#expect(SmartFormatter.format("hello comma world", language: .unknown) == "hello comma world")
		#expect(SmartFormatter.format("hello comma world", language: .userSelected("en-US")) == "hello, world")
	}
}

struct SmartFormatterBacktrackTests {
	private func format(_ text: String) -> String {
		SmartFormatter.format(text, language: .userSelected("en"))
	}

	@Test func scratchThatRemovesThePreviousSentence() {
		#expect(format("Let's meet at 3. Scratch that. Let's meet at 4.") == "Let's meet at 4.")
	}

	@Test func scratchThatRemovesOnlyTheLastClause() {
		#expect(format("Hi John, I'm running late, scratch that, see you soon.") == "Hi John, see you soon.")
		#expect(format("Bring chips, salsa, scratch that, guac.") == "Bring chips, guac.")
	}

	@Test func scratchThatAtTheEnd() {
		#expect(format("Sounds good. Send it now, scratch that.") == "Sounds good.")
		#expect(format("Hi John, I'm late, scratch that") == "Hi John")
	}

	@Test func neverMindAndDeleteThat() {
		#expect(format("Call me tomorrow. Never mind. I'll call you.") == "I'll call you.")
		#expect(format("We need eggs, delete that, we need milk.") == "We need milk.")
	}

	@Test func keepsLiteralUses() {
		#expect(format("I can't scratch that itch.") == "I can't scratch that itch.")
		#expect(format("Please delete that file.") == "Please delete that file.")
		#expect(format("Never mind the weather, we're going.") == "Never mind the weather, we're going.")
		#expect(format("Delete that email.") == "Delete that email.")
		#expect(format("You never mind me.") == "You never mind me.")
	}

	@Test func numberSelfCorrection() {
		#expect(format("Let's meet at 2 actually 3") == "Let's meet at 3")
		#expect(format("Let's meet at 2pm, actually 3pm.") == "Let's meet at 3pm.")
		#expect(format("I need two, actually three tickets") == "I need three tickets")
		#expect(format("It costs $5 no actually $6") == "It costs $6")
	}

	@Test func weekdayAndMonthSelfCorrection() {
		#expect(format("See you Tuesday actually Wednesday") == "See you Wednesday")
		#expect(format("The launch is in June, actually July.") == "The launch is in July.")
	}

	@Test func keepsActuallyInProse() {
		#expect(format("I actually enjoyed it") == "I actually enjoyed it")
		#expect(format("It was 5 actually.") == "It was 5 actually.")
		#expect(format("Monday actually works for me") == "Monday actually works for me")
		#expect(format("I have 2 kids, actually they are great") == "I have 2 kids, actually they are great")
	}
}

struct SmartFormatterListTests {
	private func format(_ text: String) -> String {
		SmartFormatter.format(text, language: .userSelected("en"))
	}

	@Test func cardinalList() {
		#expect(
			format("Groceries: one, eggs. Two, milk. Three, bread.")
				== "Groceries:\n1. Eggs\n2. Milk\n3. Bread")
	}

	@Test func ordinalList() {
		#expect(
			format("My plan. First, wake up. Second, code. Third, ship it.")
				== "My plan.\n1. Wake up\n2. Code\n3. Ship it")
	}

	@Test func listWithoutPreambleAndWithRemainder() {
		#expect(format("One, call Sam. Two, email Ana. That's it.") == "1. Call Sam\n2. Email Ana\nThat's it.")
	}

	@Test func listPreambleGetsAColon() {
		#expect(format("To do, one, laundry, two, dishes.") == "To do:\n1. Laundry\n2. Dishes")
	}

	@Test func digitList() {
		#expect(format("1. Eggs. 2. Milk.") == "1. Eggs\n2. Milk")
	}

	@Test func keepsProseWithNumbers() {
		#expect(format("I have one dog and two cats.") == "I have one dog and two cats.")
		#expect(format("One thing, two things.") == "One thing, two things.")
		#expect(format("One, two, three, go!") == "One, two, three, go!")
		#expect(format("First, we eat.") == "First, we eat.")
	}
}

struct SmartFormatterLiteralTests {
	private func format(_ text: String) -> String {
		SmartFormatter.format(text, language: .userSelected("en"))
	}

	@Test func spokenEmail() {
		#expect(format("Email john at example dot com") == "Email john@example.com")
		#expect(format("Write to Jane at acme dot co dot uk.") == "Write to jane@acme.co.uk.")
		#expect(format("Reach me at sam at mail.example.com") == "Reach me at sam@mail.example.com")
	}

	@Test func spokenURL() {
		#expect(format("Go to example dot com slash docs") == "Go to example.com/docs")
		#expect(format("Visit www dot apple dot com.") == "Visit www.apple.com.")
		#expect(format("Open github.com slash whispera") == "Open github.com/whispera")
	}

	@Test func keepsProseAroundAt() {
		#expect(format("I'll be at example dot com") == "I'll be at example.com")
		#expect(format("Meet me at the office") == "Meet me at the office")
		#expect(format("the dot is red") == "the dot is red")
		#expect(format("connect the dot com era") == "connect the dot com era")
	}
}

struct SmartFormatterStyleTests {
	@Test func casualDropsTheFinalPeriodOfShortMessages() {
		#expect(
			SmartFormatter.applyStyle("Sounds good. See you soon.", style: .casual) == "Sounds good. See you soon"
		)
		let long = Array(repeating: "Yes.", count: 11).joined(separator: " ")
		#expect(SmartFormatter.applyStyle(long, style: .casual) == long)
	}

	@Test func veryCasualAlwaysDropsItAndLowercases() {
		let long = Array(repeating: "Yes.", count: 11).joined(separator: " ")
		#expect(SmartFormatter.applyStyle(long, style: .veryCasual) == "y" + long.dropFirst().dropLast())
		#expect(SmartFormatter.applyStyle("Sounds good.", style: .veryCasual) == "sounds good")
		#expect(SmartFormatter.applyStyle("I'm in.", style: .veryCasual) == "I'm in")
		#expect(SmartFormatter.applyStyle("NASA called.", style: .veryCasual) == "NASA called")
	}

	@Test func keepsOtherEndings() {
		#expect(SmartFormatter.applyStyle("Really?", style: .casual) == "Really?")
		#expect(SmartFormatter.applyStyle("Wait...", style: .casual) == "Wait...")
		#expect(SmartFormatter.applyStyle("Bring snacks etc.", style: .casual) == "Bring snacks etc.")
		#expect(SmartFormatter.applyStyle("Dear Sam.", style: .formal) == "Dear Sam.")
		#expect(SmartFormatter.applyStyle("Hooray.", style: .excited) == "Hooray.")
	}
}

struct TranscriptProcessorSmartFormattingTests {
	@Test func runsOnlyWhenEnabled() {
		var configuration = TextProcessingConfiguration()
		let text = "um hello comma world"
		#expect(
			TranscriptTextProcessor(configuration: configuration).process(text, language: .userSelected("en"))
				== "hello comma world")
		configuration.smartFormattingEnabled = true
		#expect(
			TranscriptTextProcessor(configuration: configuration).process(text, language: .userSelected("en"))
				== "hello, world")
	}
}

@Suite(.serialized)
struct CleanupLevelTests {
	private func isolatedDefaults() -> UserDefaults {
		let name = "CleanupLevelTests-\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: name)!
		defaults.removePersistentDomain(forName: name)
		return defaults
	}

	@Test func defaultsToLight() {
		let defaults = isolatedDefaults()
		#expect(CleanupLevel.current(in: defaults) == .light)
		#expect(TextProcessingSettings.configuration(from: defaults).fillerWordRemovalEnabled)
	}

	@Test func fillerRemovalOffMigratesToNone() {
		let defaults = isolatedDefaults()
		defaults.set(false, forKey: TextProcessingSettings.Keys.fillerWordRemovalEnabled)
		CleanupLevelMigration.migrateIfNeeded(in: defaults)
		#expect(CleanupLevel.current(in: defaults) == .none)
	}

	@Test func cleanUpOnEveryDictationMigratesToMedium() {
		let defaults = isolatedDefaults()
		defaults.set(true, forKey: WhisperaSettings.recipesEnabledKey)
		defaults.set(CleanUpRecipe.id, forKey: WhisperaSettings.defaultCommandIdKey)
		CleanupLevelMigration.migrateIfNeeded(in: defaults)
		#expect(CleanupLevel.current(in: defaults) == .medium)
		// The default command itself is left alone, so Clean up keeps running as before
		#expect(defaults.string(forKey: WhisperaSettings.defaultCommandIdKey) == CleanUpRecipe.id)
	}

	@Test func migrationRunsOnce() {
		let defaults = isolatedDefaults()
		CleanupLevel.set(.medium, in: defaults)
		defaults.set(false, forKey: TextProcessingSettings.Keys.fillerWordRemovalEnabled)
		CleanupLevelMigration.migrateIfNeeded(in: defaults)
		#expect(CleanupLevel.current(in: defaults) == .medium)
	}

	@Test func settingTheLevelDrivesFillerRemoval() {
		let defaults = isolatedDefaults()
		CleanupLevel.set(.none, in: defaults)
		#expect(!TextProcessingSettings.configuration(from: defaults).fillerWordRemovalEnabled)
		CleanupLevel.set(.light, in: defaults)
		#expect(TextProcessingSettings.configuration(from: defaults).fillerWordRemovalEnabled)
	}
}

@MainActor
@Suite(.serialized)
struct CleanupLevelCoordinatorTests {
	private final class Runs: @unchecked Sendable {
		private let lock = NSLock()
		private var ids: [String] = []
		var recipeIds: [String] { lock.withLock { ids } }
		func append(_ id: String) { lock.withLock { ids.append(id) } }
	}

	private func makeCoordinator(
		level: CleanupLevel, llm: Bool, styles: AppStyleSettings = .defaults, runs: Runs,
		recipesEnabled: Bool = false, defaultCommandId: String = ""
	) async -> DictationCoordinator {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("recipes-\(UUID().uuidString).json")
		let store = RecipeStore(fileURL: url)
		await store.create(CleanUpRecipe.make())
		let name = "CleanupLevelCoordinatorTests-\(UUID().uuidString)"
		return DictationCoordinator(
			store: store, health: RecipeRunHealth(defaults: UserDefaults(suiteName: name)!),
			isEnabled: { recipesEnabled }, defaultCommandId: { defaultCommandId }, styleSettings: { styles },
			cleanupLevel: { level },
			llmServerConfigured: { llm }
		) { recipe, input in
			runs.append(recipe.id)
			return "Cleaned: \(input)."
		}
	}

	@Test func mediumRunsCleanUpWithAnLLMServer() async {
		let runs = Runs()
		let coordinator = await makeCoordinator(level: .medium, llm: true, runs: runs)
		let result = await coordinator.processDictation("hello", cleanUp: false)
		#expect(runs.recipeIds == [CleanUpRecipe.id])
		#expect(result?.text == "Cleaned: hello.")
		#expect(result?.history?.processedText == "Cleaned: hello.")
	}

	@Test func mediumWithoutAServerActsLikeLight() async {
		let runs = Runs()
		let coordinator = await makeCoordinator(level: .medium, llm: false, runs: runs)
		let result = await coordinator.processDictation("hello", cleanUp: false)
		#expect(runs.recipeIds.isEmpty)
		#expect(result?.text == "hello")
	}

	@Test func noneSkipsCleanUpAsTheDefaultCommand() async {
		let runs = Runs()
		let coordinator = await makeCoordinator(
			level: .none, llm: true, runs: runs, recipesEnabled: true, defaultCommandId: CleanUpRecipe.id)
		let result = await coordinator.processDictation("um hello", cleanUp: false)
		#expect(runs.recipeIds.isEmpty)
		#expect(result?.text == "um hello")
	}

	@Test func noneStillRunsTheCleanUpShortcut() async {
		let runs = Runs()
		let coordinator = await makeCoordinator(
			level: .none, llm: true, runs: runs, recipesEnabled: true, defaultCommandId: CleanUpRecipe.id)
		let result = await coordinator.processDictation("hello", cleanUp: true)
		#expect(runs.recipeIds == [CleanUpRecipe.id])
		#expect(result?.text == "Cleaned: hello.")
	}

	@Test func lightNeverCallsTheLLM() async {
		let runs = Runs()
		let coordinator = await makeCoordinator(level: .light, llm: true, runs: runs)
		_ = await coordinator.processDictation("hello", cleanUp: false)
		#expect(runs.recipeIds.isEmpty)
	}

	@Test func casualAppStyleDropsTheFinalPeriod() async {
		let runs = Runs()
		var styles = AppStyleSettings.defaults
		styles.enabled = true
		let messages = DictationAppContext(bundleID: "com.apple.MobileSMS", appName: "Messages", platform: .mac)
		let light = await makeCoordinator(level: .light, llm: false, styles: styles, runs: runs)
		#expect(
			await light.processDictation("See you soon.", cleanUp: false, context: messages)?.text
				== "See you soon")
		let none = await makeCoordinator(level: .none, llm: false, styles: styles, runs: runs)
		#expect(
			await none.processDictation("See you soon.", cleanUp: false, context: messages)?.text
				== "See you soon.")
	}
}

@MainActor
struct LastAIEditTests {
	private func entry(text: String, raw: String?, processed: String?) -> TranscriptionHistoryEntry {
		let entry = TranscriptionHistoryEntry(
			createdAt: Date(), text: text, audioFileName: nil, durationSeconds: 1, modelName: nil, language: nil,
			source: .dictation)
		entry.rawText = raw
		entry.postProcessedText = processed
		return entry
	}

	@Test func originalOfARewrittenDictation() {
		let edited = entry(text: "Hello, world.", raw: "hello world", processed: "Hello, world.")
		#expect(edited.aiEditedOriginal == "hello world")
		#expect(LastAIEdit.latest(in: [edited]) == "hello world")
	}

	@Test func nothingWhenTheNewestWasNotRewritten() {
		let plain = entry(text: "hi", raw: nil, processed: nil)
		let same = entry(text: "hi", raw: "hi", processed: "hi")
		let edited = entry(text: "Hello.", raw: "hello", processed: "Hello.")
		#expect(LastAIEdit.latest(in: [plain, edited]) == nil)
		#expect(same.aiEditedOriginal == nil)
		#expect(LastAIEdit.latest(in: []) == nil)
	}

	@Test func revertRestoresTheOriginal() {
		let edited = entry(text: "Hello, world.", raw: "hello world", processed: "Hello, world.")
		edited.revertToOriginal()
		#expect(edited.text == "hello world")
		#expect(edited.aiEditedOriginal == nil)
	}
}
