import Foundation
import Security

/// The certificate for the phone's page. Chrome gives a page the motion sensors only over HTTPS. It is made on this
/// Mac, and the private key never leaves the Keychain.
enum Certificate {
    static let name = "Bow and Arrow phone link"
    private static let made = "certificateMade", days = 390.0
    struct Failure: LocalizedError { var errorDescription: String? }

    static func identity() throws -> SecIdentity {
        // A question from the Keychain would interrupt the player. A new certificate is the better answer.
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        let age = Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: made)
        if age > 0, age < (days - 30) * 86400, let old = stored() { return old }
        SecItemDelete([kSecClass: kSecClassCertificate, kSecAttrLabel: name] as CFDictionary)
        SecItemDelete([kSecClass: kSecClassKey, kSecAttrLabel: name, kSecAttrApplicationTag: Data(name.utf8)] as CFDictionary)

        var error: Unmanaged<CFError>?
        let options: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256, kSecAttrLabel: name,
                                        kSecPrivateKeyAttrs: [kSecAttrIsPermanent: true, kSecAttrLabel: name, kSecAttrApplicationTag: Data(name.utf8)] as [CFString: Any]]
        guard let key = SecKeyCreateRandomKey(options as CFDictionary, &error) else { throw Failure(errorDescription: "no key: \(error!.takeRetainedValue().localizedDescription)") }
        let der = try make(key: key, now: Date())
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else { throw Failure(errorDescription: "bad certificate") }
        let added = SecItemAdd([kSecClass: kSecClassCertificate, kSecValueRef: certificate, kSecAttrLabel: name] as CFDictionary, nil)
        guard added == errSecSuccess || added == errSecDuplicateItem else { throw Failure(errorDescription: "Keychain \(added)") }
        var found: SecIdentity?
        let status = SecIdentityCreateWithCertificate(nil, certificate, &found)
        guard status == errSecSuccess, let found, works(found) else { throw Failure(errorDescription: "Keychain \(status)") }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: made)
        return found
    }

    private static func stored() -> SecIdentity? {
        var item: CFTypeRef?, found: SecIdentity?
        guard SecItemCopyMatching([kSecClass: kSecClassCertificate, kSecAttrLabel: name, kSecReturnRef: true] as CFDictionary, &item) == errSecSuccess, let item,
              SecIdentityCreateWithCertificate(nil, item as! SecCertificate, &found) == errSecSuccess, let found, works(found) else { return nil }
        return found
    }
    /// After an update of the app, the Keychain may keep the old key from it.
    private static func works(_ identity: SecIdentity) -> Bool {
        var key: SecKey?
        guard SecIdentityCopyPrivateKey(identity, &key) == errSecSuccess, let key else { return false }
        return SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, Data("test".utf8) as CFData, nil) != nil
    }

    // MARK: X.509

    /// A certificate signed by its own key.
    static func make(key: SecKey, now: Date) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let open = SecKeyCopyPublicKey(key), let point = SecKeyCopyExternalRepresentation(open, &error) as Data? else { throw Failure(errorDescription: "no public key") }
        let utc = DateFormatter(); utc.locale = Locale(identifier: "en_US_POSIX"); utc.timeZone = TimeZone(identifier: "UTC"); utc.dateFormat = "yyMMddHHmmss'Z'"
        func time(_ d: Date) -> Data { der(0x17, Data(utc.string(from: d).utf8)) }
        let ecdsa = der(0x30, oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))
        let who = der(0x30, der(0x31, der(0x30, oid([0x55, 0x04, 0x03]) + der(0x0C, Data(name.utf8)))))
        let publicKey = der(0x30, der(0x30, oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]) + oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07])) + der(0x03, Data([0]) + point))
        let names = der(0x30, oid([0x55, 0x1D, 0x11]) + der(0x04, der(0x30, der(0x82, Data("bowandarrow.local".utf8)))))
        let use = der(0x30, oid([0x55, 0x1D, 0x25]) + der(0x04, der(0x30, oid([0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x01]))))
        let serial = Data([0x01] + (0..<8).map { _ in UInt8.random(in: 0...255) })
        let body = der(0x30, der(0xA0, der(0x02, Data([2]))) + der(0x02, serial) + ecdsa + who
                       + der(0x30, time(now.addingTimeInterval(-86400)) + time(now.addingTimeInterval(days * 86400))) + who + publicKey + der(0xA3, der(0x30, names + use)))
        guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, body as CFData, &error) as Data? else { throw Failure(errorDescription: "no signature") }
        return der(0x30, body + ecdsa + der(0x03, Data([0]) + signature))
    }
    private static func oid(_ bytes: [UInt8]) -> Data { der(0x06, Data(bytes)) }
    private static func der(_ tag: UInt8, _ body: Data) -> Data {
        let n = body.count
        return Data([tag] + (n < 128 ? [UInt8(n)] : n < 256 ? [0x81, UInt8(n)] : [0x82, UInt8(n >> 8), UInt8(n & 255)])) + body
    }
}
