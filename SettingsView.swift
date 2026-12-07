import AVFoundation
import SwiftUI
import WhisperKit

// MARK: - Supporting Types
enum SupportedFormat: CaseIterable {
	case audio, video, network

	var title: String {
		switch self {
		case .audio: return String(localized: "Audio formats:")
		case .video: return String(localized: "Video formats:")
		case .network: return String(localized: "Network:")
		}
	}

	var formats: String {
		switch self {
		case .audio: return "MP3, M4A, WAV, AAC, FLAC, AIFF, AU, CAF"
		case .video: return "MP4, MOV, AVI, MKV, WMV, FLV, WebM, M4V"
		case .network: return "HTTP/HTTPS URLs, YouTube URLs"
		}
	}
}

// MARK: - Reusable Components
struct SettingsSection<Content: View>: View {
	let title: String
	let inForm: Bool
	let content: Content

	init(_ title: String, inForm: Bool = true, @ViewBuilder content: () -> Content) {
		self.title = title
		self.inForm = inForm
		self.content = content()
	}

	var body: some View {
		if inForm {
			Section {
				content
			} header: {
				Text(LocalizedStringKey(title))
			}
		} else {
			VStack(alignment: .leading, spacing: 12) {
				Text(LocalizedStringKey(title)).font(.headline)
				content
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
	}
}

/// Settings panes built from `SettingRow` show every toggle as a small switch.
struct SettingsSwitchToggleStyle: ToggleStyle {
	func makeBody(configuration: Configuration) -> some View {
		Toggle(configuration)
			.toggleStyle(.switch)
			.controlSize(.small)
	}
}

extension View {
	func settingsSwitches() -> some View {
		toggleStyle(SettingsSwitchToggleStyle())
	}
}

struct SettingRow<Content: View>: View {
	let label: String
	let description: String?
	let descriptionIsVerbatim: Bool
	let content: Content

	/// Pass `descriptionIsVerbatim` for text that is not a catalog key, such as a file name, so it
	/// is shown as is instead of being looked up and parsed as Markdown.
	init(
		_ label: String, description: String? = nil, descriptionIsVerbatim: Bool = false,
		@ViewBuilder content: () -> Content
	) {
		self.label = label
		self.description = description
		self.descriptionIsVerbatim = descriptionIsVerbatim
		self.content = content()
	}

	var body: some View {
		HStack(spacing: 12) {
			VStack(alignment: .leading, spacing: 2) {
				Text(LocalizedStringKey(label))
					.font(.body)
				if let description = description {
					(descriptionIsVerbatim
						? Text(verbatim: description) : Text(LocalizedStringKey(description)))
						.font(.caption)
						.foregroundColor(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			content
				.layoutPriority(1)
		}
	}
}

enum InfoBoxStyle {
	case info, warning, error, success

	var color: Color {
		switch self {
		case .info: return .blue
		case .warning: return .orange
		case .error: return .red
		case .success: return .green
		}
	}

	var icon: String {
		switch self {
		case .info: return "info.circle.fill"
		case .warning: return "exclamationmark.triangle.fill"
		case .error: return "xmark.circle.fill"
		case .success: return "checkmark.circle.fill"
		}
	}
}

struct InfoBox<Content: View>: View {
	let style: InfoBoxStyle
	let content: Content

	init(style: InfoBoxStyle = .info, @ViewBuilder content: () -> Content) {
		self.style = style
		self.content = content()
	}

	var body: some View {
		HStack(alignment: .top, spacing: 12) {
			Image(systemName: style.icon)
				.foregroundColor(style.color)
				.imageScale(.medium)
			content
				.fixedSize(horizontal: false, vertical: true)
				.frame(maxWidth: .infinity, alignment: .leading)
		}
		.padding(12)
		.background(
			style.color.opacity(0.1),
			in: RoundedRectangle(cornerRadius: 8)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 8)
				.stroke(style.color.opacity(0.3), lineWidth: 1)
		)
	}
}

struct SettingsView: View {
	@AppStorage(ShortcutDefaults.dictationKey) private var globalShortcut = ShortcutDefaults.dictation
	@AppStorage("selectedModel") private var selectedModel = ""
	@AppStorage("autoDownloadModel") private var autoDownloadModel = true
	@AppStorage("soundFeedback") private var soundFeedback = true
	@AppStorage("startSound") private var startSound = "Tink"
	@AppStorage("stopSound") private var stopSound = "Pop"
	@AppStorage(LaunchAtLogin.settingKey) private var launchAtStartup = false
	@State private var launchAtLogin = LaunchAtLogin.shared
	@AppStorage("enableTranslation") private var enableTranslation = false
	@AppStorage("enableStreaming") private var enableStreaming = Constants.enableStreamingDefault
	@AppStorage("selectedLanguage") private var selectedLanguage = Constants.defaultLanguageName
	@AppStorage("autoDetectLanguageFromKeyboard") private var autoDetectLanguageFromKeyboard = Constants
		.autoDetectLanguageFromKeyboardDefault
	@AppStorage("autoExecuteCommands") private var autoExecuteCommands = false
	@AppStorage("globalCommandShortcut") private var globalCommandShortcut = "⌘⌥C"
	@AppStorage("useStreamingTranscription") private var useStreamingTranscription = true
	@AppStorage("shortcutHapticFeedback") private var shortcutHapticFeedback = false
	@AppStorage("enableRecordingGlow") private var enableRecordingGlow = true
	@AppStorage(RecordingWindowPolicy.liveTranscriptionWindowDefaultsKey) private var showLiveTranscriptionWindow = true
	@AppStorage(RecordingGlowColor.key) private var recordingGlowColorHex = RecordingGlowColor
		.defaultHex
	@AppStorage("materialStyle") private var materialStyleRaw = MaterialStyle.default.rawValue

	private var materialStyle: MaterialStyle {
		MaterialStyle(rawValue: materialStyleRaw)
	}

	/// The live state, for the dictation-failure alert. Read directly rather than
	/// mirrored into `@State`: `@Observable` tracks the read from the body.
	private let liveTranscription = LiveTranscriptionState.shared

	// MARK: - Live Transcription Settings
	// No caret-follow or cursor-offset settings: the live-words window now
	// always rests above the listening pill (see PillAnchor), so there is
	// nothing left for either knob to control.
	@AppStorage("liveTranscriptionMaxWords") private var liveTranscriptionMaxWords = 5
	@AppStorage("liveTranscriptionCornerRadius") private var liveTranscriptionCornerRadius = 10.0
	@AppStorage("liveTranscriptionShowEllipsis") private var liveTranscriptionShowEllipsis = true
	@AppStorage("liveTranscriptionMaxWidthPercentage") private
		var liveTranscriptionMaxWidthPercentage = 0.6

	// MARK: - File Transcription Settings
	@AppStorage(ShortcutDefaults.fileSelectionKey) private var fileSelectionShortcut = ShortcutDefaults.fileSelection
	@AppStorage("autoDeleteDownloadedFiles") private var autoDeleteDownloadedFiles = true
	@AppStorage("transcriptionOutput") private var transcriptionOutput = "both"
	@AppStorage("transcriptionFileLocation") private var transcriptionFileLocation = "Desktop"
	@AppStorage("customTranscriptionPath") private var customTranscriptionPath = ""
	@AppStorage("youtubeQuality") private var youtubeQuality = "medium"
	@AppStorage("showTimestamps") private var showTimestamps = true
	@AppStorage("timestampFormat") private var timestampFormat = "MM:SS"
	@AppStorage("defaultTranscriptionMode") private var defaultTranscriptionMode = "timestamps"
	@AppStorage("maxFileSizeMB") private var maxFileSizeMB = 100

	// MARK: - Injected Dependencies
	@State var permissionManager: PermissionManager
	@State var appLibraryManager: AppLibraryManager
	@ObservedObject var softwareUpdater: SoftwareUpdater
	@State var whisperKit = WhisperKitTranscriber.shared
	@State private var availableModels: [String] = []
	@State private var isRecordingShortcut = false
	@State private var isRecordingFileShortcut = false
	@State private var eventMonitor: Any?
	@State private var isRecordingMouseButton = false
	/// Why the shortcut just recorded was refused; shown as an alert.
	@State private var shortcutRejection: String?
	@State private var mouseRecorderMonitors: [Any] = []
	@State private var mouseRecorderToken: UUID?
	@State private var modifierRecording = ModifierOnlyRecording()
	@State private var fileShortcutEventMonitor: Any?
	@State private var shortcutRecorderToken: UUID?
	@State private var fileShortcutRecorderToken: UUID?
	@State private var errorMessage: String?
	@State private var showingError = false
	@State private var showingLLMSettings = false
	@State private var showingToolsSettings = false
	@State private var showingSafetySettings = false
	@State private var showingUpdaterError = false
	@State private var showingTranscriptionFailure = false
	@State private var showingStorageDetails = false
	@State private var showingClearAllConfirmation = false
	@State private var confirmationStep = 0
	@State private var removingModelId: String?
	@State private var liveTranscriptionInfoWindow: NSWindow?
	@State private var logsSize: String = String(localized: "Calculating...")
	@State private var showingClearLogsConfirmation = false

	// Extended logging settings
	@AppStorage("enableExtendedLogging") private var enableExtendedLogging = true
	@AppStorage(DebugMode.defaultsKey) private var debugModeEnabled = false

	@State private var selectedPane: SettingsPane = .general
	@State private var searchText = ""

	private var visiblePanes: [SettingsPane] {
		SettingsPane.visible(debugModeEnabled: debugModeEnabled)
	}

	private var currentPane: SettingsPane {
		SettingsPane.resolve(selectedPane, visible: visiblePanes)
	}

	// Observing the size mode here (it is written by System Settings > Appearance) re-measures the
	// sidebar when the user changes the sidebar icon size while Settings is open.
	@AppStorage(SettingsLayout.sidebarSizeModeKey) private var sidebarSizeMode = 2

	private var sidebarWidth: CGFloat {
		SettingsLayout.paneSidebarWidth(sizeMode: sidebarSizeMode, panes: visiblePanes)
	}

	// Clicking the empty space below the rows clears a List selection; keep the current pane instead.
	private var sidebarSelection: Binding<SettingsPane?> {
		Binding(get: { currentPane }, set: { if let pane = $0 { selectedPane = pane } })
	}

	// The body is split into stages with opaque result types: as one modifier chain it took too
	// long for the compiler to type-check on CI.
	var body: some View {
		settingsWithStateAlerts
			.alert(
				"Shortcut not available",
				isPresented: shortcutRejectionPresented,
				presenting: shortcutRejection
			) { _ in
				Button("OK", role: .cancel) {}
			} message: { message in
				Text(message)
			}
			.alert("Storage Details", isPresented: $showingStorageDetails) {
				Button("OK") {}
			} message: {
				Text(
					appLibraryManager
						.getDetailedStorageInfo()
						.joined(separator: "\n")
				)
			}
			.alert(
				"Clear All Models",
				isPresented: $showingClearAllConfirmation
			) {
				if confirmationStep == 0 {
					Button("Cancel", role: .cancel) {
						confirmationStep = 0
					}
					Button("Continue", role: .destructive) {
						Task {
							do {
								try await appLibraryManager.removeAllModels()
								confirmationStep = 0
							} catch {
								errorMessage = String(
									localized: "Failed to clear models: \(error.localizedDescription)")
								showingError = true
								confirmationStep = 0
							}
						}
					}
				}
			} message: {
				if confirmationStep == 0 {
					Text(
						"This will permanently delete all downloaded WhisperKit models. You'll need to re-download them if you want to use them again.\n\nStorage to be freed: \(appLibraryManager.totalStorageFormatted)"
					)
				} else {
					Text(
						"Are you absolutely certain? This action cannot be undone.\n\nAll \(appLibraryManager.modelsCount) models will be permanently deleted."
					)
				}
			}
			.alert(
				"Clear Application Logs",
				isPresented: $showingClearLogsConfirmation
			) {
				Button("Cancel", role: .cancel) {}
				Button("Clear Logs", role: .destructive) {
					Task {
						do {
							try await appLibraryManager.clearLogs()
							updateLogsSize()
						} catch {
							errorMessage = String(
								localized: "Failed to clear logs: \(error.localizedDescription)")
							showingError = true
						}
					}
				}
			} message: {
				Text(
					"This will permanently delete all application logs. This action cannot be undone."
				)
			}
	}

	private var shortcutRejectionPresented: Binding<Bool> {
		Binding(get: { shortcutRejection != nil }, set: { if !$0 { shortcutRejection = nil } })
	}

	private var settingsWithStateAlerts: some View {
		settingsWithLifecycle
			.alert("Error", isPresented: $showingError) {
				Button("OK") {
					showingError = false
					errorMessage = nil
				}
			} message: {
				Text(errorMessage ?? String(localized: "An unknown error occurred"))
			}
			.alert(
				"Update Error",
				isPresented: $showingUpdaterError,
				presenting: softwareUpdater.lastUpdaterError
			) { _ in
				Button("OK") { softwareUpdater.lastUpdaterError = nil }
			} message: { error in
				Text(error)
			}
			.onChange(of: softwareUpdater.lastUpdaterError) {
				showingUpdaterError = softwareUpdater.lastUpdaterError != nil
			}
			.alert(
				liveTranscription.failure?.title ?? "Dictation stopped",
				isPresented: $showingTranscriptionFailure,
				presenting: liveTranscription.failure
			) { _ in
				Button("OK") { liveTranscription.failure = nil }
			} message: { failure in
				Text(failure.message)
			}
			.onChange(of: liveTranscription.failure) {
				showingTranscriptionFailure = liveTranscription.failure != nil
			}
	}

	private var settingsWithLifecycle: some View {
		settingsSplitView
			.onAppear {
				loadAvailableModels()
				checkLaunchAtStartupStatus()
				updateLogsSize()
			}
			.onReceive(
				NotificationCenter.default
					.publisher(
						for: NSNotification.Name("WhisperKitModelStateChanged")
					)
			) { _ in
				// Force UI update when model state changes
				loadAvailableModels()
			}
			.onDisappear {
				stopRecording()
				stopRecordingFileShortcut()
				stopRecordingMouseButton()
			}
			.onChange(of: selectedModel) { newModel in
				// Only auto-switch if auto-download is enabled
				if autoDownloadModel {
					Task {
						await switchToModel(newModel)
					}
				}
			}
			.onChange(of: launchAtStartup) { newValue in
				setLaunchAtStartup(newValue)
			}
	}

	private var settingsSplitView: some View {
		NavigationSplitView {
			settingsSidebar
		} detail: {
			settingsDetail
		}
		.navigationSplitViewStyle(.balanced)
		.onChange(of: visiblePanes) { _, panes in
			// Forget a selection that was hidden, so showing the row again does not jump back to it.
			if !panes.contains(selectedPane) { selectedPane = currentPane }
		}
		.background(DebugModeShortcut())
		.onAppear { applyRequestedPane(SettingsRouting.takeRequestedDestination()) }
		.onReceive(NotificationCenter.default.publisher(for: .openSettingsRequested)) { notification in
			applyRequestedPane(SettingsRouting.destination(in: notification.userInfo))
		}
		.background(
			SettingsWindowConfigurator(
				minimumSize: NSSize(
					width: SettingsLayout.minimumWindowWidth(sidebarWidth: sidebarWidth),
					height: SettingsLayout.minimumHeight),
				idealSize: NSSize(
					width: SettingsLayout.idealWindowWidth(sidebarWidth: sidebarWidth),
					height: SettingsLayout.idealHeight))
		)
		.frame(
			minWidth: SettingsLayout.minimumWindowWidth(sidebarWidth: sidebarWidth),
			idealWidth: SettingsLayout.idealWindowWidth(sidebarWidth: sidebarWidth),
			minHeight: SettingsLayout.minimumHeight,
			idealHeight: SettingsLayout.idealHeight
		)
	}

	private var settingsSidebar: some View {
		List(selection: sidebarSelection) {
			ForEach(0..<3) { group in
				Section {
					ForEach(visiblePanes.filter { $0.sidebarGroup == group && $0.matches(searchText) })
					{ pane in
						Label {
							Text(pane.title())
						} icon: {
							Image(systemName: pane.systemImage)
								.font(.system(size: 12, weight: .medium))
								.foregroundStyle(.white)
								.frame(width: 24, height: 24)
								.background(pane.iconColor, in: RoundedRectangle(cornerRadius: 6))
						}
						.tag(pane)
						.accessibilityIdentifier(pane.accessibilityIdentifier)
					}
				}
			}
		}
		.listStyle(.sidebar)
		.accessibilityIdentifier("settingsSidebar")
		.searchable(text: $searchText, placement: .sidebar, prompt: "Search settings")
		.navigationSplitViewColumnWidth(min: sidebarWidth, ideal: sidebarWidth, max: sidebarWidth + 40)
	}

	private var settingsDetail: some View {
		SettingsPaneStack(visible: visiblePanes, current: currentPane) { pane in
			paneContent(pane)
		}
		.frame(minWidth: SettingsLayout.minimumDetailWidth, maxWidth: .infinity, maxHeight: .infinity)
		.background(Color(nsColor: .windowBackgroundColor))
		.navigationTitle(currentPane.title())
	}

	@ViewBuilder
	private func paneContent(_ pane: SettingsPane) -> some View {
		switch pane {
		case .general:
			generalPane
		case .servers:
			ServersSettingsView()
		case .account:
			AccountSettingsView()
		case .recipes:
			RecipesView()
		case .textInsertion:
			TextInsertionSettingsView()
				.settingsSwitches()
		case .storage:
			storagePane
		case .liveTranscription:
			liveTranscriptionPane
		case .fileTranscription:
			fileTranscriptionPane
		case .history:
			TranscriptionHistoryView()
				.settingsSwitches()
		case .insights:
			InsightsView()
		case .automation:
			AutomationSettingsView()
				.settingsSwitches()
		case .benchmark:
			BenchmarkView()
		case .debug:
			LogViewerView()
		}
	}

	@ViewBuilder
	private var generalPane: some View {
		Form {
			// MARK: - App Version Section
			SettingsSection("Application") {
				HStack {
					VStack(alignment: .leading, spacing: 2) {
						Text("Whispera")
							.font(.headline)
						HStack(spacing: 4) {
							Text(AppVersion.current.versionString)
								.font(.caption)
								.foregroundColor(.secondary)
							if let lastCheck = softwareUpdater.lastUpdateCheckDate {
								Text("• Last checked: \(lastCheck, style: .relative) ago")
									.font(.caption2)
									.foregroundColor(.secondary)
							}
						}
					}
					Spacer()
					Button("Check for Updates") {
						softwareUpdater.checkForUpdates()
					}
					.buttonStyle(.bordered)
					.disabled(!softwareUpdater.canCheckForUpdates)
				}

				SettingRow(
					"Automatic Updates",
					description: "Automatically check for updates"
				) {
					Toggle("Automatic Updates", isOn: $softwareUpdater.automaticallyChecksForUpdates)
						.labelsHidden()
				}

				SettingRow(
					"Auto-download Updates",
					description: "Download updates in the background"
				) {
					Toggle(
						"Auto-download Updates", isOn: $softwareUpdater.automaticallyDownloadsUpdates
					)
					.labelsHidden()
				}

				WhatsNewSettingRow()
			}

			SettingsSection("Shortcuts & Feedback") {
				SettingRow("Global Shortcut") {
					Button(action: {
						if isRecordingShortcut {
							stopRecording()
						} else {
							startRecording()
						}
					}) {
						Text(
							isRecordingShortcut
								? String(localized: "Press keys...")
								: ShortcutDisplay.text(for: globalShortcut)
						)
						.font(.system(.body, design: .monospaced))
						.frame(minWidth: 80)
					}
					.buttonStyle(.bordered)
					.foregroundColor(isRecordingShortcut ? .red : .primary)
					.help(
						String(
							localized:
								"Press a key combination, or press and release Right ⌘, Right ⌥, Right ⌃, Right ⇧ or Fn on its own to dictate with one key."
						))
					Button(
						isRecordingMouseButton
							? String(localized: "Click a mouse button…") : String(localized: "Use Mouse Button…")
					) {
						if isRecordingMouseButton {
							stopRecordingMouseButton()
						} else {
							startRecordingMouseButton()
						}
					}
					.buttonStyle(.bordered)
					.foregroundColor(isRecordingMouseButton ? .red : .primary)
					.help(
						String(
							localized:
								"Click the middle button or a side button (4 to 10) to dictate with it. Left and right click can't be used."
						))
				}
				ModifierOnlyShortcutNotes(shortcut: globalShortcut)
				MouseButtonShortcutNotes(shortcut: globalShortcut)
				ActionShortcutsSettingsRows()

				SettingRow(
					"Scratchpad Shortcut",
					description: "Shows or hides the Scratchpad for quick voice notes."
				) {
					ScratchpadShortcutRecorder()
				}

				SecureInputSettingsRows()

				SettingRow("Sound Feedback") {
					Toggle("Sound Feedback", isOn: $soundFeedback)
						.labelsHidden()
				}

				if soundFeedback {
					SettingRow("Start Sound") {
						Picker("Start Sound", selection: $startSound) {
							ForEach(getAvailableSounds(), id: \.self) { sound in
								Text(Self.soundDisplayName(sound)).tag(sound)
							}
						}
						.labelsHidden()
						.frame(width: 180, alignment: .trailing)
						.onChange(of: startSound) {
							previewSound(start: true)
						}
					}

					SettingRow("Stop Sound") {
						Picker("Stop Sound", selection: $stopSound) {
							ForEach(getAvailableSounds(), id: \.self) { sound in
								Text(Self.soundDisplayName(sound)).tag(sound)
							}
						}
						.labelsHidden()
						.frame(width: 180, alignment: .trailing)
						.onChange(of: stopSound) {
							previewSound(start: false)
						}
					}

					FeedbackSoundSettingsRows()
				}

				SettingRow(
					"Haptic Feedback",
					description: "Trackpad vibration when shortcut is triggered"
				) {
					Toggle("Haptic Feedback", isOn: $shortcutHapticFeedback)
						.labelsHidden()
				}

				RecordingOverlaySettingRows()

				SettingRow(
					"Live Transcription Window",
					description: "Show the live words while dictating in live mode"
				) {
					Toggle("Live Transcription Window", isOn: $showLiveTranscriptionWindow)
						.labelsHidden()
				}

				SettingRow(
					"Recording Glow",
					description: "Glow around the screen edges while recording"
				) {
					Toggle("Recording Glow", isOn: $enableRecordingGlow)
						.labelsHidden()
				}

				if enableRecordingGlow {
					SettingRow("Glow Color") {
						ColorPicker(
							"Glow Color",
							selection: Binding(
								get: {
									RecordingGlowColor.color(fromHex: recordingGlowColorHex)
								},
								set: {
									recordingGlowColorHex = RecordingGlowColor.hex(from: $0)
								}
							),
							supportsOpacity: false
						)
						.labelsHidden()
					}
				}
			}

			RecordingControlSettingsView()

			SettingsSection("Microphone") {
				SettingRow(
					"Input Device",
					description: "Select which microphone to use for recording"
				) {
					Picker(
						"Input Device",
						selection: Binding(
							get: { AudioDeviceManager.shared.persistedDeviceUID },
							set: { newUID in
								AudioDeviceManager.shared.selectDevice(uid: newUID)
							}
						)
					) {
						Label("System Default", systemImage: "mic.fill")
							.tag(AudioDeviceManager.systemDefaultUID)

						ForEach(AudioDeviceManager.shared.availableDevices) { device in
							Label(device.name, systemImage: device.iconName)
								.tag(device.uid)
						}
					}
					.labelsHidden()
					.frame(maxWidth: 200, alignment: .trailing)
				}

				if AudioDeviceManager.shared.persistedDeviceUID != AudioDeviceManager.systemDefaultUID,
					AudioDeviceManager.shared.selectedDevice == nil
				{
					HStack(spacing: 6) {
						Image(systemName: "exclamationmark.triangle.fill")
							.foregroundColor(.orange)
							.font(.caption)
						Text(
							AutoInputSwitchSettings.isEnabled(in: .standard)
								? LocalizedStringKey(
									"Selected device is not currently available. Will use an available microphone.")
								: LocalizedStringKey("Selected device is not currently available. Will use system default."))
							.font(.caption)
							.foregroundColor(.orange)
					}
					.padding(.top, 4)
				}

				AudioInputSettingsRows()
			}

			SettingsSection("Whisper Model") {
				if whisperKit.isDownloadingModel || whisperKit.isModelLoading {
					VStack(alignment: .leading, spacing: 8) {
						HStack(spacing: 8) {
							ProgressView()
								.scaleEffect(0.6)
							Text(getModelStatusText())
								.font(.caption)
								.foregroundColor(.secondary)
							Spacer()
						}

						if whisperKit.isDownloadingModel {
							HStack {
								ProgressView(value: whisperKit.downloadProgress)
									.frame(height: 4)
								Text(
									"\(whisperKit.downloadProgress * 100, specifier: "%.1f")%"
								)
								.font(.caption)
								.foregroundColor(.secondary)
							}
						}
					}
				} else {
					SettingRow("Model") {
						Picker(
							"Whisper model",
							selection: Binding(
								get: { whisperKit.selectedModel ?? selectedModel },
								set: { newValue in
									selectedModel = newValue
									whisperKit.selectedModel = newValue
								}
							)
						) {
							ForEach(whisperKit.availableModels, id: \.self) { model in
								Text(WhisperKitTranscriber.getModelDisplayName(for: model))
									.tag(model)
							}
						}
						.labelsHidden()
						.frame(width: 200, alignment: .trailing)
						.accessibilityIdentifier("Whisper model")
					}
				}

				HStack {
					Text("Status:")
						.font(.caption)
						.foregroundColor(.secondary)
					Image(systemName: getModelStatusIcon())
						.font(.caption)
						.foregroundColor(getModelStatusColor())
						.accessibilityHidden(true)
					Text(getCurrentModelStatusText())
						.font(.caption)
						.foregroundColor(.primary)
						.accessibilityIdentifier("modelStatusText")
					Spacer()
					if let diskSize = currentModelDiskSize {
						Text("Disk: \(diskSize)")
							.font(.caption)
							.foregroundColor(.secondary)
							.accessibilityIdentifier("modelDiskSizeText")
					}
					Text("Memory: \(getMemoryUsage()) MB")
						.font(.caption)
						.foregroundColor(.secondary)
				}

				ParakeetSettingsNote(modelID: whisperKit.selectedModel ?? selectedModel)

				Text(
					"Larger models are more accurate but slower and use more memory. You can change this later in Settings."
				)
				.font(.caption)
				.foregroundColor(.secondary)

				SettingRow("Auto Download") {
					Toggle("Auto Download", isOn: $autoDownloadModel)
						.labelsHidden()
				}

				ModelMemorySettingsView()

				CustomModelsSettingsView(whisperKit: whisperKit)
			}

			SettingsSection("Transcription") {
				// The engine picker and every server field moved to the Servers
				// tab; this line is the trail for anyone who last saw them here.
				Text(
					"The speech engine and its servers are set up in the Servers tab."
				)
				.font(.caption)
				.foregroundColor(.secondary)

				SettingRow(
					"Streaming Transcription",
					description:
						"Process audio in real-time (max 30 minutes) instead of saving to file"
				) {
					Toggle("Streaming Transcription", isOn: $useStreamingTranscription)
						.labelsHidden()
						.accessibilityIdentifier("streamingTranscriptionToggle")
				}

				SettingRow(
					"Translation Mode",
					description: "Translate speech to English instead of transcribing"
				) {
					Toggle("Translation Mode", isOn: $enableTranslation)
						.labelsHidden()
				}

				if debugModeEnabled {
					SettingRow(
						"Live Transcription Mode",
						description: "Transcribe speech in real-time with automatic text replacement"
					) {
						HStack(spacing: 8) {
							GlassBetaElement(onTap: {
								showLiveTranscriptionInfo()
							})
							Toggle("Live Transcription Mode", isOn: $enableStreaming)
								.labelsHidden()
						}
					}
				}

				SettingRow(
					"Auto-detect from Keyboard",
					description: "Automatically use keyboard input language when recording starts"
				) {
					Toggle("Auto-detect from Keyboard", isOn: $autoDetectLanguageFromKeyboard)
						.labelsHidden()
				}

				if !autoDetectLanguageFromKeyboard {
					SettingRow(
						"Source Language", description: "Language of the audio to transcribe"
					) {
						Picker("Language", selection: $selectedLanguage) {
							Text("Auto-detect").tag(Constants.autoDetectLanguageName)
							Divider()
							ForEach(Constants.localizedSortedLanguageNames(), id: \.self) {
								language in
								Text(Constants.localizedLanguageName(for: language)).tag(
									language)
							}
						}
						.labelsHidden()
						.frame(width: 180, alignment: .trailing)
					}
				} else {
					InfoBox(style: .info) {
						VStack(alignment: .leading, spacing: 4) {
							Text(
								"Language will be detected automatically when you start recording"
							)
							.font(.caption)
							.foregroundColor(.secondary)
						}
					}
				}
			}

			DictionarySnippetsSettingsSection()
			TextProcessingSettingsSection()

			ContextAwarenessSettingsSection()

			SettingsSection("Performance") {
				ComputeUnitSettingsView(whisperKit: whisperKit)
			}

			SettingsSection("System") {
				SettingRow("Launch at Login", description: "Start Whispera automatically when you log in")
				{
					Toggle("Launch at Login", isOn: $launchAtStartup)
						.labelsHidden()
				}
				LaunchAtLoginApprovalRow(launchAtLogin: launchAtLogin)

				ThemeSettingRow()

				MenuBarIconSettingRow()

				AppLanguageSettingRow()

				SettingRow(
					"Window Transparency",
					description: "Adjust transparency level for all windows"
				) {
					Picker(
						"Window Transparency",
						selection: Binding(
							get: { materialStyle },
							set: { newValue in materialStyleRaw = newValue.rawValue }
						)
					) {
						ForEach(MaterialStyle.allCases) { style in
							Text(style.displayName).tag(style)
						}
					}
					.labelsHidden()
					.pickerStyle(.menu)
					.frame(width: 180, alignment: .trailing)
				}

				HStack {
					Text("Setup")
						.font(.body)
					Spacer()
					Button("Show Onboarding Again") {
						showOnboardingAgain()
					}
					.buttonStyle(.bordered)
				}

				if permissionManager.needsPermissions {
					InfoBox(style: .warning) {
						VStack(alignment: .leading, spacing: 8) {
							Text("Required Permissions")
								.font(.headline)

							Text(permissionManager.missingPermissionsDescription)
								.font(.subheadline)

							if !permissionManager.microphonePermissionGranted {
								HStack {
									Text(
										"• Microphone access required for voice recording"
									)
									.font(.caption)
									Spacer()
									Button("Grant Access") {
										Task { await permissionManager.requestMicrophoneAccess() }
									}
									.buttonStyle(.bordered)
									.controlSize(.small)
								}
							}

							if !permissionManager.accessibilityPermissionGranted {
								HStack {
									Text(
										"• Accessibility access required for global shortcuts"
									)
									.font(.caption)
									Spacer()
									Button("Grant Access") {
										permissionManager.requestAccessibilityAccess()
									}
									.buttonStyle(.bordered)
									.controlSize(.small)
								}
							}

							Button("Open System Settings") {
								permissionManager.openSystemSettings()
							}
							.buttonStyle(.borderedProminent)
						}
					}
				}
			}
		}
		.formStyle(.grouped)
		.settingsSwitches()
	}

	@ViewBuilder
	private var storagePane: some View {
		Form {
			// Storage Summary
			SettingsSection("Storage") {
				HStack {
					Text("WhisperKit Models")
						.font(.body)
					Spacer()
					if appLibraryManager.isCalculatingStorage {
						ProgressView()
							.scaleEffect(0.7)
					} else {
						Button("Refresh") {
							Task {
								await appLibraryManager.refreshStorageInfo()
							}
						}
						.buttonStyle(.bordered)
						.controlSize(.small)
					}
				}

				HStack(spacing: 12) {
					Image(systemName: "internaldrive")
						.foregroundColor(.blue)
						.imageScale(.large)
					VStack(alignment: .leading, spacing: 2) {
						Text(appLibraryManager.getStorageSummary())
							.font(.caption)
							.foregroundColor(.secondary)
					}
					Spacer()
					Button("Show in Finder") {
						appLibraryManager.openAppLibraryInFinder()
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
				}

				if appLibraryManager.hasModels {
					HStack(spacing: 8) {
						Button("View Details") {
							showingStorageDetails.toggle()
						}
						.buttonStyle(.bordered)
						.controlSize(.small)

						Button("Clear All Models", role: .destructive) {
							showingClearAllConfirmation = true
							confirmationStep = 0
						}
						.buttonStyle(.bordered)
						.controlSize(.small)
						Spacer()
					}
				}
			}

			SettingsSection("Application Logs") {
				HStack {
					Text("Extended Logging")
						.font(.body)
					Spacer()
					Toggle("Extended Logging", isOn: $enableExtendedLogging)
						.labelsHidden()
				}

				HStack(spacing: 12) {
					Image(systemName: "doc.text")
						.foregroundColor(.purple)
						.imageScale(.large)
					VStack(alignment: .leading, spacing: 2) {
						Text("Debug Logs")
							.font(.subheadline)
							.fontWeight(.medium)
						Text("Size: \(logsSize)")
							.font(.caption)
							.foregroundColor(.secondary)
					}
					Spacer()
					Button("Show in Finder") {
						appLibraryManager.openLogsInFinder()
					}
					.buttonStyle(.bordered)
					.controlSize(.small)

					Button("Clear Logs", role: .destructive) {
						showingClearLogsConfirmation = true
					}
					.buttonStyle(.bordered)
					.controlSize(.small)
				}

				if enableExtendedLogging {
					VStack(alignment: .leading, spacing: 8) {
						Divider()

						LogLevelSettingRow()

						SettingRow(
							"Debug Mode",
							description: "Show the Debug section with a live log viewer (⇧⌘D)"
						) {
							Toggle("Debug Mode", isOn: $debugModeEnabled)
								.labelsHidden()
						}
					}
				}
			}

		}
		.formStyle(.grouped)
		.settingsSwitches()
	}

	@ViewBuilder
	private var liveTranscriptionPane: some View {
		Form {
			// Header
			HStack {
				Text("Live Transcription Settings")
					.font(.headline)
				Spacer()
				GlassBetaElement()
			}

			Text("Customize how the live transcription window appears and behaves")
				.font(.caption)
				.foregroundColor(.secondary)
				.frame(maxWidth: .infinity, alignment: .leading)

			// MARK: - Preview Section
			SettingsSection("Preview") {
				HStack {
					Spacer()
					LiveTranscriptionPreview(
						maxWords: liveTranscriptionMaxWords,
						cornerRadius: liveTranscriptionCornerRadius,
						showEllipsis: liveTranscriptionShowEllipsis
					)
					Spacer()
				}
				.padding(.vertical, 20)
				.background(
					Color.gray.opacity(0.1),
					in: RoundedRectangle(cornerRadius: 8)
				)
			}

			// MARK: - Settings Section
			SettingsSection("Appearance") {
				VStack(alignment: .leading, spacing: 8) {
					HStack {
						Text("Maximum Words to Display")
							.font(.body)
						Spacer()
						Text("\(liveTranscriptionMaxWords)")
							.font(.system(.body, design: .monospaced))
							.foregroundColor(.secondary)
					}

					HStack {
						Slider(
							value: Binding(
								get: { Double(liveTranscriptionMaxWords) },
								set: {
									liveTranscriptionMaxWords = Int($0)
									NSHapticFeedbackManager.defaultPerformer
										.perform(
											.generic, performanceTime: .now)
								}
							),
							in: 1...50,
							step: 1
						)
						TextField(
							"Custom", value: $liveTranscriptionMaxWords, format: .number
						)
						.textFieldStyle(.roundedBorder)
						.frame(width: 60)
					}

					Text("Number of words to show in the transcription window (1-200+)")
						.font(.caption)
						.foregroundColor(.secondary)
				}

				Divider()

				VStack(alignment: .leading, spacing: 8) {
					HStack {
						Text("Window Corner Radius")
							.font(.body)
						Spacer()
						Text("\(Int(liveTranscriptionCornerRadius))")
							.font(.system(.body, design: .monospaced))
							.foregroundColor(.secondary)
					}

					Slider(value: $liveTranscriptionCornerRadius, in: 0...20, step: 1)
						.onChange(of: liveTranscriptionCornerRadius) {
							NSHapticFeedbackManager.defaultPerformer.perform(
								.generic, performanceTime: .now)
						}

					Text("Roundness of the window corners")
						.font(.caption)
						.foregroundColor(.secondary)
				}

				Divider()

				VStack(alignment: .leading, spacing: 8) {
					HStack {
						Text("Maximum Window Width")
							.font(.body)
						Spacer()
						Text("\(Int(liveTranscriptionMaxWidthPercentage * 100))%")
							.font(.system(.body, design: .monospaced))
							.foregroundColor(.secondary)
					}

					Slider(
						value: $liveTranscriptionMaxWidthPercentage, in: 0.3...0.8,
						step: 0.05
					)
					.onChange(of: liveTranscriptionMaxWidthPercentage) {
						NSHapticFeedbackManager.defaultPerformer.perform(
							.generic, performanceTime: .now)
					}

					Text("Maximum width as percentage of screen width")
						.font(.caption)
						.foregroundColor(.secondary)
				}
			}

			SettingsSection("Behavior") {
				SettingRow(
					"Show Ellipsis", description: "Display '...' when text is truncated"
				) {
					Toggle("Show Ellipsis", isOn: $liveTranscriptionShowEllipsis)
						.labelsHidden()
				}
			}

		}
		.formStyle(.grouped)
		.settingsSwitches()
	}

	@ViewBuilder
	private var fileTranscriptionPane: some View {
		Form {
			// MARK: - File Selection Section
			SettingsSection("File Selection") {
				SettingRow(
					"Shortcut",
					description:
						"Use this shortcut to open a file selection dialog for transcription."
				) {
					HStack(spacing: 8) {
						Text(fileSelectionShortcut)
							.font(.system(.body, design: .monospaced))
							.padding(.horizontal, 8)
							.padding(.vertical, 4)
							.background(
								.quaternary,
								in: RoundedRectangle(cornerRadius: 6)
							)
						Button(isRecordingFileShortcut ? "Press keys..." : "Change") {
							if isRecordingFileShortcut {
								stopRecordingFileShortcut()
							} else {
								startRecordingFileShortcut()
							}
						}
						.buttonStyle(.bordered)
						.foregroundColor(isRecordingFileShortcut ? .white : .primary)
						.background(isRecordingFileShortcut ? .blue : Color.clear)
					}
				}
			}

			// MARK: - Transcription Options Section
			SettingsSection("Transcription Options") {
				SettingRow("Default mode") {
					Picker("Default mode", selection: $defaultTranscriptionMode) {
						Text("Plain Text").tag("plain")
						Text("With Timestamps").tag("timestamps")
					}
					.labelsHidden()
					.pickerStyle(.menu)
					.frame(width: 200, alignment: .trailing)
				}

				SettingRow("Show timestamps") {
					Toggle("Show timestamps", isOn: $showTimestamps)
						.labelsHidden()
				}

				if showTimestamps {
					SettingRow("Timestamp format") {
						Picker("Format", selection: $timestampFormat) {
							Text("MM:SS").tag("MM:SS")
							Text("HH:MM:SS").tag("HH:MM:SS")
							Text("Seconds").tag("Seconds")
						}
						.labelsHidden()
						.pickerStyle(.menu)
						.frame(width: 200, alignment: .trailing)
					}
				}
			}

			// MARK: - Network & YouTube Section
			SettingsSection("Network & YouTube") {
				SettingRow("Auto-delete downloaded files") {
					Toggle("Auto-delete downloaded files", isOn: $autoDeleteDownloadedFiles)
						.labelsHidden()
				}

				SettingRow("Save transcription to") {
					Picker("Output", selection: $transcriptionOutput) {
						Text("Clipboard only").tag("clipboard")
						Text("File only").tag("file")
						Text("Both").tag("both")
					}
					.labelsHidden()
					.pickerStyle(MenuPickerStyle())
					.frame(width: 200, alignment: .trailing)
				}

				if transcriptionOutput == "file" || transcriptionOutput == "both" {
					SettingRow("File location") {
						HStack(spacing: 8) {
							Picker("Location", selection: $transcriptionFileLocation) {
								Text("Desktop").tag("Desktop")
								Text("Documents").tag("Documents")
								Text("Downloads").tag("Downloads")
								Text("Custom...").tag("Custom")
							}
							.labelsHidden()
							.pickerStyle(.menu)
							.frame(width: 180, alignment: .trailing)

							if transcriptionFileLocation == "Custom" {
								Button("Choose...") {
									chooseCustomTranscriptionLocation()
								}
								.buttonStyle(.bordered)
								.controlSize(.small)
							}
						}
					}

					if transcriptionFileLocation == "Custom" {
						HStack {
							Text("Current:")
								.font(.caption)
								.foregroundColor(.secondary)
							Text(getCustomTranscriptionPath())
								.font(.caption)
								.foregroundColor(.secondary)
								.lineLimit(1)
								.truncationMode(.middle)
							Spacer()
						}
					}
				}

				SettingRow("YouTube audio quality") {
					Picker("Quality", selection: $youtubeQuality) {
						Text("Low (128kbps)").tag("low")
						Text("Medium (256kbps)").tag("medium")
						Text("High (320kbps)").tag("high")
					}
					.labelsHidden()
					.pickerStyle(.menu)
					.frame(width: 180, alignment: .trailing)
				}

				SettingRow("Max file size (MB)") {
					TextField("Size", value: $maxFileSizeMB, format: .number)
						.textFieldStyle(.roundedBorder)
						.frame(width: 80)
				}
			}

			// MARK: - Supported Formats Section
			SettingsSection("Supported Formats") {
				VStack(alignment: .leading, spacing: 12) {
					ForEach(SupportedFormat.allCases, id: \.self) { format in
						VStack(alignment: .leading, spacing: 4) {
							Text(format.title)
								.font(.subheadline)
								.foregroundColor(.secondary)
							Text(format.formats)
								.font(.caption)
								.foregroundColor(.secondary)
						}
					}
				}
			}

		}
		.formStyle(.grouped)
		.settingsSwitches()
	}

	/// Another surface (the pill's "Add your own…") asked Settings to open on a pane.
	private func applyRequestedPane(_ pane: SettingsPane?) {
		guard let pane else { return }
		selectedPane = pane
	}

	private func loadAvailableModels() {
		guard whisperKit.isInitialized else { return }

		Task {
			do {
				let recommendedModels = whisperKit.getRecommendedModels()
				try await whisperKit.refreshAvailableModels()
				let remoteModels = whisperKit.availableModels
				let downloaded = try await whisperKit.getDownloadedModels()

				// Use Set to automatically handle duplicates
				var allModelsSet = Set<String>()
				allModelsSet.insert(recommendedModels.default)
				allModelsSet.formUnion(recommendedModels.supported)
				allModelsSet.formUnion(remoteModels)

				var allModels = Array(allModelsSet)

				allModels.sort { (lhs, rhs) in
					let lhsDownloaded = downloaded.contains(lhs)
					let rhsDownloaded = downloaded.contains(rhs)

					if lhsDownloaded != rhsDownloaded {
						return lhsDownloaded && !rhsDownloaded
					}

					return WhisperKitTranscriber.getModelPriority(for: lhs)
						< WhisperKitTranscriber.getModelPriority(for: rhs)
				}

				await MainActor.run {
					self.availableModels = allModels

					// Sync selectedModel with current loaded model if one exists
					if let currentModel = whisperKit.currentModel, allModels.contains(currentModel) {
						selectedModel = currentModel
						whisperKit.selectedModel = currentModel
					} else if selectedModel.isEmpty || !allModels.contains(selectedModel) {
						// Set default selection if none set or invalid
						if let smallModel = allModels.first(where: {
							$0.contains("small") && !$0.contains(".en")
						}) {
							selectedModel = smallModel
							whisperKit.selectedModel = smallModel
						} else if let firstModel = allModels.first {
							selectedModel = firstModel
							whisperKit.selectedModel = firstModel
						}
					}
				}
			} catch {
				AppLogger.shared.general.error("Failed to load models: \(error)")
				await MainActor.run {
					errorMessage = String(
						localized: "Failed to load available models: \(error.localizedDescription)")
					showingError = true
				}
			}
		}
	}

	private func startRecording() {
		stopRecordingMouseButton()
		isRecordingShortcut = true
		modifierRecording = ModifierOnlyRecording()
		ShortcutRecorderGate.shared.end(shortcutRecorderToken)
		shortcutRecorderToken = ShortcutRecorderGate.shared.begin()

		eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
			if self.isRecordingShortcut, !SyntheticKeyEvent.isSelfPosted(event) {
				if event.type == .flagsChanged {
					if let key = self.modifierRecording.flagsChanged(
						keyCode: event.keyCode, flags: event.modifierFlags)
					{
						self.globalShortcut = key.rawValue
						self.stopRecording()
					}
					return event
				}
				self.modifierRecording.keyDown()
				let shortcut = self.formatKeyEvent(event)
				if !shortcut.isEmpty {
					self.stopRecording()
					if let conflict = WhisperaShortcutRegistry.conflict(for: shortcut, assigningTo: .dictation) {
						self.rejectShortcut(shortcut, conflict: conflict)
					} else {
						self.globalShortcut = shortcut
					}
				}
				return nil
			}
			return event
		}
	}

	private func rejectShortcut(_ shortcut: String, conflict: String) {
		AppLogger.shared.general.info("Refused shortcut \(shortcut): already used by \(conflict)")
		shortcutRejection = String(localized: "\(shortcut) is already used by another Whispera shortcut (\(conflict)).")
	}

	private func stopRecording() {
		isRecordingShortcut = false
		ShortcutRecorderGate.shared.end(shortcutRecorderToken)
		shortcutRecorderToken = nil
		if let monitor = eventMonitor {
			NSEvent.removeMonitor(monitor)
			eventMonitor = nil
		}
	}

	private func startRecordingMouseButton() {
		stopRecording()
		stopRecordingMouseButton()
		isRecordingMouseButton = true
		mouseRecorderToken = ShortcutRecorderGate.shared.begin()
		let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
		let handle: (NSEvent) -> Bool = { event in
			guard self.isRecordingMouseButton else { return false }
			switch MouseButtonRecording(buttonNumber: event.buttonNumber) {
			case .record(let trigger):
				self.globalShortcut = trigger.storedValue
				self.stopRecordingMouseButton()
				return true
			case .ignore:
				// Left and right clicks keep working; clicking the recorder button again cancels
				return false
			}
		}
		if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
			handle(event) ? nil : event
		}) {
			mouseRecorderMonitors.append(local)
		}
		if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in
			_ = handle(event)
		}) {
			mouseRecorderMonitors.append(global)
		}
	}

	private func stopRecordingMouseButton() {
		isRecordingMouseButton = false
		ShortcutRecorderGate.shared.end(mouseRecorderToken)
		mouseRecorderToken = nil
		mouseRecorderMonitors.forEach { NSEvent.removeMonitor($0) }
		mouseRecorderMonitors = []
	}

	private func startRecordingFileShortcut() {
		isRecordingFileShortcut = true
		ShortcutRecorderGate.shared.end(fileShortcutRecorderToken)
		fileShortcutRecorderToken = ShortcutRecorderGate.shared.begin()

		fileShortcutEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
			if self.isRecordingFileShortcut {
				let shortcut = self.formatKeyEvent(event)
				if !shortcut.isEmpty {
					self.stopRecordingFileShortcut()
					if let conflict = WhisperaShortcutRegistry.conflict(for: shortcut, assigningTo: .fileSelection) {
						self.rejectShortcut(shortcut, conflict: conflict)
					} else {
						self.fileSelectionShortcut = shortcut
					}
				}
				return nil
			}
			return event
		}
	}

	private func stopRecordingFileShortcut() {
		isRecordingFileShortcut = false
		ShortcutRecorderGate.shared.end(fileShortcutRecorderToken)
		fileShortcutRecorderToken = nil
		if let monitor = fileShortcutEventMonitor {
			NSEvent.removeMonitor(monitor)
			fileShortcutEventMonitor = nil
		}
	}

	private func formatKeyEvent(_ event: NSEvent) -> String {
		DictationShortcutFormatter.format(keyCode: event.keyCode, modifiers: event.modifierFlags) ?? ""
	}

	private func switchToModel(_ modelName: String) async {
		do {
			try await whisperKit.switchModel(to: modelName)
			AppLogger.shared.general.info("Successfully switched to model: \(modelName)")
		} catch is CancellationError {
			// The download was cancelled from the menu bar; the picker goes back to the model in use
			AppLogger.shared.general.info("Switch to model \(modelName) was cancelled")
			if let current = whisperKit.currentModel, current != selectedModel {
				whisperKit.selectedModel = current
				selectedModel = current
			}
		} catch {
			AppLogger.shared.general.error("Failed to switch to model \(modelName): \(error)")
			await MainActor.run {
				errorMessage = String(
					localized: "Failed to switch to model \(modelName): \(error.localizedDescription)")
				showingError = true
			}
		}
	}

	/// "None" and "Custom" are choices rather than system sound names, so only they are translated.
	static func soundDisplayName(_ sound: String) -> String {
		switch sound {
		case "None": return String(localized: "None")
		case "Custom": return String(localized: "Custom")
		default: return sound
		}
	}

	private func getAvailableSounds() -> [String] {
		return [
			"None",
			"Basso",
			"Blow",
			"Bottle",
			"Frog",
			"Funk",
			"Glass",
			"Hero",
			"Morse",
			"Ping",
			"Pop",
			"Purr",
			"Sosumi",
			"Submarine",
			"Tink",
			FeedbackSoundSettings.customSoundName,
		]
	}

	private func setLaunchAtStartup(_ enabled: Bool) {
		if let message = launchAtLogin.setEnabled(enabled) {
			errorMessage = message
			showingError = true
			launchAtLogin.refresh()
		}
	}

	private func previewSound(start: Bool) {
		FeedbackSoundPlayer.shared.play(start: start)
	}

	private func checkLaunchAtStartupStatus() {
		launchAtLogin.refresh()
	}

	private func showOnboardingAgain() {
		OnboardingReview.open()
	}

	private func showLLMSettings() {
		showingLLMSettings = true
	}

	private func showToolsSettings() {
		showingToolsSettings = true
	}

	private func showSafetySettings() {
		showingSafetySettings = true
	}

	private func showLiveTranscriptionInfo() {
		// Close existing window if open
		liveTranscriptionInfoWindow?.close()

		let contentView = LiveTranscriptionInfoView(onClose: {
			self.liveTranscriptionInfoWindow?.close()
			self.liveTranscriptionInfoWindow = nil
		})
		let hostingView = NSHostingView(rootView: contentView)

		let window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 500, height: 600),
			styleMask: [.titled, .closable, .miniaturizable],
			backing: .buffered,
			defer: false
		)

		window.title = String(localized: "Live Transcription Information")
		window.contentView = hostingView
		window.center()
		window.makeKeyAndOrderFront(nil)
		window.isReleasedWhenClosed = false

		// Store reference
		liveTranscriptionInfoWindow = window
	}

	private func getModelStatusText() -> String {
		if whisperKit.isDownloadingModel {
			let name = whisperKit.downloadingModelName ?? String(localized: "model")
			return String(localized: "Downloading \(name)...")
		} else if whisperKit.isModelLoading {
			return String(localized: "Loading \(selectedModel)...")
		}
		return ""
	}

	private func getCurrentModelStatusText() -> String {
		switch whisperKit.modelState.lowercased() {
		case "unloading": return String(localized: "Unloading")
		case "unloaded": return String(localized: "Unloaded")
		case "loading": return String(localized: "Loading")
		case "loaded": return String(localized: "Loaded")
		case "prewarming": return String(localized: "Specializing")
		case "prewarmed": return String(localized: "Specialized")
		case "downloading": return String(localized: "Downloading")
		case "downloaded": return String(localized: "Downloaded")
		default: return whisperKit.modelState
		}
		//        if whisperKit.isDownloadingModel {
		//            return "Downloading..."
		//        } else if whisperKit.isModelLoading {
		//            return "Loading..."
		//        } else if whisperKit.isModelLoaded {
		//            if let currentModel = whisperKit.currentModel {
		//                let cleanName = currentModel.replacingOccurrences(of: "openai_whisper-", with: "")
		//                // Check if the currently selected model differs from the loaded model
		//                if let selectedModel = whisperKit.selectedModel, selectedModel != currentModel {
		//                    return "Loaded: \(cleanName) (different model selected)"
		//                }
		//                return "Loaded: \(cleanName)"
		//            } else {
		//                return "Model loaded"
		//            }
		//        } else if whisperKit.isInitialized {
		//			return !whisperKit.isCurrentModelLoaded() ? "Different model selected" : "No model loaded"
		//        } else {
		//            return "Initializing..."
		//        }
	}

	private func getModelStatusIcon() -> String {
		switch getModelStatusColor() {
		case .green: return "checkmark.circle.fill"
		case .orange: return "exclamationmark.circle.fill"
		default: return "circle"
		}
	}

	private func getModelStatusColor() -> Color {
		if whisperKit.isDownloadingModel || whisperKit.isModelLoading {
			return .orange
		} else if whisperKit.isModelLoaded {
			// Check if selected model matches current model
			if let selectedModel = whisperKit.selectedModel, let currentModel = whisperKit.currentModel {
				return selectedModel == currentModel ? .green : .orange
			}
			return whisperKit.isCurrentModelLoaded() ? .green : .orange
		} else {
			return .secondary
		}
	}

	// On-disk footprint of the active model, read from the AppLibraryManager scan
	// (no synchronous disk I/O in the view body). Gives the cut model-size indicator
	// a real home in Settings, where only RAM was previously shown.
	private var currentModelDiskSize: String? {
		let name = whisperKit.currentModel ?? whisperKit.selectedModel ?? selectedModel
		guard !name.isEmpty else { return nil }
		return appLibraryManager.downloadedModels.first { $0.name == name }?.sizeFormatted
	}

	private func getMemoryUsage() -> Int {
		// Simple memory usage calculation
		let task = mach_task_self_
		var info = mach_task_basic_info()
		var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4

		let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
			$0.withMemoryRebound(to: integer_t.self, capacity: 1) {
				task_info(task, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
			}
		}

		if kerr == KERN_SUCCESS {
			return Int(info.resident_size) / 1024 / 1024  // Convert to MB
		} else {
			return 0
		}
	}

	private func updateLogsSize() {
		Task {
			let (_, formatted) = await appLibraryManager.getLogsSize()
			await MainActor.run {
				logsSize = formatted.isEmpty ? String(localized: "No logs") : formatted
			}
		}
	}

	private func chooseCustomTranscriptionLocation() {
		let panel = NSOpenPanel()
		panel.canChooseFiles = false
		panel.canChooseDirectories = true
		panel.allowsMultipleSelection = false
		panel.prompt = String(localized: "Choose Transcription Folder")
		panel.message = String(localized: "Select where transcription files should be saved")

		if panel.runModal() == .OK {
			if let url = panel.url {
				customTranscriptionPath = url.path
			}
		}
	}

	private func getCustomTranscriptionPath() -> String {
		if customTranscriptionPath.isEmpty {
			return String(localized: "No folder selected")
		}
		return customTranscriptionPath
	}
}

// MARK: - Live Transcription Preview Component
struct LiveTranscriptionPreview: View {
	let maxWords: Int
	let cornerRadius: CGFloat
	let showEllipsis: Bool

	private let sampleText = "The quick brown fox jumps over the lazy dog and runs through the forest"

	// Renders through the same PillWordFlow + pillChrome the real live-words
	// window uses, so this preview can never drift from what Settings promises.
	private var displayWords: [String] {
		Array(sampleText.split(separator: " ").map(String.init).suffix(maxWords))
	}

	private var hasHiddenWords: Bool {
		showEllipsis && sampleText.split(separator: " ").count > maxWords
	}

	var body: some View {
		PillWordFlow(words: displayWords, showEllipsis: hasHiddenWords)
			.padding(.horizontal, PillSpacing.md)
			.padding(.vertical, PillSpacing.sm)
			.pillChrome(cornerRadius: cornerRadius)
	}
}

// MARK: - Live Transcription Info View
struct LiveTranscriptionInfoView: View {
	let onClose: () -> Void

	var body: some View {
		VStack(spacing: 0) {
			// Header
			HStack {
				VStack(alignment: .leading, spacing: 4) {
					HStack(spacing: 8) {
						Image(systemName: "waveform")
							.font(.title2)
							.foregroundColor(.blue)
						Text("Live Transcription Mode")
							.font(.title2)
							.fontWeight(.semibold)
						GlassBetaElement()
					}
					Text("Real-time speech to text")
						.font(.subheadline)
						.foregroundColor(.secondary)
				}

				Button {
					onClose()
				} label: {
					Image(systemName: "xmark.circle.fill")
						.font(.title2)
						.foregroundColor(.secondary)
				}
				.buttonStyle(.plain)
			}
			.padding(20)

			Divider()

			ScrollView {
				VStack(alignment: .leading, spacing: 20) {
					// Current Limitations
					VStack(alignment: .leading, spacing: 12) {
						HStack(spacing: 8) {
							Image(systemName: "exclamationmark.triangle.fill")
								.foregroundColor(.orange)
							Text("Current Limitations")
								.font(.headline)
						}

						VStack(alignment: .leading, spacing: 8) {
							Label {
								VStack(alignment: .leading, spacing: 2) {
									Text("Text Preview Positioning")
										.font(.subheadline)
										.fontWeight(.medium)
									Text(
										"May not position correctly in non-native apps (Chrome, VSCode, Electron apps). Falls back to last mouse click position."
									)
									.font(.caption)
									.foregroundColor(.secondary)
								}
							} icon: {
								Image(systemName: "cursor.rays")
									.foregroundColor(.orange)
							}
						}
						.padding(12)
						.background(Color.orange.opacity(0.1))
						.cornerRadius(8)
					}

					// Keyboard Shortcut Conflicts
					VStack(alignment: .leading, spacing: 12) {
						HStack(spacing: 8) {
							Image(systemName: "keyboard.badge.ellipsis")
								.foregroundColor(.purple)
							Text("Keyboard Shortcut Conflicts")
								.font(.headline)
						}

						VStack(alignment: .leading, spacing: 8) {
							Text("Your global shortcut may conflict with app-specific shortcuts:")
								.font(.subheadline)

							VStack(alignment: .leading, spacing: 6) {
								Label(
									"⌃A navigates to specific locations in Xcode",
									systemImage: "chevron.left.slash.chevron.right"
								)
								.font(.caption)
								Label("⌘Space opens Spotlight search", systemImage: "magnifyingglass")
									.font(.caption)
								Label("⌥⌘D opens Dock preferences", systemImage: "dock.rectangle")
									.font(.caption)
							}
							.padding(.leading, 8)

							Text("Tip: Choose less common combinations like ⌃⌥W or ⌘⇧R")
								.font(.caption)
								.foregroundColor(.secondary)
								.padding(.top, 4)
						}
						.padding(12)
						.background(Color.purple.opacity(0.1))
						.cornerRadius(8)
					}

					// Single-key shortcuts note
					VStack(alignment: .leading, spacing: 12) {
						HStack(spacing: 8) {
							Image(systemName: "hand.tap.fill")
								.foregroundColor(.blue)
							Text("Alternative: Single-Key Shortcuts")
								.font(.headline)
						}

						VStack(alignment: .leading, spacing: 8) {
							Text(
								"To avoid conflicts with other apps, record Right ⌘, Right ⌥, Right ⌃, Right ⇧ or Fn (Globe) on its own as the Global Shortcut in General. Hold it to talk with Push to Talk, or tap it to start and stop."
							)
							.font(.subheadline)
							.foregroundColor(.secondary)
							.fixedSize(horizontal: false, vertical: true)
						}
						.padding(12)
						.background(Color.blue.opacity(0.1))
						.cornerRadius(8)
					}

					// Development status
					HStack(spacing: 6) {
						Image(systemName: "hammer.fill")
							.font(.caption)
							.foregroundColor(.secondary)
						Text("This feature is in active development and improvements are coming soon.")
							.font(.caption)
							.foregroundColor(.secondary)
					}
					.padding(.top, 8)
				}
				.padding(20)
			}
		}
		.frame(width: 500, height: 600)
		.background(Color(NSColor.windowBackgroundColor))
	}
}
