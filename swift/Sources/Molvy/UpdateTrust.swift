import MolvyCore
import CryptoKit
import Foundation
import Security

/// Raw Ed25519 public key (base64) that signs release manifests. Empty until the owner runs
/// `scripts/update-signing-key.sh` and pastes the printed public key here; from then on an
/// update whose manifest is unsigned or badly signed is refused.
let UPDATE_SIGNING_PUBLIC_KEY_BASE64 = ""

enum UpdateTrust {
    /// The exact bytes the release workflow signs.
    static func signedMessage(version: String, sha256: String) -> Data {
        Data("molvy-update-v1\n\(version)\n\(sha256.lowercased())\n".utf8)
    }

    static func verifyManifestSignature(_ manifest: MolvyUpdateManifest,
                                        publicKeyBase64: String = UPDATE_SIGNING_PUBLIC_KEY_BASE64) -> Bool {
        guard !publicKeyBase64.isEmpty else { return true }  // signing not set up yet
        guard let keyData = Data(base64Encoded: publicKeyBase64),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let signatureText = manifest.signature,
              let signature = Data(base64Encoded: signatureText) else { return false }
        return key.isValidSignature(signature, for: signedMessage(version: manifest.version, sha256: manifest.sha256))
    }

    /// Team ID of the running app's signature; nil when ad-hoc signed.
    static func runningTeamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Requirement a replacement must meet: once Molvy is signed with a Developer ID, only
    /// an app from the same team may replace it (an ad-hoc or foreign signature is refused).
    static func designatedRequirement(teamIdentifier: String?) -> String? {
        guard let teamIdentifier, !teamIdentifier.isEmpty,
              teamIdentifier.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return "anchor apple generic and identifier \"app.molvy.mac\" and certificate leaf[subject.OU] = \"\(teamIdentifier)\""
    }
}
