import CryptoKit
import Foundation
import Testing
@testable import Ripple

struct UpdateTests {
    let key = Curve25519.Signing.PrivateKey()
    let archive = Data("Ripple source".utf8)

    func manifest(_ version: String = "1.4.0", build: Int = 9) throws -> Data {
        let hash = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        let message = Data("Ripple update v1\n\(version)\n\(build)\n\(hash)\n".utf8)
        let signature = try key.signature(for: message).base64EncodedString()
        let result: [String: Any] = ["version": version, "build": build, "sha256": hash, "signature": signature]
        return try JSONSerialization.data(withJSONObject: result)
    }

    func verify(_ data: Data) throws -> UpdateRelease {
        try UpdateRelease.verify(data, publicKey: key.publicKey.rawRepresentation)
    }

    @Test func signedReleaseIsPinnedAndOnlyUpgrades() throws {
        let update = try verify(manifest())
        #expect(update.isNewer(than: 8))
        #expect(!update.isNewer(than: 0))
        #expect(!update.isNewer(than: 9))
        #expect(!update.isNewer(than: 10))
        #expect(
            update.archiveURL.absoluteString
                == "https://github.com/Niklex21/Ripple/releases/download/v1.4.0/Ripple-source.zip")
        try update.verifyArchive(archive)
        #expect(throws: UpdateFailure.unverified) { try update.verifyArchive(archive + Data([1])) }
    }

    @Test func rejectsInvalidSignaturesAndMetadata() throws {
        let data = try manifest()
        let altered = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "1.4.0", with: "2.4.0").utf8)
        #expect(throws: UpdateFailure.unverified) { try verify(altered) }
        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        #expect(throws: UpdateFailure.unverified) { try UpdateRelease.verify(data, publicKey: other) }
        for invalid in [
            Data(), Data(count: 4097), try manifest("../../../"), try manifest("2.0-beta"), try manifest(build: -1),
        ] {
            #expect(throws: UpdateFailure.unverified) { try verify(invalid) }
        }
    }

    @Test func mismatchedVersionOrNewKeyCannotReplaceClient() throws {
        let update = try verify(manifest())
        let publicKey = key.publicKey.rawRepresentation
        var values = [
            "CFBundleVersion": "9", "CFBundleShortVersionString": "1.4.0",
            "RippleUpdatePublicKey": publicKey.base64EncodedString(),
        ]
        try update.verifyMetadata(values, key: publicKey)
        #expect(throws: UpdateFailure.unverified) { try update.verifyMetadata(values, key: Data()) }
        values["CFBundleVersion"] = "8"
        #expect(throws: UpdateFailure.unverified) { try update.verifyMetadata(values, key: publicKey) }
    }

    @Test @MainActor func checkCadenceSurvivesRestartsAndClockChanges() {
        let now = Date()
        func delay(_ elapsed: Double, last: Int = 9) -> TimeInterval {
            UpdateCenter.delay(now: now, checked: now.addingTimeInterval(-elapsed), build: 9, lastBuild: last)
        }
        #expect(delay(0) == 43200)
        #expect(delay(300) == 42900)
        #expect(delay(43200) == 0)
        #expect(delay(-10) == 0)
        #expect(delay(1, last: 8) == 0)
        #expect(UpdateCenter.delay(now: now, checked: nil, build: 9, lastBuild: 9) == 0)
    }

    @Test @MainActor func previewsNeverFetchOrInstall() {
        let preview = UpdateCenter(defaults: nil)
        preview.start()
        preview.performAction()
        #expect(!preview.busy)
        preview.setAutomatic(false)
        #expect(!preview.automatic)
        preview.setAutomatic(true)
        #expect(preview.automatic && !preview.busy)
    }
}
