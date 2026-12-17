import SwiftUI
import VPNCore

@MainActor
@Observable
public final class EncryptedImportFormState {
    public var displayName: String
    public var passphrase: String = ""
    public var errorMessage: String?

    public init(displayName: String) {
        self.displayName = displayName
    }
}

/// Native macOS passphrase modal for decrypting OpenSSL `.conf.enc` WireGuard profiles.
public struct EncryptedImportDialogView: View {
    public let fileURL: URL
    public let form: EncryptedImportFormState
    public let theme: DotfilesThemePalette
    public let onImport: (String, String) -> String?
    public let onCancel: () -> Void

    public init(
        fileURL: URL,
        form: EncryptedImportFormState? = nil,
        theme: DotfilesThemePalette = .everforestDark,
        onImport: @escaping (String, String) -> String?,
        onCancel: @escaping () -> Void
    ) {
        self.fileURL = fileURL
        self.form = form ?? EncryptedImportFormState(
            displayName: WireGuardConfigParser.suggestedDisplayName(from: fileURL)
        )
        self.theme = theme
        self.onImport = onImport
        self.onCancel = onCancel
    }

    private var canSubmit: Bool {
        !form.passphrase.isEmpty && !form.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "lock.shield.fill")
                            .font(.title2)
                            .foregroundStyle(theme.accentColor)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(fileURL.lastPathComponent)
                                .font(.headline)
                                .lineLimit(1)
                            Text(VPNPaths.prettyPath(fileURL))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        Text("OpenSSL")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }

                if let errorMessage = form.errorMessage {
                    Section {
                        Label {
                            Text(errorMessage)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                        }
                    }
                }

                Section {
                    TextField(
                        "Profile Name",
                        text: Binding(
                            get: { form.displayName },
                            set: { form.displayName = $0 }
                        ),
                        prompt: Text("Home Lab")
                    )

                    SecureField(
                        "OpenSSL Passphrase",
                        text: Binding(
                            get: { form.passphrase },
                            set: { form.passphrase = $0 }
                        ),
                        prompt: Text("Enter decryption passphrase")
                    )
                    .onSubmit {
                        if canSubmit {
                            submit()
                        }
                    }
                } footer: {
                    Text("The decrypted WireGuard configuration is stored locally in ~/.config/vpn/profiles/ with 0600 permissions. Your original encrypted file is never modified.")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(theme.bgColor)

            Divider()
                .overlay(theme.bg2Color)

            HStack {
                Text("AES-256-CBC · stdin")
                    .font(.caption)
                    .foregroundStyle(theme.grey2Color)

                Spacer()

                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button("Decrypt & Import", action: submit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(theme.bgDimColor)
        }
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgColor)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func submit() {
        form.errorMessage = nil
        if let err = onImport(form.displayName, form.passphrase) {
            form.errorMessage = err
        }
    }
}
