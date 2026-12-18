// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// Whether the server accepted a preshared key saved while the tunnel was
/// connected. Saving restarts the tunnel; the decision uses only what the
/// running tunnel reports after it comes back up:
///
/// - A handshake newer than the save: accepted.
/// - Data sent but nothing received, `settleTime` after reconnecting:
///   rejected. Handshake initiations count as sent and responses as
///   received, so this means the server isn't answering.
/// - Nothing sent at all (an idle tunnel), or no answer by `giveUpTime`:
///   unknown, and the check is dropped quietly.
///
/// Rejected isn't final: once the user sets the key on the server, the next
/// handshake turns it into accepted.
///
/// The previous key is kept in memory only, so it can be put back; it is
/// gone once the app quits. See DESIGN-preshared-keys.md.
struct PreSharedKeyCheck {

    enum Verdict: Equatable {
        case waiting
        case accepted
        case rejected
        case unknown
    }

    static let settleTime: TimeInterval = 15
    static let giveUpTime: TimeInterval = 120

    let peer: PublicKey
    /// The key before the save; nil when the save added the first one.
    let previousKey: PreSharedKey?
    let previousCreated: Date?
    let savedAt: Date

    private(set) var hasGoneDown = false
    private(set) var reconnectedAt: Date?
    private(set) var verdict = Verdict.waiting

    init(peer: PublicKey, previousKey: PreSharedKey?, previousCreated: Date?, savedAt: Date = Date()) {
        self.peer = peer
        self.previousKey = previousKey
        self.previousCreated = previousCreated
        self.savedAt = savedAt
    }

    /// Follows the tunnel through the restart the save causes.
    mutating func noteStatus(isActive: Bool, now: Date = Date()) {
        if !isActive {
            hasGoneDown = true
        } else if hasGoneDown && reconnectedAt == nil {
            reconnectedAt = now
        }
    }

    /// Takes a sample of the peer from the running tunnel.
    mutating func update(lastHandshake: Date?, txBytes: UInt64?, rxBytes: UInt64?, now: Date = Date()) {
        guard verdict == .waiting || verdict == .rejected else { return }
        if let reconnectedAt = reconnectedAt {
            if let lastHandshake = lastHandshake, lastHandshake >= savedAt {
                verdict = .accepted
                return
            }
            guard verdict == .waiting else { return }
            if now.timeIntervalSince(reconnectedAt) >= Self.settleTime, (txBytes ?? 0) > 0, (rxBytes ?? 0) == 0 {
                verdict = .rejected
                return
            }
        }
        if now.timeIntervalSince(savedAt) >= Self.giveUpTime {
            verdict = .unknown
        }
    }
}
