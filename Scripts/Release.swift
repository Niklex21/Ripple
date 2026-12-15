// Run only on the publishing Mac. The app needs the public key alone.
import CryptoKit
import Foundation
import Security

func stop(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}

let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "io.github.Niklex21.Ripple.update-signing",
    kSecAttrAccount as String: "stable",
]
func releaseKey(initialize: Bool) throws -> Curve25519.Signing.PrivateKey {
    var data: CFTypeRef?
    var lookup = query
    lookup[kSecReturnData as String] = true
    let status = SecItemCopyMatching(lookup as CFDictionary, &data)
    if status == errSecSuccess, let bytes = data as? Data {
        return try Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
    }
    guard initialize && status == errSecItemNotFound else { stop("Release signing key unavailable (\(status)).") }
    let key = Curve25519.Signing.PrivateKey()
    var entry = query
    entry[kSecValueData as String] = key.rawRepresentation
    entry[kSecAttrLabel as String] = "Ripple stable release signing"
    entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { stop("Could not store the new release key.") }
    return key
}

let arguments = CommandLine.arguments.dropFirst()
let initialize = arguments.first == "--initialize"
guard initialize || arguments.count == 1 else { stop("Run Scripts/prepare-update.sh.") }
let info = try Data(contentsOf: URL(fileURLWithPath: "Resources/Info.plist"))
guard let plist = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
    let version = plist["CFBundleShortVersionString"] as? String,
    let number = plist["CFBundleVersion"] as? String, let build = Int(number)
else { stop("Missing release metadata.") }
let pinned = plist["RippleUpdatePublicKey"] as? String
let key = try releaseKey(initialize: initialize && pinned == nil)
let verificationKey = key.publicKey.rawRepresentation.base64EncodedString()
if initialize {
    guard pinned == nil || pinned == verificationKey else { stop("Refusing to replace the pinned key.") }
    print(verificationKey)
    exit(0)
}
guard verificationKey == pinned else { stop("Release key differs from the app’s pinned public key.") }
let archive = try Data(contentsOf: URL(fileURLWithPath: arguments.first!))
let digest = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
let message = Data("Ripple update v1\n\(version)\n\(build)\n\(digest)\n".utf8)
let signature = try key.signature(for: message)
let manifest: [String: Any] = [
    "version": version, "build": build, "sha256": digest, "signature": signature.base64EncodedString(),
]
let encoded = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
FileHandle.standardOutput.write(encoded)
