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

    /// The key in groups of four, easier to read out and type on a console.
    var groupedBase64Key: String {
        let text = base64Key
        var groups = [String]()
        var index = text.startIndex
        while index < text.endIndex {
            let end = text.index(index, offsetBy: 4, limitedBy: text.endIndex) ?? text.endIndex
            groups.append(String(text[index..<end]))
            index = end
        }
        return groups.joined(separator: " ")
    }

    /// The server command above, for this device's public key.
    static func checkCodeCommand(devicePublicKey: String) -> String {
        return "wg show wg0 preshared-keys | awk '$1==\"\(devicePublicKey)\" {printf \"%s\", $2}' | sha256sum | cut -c1-6"
    }
}
