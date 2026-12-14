import Foundation

public struct OpenCodeServiceRegistration: Codable, Equatable, Sendable {
    public let id: String?
    public let version: String?
    public let url: String
    public let pid: Int?
    public let password: String?

    public init(id: String? = nil, version: String? = nil, url: String, pid: Int? = nil, password: String? = nil) {
        self.id = id
        self.version = version
        self.url = url
        self.pid = pid
        self.password = password
    }

    public var basicAuthorizationHeader: String? {
        guard let password, !password.isEmpty else { return nil }
        let raw = "opencode:\(password)"
        let encoded = Data(raw.utf8).base64EncodedString()
        return "Basic \(encoded)"
    }

    public static var defaultStateFileURL: URL {
        if let xdg = ProcessInfo.processInfo.environment["XDG_STATE_HOME"], !xdg.isEmpty {
            return URL(fileURLWithPath: xdg, isDirectory: true)
                .appendingPathComponent("opencode/service.json")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/opencode/service.json")
    }

    public static func load(from url: URL = defaultStateFileURL) -> OpenCodeServiceRegistration? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(OpenCodeServiceRegistration.self, from: data)
    }
}

public struct OpenCodeEndpoint: Equatable, Sendable {
    public let baseURL: URL
    public let basicAuthHeader: String?
    public let isDiscoveredService: Bool

    public init(baseURL: URL, basicAuthHeader: String?, isDiscoveredService: Bool) {
        self.baseURL = baseURL
        self.basicAuthHeader = basicAuthHeader
        self.isDiscoveredService = isDiscoveredService
    }
}

public struct OpenCodeSession: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String?
    public let directory: String?

    public init(id: String, title: String? = nil, directory: String? = nil) {
        self.id = id
        self.title = title
        self.directory = directory
    }

    private struct LocationPayload: Codable, Sendable {
        let directory: String?
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case directory
        case location
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title)
        if let location = try c.decodeIfPresent(LocationPayload.self, forKey: .location),
           let dir = location.directory {
            self.directory = dir
        } else {
            self.directory = try c.decodeIfPresent(String.self, forKey: .directory)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(directory, forKey: .directory)
        if let directory {
            try c.encode(LocationPayload(directory: directory), forKey: .location)
        }
    }

    public var shortDirectory: String? {
        guard let directory, !directory.isEmpty else { return nil }
        return AppSettings.abbreviateHomePath(directory)
    }

    public var displayLabel: String {
        let baseTitle: String
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            baseTitle = title
        } else {
            baseTitle = String(id.prefix(12))
        }
        if let directory, !directory.isEmpty {
            let folderName = URL(fileURLWithPath: directory).lastPathComponent
            return "\(baseTitle) [\(folderName)]"
        }
        return baseTitle
    }
}

public enum OpenCodeError: Error, LocalizedError, Sendable {
    case invalidServerURL(String)
    case binaryNotFound
    case serverStartTimeout
    case unexpectedResponse(Int, String)

    public var errorDescription: String? {
        switch self {
        case .invalidServerURL(let url):
            return "Invalid OpenCode server URL: \(url)"
        case .binaryNotFound:
            return "Could not locate `opencode` binary in PATH or ~/.local/share/kibisis/launchers."
        case .serverStartTimeout:
            return "Timed out waiting for OpenCode service to respond."
        case .unexpectedResponse(let status, let body):
            return "OpenCode server returned HTTP \(status): \(body)"
        }
    }
}

private struct WrappedSessionList: Decodable {
    let data: [OpenCodeSession]?
    let sessions: [OpenCodeSession]?
}

private struct WrappedSingleSession: Decodable {
    let data: OpenCodeSession?
}

public final class OpenCodeClient: Sendable {
    private let session: URLSession
    private let registrationURL: URL

    public init(
        session: URLSession = .shared,
        registrationURL: URL = OpenCodeServiceRegistration.defaultStateFileURL
    ) {
        self.session = session
        self.registrationURL = registrationURL
    }

    public func resolveEndpoint(serverURLOverride: String = "") throws -> OpenCodeEndpoint {
        let trimmed = serverURLOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        let registration = OpenCodeServiceRegistration.load(from: registrationURL)

        if trimmed.isEmpty || trimmed.lowercased() == "auto" {
            if let registration, let url = URL(string: registration.url) {
                return OpenCodeEndpoint(
                    baseURL: url,
                    basicAuthHeader: registration.basicAuthorizationHeader,
                    isDiscoveredService: true
                )
            }
            return OpenCodeEndpoint(
                baseURL: URL(string: "http://127.0.0.1:4096")!,
                basicAuthHeader: nil,
                isDiscoveredService: false
            )
        }

        let explicitURL = try parseBaseURL(trimmed)
        let matchingAuth: String?
        if let registration,
           let regURL = URL(string: registration.url),
           regURL.host == explicitURL.host && regURL.port == explicitURL.port {
            matchingAuth = registration.basicAuthorizationHeader
        } else {
            matchingAuth = nil
        }

        return OpenCodeEndpoint(
            baseURL: explicitURL,
            basicAuthHeader: matchingAuth,
            isDiscoveredService: matchingAuth != nil
        )
    }

    public func listSessions(
        serverURL: String = "",
        directoryFilter: String? = nil
    ) async throws -> [OpenCodeSession] {
        let endpoint = try resolveEndpoint(serverURLOverride: serverURL)

        // Try OpenCode v2 `/api/session?limit=50` first, then fall back to legacy `/session`.
        var sessions: [OpenCodeSession]?
        if let v2 = try? await fetchSessions(
            url: endpoint.baseURL.appendingPathComponent("api/session"),
            queryItems: [URLQueryItem(name: "limit", value: "50")],
            authHeader: endpoint.basicAuthHeader
        ) {
            sessions = v2
        } else {
            sessions = try await fetchSessions(
                url: endpoint.baseURL.appendingPathComponent("session"),
                queryItems: [],
                authHeader: endpoint.basicAuthHeader
            )
        }

        let all = sessions ?? []
        guard let directoryFilter, !directoryFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return all
        }
        let targetNorm = AppSettings.resolveDirectoryURL(directoryFilter, fallback: directoryFilter).path
        return all.filter { item in
            guard let dir = item.directory else { return false }
            let itemNorm = AppSettings.resolveDirectoryURL(dir, fallback: dir).path
            return itemNorm == targetNorm
        }
    }

    public func createSession(
        serverURL: String = "",
        title: String?,
        workingDirectory: String
    ) async throws -> OpenCodeSession {
        let endpoint = try resolveEndpoint(serverURLOverride: serverURL)
        let resolvedDir = AppSettings.resolveDirectoryURL(
            workingDirectory,
            fallback: FileManager.default.homeDirectoryForCurrentUser.path
        ).path

        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: resolvedDir, isDirectory: true),
            withIntermediateDirectories: true
        )

        var bodyDict: [String: Any] = [
            "location": ["directory": resolvedDir]
        ]
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            bodyDict["title"] = title
        }

        let payload = try JSONSerialization.data(withJSONObject: bodyDict, options: [.sortedKeys])

        // Try OpenCode v2 `/api/session` first
        do {
            return try await postCreateSession(
                url: endpoint.baseURL.appendingPathComponent("api/session"),
                payload: payload,
                authHeader: endpoint.basicAuthHeader
            )
        } catch OpenCodeError.unexpectedResponse(404, _) {
            // Fall back to legacy `/session`
            var legacyDict: [String: Any] = [:]
            if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                legacyDict["title"] = title
            }
            let legacyPayload = try JSONSerialization.data(withJSONObject: legacyDict, options: [.sortedKeys])
            return try await postCreateSession(
                url: endpoint.baseURL.appendingPathComponent("session"),
                payload: legacyPayload,
                authHeader: endpoint.basicAuthHeader
            )
        }
    }

    public func findOpenCodeBinary() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates = [
            "\(home)/.local/share/kibisis/launchers/opencode",
            "\(home)/.opencode/bin/opencode",
            "\(home)/.local/bin/opencode",
            "/opt/homebrew/bin/opencode",
            "/usr/local/bin/opencode"
        ]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                candidates.append("\(dir)/opencode")
            }
        }
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    public func startServer(serverURL: String = "") async throws {
        if (try? await listSessions(serverURL: serverURL)) != nil {
            return
        }

        guard let binary = findOpenCodeBinary() else {
            throw OpenCodeError.binaryNotFound
        }

        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "auto" {
            let serviceProc = Process()
            serviceProc.executableURL = binary
            serviceProc.arguments = ["service", "start"]
            serviceProc.standardInput = FileHandle.nullDevice
            serviceProc.standardOutput = FileHandle.nullDevice
            serviceProc.standardError = FileHandle.nullDevice
            try? serviceProc.run()
        } else {
            let base = try parseBaseURL(trimmed)
            let port = base.port ?? 4096
            let process = Process()
            process.executableURL = binary
            process.arguments = ["serve", "--port", String(port)]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        }

        for _ in 0..<20 {
            try await Task.sleep(nanoseconds: 250_000_000)
            if (try? await listSessions(serverURL: serverURL)) != nil {
                return
            }
        }
        throw OpenCodeError.serverStartTimeout
    }

    // MARK: - Private HTTP Helpers

    private func fetchSessions(
        url: URL,
        queryItems: [URLQueryItem],
        authHeader: String?
    ) async throws -> [OpenCodeSession] {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if !queryItems.isEmpty {
            components?.queryItems = queryItems
        }
        guard let finalURL = components?.url else {
            throw OpenCodeError.invalidServerURL(url.absoluteString)
        }

        var request = URLRequest(url: finalURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 2.5
        if let authHeader {
            request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenCodeError.unexpectedResponse(-1, "Non-HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            throw OpenCodeError.unexpectedResponse(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }

        // OpenCode SPA fallback returns HTML for unknown UI routes like `/session`.
        if let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           contentType.contains("text/html") {
            throw OpenCodeError.unexpectedResponse(404, "HTML page returned instead of JSON API")
        }

        if let array = try? JSONDecoder().decode([OpenCodeSession].self, from: data) {
            return array
        }
        if let wrapped = try? JSONDecoder().decode(WrappedSessionList.self, from: data) {
            return wrapped.data ?? wrapped.sessions ?? []
        }
        throw OpenCodeError.unexpectedResponse(http.statusCode, "Could not decode sessions JSON")
    }

    private func postCreateSession(
        url: URL,
        payload: Data,
        authHeader: String?
    ) async throws -> OpenCodeSession {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(String(payload.count), forHTTPHeaderField: "Content-Length")
        if let authHeader {
            request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.upload(for: request, from: payload)
        guard let http = response as? HTTPURLResponse else {
            throw OpenCodeError.unexpectedResponse(-1, "Non-HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            throw OpenCodeError.unexpectedResponse(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }

        if let wrapped = try? JSONDecoder().decode(WrappedSingleSession.self, from: data),
           let inner = wrapped.data {
            return inner
        }
        return try JSONDecoder().decode(OpenCodeSession.self, from: data)
    }

    private func parseBaseURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw OpenCodeError.invalidServerURL(raw)
        }
        return url
    }
}
