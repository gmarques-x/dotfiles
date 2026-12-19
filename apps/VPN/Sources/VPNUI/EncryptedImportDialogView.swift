import DotfilesUI
import SwiftUI
import VPNCore

@MainActor
@Observable
public final class EncryptedImportFormState {
    public var displayName: String
    public var passphrase: String = ""
    public var errorMessage: String?
    public var isPassphraseVisible: Bool = false
    public var isDecrypting: Bool = false

    public init(displayName: String) {
        self.displayName = displayName
    }

    /// Wipes sensitive passphrase material and resets transient form flags.
    public func reset() {
        passphrase = ""
        errorMessage = nil
        isPassphraseVisible = false
        isDecrypting = false
    }
}

/// Native macOS passphrase modal for decrypting OpenSSL `.conf.enc` WireGuard profiles.
public struct EncryptedImportDialogView: View {
    public let fileURL: URL
    public let form: EncryptedImportFormState
    public let themeMonitor: DotfilesThemeMonitor
    public let onImport: (String, String) async -> String?
    public let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        fileURL: URL,
        form: EncryptedImportFormState? = nil,
        themeMonitor: DotfilesThemeMonitor,
        onImport: @escaping (String, String) async -> String?,
        onCancel: @escaping () -> Void
    ) {
        self.fileURL = fileURL
        self.form = form ?? EncryptedImportFormState(
            displayName: WireGuardConfigParser.suggestedDisplayName(from: fileURL)
        )
        self.themeMonitor = themeMonitor
        self.onImport = onImport
        self.onCancel = onCancel
    }

    private var trimmedDisplayName: String {
        form.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        !form.isDecrypting && !form.passphrase.isEmpty && !trimmedDisplayName.isEmpty
    }

    public var body: some View {
        let theme = themeMonitor.palette

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: DotfilesDesignTokens.sectionSpacing) {
                fileSummaryCard(theme: theme)

                if let errorMessage = form.errorMessage {
                    errorBanner(errorMessage, theme: theme)
                }

                credentialsCard(theme: theme)
            }
            .padding(DotfilesDesignTokens.pagePadding)
            .background(theme.bgColor)

            Rectangle()
                .fill(theme.dividerColor)
                .frame(height: 1)

            HStack(spacing: 10) {
                Text("AES-256-CBC · stdin")
                    .font(.caption)
                    .foregroundStyle(theme.fgSubtleColor)

                Spacer()

                Button("Cancel") {
                    form.reset()
                    onCancel()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                .keyboardShortcut(.cancelAction)
                .disabled(form.isDecrypting)

                Button(action: submit) {
                    HStack(spacing: 6) {
                        if form.isDecrypting {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(form.isDecrypting ? "Decrypting…" : "Decrypt & Import")
                    }
                }
                .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .padding(.horizontal, DotfilesDesignTokens.pagePadding)
            .padding(.vertical, 12)
            .background(theme.bgDimColor)
        }
        .animation(DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion), value: form.errorMessage != nil)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func fileSummaryCard(theme: DotfilesThemePalette) -> some View {
        DotfilesCardSurface(theme: theme, padding: 12) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2)
                    .foregroundStyle(theme.accentForegroundColor)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(fileURL.lastPathComponent)
                        .font(.headline)
                        .foregroundStyle(theme.fgOnBg1Color)
                        .lineLimit(1)

                    Text(VPNPaths.prettyPath(fileURL))
                        .font(.caption)
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                DotfilesStatusPill(
                    "OpenSSL",
                    semantic: .aqua,
                    systemImage: "key.fill",
                    theme: theme
                )
            }
        }
    }

    private func errorBanner(_ message: String, theme: DotfilesThemePalette) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(theme.statusForegroundColor(for: .red))
                .accessibilityHidden(true)

            Text(message)
                .font(.callout)
                .foregroundStyle(theme.fgOnBg1Color)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .fill(theme.redColor.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(theme.redColor.opacity(0.45), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    private func credentialsCard(theme: DotfilesThemePalette) -> some View {
        DotfilesCardSurface(theme: theme, padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Profile Name")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.fgMutedColor)

                    VPNFocusableTextField(
                        text: Binding(
                            get: { form.displayName },
                            set: { newValue in
                                form.displayName = newValue
                                form.errorMessage = nil
                            }
                        ),
                        placeholder: "Home Lab",
                        theme: theme,
                        isSecure: false,
                        autoFocus: false,
                        accessibilityLabel: "Profile Name",
                        onSubmit: {
                            if canSubmit {
                                submit()
                            }
                        }
                    )
                    .disabled(form.isDecrypting)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("OpenSSL Passphrase")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.fgMutedColor)

                    VPNFocusableTextField(
                        text: Binding(
                            get: { form.passphrase },
                            set: { newValue in
                                form.passphrase = newValue
                                form.errorMessage = nil
                            }
                        ),
                        placeholder: "Enter decryption passphrase",
                        theme: theme,
                        isSecure: !form.isPassphraseVisible,
                        autoFocus: true,
                        accessibilityLabel: "OpenSSL Passphrase",
                        onSubmit: {
                            if canSubmit {
                                submit()
                            }
                        },
                        trailingAccessory: AnyView(
                            Button {
                                form.isPassphraseVisible.toggle()
                            } label: {
                                Image(systemName: form.isPassphraseVisible ? "eye.slash" : "eye")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(theme.fgMutedColor)
                                    .frame(
                                        minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                                        minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(form.isPassphraseVisible ? "Hide passphrase" : "Show passphrase")
                            .help(form.isPassphraseVisible ? "Hide passphrase" : "Show passphrase")
                            .disabled(form.isDecrypting)
                        )
                    )
                    .disabled(form.isDecrypting)
                }

                Text(guidanceText)
                    .font(.caption)
                    .foregroundStyle(trimmedDisplayName.isEmpty ? theme.statusForegroundColor(for: .orange) : theme.fgMutedColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var guidanceText: String {
        if trimmedDisplayName.isEmpty {
            return "Enter a display name for this VPN profile."
        }
        if form.passphrase.isEmpty {
            return "Enter the OpenSSL passphrase to decrypt this profile. Stored locally in ~/.config/vpn/profiles/ with 0600 permissions."
        }
        return "The decrypted WireGuard configuration is stored locally in ~/.config/vpn/profiles/ with 0600 permissions. Your original encrypted file is never modified."
    }

    private func submit() {
        guard canSubmit else { return }
        form.errorMessage = nil
        form.isDecrypting = true
        let displayName = trimmedDisplayName
        let passphrase = form.passphrase

        Task { @MainActor in
            let err = await onImport(displayName, passphrase)
            form.isDecrypting = false
            if let err {
                form.errorMessage = err
            } else {
                form.reset()
            }
        }
    }
}
