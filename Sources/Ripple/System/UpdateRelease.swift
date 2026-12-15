import CryptoKit
import Foundation

/// A stable release is a signed statement about one source archive. Neither
/// the asset host nor a command is supplied by the network.
struct UpdateRelease: Decodable, Equatable, Sendable {
    let version: String
    let build: Int
    let sha256: String
    let signature: Data

    static let base = "https://github.com/Niklex21/Ripple/releases"
    static let feed = URL(string: base + "/latest/download/ripple-update.json")!
    var archiveURL: URL { URL(string: Self.base + "/download/v\(version)/Ripple-source.zip")! }

    static func verify(_ data: Data, publicKey: Data) throws -> UpdateRelease {
        guard data.count <= 4096,
            let release = try? JSONDecoder().decode(Self.self, from: data),
            release.version.wholeMatch(of: /[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}/) != nil,
            release.build > 0, release.sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil,
            let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
        else { throw UpdateFailure.unverified }
        let message = Data("Ripple update v1\n\(release.version)\n\(release.build)\n\(release.sha256)\n".utf8)
        guard key.isValidSignature(release.signature, for: message) else { throw UpdateFailure.unverified }
        return release
    }

    func verifyArchive(_ data: Data) throws {
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw UpdateFailure.unverified
        }
    }

    func isNewer(than local: Int) -> Bool { local > 0 && build > local }

    func verifyMetadata(_ info: [String: Any], key: Data) throws {
        guard info["CFBundleVersion"] as? String == String(build),
            info["CFBundleShortVersionString"] as? String == version,
            info["RippleUpdatePublicKey"] as? String == key.base64EncodedString()
        else { throw UpdateFailure.unverified }
    }
}

enum UpdateFailure: Error {
    case unverified, unavailable, build, install
    var message: String {
        switch self {
        case .unverified: "Couldn’t verify this release. Update stopped."
        case .unavailable: "Couldn’t reach GitHub. Try again later."
        case .build: "Couldn’t build the update. Check Xcode and your signing identity."
        case .install: "Unable to restart. Close Ripple’s windows and try again."
        }
    }
}

enum UpdateTransport {
    static func fetch(_ url: URL, limit: Int) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 90
        config.timeoutIntervalForRequest = 25
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
            response.url?.scheme == "https", response.expectedContentLength <= limit
        else { throw UpdateFailure.unavailable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw UpdateFailure.unverified }
            data.append(byte)
        }
        return data
    }
}
