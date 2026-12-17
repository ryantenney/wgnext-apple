// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import XCTest

class KeyGenerationTests: XCTestCase {

    /// Bits that are 0 in every key and bits that are 1 in every key. Over 256
    /// random keys, a random bit lands in either set with probability 2^-255.
    private func constantBits(of keys: [BaseKey]) -> (alwaysZero: [UInt8], alwaysOne: [UInt8]) {
        var seen = [UInt8](repeating: 0, count: 32)
        var common = [UInt8](repeating: 0xff, count: 32)
        for key in keys {
            for (index, byte) in key.rawValue.enumerated() {
                seen[index] |= byte
                common[index] &= byte
            }
        }
        return (seen.map { ~$0 }, common)
    }

    func testPreSharedKeyUsesAllBits() {
        let keys = (0..<256).map { _ in PreSharedKey() }
        XCTAssertEqual(Set(keys.map { $0.rawValue }).count, keys.count)

        let bits = constantBits(of: keys)
        XCTAssertEqual(bits.alwaysZero, [UInt8](repeating: 0, count: 32))
        XCTAssertEqual(bits.alwaysOne, [UInt8](repeating: 0, count: 32))
    }

    func testPrivateKeyIsRandomApartFromCurve25519Clamping() {
        let keys = (0..<256).map { _ in PrivateKey() }
        XCTAssertEqual(Set(keys.map { $0.rawValue }).count, keys.count)

        let bits = constantBits(of: keys)
        var clampedToZero = [UInt8](repeating: 0, count: 32)
        clampedToZero[0] = 0x07
        clampedToZero[31] = 0x80
        var clampedToOne = [UInt8](repeating: 0, count: 32)
        clampedToOne[31] = 0x40
        XCTAssertEqual(bits.alwaysZero, clampedToZero)
        XCTAssertEqual(bits.alwaysOne, clampedToOne)
    }

    func testGeneratedPreSharedKeyRoundTripsThroughBase64() {
        let key = PreSharedKey()
        XCTAssertEqual(key.base64Key.count, 44)
        XCTAssertEqual(PreSharedKey(base64Key: key.base64Key), key)
    }
}
