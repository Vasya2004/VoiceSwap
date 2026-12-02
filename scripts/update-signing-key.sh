#!/bin/bash
# Creates the Ed25519 key that signs Molvy update manifests. Run once, on your Mac.
#
#   1. The private key is written to the path you give (mode 0600). Store it as the
#      GitHub secret MOLVY_UPDATE_SIGNING_KEY (Settings → Secrets → Actions), then
#      delete the file or keep it in a password manager. Never commit it.
#   2. Paste the printed public key into UPDATE_SIGNING_PUBLIC_KEY_BASE64 in
#      swift/Sources/Molvy/UpdateTrust.swift and ship that build. From then on the
#      app refuses manifests that are unsigned or signed with another key.
set -euo pipefail
OUT="${1:?usage: scripts/update-signing-key.sh <private-key.pem>}"
[[ ! -e "$OUT" ]] || { echo "Refusing to overwrite $OUT" >&2; exit 1; }
umask 077
swift - "$OUT" <<'SWIFT'
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
// PKCS#8 wrapper for a raw Ed25519 seed (RFC 8410), readable by `openssl pkeyutl`.
let prefix: [UInt8] = [0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20]
let der = Data(prefix) + key.rawRepresentation
let pem = "-----BEGIN PRIVATE KEY-----\n" + der.base64EncodedString() + "\n-----END PRIVATE KEY-----\n"
FileManager.default.createFile(atPath: CommandLine.arguments[1], contents: Data(pem.utf8),
                               attributes: [.posixPermissions: 0o600])
print("Public key (paste into UpdateTrust.swift):")
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
echo "Private key written to $OUT"
