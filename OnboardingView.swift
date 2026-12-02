import AVFoundation
import SwiftUI

struct OnboardingView: View {
	@Bindable var audioManager: AudioManager
	@ObservedObject var shortcutManager: GlobalShortcutManager
	let magnetController: OnboardingMagnetController?

	@State private var currentStep = 0
	@State private var direction: Int = 1
	@State private var isDissolving = false
	@State private var selectedModel = ""
	@State private var customShortcut = ""
	@State private var hasPermissions = false
	@State private var launchAtLogin = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
	@AppStorage(ShortcutDefaults.dictationKey) private var globalShortcut = ShortcutDefaults.dictation
	@AppStorage("selectedModel") private var storedModel = ""
	@AppStorage("launchAtStartup") private var storedLaunchAtLogin = false
	@AppStorage("enableStreaming") private var enableStreaming = Constants.enableStreamingDefault
	@AppStorage("selectedLanguage") private var selectedLanguage = Constants.defaultLanguageName
	@AppStorage("materialStyle") private var materialStyleRaw = MaterialStyle.default.rawValue

	private var materialStyle: MaterialStyle {
		MaterialStyle(rawValue: materialStyleRaw)
	}

	private let steps = [
		String(localized: "Welcome"), String(localized: "Permissions"), String(localized: "Setup"),
		String(localized: "Try It"), String(localized: "Complete"),
	]
	private static let tryItStep = 3

	var body: some View {
		VStack(spacing: 0) {
			OnboardingProgressView(
				currentStep: currentStep,
				totalSteps: steps.count,
				stepNames: steps
			)
			.padding(.horizontal, 40)
			.padding(.top, 30)
			.padding(.bottom, 16)

			ZStack {
				stepContent
					.geometryGroup()
					.id(currentStep)
					.transition(SlideTransition(direction: direction, reduceMotion: reduceMotion))
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.clipped()

			HStack(spacing: 16) {
				if currentStep > 0 {
					Button("Back") {
						direction = -1
						withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.18)) {
							currentStep -= 1
						}
					}
					.buttonStyle(SecondaryButtonStyle())
					.focusEffectDisabled()
				}

				Spacer()

				Button(LocalizedStringKey(nextButtonText)) {
					handleNextStep()
				}
				.buttonStyle(PrimaryButtonStyle(isRecording: false))
				.disabled(!canProceed)
				.focusEffectDisabled()
				.id(currentStep)
			}
			.padding(.horizontal, 40)
			.padding(.bottom, 30)
			.padding(.top, 8)
		}
		.background(AdaptiveMaterialBackground(style: materialStyle))
		.overlay(
			LinearGradient(
				colors: [Color.blue.opacity(0.02), Color.clear],
				startPoint: .top,
				endPoint: .center
			)
			.allowsHitTesting(false)
		)
		.frame(width: OnboardingWindowSize.width)
		.frame(minHeight: OnboardingWindowSize.minimumHeight, maxHeight: .infinity)
		// the window's own alpha is animated by the magnet controller; this only
		// makes the content read as being pulled apart rather than switched off.
		// Deliberately no .blur: SwiftUI keeps an offscreen render pass alive for
		// it even at radius 0, which redraws this whole Material-backed window
		// every frame for the entire time onboarding is open.
		.scaleEffect(isDissolving ? 0.9 : 1)
		.opacity(isDissolving ? 0 : 1)
		.onAppear {
			checkPermissions()
			customShortcut = globalShortcut
			launchAtLogin = storedLaunchAtLogin
			if selectedModel.isEmpty {
				selectedModel = OnboardingModelChoice.initial(
					current: audioManager.whisperKitTranscriber.currentModel, stored: storedModel)
			}
			magnetController?.isArmed = currentStep == Self.tryItStep
		}
		.onDisappear {
			magnetController?.detach()
		}
		.onChange(of: currentStep) { _, step in
			magnetController?.isArmed = step == Self.tryItStep
		}
		.onReceive(NotificationCenter.default.publisher(for: .onboardingMagnetDissolve)) {
			notification in
			let dissolving = notification.object as? Bool ?? false
			withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
				isDissolving = dissolving
			}
		}
	}

	@ViewBuilder
	private var stepContent: some View {
		switch currentStep {
		case 0:
			WelcomeStepView()
		case 1:
			PermissionsStepView(
				hasPermissions: $hasPermissions,
				audioManager: audioManager,
				globalShortcutManager: shortcutManager
			)
			.padding(.horizontal, 40)
		case 2:
			SetupStepView(
				selectedModel: $selectedModel,
				customShortcut: $customShortcut,
				launchAtLogin: $launchAtLogin,
				audioManager: audioManager
			)
		case 3:
			TestStepView(
				audioManager: audioManager,
				selectedLanguage: $selectedLanguage
			)
			.padding(.horizontal, 40)
		case 4:
			CompleteStepView()
				.padding(.horizontal, 40)
		default:
			EmptyView()
		}
	}

	private var nextButtonText: String {
		switch currentStep {
		case 0: return "Get Started"
		case 1: return hasPermissions ? "Continue" : "Grant Permissions"
		case 2:
			return audioManager.whisperKitTranscriber.isDownloadingModel
				? "Downloading..." : "Continue"
		case 3: return audioManager.lastTranscription != nil ? "Continue" : "Skip Test"
		case 4: return "Finish Setup"
		default: return "Next"
		}
	}

	private var canProceed: Bool {
		switch currentStep {
		case 1: return hasPermissions
		case 2: return !audioManager.whisperKitTranscriber.isDownloadingModel
		default: return true
		}
	}

	private func handleNextStep() {
		switch currentStep {
		case 1:
			if !hasPermissions {
				requestPermissions()
				return
			}
		case 2:
			storedModel = selectedModel
			globalShortcut = customShortcut
			shortcutManager.currentShortcut = customShortcut
			storedLaunchAtLogin = launchAtLogin
			// Before this the choice was only stored, so the app never actually opened at login
			if !AppDelegate.isRunningAsTestHost {
				LaunchAtLogin.shared.setEnabled(launchAtLogin)
				LaunchAtLogin.shared.refresh()
			}
		case 3:
			break
		case 4:
			completeOnboarding()
			return
		default:
			break
		}

		direction = 1
		withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.18)) {
			currentStep += 1
		}
	}

	private func checkPermissions() {
		hasPermissions = AXIsProcessTrusted()
	}

	private func requestPermissions() {
		let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true]
		AXIsProcessTrustedWithOptions(options)

		if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
			AVCaptureDevice.requestAccess(for: .audio) { _ in }
		}

		DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
			checkPermissions()
		}
	}

	private func completeOnboarding() {
		hasCompletedOnboarding = true
		storedModel = selectedModel
		NotificationCenter.default.post(
			name: NSNotification.Name("OnboardingCompleted"), object: nil)
	}
}

/// "Review onboarding" in Settings reopens the wizard for someone who already finished it.
/// It leaves the completion flag alone: closing the window partway used to leave it false, so
/// the next launch started onboarding over. Finishing the review still runs completeOnboarding.
enum OnboardingReview {
	static let completedKey = "hasCompletedOnboarding"
	static let showNotification = NSNotification.Name("ShowOnboarding")

	static func open(center: NotificationCenter = .default) {
		center.post(name: showNotification, object: nil)
	}
}
