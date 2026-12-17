// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation
import Network
import Security

/// A minimal pure-Swift iperf3 client (TCP tests only), speaking the iperf 3.x
/// control protocol:
///
///   1. Connect a control TCP connection and send a 37-byte cookie.
///   2. Server drives a state machine with single-byte state messages:
///      PARAM_EXCHANGE → client sends a length-prefixed JSON parameter blob.
///      CREATE_STREAMS → client opens the data connections (each one sends the
///      same cookie). In bidirectional mode the server treats the first
///      `parallel` accepted connections as client→server streams and the rest
///      as server→client streams, so streams are connected sequentially in
///      that order.
///      TEST_START / TEST_RUNNING → data flows for the configured duration,
///      after which the client sends TEST_END on the control connection.
///      EXCHANGE_RESULTS → client sends its results JSON, then reads the
///      server's. DISPLAY_RESULTS → client replies IPERF_DONE and closes.
///
/// JSON blobs are framed with a 4-byte big-endian length prefix.
///
/// Three server behaviours shape the code below (all checked against iperf
/// 3.16):
///
///   * Stream ids in the results are 1, 3, 4, 5, … and the server aborts the
///     exchange ("stream has an invalid id") if ours don't match.
///   * On TEST_END the server closes every data socket at once. An upload
///     stream still has our data in flight, so that close reaches us as a
///     TCP reset. It is the normal end of an upload, not a failure.
///   * The server drops and recreates its listener between tests, so a
///     second run started straight after the first can be refused briefly.
final class Iperf3Client {

    struct Configuration {
        var host: String
        var port: UInt16
        var direction: SpeedTestDirection
        var durationSeconds: Int
        /// Seconds of traffic before measuring starts, sent to the server as
        /// iperf3's `omit` so both ends skip TCP slow start.
        var warmupSeconds = 0
        var parallelStreams = 4
    }

    struct Summary {
        var downloadBytes: Int64
        var uploadBytes: Int64
        var downloadSeconds: Double
        var uploadSeconds: Double
        /// Round trip on the control connection, in milliseconds.
        var latencyMs: Double?
        /// Segments the server retransmitted on the streams it sent.
        var retransmits: Int?
        /// The TCP congestion control the server used ("cubic", "bbr", …).
        var congestionControl: String?
    }

    enum ClientError: Error {
        case invalidEndpoint
        /// The server could not be reached in the first place.
        case connectionFailed(String)
        /// A connection that was up broke before the measurement finished.
        case connectionLost(String)
        case serverBusy
        case protocolError(String)
        case timedOut
        case cancelled
    }

    // Control-channel states (see iperf_api.h in the reference implementation)
    private static let stateTestStart: Int8 = 1
    private static let stateTestRunning: Int8 = 2
    private static let stateTestEnd: Int8 = 4
    private static let stateParamExchange: Int8 = 9
    private static let stateCreateStreams: Int8 = 10
    private static let stateServerTerminate: Int8 = 11
    private static let stateExchangeResults: Int8 = 13
    private static let stateDisplayResults: Int8 = 14
    private static let stateIperfStart: Int8 = 15
    private static let stateIperfDone: Int8 = 16
    private static let stateAccessDenied: Int8 = -1
    private static let stateServerError: Int8 = -2

    private static let blockSize = 131072
    private static let progressInterval = 0.25
    private static let maxControlConnectAttempts = 6
    private static let controlConnectRetryDelay = 0.5
    /// How long to wait for the server's half of the results exchange before
    /// settling for our own counters.
    private static let resultsTimeout = 5.0

    private final class DataStream {
        let connection: NWConnection
        let isSender: Bool
        var isReady = false
        var bytesTransferred: Int64 = 0
        /// Bytes moved before measuring began (the warm-up).
        var warmupBytes: Int64 = 0

        var measuredBytes: Int64 {
            return bytesTransferred - warmupBytes
        }

        init(connection: NWConnection, isSender: Bool) {
            self.connection = connection
            self.isSender = isSender
        }
    }

    private let configuration: Configuration
    private let queue = DispatchQueue(label: "SpeedTest.Iperf3Client", qos: .userInitiated)
    private let cookie: Data
    private let sendBlock: Data

    private var controlConnection: NWConnection?
    private var controlConnectAttempts = 0
    private var controlIsEstablished = false
    private var cookieSentTime: Double?
    private var latencyMs: Double?
    private var streams = [DataStream]()
    private var pendingStreamCount = 0
    private var isStopped = false
    private var isFinished = false
    private var measuredDuration: Double = 0
    /// When data started flowing (TEST_RUNNING), warm-up included.
    private var runStartTime: Double?
    /// When measuring started: `runStartTime` plus the warm-up.
    private var testStartTime: Double?
    private var intervalTimer: DispatchSourceTimer?
    private var watchdogTimer: DispatchSourceTimer?
    private var warmupWorkItem: DispatchWorkItem?
    private var endWorkItem: DispatchWorkItem?
    private var resultsWorkItem: DispatchWorkItem?
    private var downloadRate = SpeedTestRateWindow()
    private var uploadRate = SpeedTestRateWindow()
    private var serverUploadBytes: Int64?
    private var serverUploadSeconds: Double?
    private var serverRetransmits: Int?
    private var serverCongestionControl: String?
    private var onProgress: ((SpeedTestProgress) -> Void)?
    private var completionHandler: ((Result<Summary, ClientError>) -> Void)?

    init(configuration: Configuration) {
        self.configuration = configuration
        cookie = Iperf3Client.makeCookie()
        sendBlock = Iperf3Client.makeRandomBlock(count: Iperf3Client.blockSize)
    }

    private static func makeCookie() -> Data {
        // 36 random characters from iperf3's base32-ish alphabet plus a NUL terminator
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        var string = ""
        for _ in 0..<36 {
            string.append(alphabet.randomElement()!)
        }
        var data = string.data(using: .ascii)!
        data.append(0)
        return data
    }

    private static func makeRandomBlock(count: Int) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { buffer in
            if let baseAddress = buffer.baseAddress {
                _ = SecRandomCopyBytes(kSecRandomDefault, count, baseAddress)
            }
        }
        return data
    }

    private static func now() -> Double {
        return Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }

    private static func makeParameters() -> NWParameters {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.connectionTimeout = 10
        return NWParameters(tls: nil, tcp: tcpOptions)
    }

    /// iperf3 numbers its streams 1, 3, 4, 5, … (2 is skipped, a quirk it
    /// keeps for compatibility) and matches results by these ids.
    static func streamId(forIndex index: Int) -> Int {
        return index == 0 ? 1 : index + 2
    }

    /// "Connection reset by peer" rather than NWError's
    /// "The operation couldn't be completed. (Network.NWError error 54 …)".
    private static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code):
            return String(cString: strerror(code.rawValue))
        case .dns:
            return tr("speedTestErrorDetailHostNotFound")
        default:
            return error.localizedDescription
        }
    }

    // MARK: - Public API

    func start(onProgress: @escaping (SpeedTestProgress) -> Void,
               completion: @escaping (Result<Summary, ClientError>) -> Void) {
        queue.async {
            self.onProgress = onProgress
            self.completionHandler = completion
            self.startOnQueue()
        }
    }

    func cancel() {
        queue.async {
            self.finish(with: .failure(.cancelled))
        }
    }

    // MARK: - Setup

    private func startOnQueue() {
        guard NWEndpoint.Port(rawValue: configuration.port) != nil else {
            finish(with: .failure(.invalidEndpoint))
            return
        }
        startWatchdog()
        connectControl()
    }

    private func connectControl() {
        guard !isFinished, let port = NWEndpoint.Port(rawValue: configuration.port) else { return }
        controlConnectAttempts += 1

        let connection = NWConnection(host: NWEndpoint.Host(configuration.host), port: port, using: Iperf3Client.makeParameters())
        controlConnection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self = self, let connection = connection,
                  !self.isFinished, connection === self.controlConnection else { return }
            switch state {
            case .ready:
                guard !self.controlIsEstablished else { return }
                self.controlIsEstablished = true
                self.sendRaw(on: connection, data: self.cookie) {
                    self.cookieSentTime = Iperf3Client.now()
                    self.readControlState()
                }
            case .waiting(let error), .failed(let error):
                // NWConnection parks a refused or unreachable connection in
                // .waiting instead of failing it, so both end up here.
                if self.controlIsEstablished {
                    self.controlConnectionLost(Iperf3Client.describe(error))
                } else {
                    self.controlConnectFailed(error)
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func controlConnectFailed(_ error: NWError) {
        // A refusal can be the gap while the server recreates its listener
        // after the previous test; anything else is not worth repeating.
        var isRefusal = false
        if case .posix(let code) = error, code == .ECONNREFUSED {
            isRefusal = true
        }
        guard isRefusal, retryControlConnection() else {
            finish(with: .failure(.connectionFailed(Iperf3Client.describe(error))))
            return
        }
    }

    /// Starts over with a fresh control connection after a short pause, while
    /// attempts remain and no test is under way. Returns false otherwise.
    private func retryControlConnection() -> Bool {
        guard runStartTime == nil, streams.isEmpty,
              controlConnectAttempts < Iperf3Client.maxControlConnectAttempts else { return false }
        controlConnection?.stateUpdateHandler = nil
        controlConnection?.cancel()
        controlConnection = nil
        controlIsEstablished = false
        cookieSentTime = nil
        latencyMs = nil
        queue.asyncAfter(deadline: .now() + Iperf3Client.controlConnectRetryDelay) { [weak self] in
            self?.connectControl()
        }
        return true
    }

    private func controlConnectionLost(_ detail: String) {
        if finishSuccessfullyIfMeasured() { return }
        finish(with: .failure(.connectionLost(detail)))
    }

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(configuration.warmupSeconds + configuration.durationSeconds + 30))
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            if self.finishSuccessfullyIfMeasured() { return }
            self.finish(with: .failure(.timedOut))
        }
        timer.resume()
        watchdogTimer = timer
    }

    // MARK: - Control channel

    private func readControlState() {
        guard let connection = controlConnection else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self, weak connection] data, _, isComplete, error in
            guard let self = self, let connection = connection,
                  !self.isFinished, connection === self.controlConnection else { return }
            if let error = error {
                self.controlConnectionLost(Iperf3Client.describe(error))
                return
            }
            guard let byte = data?.first else {
                if isComplete {
                    self.controlConnectionLost(tr("speedTestErrorDetailServerClosed"))
                }
                return
            }
            if self.latencyMs == nil, let cookieSentTime = self.cookieSentTime {
                // The server answers the cookie with its first state byte.
                self.latencyMs = (Iperf3Client.now() - cookieSentTime) * 1000
            }
            self.handleControlState(Int8(bitPattern: byte))
        }
    }

    private func handleControlState(_ state: Int8) {
        switch state {
        case Iperf3Client.stateParamExchange:
            sendParameters()
        case Iperf3Client.stateCreateStreams:
            connectStreams()
        case Iperf3Client.stateTestStart, Iperf3Client.stateIperfStart:
            readControlState()
        case Iperf3Client.stateTestRunning:
            beginTest()
            readControlState()
        case Iperf3Client.stateExchangeResults:
            exchangeResults()
        case Iperf3Client.stateDisplayResults:
            sendControlState(Iperf3Client.stateIperfDone) {
                self.finish(with: .success(self.makeSummary()))
            }
        case Iperf3Client.stateAccessDenied:
            // iperf3 serves one test at a time. Straight after a previous run
            // the server may still be wrapping that one up, so ask again a
            // few times before reporting it busy.
            if !retryControlConnection() {
                finish(with: .failure(.serverBusy))
            }
        case Iperf3Client.stateServerError, Iperf3Client.stateServerTerminate:
            finish(with: .failure(.protocolError(tr("speedTestErrorDetailServerError"))))
        default:
            // States we don't act on (e.g. TEST_END echoes); keep listening.
            readControlState()
        }
    }

    private func sendControlState(_ state: Int8, then continuation: (() -> Void)? = nil) {
        guard let connection = controlConnection else { return }
        sendRaw(on: connection, data: Data([UInt8(bitPattern: state)])) {
            continuation?()
        }
    }

    private func sendRaw(on connection: NWConnection, data: Data, then continuation: (() -> Void)? = nil) {
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self = self, !self.isFinished else { return }
            if let error = error {
                if self.finishSuccessfullyIfMeasured() { return }
                self.finish(with: .failure(.connectionLost(Iperf3Client.describe(error))))
                return
            }
            continuation?()
        })
    }

    // MARK: - Parameter exchange

    private func sendParameters() {
        var params: [String: Any] = [
            "tcp": true,
            "omit": configuration.warmupSeconds,
            "time": configuration.durationSeconds,
            "parallel": configuration.parallelStreams,
            "len": Iperf3Client.blockSize,
            "pacing_timer": 1000,
            "client_version": "3.16"
        ]
        switch configuration.direction {
        case .download:
            params["reverse"] = true
        case .bidirectional:
            params["bidirectional"] = true
        case .upload:
            break
        }
        guard let json = try? JSONSerialization.data(withJSONObject: params) else {
            finish(with: .failure(.protocolError(tr("speedTestErrorDetailEncodeParameters"))))
            return
        }
        sendLengthPrefixed(json) {
            self.readControlState()
        }
    }

    private func sendLengthPrefixed(_ payload: Data, then continuation: @escaping () -> Void) {
        guard let connection = controlConnection else { return }
        var framed = Data()
        var length = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &length) { framed.append(contentsOf: $0) }
        framed.append(payload)
        sendRaw(on: connection, data: framed, then: continuation)
    }

    // MARK: - Data streams

    private var totalStreamCount: Int {
        return configuration.direction == .bidirectional ? configuration.parallelStreams * 2 : configuration.parallelStreams
    }

    private func streamIsSender(at index: Int) -> Bool {
        switch configuration.direction {
        case .upload:
            return true
        case .download:
            return false
        case .bidirectional:
            // The server assigns its receivers (= our senders) to the first
            // accepted connections, so ours must connect senders-first.
            return index < configuration.parallelStreams
        }
    }

    private func connectStreams() {
        if configuration.direction == .bidirectional {
            // Accept order decides each stream's role on the server.
            connectStream(index: 0, sequentially: true)
            return
        }
        pendingStreamCount = totalStreamCount
        for index in 0..<totalStreamCount {
            connectStream(index: index, sequentially: false)
        }
    }

    private func connectStream(index: Int, sequentially: Bool) {
        if index == totalStreamCount {
            readControlState()
            return
        }
        guard let port = NWEndpoint.Port(rawValue: configuration.port) else {
            finish(with: .failure(.invalidEndpoint))
            return
        }
        let connection = NWConnection(host: NWEndpoint.Host(configuration.host), port: port, using: Iperf3Client.makeParameters())
        let stream = DataStream(connection: connection, isSender: streamIsSender(at: index))
        streams.append(stream)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self = self, !self.isFinished else { return }
            switch state {
            case .ready:
                guard !stream.isReady else { return }
                stream.isReady = true
                self.sendRaw(on: connection, data: self.cookie) {
                    if sequentially {
                        self.connectStream(index: index + 1, sequentially: true)
                    } else {
                        self.pendingStreamCount -= 1
                        if self.pendingStreamCount == 0 {
                            self.readControlState()
                        }
                    }
                }
            case .waiting(let error), .failed(let error):
                self.dataStreamFailed(stream, error: error)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func dataStreamFailed(_ stream: DataStream, error: NWError) {
        // Once measuring has stopped the server closes its end of every
        // stream. On an upload our unread data is still in flight, so the
        // close arrives as ECONNRESET: expected, and the results exchange on
        // the control connection carries on regardless.
        guard !isStopped else { return }
        let detail = Iperf3Client.describe(error)
        finish(with: .failure(stream.isReady ? .connectionLost(detail) : .connectionFailed(detail)))
    }

    // MARK: - Running the test

    private func beginTest() {
        guard runStartTime == nil else { return }
        let now = Iperf3Client.now()
        runStartTime = now
        downloadRate.reset(time: now)
        uploadRate.reset(time: now)

        for stream in streams {
            if stream.isSender {
                sendPump(stream)
            } else {
                receivePump(stream)
            }
        }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Iperf3Client.progressInterval, repeating: Iperf3Client.progressInterval)
        timer.setEventHandler { [weak self] in
            self?.reportProgress()
        }
        timer.resume()
        intervalTimer = timer

        if configuration.warmupSeconds > 0 {
            let warmupItem = DispatchWorkItem { [weak self] in
                self?.beginMeasuring()
            }
            warmupWorkItem = warmupItem
            queue.asyncAfter(deadline: .now() + .seconds(configuration.warmupSeconds), execute: warmupItem)
        } else {
            beginMeasuring()
        }

        let endItem = DispatchWorkItem { [weak self] in
            self?.endTest()
        }
        endWorkItem = endItem
        queue.asyncAfter(deadline: .now() + .seconds(configuration.warmupSeconds + configuration.durationSeconds), execute: endItem)
    }

    private func beginMeasuring() {
        guard testStartTime == nil, !isStopped else { return }
        for stream in streams {
            stream.warmupBytes = stream.bytesTransferred
        }
        testStartTime = Iperf3Client.now()
    }

    private func sendPump(_ stream: DataStream) {
        guard !isStopped, !isFinished else { return }
        stream.connection.send(content: sendBlock, completion: .contentProcessed { [weak self] error in
            guard let self = self, !self.isFinished, error == nil else { return }
            if !self.isStopped {
                stream.bytesTransferred += Int64(self.sendBlock.count)
            }
            self.sendPump(stream)
        })
    }

    private func receivePump(_ stream: DataStream) {
        stream.connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self = self, !self.isFinished else { return }
            if let data = data, !self.isStopped {
                stream.bytesTransferred += Int64(data.count)
            }
            if error == nil && !isComplete {
                self.receivePump(stream)
            }
        }
    }

    private func reportProgress() {
        guard let runStartTime = runStartTime, !isStopped else { return }
        let now = Iperf3Client.now()
        let downloadMbps = downloadRate.rate(time: now, bytes: transferredBytes(sender: false))
        let uploadMbps = uploadRate.rate(time: now, bytes: transferredBytes(sender: true))
        let runSeconds = Double(configuration.warmupSeconds + configuration.durationSeconds)

        let progress = SpeedTestProgress(
            phase: configuration.direction,
            isWarmingUp: testStartTime == nil,
            elapsedSeconds: testStartTime.map { now - $0 } ?? 0,
            totalSeconds: Double(configuration.durationSeconds),
            overallFraction: runSeconds > 0 ? min((now - runStartTime) / runSeconds, 1) : 0,
            downloadMbps: hasReceivers ? downloadMbps : nil,
            uploadMbps: hasSenders ? uploadMbps : nil
        )
        if let onProgress = onProgress {
            DispatchQueue.main.async {
                onProgress(progress)
            }
        }
    }

    private var hasSenders: Bool {
        return configuration.direction != .download
    }

    private var hasReceivers: Bool {
        return configuration.direction != .upload
    }

    private func transferredBytes(sender: Bool) -> Int64 {
        return streams.filter { $0.isSender == sender }.reduce(0) { $0 + $1.bytesTransferred }
    }

    private func measuredBytes(sender: Bool) -> Int64 {
        return streams.filter { $0.isSender == sender }.reduce(0) { $0 + $1.measuredBytes }
    }

    private func stopMeasuring() {
        guard !isStopped else { return }
        isStopped = true
        intervalTimer?.cancel()
        intervalTimer = nil
        warmupWorkItem?.cancel()
        warmupWorkItem = nil
        if let testStartTime = testStartTime {
            measuredDuration = Iperf3Client.now() - testStartTime
        }

        // The numbers are in hand; don't let a server that never finishes the
        // results exchange hold them back.
        let resultsItem = DispatchWorkItem { [weak self] in
            guard let self = self, !self.finishSuccessfullyIfMeasured() else { return }
            self.finish(with: .failure(.timedOut))
        }
        resultsWorkItem = resultsItem
        queue.asyncAfter(deadline: .now() + Iperf3Client.resultsTimeout, execute: resultsItem)
    }

    private func endTest() {
        guard !isStopped, !isFinished else { return }
        stopMeasuring()
        sendControlState(Iperf3Client.stateTestEnd)
    }

    // MARK: - Results exchange

    private func exchangeResults() {
        // If the server moved to results before our own deadline fired
        // (server-side timing), stop measuring without sending TEST_END.
        if !isStopped {
            endWorkItem?.cancel()
            stopMeasuring()
        }

        var streamResults = [[String: Any]]()
        for (index, stream) in streams.enumerated() {
            streamResults.append([
                "id": Iperf3Client.streamId(forIndex: index),
                "bytes": stream.measuredBytes,
                "retransmits": -1,
                "jitter": 0,
                "errors": 0,
                "packets": 0,
                "start_time": 0,
                "end_time": measuredDuration
            ])
        }
        let results: [String: Any] = [
            "cpu_util_total": 0.0,
            "cpu_util_user": 0.0,
            "cpu_util_system": 0.0,
            "sender_has_retransmits": -1,
            "streams": streamResults
        ]
        guard let json = try? JSONSerialization.data(withJSONObject: results) else {
            finish(with: .failure(.protocolError(tr("speedTestErrorDetailEncodeResults"))))
            return
        }
        sendLengthPrefixed(json) {
            self.readLengthPrefixed { serverResults in
                self.processServerResults(serverResults)
                self.readControlState()
            }
        }
    }

    private func readLengthPrefixed(completion: @escaping ([String: Any]?) -> Void) {
        guard let connection = controlConnection else {
            completion(nil)
            return
        }
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, _, error in
            guard let self = self, !self.isFinished else { return }
            guard error == nil, let data = data, data.count == 4 else {
                if self.finishSuccessfullyIfMeasured() { return }
                self.finish(with: .failure(.protocolError(tr("speedTestErrorDetailReadResults"))))
                return
            }
            let length = data.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard length > 0, length < 4 * 1024 * 1024 else {
                completion(nil)
                return
            }
            self.readExactly(Int(length), accumulated: Data()) { payload in
                guard let payload = payload,
                      let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
                    completion(nil)
                    return
                }
                completion(object)
            }
        }
    }

    private func readExactly(_ count: Int, accumulated: Data, completion: @escaping (Data?) -> Void) {
        let remaining = count - accumulated.count
        if remaining <= 0 {
            completion(accumulated)
            return
        }
        controlConnection?.receive(minimumIncompleteLength: 1, maximumLength: remaining) { [weak self] data, _, isComplete, error in
            guard let self = self, !self.isFinished else { return }
            guard error == nil, let data = data else {
                if isComplete || error != nil {
                    completion(nil)
                }
                return
            }
            var next = accumulated
            next.append(data)
            self.readExactly(count, accumulated: next, completion: completion)
        }
    }

    /// The server's view of each stream, matched to ours by id. What it
    /// received is the true upload figure: our own count is of bytes handed
    /// to the socket, some of which are still queued when the test ends. For
    /// the streams it sent, it also knows how many segments TCP retransmitted.
    private func processServerResults(_ results: [String: Any]?) {
        guard let results = results, let entries = results["streams"] as? [[String: Any]] else { return }
        let senderHasRetransmits = (results["sender_has_retransmits"] as? NSNumber)?.intValue == 1
        if let congestionControl = results["congestion_used"] as? String, !congestionControl.isEmpty {
            serverCongestionControl = congestionControl
        }

        var uploadBytes: Int64 = 0
        var uploadSeconds: Double = 0
        var matchedSenders = 0
        var retransmits = 0
        var sawRetransmits = false

        for entry in entries {
            guard let id = (entry["id"] as? NSNumber)?.intValue,
                  let index = streams.indices.first(where: { Iperf3Client.streamId(forIndex: $0) == id }) else { continue }
            if streams[index].isSender {
                matchedSenders += 1
                uploadBytes += (entry["bytes"] as? NSNumber)?.int64Value ?? 0
                uploadSeconds = max(uploadSeconds, (entry["end_time"] as? NSNumber)?.doubleValue ?? 0)
            } else if senderHasRetransmits, let count = (entry["retransmits"] as? NSNumber)?.intValue, count >= 0 {
                retransmits += count
                sawRetransmits = true
            }
        }

        let senderCount = streams.filter { $0.isSender }.count
        if senderCount > 0, matchedSenders == senderCount, uploadBytes > 0 {
            serverUploadBytes = uploadBytes
            // Pair the server's byte count with the server's own clock.
            if uploadSeconds > 0 {
                serverUploadSeconds = uploadSeconds
            }
        }
        if sawRetransmits {
            serverRetransmits = retransmits
        }
    }

    // MARK: - Completion

    private func makeSummary() -> Summary {
        let duration = measuredDuration > 0 ? measuredDuration : Double(configuration.durationSeconds)
        return Summary(
            downloadBytes: measuredBytes(sender: false),
            uploadBytes: serverUploadBytes ?? measuredBytes(sender: true),
            downloadSeconds: duration,
            uploadSeconds: serverUploadBytes != nil ? (serverUploadSeconds ?? duration) : duration,
            latencyMs: latencyMs,
            retransmits: serverRetransmits,
            congestionControl: serverCongestionControl
        )
    }

    /// True once the data transfer produced a usable measurement.
    private var hasUsableMeasurement: Bool {
        return measuredDuration > 0 && (measuredBytes(sender: false) > 0 || measuredBytes(sender: true) > 0)
    }

    /// The transfer completed and was measured, so a failure during the
    /// post-transfer results handshake (server closing the control channel,
    /// a reset, a short read) must not discard the result. The client's own
    /// byte counters are authoritative for download; the server's results only
    /// refine the upload byte count. Returns true if it finished the run.
    @discardableResult
    private func finishSuccessfullyIfMeasured() -> Bool {
        guard isStopped, hasUsableMeasurement else { return false }
        finish(with: .success(makeSummary()))
        return true
    }

    private func finish(with result: Result<Summary, ClientError>) {
        guard !isFinished else { return }
        isFinished = true
        isStopped = true
        intervalTimer?.cancel()
        intervalTimer = nil
        watchdogTimer?.cancel()
        watchdogTimer = nil
        warmupWorkItem?.cancel()
        warmupWorkItem = nil
        endWorkItem?.cancel()
        endWorkItem = nil
        resultsWorkItem?.cancel()
        resultsWorkItem = nil
        controlConnection?.cancel()
        controlConnection = nil
        for stream in streams {
            stream.connection.cancel()
        }
        streams.removeAll()
        let completion = completionHandler
        completionHandler = nil
        onProgress = nil
        if let completion = completion {
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }
}
