import AppKit
import MarkdownUI
import SwiftUI
import UniformTypeIdentifiers

private struct ScratchpadAlert: Identifiable {
	let id = UUID()
	let title: String
	let message: String
}

struct ScratchpadView: View {
	@Bindable var controller: ScratchpadWindowController
	@State private var query = ""
	@State private var pendingDelete: ScratchpadNote?
	@State private var alert: ScratchpadAlert?
	@State private var showsPreview = false

	private var store: ScratchpadStore { controller.store }

	private var visibleNotes: [ScratchpadNote] {
		ScratchpadText.filter(store.sortedNotes, query: query)
	}

	private var selectedNote: ScratchpadNote? {
		controller.selectedNoteID.flatMap(store.note(id:))
	}

	var body: some View {
		NavigationSplitView {
			sidebar
				.navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
		} detail: {
			detail
		}
		.searchable(text: $query, placement: .sidebar, prompt: Text("Search notes"))
		.toolbar { toolbarContent }
		.alert(
			Text("Delete this note?"),
			isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
			presenting: pendingDelete
		) { note in
			Button("Delete", role: .destructive) { delete(note) }
			Button("Cancel", role: .cancel) {}
		} message: { note in
			Text("\"\(note.title)\" will be removed. This can't be undone.")
		}
		.alert(
			Text(alert?.title ?? ""),
			isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } }),
			presenting: alert
		) { _ in
			Button("OK", role: .cancel) {}
		} message: { alert in
			Text(alert.message)
		}
		.onChange(of: store.lastError?.localizedDescription) { _, message in
			guard let message else { return }
			alert = ScratchpadAlert(title: String(localized: "Scratchpad"), message: message)
			store.lastError = nil
		}
		.onAppear {
			if let message = store.lastError?.localizedDescription {
				alert = ScratchpadAlert(title: String(localized: "Scratchpad"), message: message)
				store.lastError = nil
			}
		}
	}

	// MARK: - Sidebar

	private var sidebar: some View {
		List(selection: $controller.selectedNoteID) {
			ForEach(visibleNotes) { note in
				row(note)
					.tag(note.id)
					.contextMenu { noteMenu(note) }
			}
		}
		.overlay {
			if visibleNotes.isEmpty {
				Text(query.isEmpty ? "No notes yet" : "No matching notes")
					.foregroundStyle(.secondary)
			}
		}
		.accessibilityIdentifier("scratchpadNoteList")
	}

	private func row(_ note: ScratchpadNote) -> some View {
		VStack(alignment: .leading, spacing: 2) {
			HStack(spacing: 4) {
				if note.isPinned {
					Image(systemName: "pin.fill")
						.font(.caption2)
						.foregroundStyle(.orange)
						.accessibilityLabel(Text("Pinned"))
				}
				Text(verbatim: note.title)
					.lineLimit(1)
					.font(.body.weight(.medium))
			}
			Text(note.updatedAt, format: .relative(presentation: .named))
				.font(.caption)
				.foregroundStyle(.secondary)
		}
		.padding(.vertical, 2)
	}

	@ViewBuilder
	private func noteMenu(_ note: ScratchpadNote) -> some View {
		Button(note.isPinned ? "Unpin" : "Pin") { store.togglePin(id: note.id) }
		Button("Copy") { copy(note) }
		Button("Export as Markdown…") { export(note) }
		Divider()
		Button("Delete…", role: .destructive) { pendingDelete = note }
	}

	// MARK: - Detail

	@ViewBuilder
	private var detail: some View {
		if let note = selectedNote {
			if showsPreview {
				ScrollView {
					Markdown(note.body)
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(20)
						.textSelection(.enabled)
				}
			} else {
				ScratchpadEditor(
					noteID: note.id,
					text: Binding(
						get: { store.note(id: note.id)?.body ?? "" },
						set: { store.update(id: note.id, body: $0) }),
					controller: controller
				)
				.accessibilityIdentifier("scratchpadEditor")
			}
		} else {
			VStack(spacing: 12) {
				Image(systemName: "note.text")
					.font(.system(size: 36))
					.foregroundStyle(.secondary)
				Text("Select a note or start a new one")
					.foregroundStyle(.secondary)
				Button("New Note") { controller.newNote() }
					.keyboardShortcut("n")
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
	}

	// MARK: - Toolbar

	@ToolbarContentBuilder
	private var toolbarContent: some ToolbarContent {
		ToolbarItemGroup(placement: .primaryAction) {
			Button {
				controller.newNote()
			} label: {
				Label("New Note", systemImage: "square.and.pencil")
			}
			.keyboardShortcut("n")
			.help("New note")
			.accessibilityIdentifier("scratchpadNewNote")

			Button {
				if !controller.newNoteFromLastDictation() {
					alert = ScratchpadAlert(
						title: String(localized: "No dictation yet"),
						message: String(localized: "Dictate something first, then make a note from it."))
				}
			} label: {
				Label("New Note from Last Dictation", systemImage: "text.badge.plus")
			}
			.help("New note from last dictation")
			.accessibilityIdentifier("scratchpadNoteFromLast")

			Button {
				controller.toggleDictation()
			} label: {
				Label(
					controller.isDictating ? "Stop Dictating" : "Dictate",
					systemImage: controller.isDictating ? "stop.circle.fill" : "mic")
			}
			.help("Dictate into this note")
			.disabled(controller.audioManager == nil)
			.accessibilityIdentifier("scratchpadDictate")

			if let note = selectedNote {
				Button {
					store.togglePin(id: note.id)
				} label: {
					Label(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin")
				}
				.help(note.isPinned ? "Unpin note" : "Pin note")

				Button {
					showsPreview.toggle()
				} label: {
					Label(showsPreview ? "Edit" : "Preview", systemImage: showsPreview ? "pencil" : "eye")
				}
				.help("Preview Markdown")

				Menu {
					Button("Copy Note") { copy(note) }
					Button("Export as Markdown…") { export(note) }
					Divider()
					Toggle("Keep Window on Top", isOn: $controller.isFloating)
					Divider()
					Button("Delete Note…", role: .destructive) { pendingDelete = note }
				} label: {
					Label("More", systemImage: "ellipsis.circle")
				}
				.accessibilityIdentifier("scratchpadMoreMenu")
			} else {
				Toggle(isOn: $controller.isFloating) {
					Label("Keep Window on Top", systemImage: "macwindow.on.rectangle")
				}
				.help("Keep window on top")
			}
		}
	}

	// MARK: - Actions

	private func copy(_ note: ScratchpadNote) {
		ClipboardWriter.write(note.body, to: .general, transient: false)
	}

	private func export(_ note: ScratchpadNote) {
		let panel = NSSavePanel()
		panel.nameFieldStringValue = ScratchpadText.exportFileName(for: note)
		panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
		panel.canCreateDirectories = true
		guard panel.runModal() == .OK, let url = panel.url else { return }
		do {
			try ScratchpadText.markdown(for: note).write(to: url, atomically: true, encoding: .utf8)
		} catch {
			AppLogger.shared.general.error("Scratchpad export failed: \(error.localizedDescription)")
			alert = ScratchpadAlert(
				title: String(localized: "Export failed"), message: error.localizedDescription)
		}
	}

	private func delete(_ note: ScratchpadNote) {
		if controller.selectedNoteID == note.id {
			controller.selectedNoteID = visibleNotes.first { $0.id != note.id }?.id
		}
		store.delete(id: note.id)
	}
}

/// Plain-text note editor. An NSTextView rather than TextEditor so dictation can be inserted
/// at the caret with undo, the way typed text would be.
struct ScratchpadEditor: NSViewRepresentable {
	let noteID: UUID
	@Binding var text: String
	let controller: ScratchpadWindowController

	func makeCoordinator() -> Coordinator { Coordinator(self) }

	func makeNSView(context: Context) -> NSScrollView {
		let scrollView = NSTextView.scrollableTextView()
		guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
		textView.delegate = context.coordinator
		textView.isRichText = false
		textView.allowsUndo = true
		textView.font = .systemFont(ofSize: NSFont.systemFontSize + 1)
		textView.textContainerInset = NSSize(width: 16, height: 16)
		textView.isAutomaticQuoteSubstitutionEnabled = false
		textView.isAutomaticDashSubstitutionEnabled = false
		textView.string = text
		context.coordinator.noteID = noteID
		controller.editor = textView
		DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
		return scrollView
	}

	func updateNSView(_ scrollView: NSScrollView, context: Context) {
		guard let textView = scrollView.documentView as? NSTextView else { return }
		context.coordinator.parent = self
		controller.editor = textView
		if context.coordinator.noteID != noteID {
			context.coordinator.noteID = noteID
			textView.string = text
			textView.undoManager?.removeAllActions()
			textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
			textView.window?.makeFirstResponder(textView)
		} else if textView.string != text, !context.coordinator.isEditing {
			// The note changed outside the editor, e.g. a dictation appended to it
			textView.string = text
		}
	}

	final class Coordinator: NSObject, NSTextViewDelegate {
		var parent: ScratchpadEditor
		var noteID: UUID?
		var isEditing = false

		init(_ parent: ScratchpadEditor) {
			self.parent = parent
		}

		func textDidChange(_ notification: Notification) {
			guard let textView = notification.object as? NSTextView else { return }
			isEditing = true
			parent.text = textView.string
			isEditing = false
		}
	}
}
