// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// The day a peer's pre-shared key was set.
///
/// In wg-quick text it is a comment line under the key, which every other
/// WireGuard client ignores, so a config keeps working everywhere:
///
///     PresharedKey = …
///     # PresharedKeyCreated = 2026-12-18
///
/// Only the day is kept: the user's calendar date, Gregorian whatever
/// calendar they have chosen, held as midnight UTC on that date so it doesn't
/// shift when the device changes time zone. See DESIGN-preshared-keys.md.
public enum PreSharedKeyDate {

    /// The name used in the comment line.
    public static let commentKey = "PresharedKeyCreated"

    /// How days are held: dates at midnight UTC.
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// The day `date` falls on in the current time zone.
    public static func day(of date: Date) -> Date {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = .current
        return calendar.date(from: local.dateComponents([.year, .month, .day], from: date)) ?? date
    }

    /// Whole days from `day` to the day `now` falls on; never negative.
    public static func daysOld(_ day: Date, now: Date = Date()) -> Int {
        let days = calendar.dateComponents([.day], from: day, to: self.day(of: now)).day ?? 0
        return max(days, 0)
    }

    /// A day for display in the user's language, e.g. "Dec 18, 2026".
    public static func displayString(for day: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.timeZone = calendar.timeZone
        return formatter.string(from: day)
    }

    /// `YYYY-MM-DD`.
    public static func string(from date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    /// Parses `YYYY-MM-DD`, rejecting days that don't exist such as 2026-02-30.
    public static func date(from string: String) -> Date? {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else {
            return nil
        }
        let calendar = self.calendar
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return date
    }

    /// The comment line for `date`, without a line break.
    public static func commentLine(for date: Date) -> String {
        return "# \(commentKey) = \(string(from: date))"
    }

    /// The date in a `# PresharedKeyCreated = YYYY-MM-DD` line, or nil for any
    /// other line, including a malformed one: a comment never fails an import.
    /// A date after `now`'s day, from a clock or time zone ahead of this one,
    /// becomes today.
    public static func date(fromCommentLine line: Substring, now: Date = Date()) -> Date? {
        var text = line.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("#") else { return nil }
        text.removeFirst()
        guard let equals = text.firstIndex(of: "=") else { return nil }
        let key = text[..<equals].trimmingCharacters(in: .whitespaces)
        guard key.caseInsensitiveCompare(commentKey) == .orderedSame else { return nil }
        let value = text[text.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        guard let date = date(from: value) else { return nil }
        return min(date, day(of: now))
    }

    /// `peers` with their key dates settled for saving, given the peers saved
    /// before (`nil` for a new or imported tunnel). Compared by public key:
    ///
    /// - No key: no date.
    /// - Same key as before: the date written in the text, else the earlier
    ///   one. Removing the comment does not forget the date.
    /// - New or changed key: the date written in the text if it differs from
    ///   the earlier one (an import, or a date typed in the text editor);
    ///   otherwise today. A date left over from the old key is replaced.
    public static func stamped(_ peers: [PeerConfiguration], previous: [PeerConfiguration]?, now: Date = Date()) -> [PeerConfiguration] {
        let today = day(of: now)
        return peers.map { peer in
            var peer = peer
            guard let key = peer.preSharedKey else {
                peer.preSharedKeyCreated = nil
                return peer
            }
            let old = previous?.first { $0.publicKey == peer.publicKey }
            if let old = old, old.preSharedKey == key {
                peer.preSharedKeyCreated = peer.preSharedKeyCreated ?? old.preSharedKeyCreated
            } else if let written = peer.preSharedKeyCreated, written != old?.preSharedKeyCreated {
                peer.preSharedKeyCreated = min(written, today)
            } else {
                peer.preSharedKeyCreated = today
            }
            return peer
        }
    }
}

extension TunnelConfiguration {

    /// A copy whose key dates are settled for saving; see `PreSharedKeyDate.stamped`.
    public func stampingPreSharedKeyDates(previous: TunnelConfiguration?, now: Date = Date()) -> TunnelConfiguration {
        let peers = PreSharedKeyDate.stamped(self.peers, previous: previous?.peers, now: now)
        let configuration = TunnelConfiguration(name: name, interface: interface, peers: peers)
        configuration.onDemandRules = onDemandRules
        return configuration
    }

    /// Whether every peer has the same key date in both. Key dates are left
    /// out of `==`, which decides whether a running tunnel must restart.
    public func hasSamePreSharedKeyDates(as other: TunnelConfiguration) -> Bool {
        let dates = Dictionary(peers.map { ($0.publicKey, $0.preSharedKeyCreated) }) { first, _ in first }
        let otherDates = Dictionary(other.peers.map { ($0.publicKey, $0.preSharedKeyCreated) }) { first, _ in first }
        return dates == otherDates
    }
}
