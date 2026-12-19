import AppKit
import EditorCore
import SwiftUI

/// Reusable embedded editor model used inside Files.app for side-by-side New File & Edit workflows.
@MainActor
@Observable
public final class EmbeddedEditorModel {
    public var fileURL: URL?
    public let targetDirectory: URL
    public var filenameDraft: String
    public var isEditingFilename: Bool
    public var text: String
    public var savedText: String
    public var cursorLine: Int = 1
    public var cursorColumn: Int = 1
    public var languageOverride: EditorLanguage?
    public var errorMessage: String?
    public var showUnsavedCloseConfirm = false
    public var copiedPathFeedback = false
    public var editorFocusTrigger: Int = 0
    public var wordWrap = true

    @ObservationIgnored public var onDidSave: ((URL) -> Void)?
    @ObservationIgnored public var onRequestClose: (() -> Void)?
    @ObservationIgnored private var feedbackTask: Task<Void, Never>?

    public init(
        targetDirectory: URL,
        existingFileURL: URL? = nil,
        defaultFilename: String = "untitled.txt"
    ) {
        self.targetDirectory = EditorFileNode.standardize(targetDirectory)
        self.fileURL = existingFileURL.map(EditorFileNode.standardize)
        if let existingFileURL {
            self.filenameDraft = existingFileURL.lastPathComponent
            self.isEditingFilename = false
            let loaded = (try? String(contentsOf: existingFileURL, encoding: .utf8)) ?? ""
            self.text = loaded
            self.savedText = loaded
            self.editorFocusTrigger = 1
        } else {
            self.filenameDraft = defaultFilename
            self.isEditingFilename = true
            self.text = ""
            self.savedText = ""
        }
    }

    public var isDirty: Bool {
        text != savedText || (fileURL == nil && !text.isEmpty)
    }

    public var effectiveLanguage: EditorLanguage {
        if let languageOverride { return languageOverride }
        let firstLine = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
        if let fileURL {
            return EditorLanguage.detect(for: fileURL, firstLine: firstLine)
        }
        return EditorLanguage.detect(filename: filenameDraft, firstLine: firstLine)
    }

    public var displayPath: String {
        let raw = fileURL?.path ?? targetDirectory.appendingPathComponent(filenameDraft).path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if raw.hasPrefix(home + "/") { return "~" + String(raw.dropFirst(home.count)) }
        return raw
    }

    @discardableResult
    public func save() -> Bool {
        let trimmed = filenameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains(":") else {
            errorMessage = "Filename cannot be empty or contain “/” or “:”."
            isEditingFilename = true
            return false
        }

        let destination = fileURL ?? targetDirectory.appendingPathComponent(trimmed)
        if fileURL == nil && FileManager.default.fileExists(atPath: destination.path) {
            errorMessage = "A file named “\(trimmed)” already exists in this folder."
            isEditingFilename = true
            return false
        }

        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: destination, atomically: true, encoding: .utf8)
            fileURL = EditorFileNode.standardize(destination)
            filenameDraft = destination.lastPathComponent
            savedText = text
            isEditingFilename = false
            errorMessage = nil
            onDidSave?(destination)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func saveAndClose() {
        if save() {
            onRequestClose?()
        }
    }

    public func requestClose() {
        if isDirty {
            showUnsavedCloseConfirm = true
        } else {
            onRequestClose?()
        }
    }

    public func discardAndClose() {
        showUnsavedCloseConfirm = false
        onRequestClose?()
    }

    public func copyPath() {
        let raw = fileURL?.path ?? targetDirectory.appendingPathComponent(filenameDraft).path
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(raw, forType: .string)
        copiedPathFeedback = true
        feedbackTask?.cancel()
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.copiedPathFeedback = false
        }
    }
}

public struct EmbeddedEditorView: View {
    @Bindable var model: EmbeddedEditorModel
    let theme: EditorThemePalette

    public init(model: EmbeddedEditorModel, theme: EditorThemePalette) {
        self.model = model
        self.theme = theme
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header bar with inline filename editing, Save, Save & Close, Close
            HStack(spacing: 6) {
                Image(systemName: "doc.text")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.accentColor)

                if model.isEditingFilename {
                    InlineFilenameTextField(
                        text: $model.filenameDraft,
                        theme: theme,
                        autoFocus: true,
                        selectStemOnly: true,
                        onCommit: {
                            model.isEditingFilename = false
                            model.errorMessage = nil
                            model.editorFocusTrigger &+= 1
                        },
                        onCancel: {
                            model.isEditingFilename = false
                            model.editorFocusTrigger &+= 1
                        }
                    )
                    .frame(minWidth: 110, maxWidth: 220, maxHeight: 20)
                    .padding(.horizontal, 6)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(theme.bgColor))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(theme.accentColor.opacity(0.85), lineWidth: 1))
                } else {
                    Button {
                        if model.fileURL == nil {
                            model.isEditingFilename = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(model.filenameDraft)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(theme.fgColor)
                                .lineLimit(1)
                            if model.isDirty {
                                Circle()
                                    .fill(theme.orangeColor)
                                    .frame(width: 6, height: 6)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .help(model.fileURL == nil ? "Click to rename before saving" : model.filenameDraft)
                }

                Spacer(minLength: 8)

                Button {
                    _ = model.save()
                } label: {
                    Text("Save")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.fgColor)
                        .padding(.horizontal, 8)
                        .frame(height: 21)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(theme.bg1Color))
                }
                .buttonStyle(.plain)
                .help("Save (⌘S)")

                Button {
                    model.saveAndClose()
                } label: {
                    Text("Save & Close")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.bgDimColor)
                        .padding(.horizontal, 8)
                        .frame(height: 21)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(theme.accentColor))
                }
                .buttonStyle(.plain)
                .help("Save and restore Files layout (⇧⌘S)")

                Button {
                    model.requestClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.grey2Color)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close Editor (⌘W)")
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(theme.bgDimColor)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.bg3Color.opacity(0.5)).frame(height: 1)
            }

            // Compact path sub-bar
            HStack(spacing: 6) {
                Button {
                    model.copyPath()
                } label: {
                    Image(systemName: model.copiedPathFeedback ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(model.copiedPathFeedback ? theme.greenColor : theme.grey2Color)
                        .frame(width: 20, height: 18)
                }
                .buttonStyle(.plain)
                .help("Copy Path")

                Text(model.displayPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.grey2Color)
                    .lineLimit(1)
                    .truncationMode(.head)

                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(theme.bg1Color.opacity(0.55))
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.bg3Color.opacity(0.45)).frame(height: 1)
            }

            if let errorMessage = model.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.redColor)
                    Text(errorMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.redColor)
                        .lineLimit(1)
                    Spacer()
                    Button("Dismiss") { model.errorMessage = nil }
                        .font(.system(size: 10.5))
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(theme.redColor.opacity(0.12))
            }

            // Main editor surface (numbered lines + live syntax highlighting)
            CodeTextView(
                text: $model.text,
                language: model.effectiveLanguage,
                theme: theme,
                fontSize: 12.5,
                wordWrap: model.wordWrap,
                focusTrigger: model.editorFocusTrigger,
                onCursorChange: { line, col in
                    model.cursorLine = line
                    model.cursorColumn = col
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            // Status bar
            HStack(spacing: 10) {
                Text("Ln \(model.cursorLine), Col \(model.cursorColumn)")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(theme.grey2Color)

                Text("\(EditorTextMetrics.lineCount(in: model.text)) lines")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(theme.grey2Color)

                Spacer()

                Menu {
                    Button("Auto-Detect") { model.languageOverride = nil }
                    Divider()
                    ForEach(EditorLanguage.allCases) { lang in
                        Button(lang.displayName) { model.languageOverride = lang }
                    }
                } label: {
                    Text(model.effectiveLanguage.displayName)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.fgColor.opacity(0.8))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Text(model.isDirty ? "Unsaved" : "Saved")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(model.isDirty ? theme.orangeColor : theme.greenColor)
            }
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(theme.bgDimColor.opacity(0.75))
            .overlay(alignment: .top) {
                Rectangle().fill(theme.bg3Color.opacity(0.45)).frame(height: 1)
            }
        }
        .background(theme.bgColor)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.accentColor.opacity(0.65), lineWidth: 1.25)
        )
        .confirmationDialog(
            "Unsaved Changes",
            isPresented: $model.showUnsavedCloseConfirm,
            titleVisibility: .visible
        ) {
            Button("Save & Close") { model.saveAndClose() }
            Button("Discard Changes", role: .destructive) { model.discardAndClose() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Save “\(model.filenameDraft)” before closing?")
        }
    }
}
