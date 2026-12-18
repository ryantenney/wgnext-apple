// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import CryptoKit
import Foundation

extension PreSharedKey {

    /// A short code to compare with the server's, to catch a key mistyped on
    /// the way there: the first six hex digits of SHA-256 over the key's
    /// base64 text (44 ASCII bytes, no line break). On the server:
    ///
    ///     wg show wg0 preshared-keys | awk '$1=="<this device's public key>" {printf "%s", $2}' | sha256sum | cut -c1-6
    ///
    /// Six digits reveal nothing useful about a 256-bit key.
    var checkCode: String {
        let digest = SHA256.hash(data: Data(base64Key.utf8))
        return digest.prefix(3).map { String(format: "%02x", $0) }.joined()
    }

    /// The server command above, for this device's public key.
    static func checkCodeCommand(devicePublicKey: String) -> String {
        return "wg show wg0 preshared-keys | awk '$1==\"\(devicePublicKey)\" {printf \"%s\", $2}' | sha256sum | cut -c1-6"
    }
}
