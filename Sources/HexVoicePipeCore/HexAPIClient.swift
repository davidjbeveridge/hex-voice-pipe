import Foundation

public struct HexLocalAPIDiscovery: Codable, Equatable, Sendable {
    public let port: Int
    public let token: String
    public let apiVersion: String?
    public let pid: Int?

    public init(port: Int, token: String, apiVersion: String? = nil, pid: Int? = nil) {
        self.port = port
        self.token = token
        self.apiVersion = apiVersion
        self.pid = pid
    }

    public static var defaultDiscoveryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: ("~/Library/Application Support" as NSString).expandingTildeInPath)
        return appSupport.appendingPathComponent("hex/local-api.json")
    }

    public static func load(from url: URL = defaultDiscoveryURL) throws -> HexLocalAPIDiscovery {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(HexLocalAPIDiscovery.self, from: data)
    }
}

public struct HexCapabilities: Codable, Equatable, Sendable {
    public let streams: Bool?
    public let outputProcessing: Bool?
    public let control: Bool?
}

public struct HexStreamSession: Equatable, Sendable {
    public let id: String
    public let ownerToken: String
    public let model: String?
    public let language: String?
    public let sampleRate: Int
    public let sampleFormat: String
    public let partials: Bool
    public let leaseMs: Int

    public init(
        id: String,
        ownerToken: String,
        model: String? = nil,
        language: String? = nil,
        sampleRate: Int = 16_000,
        sampleFormat: String = "s16le",
        partials: Bool = false,
        leaseMs: Int = 10_000
    ) {
        self.id = id
        self.ownerToken = ownerToken
        self.model = model
        self.language = language
        self.sampleRate = sampleRate
        self.sampleFormat = sampleFormat
        self.partials = partials
        self.leaseMs = leaseMs
    }
}

extension HexStreamSession: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, ownerToken, model, language, sampleRate, sampleFormat, partials, leaseMs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let flexId = try container.decode(FlexibleIdentifier.self, forKey: .id)
        self.id = flexId.stringValue
        self.ownerToken = try container.decode(String.self, forKey: .ownerToken)
        self.model = try container.decodeIfPresent(String.self, forKey: .model)
        self.language = try container.decodeIfPresent(String.self, forKey: .language)
        self.sampleRate = try container.decodeIfPresent(Int.self, forKey: .sampleRate) ?? 16_000
        self.sampleFormat = try container.decodeIfPresent(String.self, forKey: .sampleFormat) ?? "s16le"
        self.partials = try container.decodeIfPresent(Bool.self, forKey: .partials) ?? false
        self.leaseMs = try container.decodeIfPresent(Int.self, forKey: .leaseMs) ?? 10_000
    }
}

public struct HexFinalResponse: Codable, Equatable, Sendable {
    public let text: String
    public let segments: [HexSegmentPayload]
    public let durationMs: Int
}

public enum AudioPushResult: Equatable, Sendable {
    case queued
    case backlogFull
    case ended
}

public enum HexAPIError: Error, LocalizedError, Equatable, Sendable {
    case discoveryMissing
    case unauthorized
    case modelNotLoaded(code: String, message: String?)
    case streamBusy
    case unexpectedStatus(Int, String)

    public var errorDescription: String? {
        switch self {
        case .discoveryMissing:
            return "Hex local API discovery file not found (is Hex running?)."
        case .unauthorized:
            return "Hex local API rejected the bearer token."
        case .modelNotLoaded(let code, let message):
            return message ?? "Hex transcription engine is not ready (\(code))."
        case .streamBusy:
            return "Another live Hex transcription stream is already active."
        case .unexpectedStatus(let status, let body):
            return "Hex API returned HTTP \(status): \(body)"
        }
    }
}

private struct HexErrorBody: Decodable {
    let code: String?
    let message: String?
}

public final class HexAPIClient: Sendable {
    private let discoveryURL: URL
    private let session: URLSession
    private let sseSession: URLSession
    private let hexAppURL: URL

    public init(
        discoveryURL: URL = HexLocalAPIDiscovery.defaultDiscoveryURL,
        session: URLSession = .shared,
        sseSession: URLSession? = nil,
        hexAppURL: URL = URL(fileURLWithPath: "/Applications/Hex.app")
    ) {
        self.discoveryURL = discoveryURL
        self.session = session
        if let sseSession {
            self.sseSession = sseSession
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 3600
            cfg.timeoutIntervalForResource = 86400
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.sseSession = URLSession(configuration: cfg)
        }
        self.hexAppURL = hexAppURL
    }

    public func checkStatus() async -> HexConnectionState {
        let isInstalled = FileManager.default.fileExists(atPath: hexAppURL.path)
        guard let discovery = try? HexLocalAPIDiscovery.load(from: discoveryURL) else {
            return .notRunning(installed: isInstalled)
        }

        let url = baseURL(port: discovery.port).appendingPathComponent("capabilities")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 2.5
        request.setValue("Bearer \(discovery.token)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .notRunning(installed: isInstalled)
            }
            if http.statusCode == 200 {
                let caps = try? JSONDecoder().decode(HexCapabilities.self, from: data)
                if caps?.streams == false {
                    return .modelNotLoaded(port: discovery.port)
                }
                return .connected(port: discovery.port, model: nil)
            } else if http.statusCode == 503 {
                return .modelNotLoaded(port: discovery.port)
            } else if http.statusCode == 401 {
                return .unreachable("Unauthorized token")
            } else {
                return .unreachable("HTTP \(http.statusCode)")
            }
        } catch {
            return .notRunning(installed: isInstalled)
        }
    }

    public func createStream() async throws -> (session: HexStreamSession, discovery: HexLocalAPIDiscovery) {
        guard let discovery = try? HexLocalAPIDiscovery.load(from: discoveryURL) else {
            throw HexAPIError.discoveryMissing
        }

        do {
            let created = try await performCreateStream(using: discovery)
            return (created, discovery)
        } catch HexAPIError.unauthorized {
            // Re-read discovery once in case Hex rotated its token on restart.
            guard let refreshed = try? HexLocalAPIDiscovery.load(from: discoveryURL) else {
                throw HexAPIError.unauthorized
            }
            let created = try await performCreateStream(using: refreshed)
            return (created, refreshed)
        }
    }

    private func performCreateStream(using discovery: HexLocalAPIDiscovery) async throws -> HexStreamSession {
        let payload: [String: Any] = [
            "sampleFormat": "s16le",
            "sampleRate": 16_000,
            "channels": 1
        ]
        let body = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])

        let url = baseURL(port: discovery.port).appendingPathComponent("streams")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("Bearer \(discovery.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(String(body.count), forHTTPHeaderField: "Content-Length")

        let (data, response) = try await session.upload(for: request, from: body)
        guard let http = response as? HTTPURLResponse else {
            throw HexAPIError.unexpectedStatus(-1, "Non-HTTP response")
        }

        switch http.statusCode {
        case 200, 201:
            return try JSONDecoder().decode(HexStreamSession.self, from: data)
        case 401:
            throw HexAPIError.unauthorized
        case 409:
            let err = try? JSONDecoder().decode(HexErrorBody.self, from: data)
            if err?.code == "stream-busy" {
                throw HexAPIError.streamBusy
            }
            throw HexAPIError.unexpectedStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        case 503:
            let err = try? JSONDecoder().decode(HexErrorBody.self, from: data)
            throw HexAPIError.modelNotLoaded(code: err?.code ?? "model-not-loaded", message: err?.message)
        default:
            throw HexAPIError.unexpectedStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }

    public func sendAudio(
        stream: HexStreamSession,
        discovery: HexLocalAPIDiscovery,
        pcmData: Data
    ) async throws -> AudioPushResult {
        guard !pcmData.isEmpty else { return .queued }

        let url = baseURL(port: discovery.port).appendingPathComponent("streams/\(stream.id)/audio")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("Bearer \(discovery.token)", forHTTPHeaderField: "Authorization")
        request.setValue(stream.ownerToken, forHTTPHeaderField: "X-Hex-Stream-Token")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(String(pcmData.count), forHTTPHeaderField: "Content-Length")

        let (data, response) = try await session.upload(for: request, from: pcmData)
        guard let http = response as? HTTPURLResponse else {
            throw HexAPIError.unexpectedStatus(-1, "Non-HTTP response")
        }

        switch http.statusCode {
        case 200, 204:
            return .queued
        case 429:
            return .backlogFull
        case 409:
            return .ended
        case 401:
            throw HexAPIError.unauthorized
        default:
            throw HexAPIError.unexpectedStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }

    public func sendHeartbeat(stream: HexStreamSession, discovery: HexLocalAPIDiscovery) async throws -> Bool {
        let url = baseURL(port: discovery.port).appendingPathComponent("streams/\(stream.id)/heartbeat")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.setValue("Bearer \(discovery.token)", forHTTPHeaderField: "Authorization")
        request.setValue(stream.ownerToken, forHTTPHeaderField: "X-Hex-Stream-Token")
        request.setValue("0", forHTTPHeaderField: "Content-Length")

        let (_, response) = try await session.upload(for: request, from: Data())
        guard let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 204 || http.statusCode == 200
    }

    public func finishStream(stream: HexStreamSession, discovery: HexLocalAPIDiscovery) async throws -> HexFinalResponse? {
        let url = baseURL(port: discovery.port).appendingPathComponent("streams/\(stream.id)/finish")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(discovery.token)", forHTTPHeaderField: "Authorization")
        request.setValue(stream.ownerToken, forHTTPHeaderField: "X-Hex-Stream-Token")
        request.setValue("0", forHTTPHeaderField: "Content-Length")

        let (data, response) = try await session.upload(for: request, from: Data())
        guard let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 200 {
            return try? JSONDecoder().decode(HexFinalResponse.self, from: data)
        }
        return nil
    }

    public func cancelStream(stream: HexStreamSession, discovery: HexLocalAPIDiscovery) async {
        let url = baseURL(port: discovery.port).appendingPathComponent("streams/\(stream.id)/cancel")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.setValue("Bearer \(discovery.token)", forHTTPHeaderField: "Authorization")
        request.setValue(stream.ownerToken, forHTTPHeaderField: "X-Hex-Stream-Token")
        request.setValue("0", forHTTPHeaderField: "Content-Length")
        _ = try? await session.upload(for: request, from: Data())
    }

    public func eventStream(
        stream: HexStreamSession,
        discovery: HexLocalAPIDiscovery
    ) -> AsyncThrowingStream<HexSSEEvent, Error> {
        let url = baseURL(port: discovery.port).appendingPathComponent("streams/\(stream.id)/events")
        let sseSession = self.sseSession
        return AsyncThrowingStream { continuation in
            let task = Task {
                var request = URLRequest(url: url)
                request.httpMethod = "GET"
                request.setValue("Bearer \(discovery.token)", forHTTPHeaderField: "Authorization")
                request.setValue(stream.ownerToken, forHTTPHeaderField: "X-Hex-Stream-Token")
                request.setValue("text/event-stream", forHTTPHeaderField: "Accept")

                do {
                    let (bytes, response) = try await sseSession.bytes(for: request)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        throw HexAPIError.unexpectedStatus(http.statusCode, "SSE connection failed")
                    }

                    var parser = SSEParser()
                    var chunk = Data()
                    chunk.reserveCapacity(1024)

                    for try await byte in bytes {
                        if Task.isCancelled { break }
                        chunk.append(byte)
                        if byte == 0x0A || chunk.count >= 512 {
                            for event in parser.feed(chunk) {
                                continuation.yield(event)
                            }
                            chunk.removeAll(keepingCapacity: true)
                        }
                    }

                    if !chunk.isEmpty {
                        for event in parser.feed(chunk) {
                            continuation.yield(event)
                        }
                    }
                    for event in parser.finish() {
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func baseURL(port: Int) -> URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }
}
