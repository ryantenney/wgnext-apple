// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation
import Network

/// Discovers the device's public IP address after tunnel state changes.
/// Extracted from TunnelsManager, which is an orchestrator, not an HTTP client.
///
/// The request is pinned to the tunnel interface: a VPN utun is an interface
/// of type `.other`, and Wi-Fi, cellular, wired and loopback are prohibited
/// outright. Checking only that a tunnel is up is not enough, because a split
/// tunnel (`AllowedIPs` narrower than the default route, or `ExcludedIPs`
/// covering the lookup server) would send the request out over the physical
/// network, hand the user's real address to the lookup service and then show
/// it as the VPN address. Pinned, the request either leaves through the tunnel
/// or fails.
enum PublicIPFetcher {

    /// Guards against stacking concurrent fetches when status flaps
    /// (reasserting → connected cycles re-trigger discovery).
    private static var isFetching = false

    private static let timeout: TimeInterval = 10
    /// Far more than any address; stops a misbehaving server from filling memory.
    private static let maxResponseBytes = 16 * 1024

    /// Fetch and store the public IP if IP discovery is enabled. Delays
    /// slightly to let the tunnel settle before fetching. `isTunnelActive` is
    /// re-checked either side of the request so a result that raced the
    /// tunnel going down is thrown away.
    static func fetchIfEnabled(isTunnelActive: @escaping () -> Bool) {
        guard IPDiscoverySettings.isEnabled else { return }
        guard !isFetching else { return }
        isFetching = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            // The tunnel may have dropped, or discovery been turned off, during the delay.
            guard isTunnelActive(), IPDiscoverySettings.isEnabled else {
                isFetching = false
                return
            }

            fetch(from: IPDiscoverySettings.discoveryURL) { result in
                DispatchQueue.main.async {
                    isFetching = false
                    switch result {
                    case .failure(let error):
                        wg_log(.error, message: "IP discovery failed: \(error.localizedDescription)")
                    case .success(let ip):
                        guard isTunnelActive(), IPDiscoverySettings.isEnabled else { return }
                        IPDiscoverySettings.discoveredIP = ip
                        // Never log the address itself: exported logs would carry
                        // a timestamped list of the user's exit IPs.
                        wg_log(.debug, staticMessage: "IP discovery succeeded")
                    }
                }
            }
        }
    }

    static func clearDiscoveredIP() {
        IPDiscoverySettings.discoveredIP = nil
    }

    // MARK: - Interface-pinned HTTP GET

    enum FetchError: LocalizedError {
        case unsupportedURL
        case noTunnelPath
        case timedOut
        case badResponse
        case notAnAddress

        var errorDescription: String? {
            switch self {
            case .unsupportedURL: return "unsupported lookup URL"
            case .noTunnelPath: return "no route through the tunnel interface"
            case .timedOut: return "timed out"
            case .badResponse: return "unexpected response"
            case .notAnAddress: return "response is not an IP address"
            }
        }
    }

    /// HTTP/1.0 GET over an `NWConnection` restricted to the tunnel interface.
    /// HTTP/1.0 keeps the response unchunked and the connection closing after
    /// one reply, which is all a plain-text address echo needs.
    private static func fetch(from url: URL, completion: @escaping (Result<String, Error>) -> Void) {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else {
            completion(.failure(FetchError.unsupportedURL))
            return
        }
        let isTLS = scheme == "https"
        let port = url.port ?? (isTLS ? 443 : 80)
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            completion(.failure(FetchError.unsupportedURL))
            return
        }

        let parameters: NWParameters = isTLS ? .tls : .tcp
        parameters.requiredInterfaceType = .other
        parameters.prohibitedInterfaceTypes = [.wifi, .cellular, .wiredEthernet, .loopback]
        parameters.prohibitExpensivePaths = false

        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
        let queue = DispatchQueue(label: "PublicIPFetcher")
        var finished = false
        var received = Data()

        let finish: (Result<String, Error>) -> Void = { result in
            guard !finished else { return }
            finished = true
            connection.cancel()
            completion(result)
        }

        func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, error in
                if let data = data {
                    received.append(data)
                }
                if received.count > maxResponseBytes {
                    finish(.failure(FetchError.badResponse))
                } else if isComplete {
                    finish(parseResponse(received))
                } else if let error = error {
                    finish(.failure(error))
                } else {
                    receive()
                }
            }
        }

        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                var path = url.path.isEmpty ? "/" : url.path
                if let query = url.query {
                    path += "?" + query
                }
                let hostHeader = url.port.map { "\(host):\($0)" } ?? host
                let request = "GET \(path) HTTP/1.0\r\nHost: \(hostHeader)\r\nAccept: text/plain\r\nUser-Agent: WGnext\r\nConnection: close\r\n\r\n"
                connection.send(content: request.data(using: .utf8), completion: .contentProcessed { error in
                    if let error = error {
                        finish(.failure(error))
                    }
                })
                receive()
            case .waiting(let error):
                // No usable path through the tunnel. Fail rather than wait for
                // one: waiting is how a request ends up on a different network.
                wg_log(.debug, message: "IP discovery: no tunnel path (\(error.localizedDescription))")
                finish(.failure(FetchError.noTunnelPath))
            case .failed(let error):
                finish(.failure(error))
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout) {
            finish(.failure(FetchError.timedOut))
        }
    }

    /// Takes a complete HTTP/1.x response and returns the address in its body.
    static func parseResponse(_ data: Data) -> Result<String, Error> {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = data.range(of: separator),
              let head = String(data: data[..<headerEnd.lowerBound], encoding: .utf8) else {
            return .failure(FetchError.badResponse)
        }
        let statusParts = (head.components(separatedBy: "\r\n").first ?? "").split(separator: " ")
        guard statusParts.count >= 2, statusParts[0].hasPrefix("HTTP/1."), statusParts[1] == "200" else {
            return .failure(FetchError.badResponse)
        }
        let body = data[headerEnd.upperBound...]
        guard let text = String(data: body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              isIPAddress(text) else {
            return .failure(FetchError.notAnAddress)
        }
        return .success(text)
    }

    /// Only an address is stored and shown, never whatever page a custom
    /// server sends back.
    static func isIPAddress(_ text: String) -> Bool {
        return IPv4Address(text) != nil || IPv6Address(text) != nil
    }
}
