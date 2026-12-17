// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// The kind of speed test server / protocol used to talk to it.
enum SpeedTestServerKind: String, Codable {
    case iperf3
    case openSpeedTest

    var localizedName: String {
        switch self {
        case .iperf3: return tr("speedTestServerKindIperf3")
        case .openSpeedTest: return tr("speedTestServerKindOpenSpeedTest")
        }
    }
}

/// Which way traffic flows during a test, from the device's point of view.
enum SpeedTestDirection: String, Codable, CaseIterable {
    case download
    case upload
    case bidirectional

    var localizedName: String {
        switch self {
        case .download: return tr("speedTestDirectionDownload")
        case .upload: return tr("speedTestDirectionUpload")
        case .bidirectional: return tr("speedTestDirectionBidirectional")
        }
    }
}

/// A saved speed test server. iperf3 servers use host+port only; OpenSpeedTest
/// (HTTP) servers additionally use the TLS flag and download/upload paths.
struct SpeedTestServer: Codable, Equatable {
    var id: UUID
    var name: String
    var kind: SpeedTestServerKind
    var host: String
    var port: UInt16
    var useTLS: Bool
    var downloadPath: String
    var uploadPath: String
    var isBuiltIn: Bool

    init(id: UUID = UUID(),
         name: String,
         kind: SpeedTestServerKind,
         host: String,
         port: UInt16? = nil,
         useTLS: Bool = false,
         downloadPath: String = "/downloading",
         uploadPath: String = "/upload",
         isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.host = host
        self.port = port ?? (kind == .iperf3 ? 5201 : 3000)
        self.useTLS = useTLS
        self.downloadPath = downloadPath
        self.uploadPath = uploadPath
        self.isBuiltIn = isBuiltIn
    }

    var endpointDescription: String {
        return "\(host):\(port)"
    }
}

/// Periodic progress callback payload while a test is running.
struct SpeedTestProgress {
    /// The direction being exercised right now (`.download` or `.upload` for
    /// the engine's single-direction phases).
    var phase: SpeedTestDirection
    /// True while the connections ramp up; these seconds are not measured.
    var isWarmingUp: Bool
    /// Measured seconds elapsed in this phase (0 during warm-up).
    var elapsedSeconds: Double
    var totalSeconds: Double
    /// 0...1 across the whole run, warm-up and every phase included.
    var overallFraction: Double
    var downloadMbps: Double?
    var uploadMbps: Double?
}

/// Turns a growing byte counter into a rate over the trailing `window`
/// seconds, so the live readout can refresh several times a second without
/// jumping around the way a per-tick rate does.
struct SpeedTestRateWindow {
    private var samples = [(time: Double, bytes: Int64)]()
    private let window: Double

    init(window: Double = 1) {
        self.window = window
    }

    mutating func reset(time: Double, bytes: Int64 = 0) {
        samples = [(time, bytes)]
    }

    /// Records the counter at `time` and returns the rate in Mbit/s.
    mutating func rate(time: Double, bytes: Int64) -> Double {
        samples.append((time, bytes))
        // Keep exactly one sample at or beyond the window's far edge.
        while samples.count > 2 && samples[1].time <= time - window {
            samples.removeFirst()
        }
        guard let oldest = samples.first, time > oldest.time else { return 0 }
        return Double(bytes - oldest.bytes) * 8 / (time - oldest.time) / 1_000_000
    }
}

/// A completed test, with the network conditions it ran under.
struct SpeedTestResult: Codable {
    var id: UUID
    var date: Date
    var serverName: String
    var serverHost: String
    var serverKind: SpeedTestServerKind
    var direction: SpeedTestDirection
    var requestedDurationSeconds: Int
    var actualDurationSeconds: Double
    var downloadMbps: Double?
    var uploadMbps: Double?
    var downloadBytes: Int64?
    var uploadBytes: Int64?
    var networkType: String?
    var wifiSSID: String?
    var carrierName: String?
    var radioTechnology: String?
    var locationDescription: String?
    var latitude: Double?
    var longitude: Double?
    var activeTunnelName: String?
    // Added later; absent from results saved by older builds.
    var parallelStreams: Int?
    /// Round trip to the server on the control connection, in milliseconds.
    var latencyMs: Double?
    /// TCP segments the server had to retransmit during the download.
    var downloadRetransmits: Int?
    /// The server's TCP congestion control during the download ("cubic", "bbr", …).
    var serverCongestionControl: String?

    /// A typical TCP payload per segment: 1240 bytes through a tunnel with
    /// the default 1280 MTU, 1448 on plain Ethernet. iperf3 does not report
    /// the real figure, so the retransmit rate is an estimate.
    private static let nominalSegmentBytes = 1300.0

    /// Retransmitted segments as a share of all segments sent, in percent.
    /// A count alone says little: the same 700 is noise in a gigabyte and
    /// heavy loss in ten megabytes.
    var estimatedRetransmitPercent: Double? {
        guard let downloadRetransmits = downloadRetransmits, downloadRetransmits > 0,
              let downloadBytes = downloadBytes, downloadBytes > 0 else { return nil }
        let segments = Double(downloadBytes) / SpeedTestResult.nominalSegmentBytes + Double(downloadRetransmits)
        return Double(downloadRetransmits) / segments * 100
    }

    /// "760 (≈0.8%)", or just the count when there is no rate to give.
    var retransmitsDescription: String? {
        guard let downloadRetransmits = downloadRetransmits else { return nil }
        guard let percent = estimatedRetransmitPercent else { return "\(downloadRetransmits)" }
        let rate = percent < 0.1 ? "<" + String.localizedStringWithFormat("%.1f%%", 0.1) : String.localizedStringWithFormat("≈%.1f%%", percent)
        return "\(downloadRetransmits) (\(rate))"
    }

    /// `networkType` is saved as English text; this is the version to show.
    var networkTypeDescription: String? {
        switch networkType {
        case "Wi-Fi": return tr("tunnelOnDemandWiFi")
        case "Cellular": return tr("tunnelOnDemandCellular")
        case "Wired": return tr("speedTestNetworkTypeWired")
        default: return networkType
        }
    }

    var summaryLine: String {
        var parts = [String]()
        if let downloadMbps = downloadMbps {
            parts.append("↓ " + SpeedTestResult.formatMbps(downloadMbps))
        }
        if let uploadMbps = uploadMbps {
            parts.append("↑ " + SpeedTestResult.formatMbps(uploadMbps))
        }
        return parts.isEmpty ? "—" : parts.joined(separator: "  ")
    }

    /// Date, server, network and tunnel on one line, for list rows.
    func detailLine(dateFormatter: DateFormatter) -> String {
        var parts = [dateFormatter.string(from: date), serverName]
        if let networkType = networkTypeDescription {
            parts.append(networkType)
        }
        if let activeTunnelName = activeTunnelName {
            parts.append(activeTunnelName)
        }
        return parts.joined(separator: " · ")
    }

    static func formatMbps(_ mbps: Double) -> String {
        let components = speedComponents(mbps)
        return components.value + " " + components.unit
    }

    static func formatLatency(_ milliseconds: Double) -> String {
        return String.localizedStringWithFormat(milliseconds < 10 ? "%.1f ms" : "%.0f ms", milliseconds)
    }

    /// Splits a rate into a number with three significant digits and its unit,
    /// so the readout can set the two in different sizes.
    static func speedComponents(_ mbps: Double) -> (value: String, unit: String) {
        // Thresholds sit half a step low so rounding never adds a digit
        // (99.96 reads "100", not "100.0").
        let isGigabit = mbps >= 999.5
        let unit = isGigabit ? "Gbps" : "Mbps"
        let scaled = isGigabit ? mbps / 1000 : mbps
        let value: String
        if scaled >= 99.95 {
            value = String(format: "%.0f", scaled)
        } else if scaled >= 9.995 {
            value = String.localizedStringWithFormat("%.1f", scaled)
        } else {
            value = String.localizedStringWithFormat("%.2f", scaled)
        }
        return (value, unit)
    }
}
