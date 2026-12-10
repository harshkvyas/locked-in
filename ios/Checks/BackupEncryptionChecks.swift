import Foundation

@main struct BackupEncryptionChecks {
    static func main() throws {
        var count = 0
        func check(_ value: Bool, _ message: String) { precondition(value, message); count += 1 }
        func rejects(_ action: () throws -> Void) -> Bool { do { try action(); return false } catch { return true } }
        let plain = Data("{\"private\":\"A private completion note 📝\"}".utf8)
        let password = "a long private passphrase"
        let encrypted = try BackupEncryption.encrypt(plain, password: password)
        check(BackupEncryption.isEncrypted(encrypted), "encrypted envelope recognized")
        check(!BackupEncryption.isEncrypted(plain), "legacy plaintext is not misidentified")
        check(try BackupEncryption.decrypt(encrypted, password: password) == plain, "round trip preserves exact bytes")
        check(!String(decoding: encrypted, as: UTF8.self).contains("private completion"), "envelope does not expose plaintext")
        check(rejects { _ = try BackupEncryption.decrypt(encrypted, password: "a wrong passphrase") }, "wrong password rejected")
        check(rejects { _ = try BackupEncryption.encrypt(plain, password: "short") }, "weak password rejected")
        check(rejects { _ = try BackupEncryption.encrypt(plain, password: String(repeating: " ", count: 12)) }, "all whitespace rejected")
        check(rejects { _ = try BackupEncryption.encrypt(plain, password: String(repeating: "x", count: 1025)) }, "oversized password rejected")
        var envelope = try JSONSerialization.jsonObject(with: encrypted) as! [String: Any]
        envelope["iterations"] = 999_999_999
        check(rejects { _ = try BackupEncryption.decrypt(JSONSerialization.data(withJSONObject: envelope), password: password) }, "unbounded KDF work rejected")
        envelope = try JSONSerialization.jsonObject(with: encrypted) as! [String: Any]
        var ciphertext = Data(base64Encoded: envelope["ciphertext"] as! String)!
        ciphertext[0] ^= 1; envelope["ciphertext"] = ciphertext.base64EncodedString()
        check(rejects { _ = try BackupEncryption.decrypt(JSONSerialization.data(withJSONObject: envelope), password: password) }, "modified ciphertext rejected")
        envelope = try JSONSerialization.jsonObject(with: encrypted) as! [String: Any]
        envelope["iv"] = Data(repeating: 0, count: 12).base64EncodedString()
        check(rejects { _ = try BackupEncryption.decrypt(JSONSerialization.data(withJSONObject: envelope), password: password) }, "modified nonce rejected")
        let second = try BackupEncryption.encrypt(plain, password: password)
        check(second != encrypted, "fresh salt and nonce for every export")
        let unicodePassword = "🔒🔒🔒🔒🔒🔒🔒🔒🔒🔒🔒🔒"
        check(try BackupEncryption.decrypt(BackupEncryption.encrypt(plain, password: unicodePassword), password: unicodePassword) == plain, "unicode passwords work")
        let empty = try BackupEncryption.encrypt(Data(), password: password)
        check(try BackupEncryption.decrypt(empty, password: password).isEmpty, "empty payload authenticated")
        print("Passed \(count) native encrypted-backup checks.")
    }
}
