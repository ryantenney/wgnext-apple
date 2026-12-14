// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.
//
// Linux typecheck stand-in for Sources/WireGuardKit/CaptivePortalDetector.swift,
// whose URLSession code does not compile against swift-corelibs-foundation.
// Only the API ConnectionHealthMonitor uses; keep it in step with the real file.

import Foundation

public enum UnderlyingNetworkStatus: Equatable {
    case clear
    case captive
    case offline
}

public final class CaptivePortalDetector {
    public static let defaultProbeURL = URL(string: "http://captive.apple.com/hotspot-detect.html")!

    public init(probeURL: URL = CaptivePortalDetector.defaultProbeURL, timeout: TimeInterval = 5) {}

    public func check(completionHandler: @escaping (UnderlyingNetworkStatus) -> Void) {
        completionHandler(.clear)
    }
}
