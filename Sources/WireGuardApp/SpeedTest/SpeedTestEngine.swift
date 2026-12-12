// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// App-facing error for a failed speed test run.
struct SpeedTestError: WireGuardAppError {
    let message: String

    var alertText: AlertText {
        return (tr("speedTestAlertTestFailedTitle"), message)
    }
}

/// Orchestrates a speed test run: picks the right client for the server kind,
/// gathers network metadata in parallel with the test, and persists the
/// combined result to `SpeedTestResultsStore` on success.
final class SpeedTestEngine {

    static let shared = SpeedTestEngine()

    private(set) var isRunning = false

    private var iperfClient: Iperf3Client?
    private var httpClient: HTTPSpeedTestClient?
    private var networkContext: SpeedTestNetworkContext?
    private var wasCancelled = false

    private init() {}

    /// Seconds each phase runs before measuring starts, so TCP slow start
    /// doesn't drag the average down.
    static let warmupSeconds = 2

    /// Pause between the download and upload phases. iperf3 serves one test at
    /// a time and needs a moment to wrap the first one up.
    private static let pauseBetweenPhases = 0.5

    /// What one single-direction phase measured.
    private struct PhaseOutcome {
        var bytes: Int64
        var seconds: Double
        var latencyMs: Double?
        var retransmits: Int?
        var congestionControl: String?

        var mbps: Double {
            return seconds > 0 ? Double(bytes) * 8 / seconds / 1_000_000 : 0
        }
    }

    func start(server: SpeedTestServer,
               direction: SpeedTestDirection,
               durationSeconds: Int,
               parallelStreams: Int,
               activeTunnelName: String?,
               onProgress: @escaping (SpeedTestProgress) -> Void,
               completion: @escaping (Result<SpeedTestResult, SpeedTestError>) -> Void) {
        guard !isRunning else { return }
        isRunning = true
        wasCancelled = false
        networkContext = nil

        // Keep the metadata timeout inside the shortest test duration so the
        // context is (almost) always captured before the run completes.
        SpeedTestMetadataCollector.collect(timeout: 5) { [weak self] context in
            self?.networkContext = context
        }

        let fail: (String) -> Void = { [weak self] message in
            guard let self = self else { return }
            self.isRunning = false
            completion(.failure(SpeedTestError(message: message)))
        }

        // Build the combined result from whichever phases ran, and persist it.
        let store: (_ download: PhaseOutcome?, _ upload: PhaseOutcome?) -> Void = { [weak self] download, upload in
            guard let self = self else { return }
            self.isRunning = false
            let context = self.networkContext ?? SpeedTestNetworkContext()
            let result = SpeedTestResult(
                id: UUID(),
                date: Date(),
                serverName: server.name,
                serverHost: server.endpointDescription,
                serverKind: server.kind,
                direction: direction,
                requestedDurationSeconds: durationSeconds,
                actualDurationSeconds: (download?.seconds ?? 0) + (upload?.seconds ?? 0),
                downloadMbps: download?.mbps,
                uploadMbps: upload?.mbps,
                downloadBytes: download?.bytes,
                uploadBytes: upload?.bytes,
                networkType: context.networkType,
                wifiSSID: context.wifiSSID,
                carrierName: context.carrierName,
                radioTechnology: context.radioTechnology,
                locationDescription: context.locationDescription,
                latitude: context.latitude,
                longitude: context.longitude,
                activeTunnelName: activeTunnelName,
                parallelStreams: parallelStreams,
                latencyMs: download?.latencyMs ?? upload?.latencyMs,
                downloadRetransmits: download?.retransmits,
                serverCongestionControl: download?.congestionControl
            )
            SpeedTestResultsStore.append(result)
            completion(.success(result))
        }

        switch direction {
        case .download:
            runPhase(server: server, direction: .download, durationSeconds: durationSeconds, parallelStreams: parallelStreams, onProgress: onProgress) { result in
                switch result {
                case .failure(let error): fail(error.message)
                case .success(let download): store(download, nil)
                }
            }
        case .upload:
            runPhase(server: server, direction: .upload, durationSeconds: durationSeconds, parallelStreams: parallelStreams, onProgress: onProgress) { result in
                switch result {
                case .failure(let error): fail(error.message)
                case .success(let upload): store(nil, upload)
                }
            }
        case .bidirectional:
            // Download, then upload, as two single-direction tests. Each
            // direction gets the whole link to itself, which is what a speed
            // test is expected to report; iperf3's concurrent bidirectional
            // mode has the two directions (and their ACKs) compete.
            runPhase(server: server, direction: .download, durationSeconds: durationSeconds, parallelStreams: parallelStreams, onProgress: { progress in
                var progress = progress
                progress.overallFraction /= 2
                onProgress(progress)
            }) { [weak self] downloadResult in
                switch downloadResult {
                case .failure(let error):
                    fail(error.message)
                case .success(let download):
                    DispatchQueue.main.asyncAfter(deadline: .now() + SpeedTestEngine.pauseBetweenPhases) {
                        guard let self = self else { return }
                        if self.wasCancelled {
                            fail(tr("speedTestErrorCancelled"))
                            return
                        }
                        self.runPhase(server: server, direction: .upload, durationSeconds: durationSeconds, parallelStreams: parallelStreams, onProgress: { progress in
                            // Carry the finished download figure so the UI shows both.
                            var progress = progress
                            progress.overallFraction = 0.5 + progress.overallFraction / 2
                            progress.downloadMbps = download.mbps
                            onProgress(progress)
                        }) { uploadResult in
                            switch uploadResult {
                            case .failure(let error): fail(error.message)
                            case .success(let upload): store(download, upload)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Runs a single-direction test with the right client for the server kind.
    private func runPhase(server: SpeedTestServer,
                          direction: SpeedTestDirection,
                          durationSeconds: Int,
                          parallelStreams: Int,
                          onProgress: @escaping (SpeedTestProgress) -> Void,
                          completion: @escaping (Result<PhaseOutcome, SpeedTestError>) -> Void) {
        switch server.kind {
        case .iperf3:
            let client = Iperf3Client(configuration: Iperf3Client.Configuration(
                host: server.host,
                port: server.port,
                direction: direction,
                durationSeconds: durationSeconds,
                warmupSeconds: SpeedTestEngine.warmupSeconds,
                parallelStreams: parallelStreams
            ))
            iperfClient = client
            client.start(onProgress: onProgress, completion: { [weak self] result in
                self?.iperfClient = nil
                switch result {
                case .success(let summary):
                    let isDownload = direction == .download
                    completion(.success(PhaseOutcome(
                        bytes: isDownload ? summary.downloadBytes : summary.uploadBytes,
                        seconds: isDownload ? summary.downloadSeconds : summary.uploadSeconds,
                        latencyMs: summary.latencyMs,
                        retransmits: isDownload ? summary.retransmits : nil,
                        congestionControl: isDownload ? summary.congestionControl : nil
                    )))
                case .failure(let error):
                    completion(.failure(SpeedTestError(message: SpeedTestEngine.message(forIperfError: error))))
                }
            })
        case .openSpeedTest:
            let client = HTTPSpeedTestClient(configuration: HTTPSpeedTestClient.Configuration(
                server: server,
                direction: direction,
                durationSeconds: durationSeconds,
                warmupSeconds: SpeedTestEngine.warmupSeconds,
                parallelConnections: parallelStreams
            ))
            httpClient = client
            client.start(onProgress: onProgress, completion: { [weak self] result in
                self?.httpClient = nil
                switch result {
                case .success(let summary):
                    completion(.success(PhaseOutcome(
                        bytes: direction == .download ? summary.downloadBytes : summary.uploadBytes,
                        seconds: summary.durationSeconds
                    )))
                case .failure(let error):
                    completion(.failure(SpeedTestError(message: SpeedTestEngine.message(forHTTPError: error))))
                }
            })
        }
    }

    func cancel() {
        wasCancelled = true
        iperfClient?.cancel()
        httpClient?.cancel()
    }

    var lastRunWasCancelled: Bool {
        return wasCancelled
    }

    private static func message(forIperfError error: Iperf3Client.ClientError) -> String {
        switch error {
        case .invalidEndpoint:
            return tr("speedTestErrorInvalidEndpoint")
        case .connectionFailed(let detail):
            return tr(format: "speedTestErrorConnectionFailed (%@)", detail)
        case .connectionLost(let detail):
            return tr(format: "speedTestErrorConnectionLost (%@)", detail)
        case .serverBusy:
            return tr("speedTestErrorServerBusy")
        case .protocolError(let detail):
            return tr(format: "speedTestErrorProtocol (%@)", detail)
        case .timedOut:
            return tr("speedTestErrorTimedOut")
        case .cancelled:
            return tr("speedTestErrorCancelled")
        }
    }

    private static func message(forHTTPError error: HTTPSpeedTestClient.ClientError) -> String {
        switch error {
        case .invalidURL:
            return tr("speedTestErrorInvalidEndpoint")
        case .requestFailed(let detail):
            return tr(format: "speedTestErrorConnectionFailed (%@)", detail)
        case .cancelled:
            return tr("speedTestErrorCancelled")
        }
    }
}
