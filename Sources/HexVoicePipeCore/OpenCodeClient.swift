import Foundation

public struct OpenCodeSession: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String?

    public init(id: String, title: String? = nil) {
        self.id = id
        self.title = title
    }

    public var displayLabel: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(title) (\(id.prefix(8)))"
        }
        return id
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
            return "Timed out waiting for OpenCode server to respond."
        case .unexpectedResponse(let status, let body):
            return "OpenCode server returned HTTP \(status): \(body)"
        }
    }
}

private struct WrappedSessionList: Decodable {
    let data: [OpenCodeSession]?
    let sessions: [OpenCodeSession]?
}

public final class OpenCodeClient: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func listSessions(serverURL: String) async throws -> [OpenCodeSession] {
        let base = try parseBaseURL(serverURL)
        var request = URLRequest(url: base.appendingPathComponent("session"))
        request.httpMethod = "GET"
        request.timeoutInterval = 2.5

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenCodeError.unexpectedResponse(-1, "Non-HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            throw OpenCodeError.unexpectedResponse(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }

        if let array = try? JSONDecoder().decode([OpenCodeSession].self, from: data) {
            return array
        }
        if let wrapped = try? JSONDecoder().decode(WrappedSessionList.self, from: data) {
            return wrapped.data ?? wrapped.sessions ?? []
        }
        return []
    }

    public func createSession(serverURL: String, title: String) async throws -> OpenCodeSession {
        let base = try parseBaseURL(serverURL)
        let payload = try JSONSerialization.data(withJSONObject: ["title": title])

        var request = URLRequest(url: base.appendingPathComponent("session"))
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(String(payload.count), forHTTPHeaderField: "Content-Length")

        let (data, response) = try await session.upload(for: request, from: payload)
        guard let http = response as? HTTPURLResponse else {
            throw OpenCodeError.unexpectedResponse(-1, "Non-HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            throw OpenCodeError.unexpectedResponse(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }

        return try JSONDecoder().decode(OpenCodeSession.self, from: data)
    }

    public func findOpenCodeBinary() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates = [
            "\(home)/.local/share/kibisis/launchers/opencode",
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

    public func startServer(serverURL: String) async throws {
        let base = try parseBaseURL(serverURL)
        let port = base.port ?? 4096

        if (try? await listSessions(serverURL: serverURL)) != nil {
            return
        }

        guard let binary = findOpenCodeBinary() else {
            throw OpenCodeError.binaryNotFound
        }

        let process = Process()
        process.executableURL = binary
        process.arguments = ["serve", "--port", String(port)]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()

        for _ in 0..<16 {
            try await Task.sleep(nanoseconds: 250_000_000)
            if (try? await listSessions(serverURL: serverURL)) != nil {
                return
            }
        }
        throw OpenCodeError.serverStartTimeout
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
