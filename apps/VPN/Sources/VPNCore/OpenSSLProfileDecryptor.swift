import Foundation

public enum OpenSSLDecryptError: LocalizedError, Equatable, Sendable {
    case opensslNotFound
    case fileReadFailed(String)
    case emptyPassphrase
    case wrongPassphraseOrUnsupportedCipher

    public var errorDescription: String? {
        switch self {
        case .opensslNotFound:
            return "OpenSSL binary was not found on this Mac."
        case .fileReadFailed(let reason):
            return "Could not read encrypted profile: \(reason)"
        case .emptyPassphrase:
            return "Enter a passphrase to decrypt this profile."
        case .wrongPassphraseOrUnsupportedCipher:
            return "Decryption failed. Check the passphrase and ensure this is an OpenSSL AES-256-CBC WireGuard profile."
        }
    }
}

/// Detects and decrypts OpenSSL-encrypted (`Salted__`) WireGuard profile files without leaking passphrases in process arguments.
public enum OpenSSLProfileDecryptor {
    private static let saltedMagic = Data("Salted__".utf8)

    /// Returns true if the file starts with OpenSSL's `Salted__` magic header or carries an `.enc` extension.
    public static func isEncryptedFile(at url: URL) -> Bool {
        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if let prefix = try? handle.read(upToCount: 8), prefix == saltedMagic {
                return true
            }
        }
        return url.pathExtension.lowercased() == "enc"
    }

    public static func isOpenSSLSaltedData(_ data: Data) -> Bool {
        data.count >= 16 && data.prefix(8) == saltedMagic
    }

    public static func locateOpenSSL() -> String? {
        let candidates = [
            "/opt/homebrew/bin/openssl",
            "/usr/local/bin/openssl",
            "/usr/bin/openssl"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    /// Decrypts an OpenSSL salted `.conf.enc` file in memory and validates that it parses as a WireGuard configuration.
    /// The passphrase is sent strictly over `stdin` (`-pass stdin`), never via command-line arguments.
    public static func decryptWireGuardConfig(
        at fileURL: URL,
        passphrase: String,
        opensslPath: String? = nil
    ) throws -> String {
        guard !passphrase.isEmpty else {
            throw OpenSSLDecryptError.emptyPassphrase
        }
        guard let binary = opensslPath ?? locateOpenSSL() else {
            throw OpenSSLDecryptError.opensslNotFound
        }
        guard FileManager.default.isReadableFile(atPath: fileURL.path) else {
            throw OpenSSLDecryptError.fileReadFailed(fileURL.lastPathComponent)
        }

        // Try common OpenSSL enc invocations in order from OWASP 600k PBKDF2-SHA256 to modern defaults and legacy EVP_BytesToKey.
        let argVariants: [[String]] = [
            ["enc", "-d", "-aes-256-cbc", "-pbkdf2", "-iter", "600000", "-md", "sha256", "-pass", "stdin", "-in", fileURL.path],
            ["enc", "-d", "-aes-256-cbc", "-pbkdf2", "-pass", "stdin", "-in", fileURL.path],
            ["enc", "-d", "-aes-256-cbc", "-pbkdf2", "-iter", "100000", "-md", "sha256", "-pass", "stdin", "-in", fileURL.path],
            ["enc", "-d", "-aes-256-cbc", "-pbkdf2", "-iter", "200000", "-md", "sha256", "-pass", "stdin", "-in", fileURL.path],
            ["enc", "-d", "-aes-256-cbc", "-pbkdf2", "-md", "sha512", "-pass", "stdin", "-in", fileURL.path],
            ["enc", "-d", "-aes-256-cbc", "-md", "sha256", "-pass", "stdin", "-in", fileURL.path],
            ["enc", "-d", "-aes-256-cbc", "-md", "md5", "-pass", "stdin", "-in", fileURL.path]
        ]

        for args in argVariants {
            if let plaintext = runOpenSSLDecrypt(binary: binary, arguments: args, passphrase: passphrase),
               (try? WireGuardConfigParser.parseSummary(from: plaintext)) != nil {
                return plaintext
            }
        }

        throw OpenSSLDecryptError.wrongPassphraseOrUnsupportedCipher
    }

    /// Off-main-actor async variant of `decryptWireGuardConfig` so sequential `openssl`
    /// `Process()` invocations never block `@MainActor` or the UI.
    public static func decryptWireGuardConfigAsync(
        at fileURL: URL,
        passphrase: String,
        opensslPath: String? = nil
    ) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            try decryptWireGuardConfig(
                at: fileURL,
                passphrase: passphrase,
                opensslPath: opensslPath
            )
        }.value
    }

    private static func runOpenSSLDecrypt(
        binary: String,
        arguments: [String],
        passphrase: String
    ) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return nil
        }

        if let passData = (passphrase + "\n").data(using: .utf8) {
            stdinPipe.fileHandleForWriting.write(passData)
        }
        try? stdinPipe.fileHandleForWriting.close()

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        _ = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0,
              !outData.isEmpty,
              let text = String(data: outData, encoding: .utf8) else {
            return nil
        }
        return text
    }
}
