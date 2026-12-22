import CryptoKit
import Foundation
import Security

public struct PKCEPair: Equatable, Sendable {
    public let codeVerifier: String
    public let codeChallenge: String
    public let method: String
}

public enum PKCEHelper {
    /// Generates an RFC 7636 PKCE pair using S256 (SHA-256 + base64url without padding).
    public static func generatePair(byteCount: Int = 32) -> PKCEPair {
        let verifier = randomURLSafeString(byteCount: max(32, byteCount))
        return PKCEPair(
            codeVerifier: verifier,
            codeChallenge: codeChallenge(for: verifier),
            method: "S256"
        )
    }

    public static func codeChallenge(for codeVerifier: String) -> String {
        let digest = SHA256.hash(data: Data(codeVerifier.utf8))
        return base64URLEncode(Data(digest))
    }

    public static func randomState(byteCount: Int = 24) -> String {
        randomURLSafeString(byteCount: byteCount)
    }

    public static func randomURLSafeString(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        if status != errSecSuccess {
            for index in bytes.indices {
                bytes[index] = UInt8.random(in: 0...255)
            }
        }
        return base64URLEncode(Data(bytes))
    }

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
