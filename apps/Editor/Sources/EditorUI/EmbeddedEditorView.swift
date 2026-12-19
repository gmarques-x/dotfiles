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
    public var text: String {
        didSet {
            if text != oldValue {
                lineCount = EditorTextMetrics.lineCount(in: text)
            }
        }
    }
    public var savedText: String
    public private(set) var lineCount: Int
    public var cursorLine: Int = 1
    public var cursorColumn: Int = 1
    public var languageOverride: EditorLanguage?
    public var errorMessage: String?
    public var loadError: String?
    public var isLoading: Bool = false
    public var showUnsavedCloseConfirm = false
    public var copiedPathFeedback = false
    public var editorFocusTrigger: Int = 0
    public var wordWrap = true

    public var isReadOnly: Bool { loadError != nil }

    @ObservationIgnored public var onDidSave: ((URL) -> Void)?
    @ObservationIgnored public var onRequestClose: (() -> Void)?
    @ObservationIgnored private var feedbackTask: Task<Void, Never>?

    public init(
        targetDirectory: URL,
        existingFileURL: URL? = nil,
        defaultFilename: String = "untitled.txt"
    ) {
        self.targetDirectory = EditorFileNode.standardize(targetDirectory)
        let stdExisting = existingFileURL.map(EditorFileNode.standardize)
        self.fileURL = stdExisting
        if let stdExisting {
            self.filenameDraft = stdExisting.lastPathComponent
            self.isEditingFilename = false
            let fileSize = (try? stdExisting.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            if fileSize > EditorWorkspaceStore.largeFileThresholdBytes {
                self.text = ""
                self.savedText = ""
                self.lineCount = 1
                self.isLoading = true
                Task.detached(priority: .userInitiated) {
                    let loaded = EditorTabModel.readFileSync(at: stdExisting)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.text = loaded.text
                        self.savedText = loaded.text
                        self.lineCount = EditorTextMetrics.lineCount(in: loaded.text)
                        self.loadError = loaded.loadError
                        self.isLoading = false
                    }
                }
            } else {
                let loaded = EditorTabModel.readFileSync(at: stdExisting)
                self.text = loaded.text
                self.savedText = loaded.text
                self.lineCount = EditorTextMetrics.lineCount(in: loaded.text)
                self.loadError = loaded.loadError
            }
            self.editorFocusTrigger = 1
        } else {
            self.filenameDraft = defaultFilename
            self.isEditingFilename = true
            self.text = ""
            self.savedText = ""
            self.lineCount = 1
        }
    }

    public var isDirty: Bool {
        !isReadOnly && !isLoading && (text != savedText || (fileURL == nil && !text.isEmpty))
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
        guard !isReadOnly && !isLoading else {
            errorMessage = loadError ?? (isLoading ? "Document is still loading." : "This file is read-only and cannot be saved.")
            return false
        }

        let trimmed = filenameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains(":") else {
            errorMessage = (trimmed == "." || trimmed == "..")
                ? "Invalid file name."
                : "Filename cannot be empty or contain “/” or “:”."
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
                    .foregroundStyle(theme.accentForegroundColor)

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
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(theme.accentColor.opacity(0.85), lineWidth: 1.5))
                } else {
                    Button {
                        if model.fileURL == nil {
                            model.isEditingFilename = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(model.filenameDraft)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(theme.fgOnBgDimColor)
                                .lineLimit(1)
                            if model.isDirty {
                                Circle()
                                    .fill(theme.statusForegroundColor(for: .orange))
                                    .frame(width: 6, height: 6)
                                    .accessibilityLabel("Unsaved changes")
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .help(model.fileURL == nil ? "Click to rename before saving" : model.filenameDraft)
                }

                Spacer(minLength: 8)

                Button("Save") {
                    _ = model.save()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                .disabled(model.isReadOnly || model.isLoading)
                .help(model.isLoading ? "Loading document…" : (model.isReadOnly ? "Read-only document cannot be saved" : "Save (⌘S)"))

                Button("Save & Close") {
                    model.saveAndClose()
                }
                .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                .disabled(model.isReadOnly || model.isLoading)
                .help(model.isLoading ? "Loading document…" : (model.isReadOnly ? "Read-only document cannot be saved" : "Save and restore Files layout (⇧⌘S)"))

                EmbeddedIconButton(
                    systemImage: "xmark",
                    tooltip: "Close Editor (⌘W)",
                    accessibilityLabel: "Close Editor",
                    isDangerHover: true,
                    theme: theme
                ) {
                    model.requestClose()
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(theme.bgDimColor)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.dividerColor).frame(height: 1)
            }

            // Compact path sub-bar
            HStack(spacing: 6) {
                EmbeddedIconButton(
                    systemImage: model.copiedPathFeedback ? "checkmark" : "doc.on.doc",
                    tooltip: "Copy Path",
                    accessibilityLabel: "Copy File Path",
                    tintOverride: model.copiedPathFeedback ? theme.statusForegroundColor(for: .green) : nil,
                    theme: theme
                ) {
                    model.copyPath()
                }

                Text(model.displayPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(model.displayPath)

                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(theme.bg1Color.opacity(0.55))
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
            }

            if let loadError = model.loadError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                    Text(loadError)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                        .lineLimit(2)
                        .help(loadError)
                    Spacer()
                    DotfilesStatusPill("Read-Only", semantic: .red, systemImage: "lock.fill", theme: theme)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(theme.redColor.opacity(0.14))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.redColor.opacity(0.35)).frame(height: 1)
                }
            } else if let errorMessage = model.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                    Text(errorMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                        .lineLimit(1)
                    Spacer()
                    Button("Dismiss") { model.errorMessage = nil }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(theme.redColor.opacity(0.12))
            }

            // Main editor surface (numbered lines + live syntax highlighting)
            if model.isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("Loading \(model.filenameDraft)…")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.bgColor)
            } else {
                CodeTextView(
                    text: Binding(
                        get: { model.text },
                        set: {
                            guard !model.isReadOnly && !model.isLoading else { return }
                            model.text = $0
                        }
                    ),
                    language: model.effectiveLanguage,
                    theme: theme,
                    fontSize: 12.5,
                    wordWrap: model.wordWrap,
                    isReadOnly: model.isReadOnly || model.isLoading,
                    focusTrigger: model.editorFocusTrigger,
                    onCursorChange: { line, col in
                        model.cursorLine = line
                        model.cursorColumn = col
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }

            // Status bar
            statusBar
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

    private var statusBar: some View {
        let statusLabel: String
        let statusColor: Color
        if model.isLoading {
            statusLabel = "Loading…"
            statusColor = theme.fgMutedColor
        } else if model.isReadOnly {
            statusLabel = "Read-Only"
            statusColor = theme.statusForegroundColor(for: .red)
        } else if model.isDirty {
            statusLabel = "Unsaved"
            statusColor = theme.statusForegroundColor(for: .orange)
        } else if model.fileURL == nil {
            statusLabel = "Untitled"
            statusColor = theme.fgMutedColor
        } else {
            statusLabel = "Saved"
            statusColor = theme.statusForegroundColor(for: .green)
        }

        return HStack(spacing: 10) {
            Text("Ln \(model.cursorLine), Col \(model.cursorColumn)")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(theme.fgMutedColor)

            Text("\(model.lineCount) lines")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(theme.fgMutedColor)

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
                    .foregroundStyle(theme.fgOnBgDimColor)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Syntax language: \(model.effectiveLanguage.displayName)")

            Text(statusLabel)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(statusColor)
        }
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(theme.bgDimColor.opacity(0.82))
        .overlay(alignment: .top) {
            Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
        }
    }
}

private struct EmbeddedIconButton: View {
    let systemImage: String
    let tooltip: String
    let accessibilityLabel: String
    var isDangerHover: Bool = false
    var tintOverride: Color? = nil
    let theme: EditorThemePalette
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tintOverride ?? (hoverModel.isHovered ? theme.fgOnBgDimColor : theme.fgMutedColor))
                .frame(
                    minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                    minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                )
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(
                            hoverModel.isHovered
                                ? (isDangerHover ? theme.redColor.opacity(0.24) : theme.bg2Color.opacity(0.9))
                                : Color.clear
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .help(tooltip)
        .onHover { hoverModel.isHovered = $0 }
    }
}
