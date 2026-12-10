import Foundation
import CryptoKit
import CommonCrypto
import Security

// Password-encrypted files, not a sync or messaging service. No keys leave this process.
enum BackupEncryption {
    static let format = "locked-in-encrypted-backup"
    static let iterations = 600_000
    static let maxEncryptedBytes = 70_000_000
    static let maxPlaintextBytes = 50_000_000
    private static let aad = Data("LOCKED IN encrypted backup v1".utf8)
    private struct Envelope: Codable {
        var format: String
        var version: Int
        var kdf: String
        var iterations: Int
        var salt: String
        var iv: String
        var ciphertext: String
    }
    enum Failure: LocalizedError {
        case password, invalidFile, cannotOpen, random
        var errorDescription: String? {
            switch self {
            case .password: "Use a password of at least 12 characters and no more than 1,024 UTF-8 bytes."
            case .invalidFile: "This encrypted backup has an unsupported format or exceeds the size limit."
            case .cannotOpen: "The password is incorrect or the encrypted backup was changed. Your current data has not changed."
            case .random: "Secure encryption is unavailable. No backup was created."
            }
        }
    }
    static func isEncrypted(_ data: Data) -> Bool {
        struct Marker: Decodable { var format: String? }
        return (try? JSONDecoder().decode(Marker.self, from: data).format) == format
    }
    static func encrypt(_ plaintext: Data, password: String) throws -> Data {
        guard password.unicodeScalars.count >= 12, password.utf8.count <= 1024,
              !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.password }
        guard plaintext.count <= maxPlaintextBytes else { throw Failure.invalidFile }
        var salt = Data(count: 16)
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard status == errSecSuccess else { throw Failure.random }
        let key = try deriveKey(password: password, salt: salt)
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
        let envelope = Envelope(format: format, version: 1, kdf: "PBKDF2-SHA256", iterations: iterations,
            salt: salt.base64EncodedString(), iv: Data(box.nonce).base64EncodedString(),
            ciphertext: (box.ciphertext + box.tag).base64EncodedString())
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }
    static func decrypt(_ encrypted: Data, password: String) throws -> Data {
        guard encrypted.count <= maxEncryptedBytes, !password.isEmpty, password.utf8.count <= 1024,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: encrypted),
              envelope.format == format, envelope.version == 1, envelope.kdf == "PBKDF2-SHA256",
              envelope.iterations == iterations,
              envelope.salt.count == 24, envelope.iv.count == 16,
              let salt = Data(base64Encoded: envelope.salt), salt.count == 16,
              let iv = Data(base64Encoded: envelope.iv), iv.count == 12,
              let combined = Data(base64Encoded: envelope.ciphertext), combined.count >= 16,
              combined.count <= maxPlaintextBytes + 16 else { throw Failure.invalidFile }
        do {
            let key = try deriveKey(password: password, salt: salt)
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv), ciphertext: combined.dropLast(16), tag: combined.suffix(16))
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch { throw Failure.cannotOpen }
    }
    private static func deriveKey(password: String, salt: Data) throws -> SymmetricKey {
        let bytes = Array(password.utf8)
        var output = Data(count: 32)
        let result = bytes.withUnsafeBytes { secret in salt.withUnsafeBytes { saltBytes in output.withUnsafeMutableBytes { derived in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret.baseAddress!.assumingMemoryBound(to: CChar.self), bytes.count,
                saltBytes.baseAddress!.assumingMemoryBound(to: UInt8.self), salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                derived.baseAddress!.assumingMemoryBound(to: UInt8.self), 32)
        } } }
        guard result == kCCSuccess else { throw Failure.random }
        return SymmetricKey(data: output)
    }
}
