import Foundation
import Testing
@testable import HexVoicePipeCore

private final class OpenCodeStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func readOpenCodeBody(from request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
    defer { buffer.deallocate() }
    while stream.hasBytesAvailable {
        let count = stream.read(buffer, maxLength: 4096)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    return data
}

@Suite("OpenCode v2 & CLIParser", .serialized)
struct OpenCodeAndCLITests {
    private func makeStubSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OpenCodeStubURLProtocol.self]
        return URLSession(configuration: config)
    }

    @Test("OpenCodeClient auto-discovers service.json, sends Basic auth, and binds location.directory on create")
    func openCodeV2DiscoveryAndSessionCreation() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectDir = tempDir.appendingPathComponent("my-repo")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let serviceFile = tempDir.appendingPathComponent("service.json")
        try #"{"url":"http://127.0.0.1:49999","password":"pw123","pid":101,"version":"2.5.1"}"#
            .data(using: .utf8)!
            .write(to: serviceFile)

        let expectedAuth = "Basic " + Data("opencode:pw123".utf8).base64EncodedString()

        OpenCodeStubURLProtocol.handler = { request in
            let url = request.url!
            #expect(request.value(forHTTPHeaderField: "Authorization") == expectedAuth)

            if url.path == "/api/session" && request.httpMethod == "GET" {
                let body = """
                {"data":[{"id":"ses_1","title":"Review UI","location":{"directory":"\(projectDir.path)"}}]}
                """
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (resp, Data(body.utf8))
            } else if url.path == "/api/session" && request.httpMethod == "POST" {
                let rawBody = readOpenCodeBody(from: request)
                let obj = try JSONSerialization.jsonObject(with: rawBody) as? [String: Any]
                let loc = obj?["location"] as? [String: Any]
                #expect(loc?["directory"] as? String == projectDir.standardizedFileURL.path)
                #expect(obj?["title"] as? String == "Design Pass")
                #expect(request.value(forHTTPHeaderField: "Content-Length") == String(rawBody.count))

                let respBody = """
                {"data":{"id":"ses_new","title":"Design Pass","location":{"directory":"\(projectDir.standardizedFileURL.path)"}}}
                """
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (resp, Data(respBody.utf8))
            }
            let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
            return (resp, Data())
        }

        let client = OpenCodeClient(session: makeStubSession(), registrationURL: serviceFile)
        let listed = try await client.listSessions()
        #expect(listed.count == 1)
        #expect(listed[0].id == "ses_1")
        #expect(listed[0].directory == projectDir.path)

        let created = try await client.createSession(title: "Design Pass", workingDirectory: projectDir.path)
        #expect(created.id == "ses_new")
        #expect(created.directory == projectDir.standardizedFileURL.path)
    }

    @Test("PipeDispatcher runs openCode mode in the selected session working directory")
    func pipeDispatcherRespectsOpenCodeDirectory() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sessionDir = tempDir.appendingPathComponent("target-repo")
        let annotationsDir = tempDir.appendingPathComponent("annotations")
        try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: annotationsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pwdCaptureFile = tempDir.appendingPathComponent("pwd.txt")
        var settings = AppSettings.default
        settings.receiverMode = .openCode
        settings.annotationsFolderPath = annotationsDir.path
        settings.openCodeSessionId = "ses_xyz"
        settings.openCodeSelectedSessionDirectory = sessionDir.path
        settings.openCodeCommandTemplate = "pwd > '\(pwdCaptureFile.path)' && cat > /dev/null"

        let record = EmittedRecord(
            type: .command,
            sessionId: "s1",
            sequence: 1,
            startedAt: "2026-12-14T10:00:00.000Z",
            completedAt: "2026-12-14T10:00:02.000Z",
            text: "Check directory",
            screenshots: [],
            activeContext: nil
        )

        let dispatcher = PipeDispatcher(urlSession: makeStubSession())
        _ = try await dispatcher.dispatch(record, settings: settings)

        let recordedPwd = try String(contentsOf: pwdCaptureFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        // Resolve /var -> /private/var symlink differences on macOS
        let resolvedRecorded = URL(fileURLWithPath: recordedPwd).resolvingSymlinksInPath().path
        let resolvedExpected = sessionDir.resolvingSymlinksInPath().path
        #expect(resolvedRecorded == resolvedExpected)
    }

    @Test("CLIParser parses help, stream flags, frame, and sessions subcommands")
    func cliParserCoverage() throws {
        #expect(try CLIParser.parse(["--help"]) == .help)
        #expect(try CLIParser.parse(["-h"]) == .help)
        #expect(try CLIParser.parse(["--version"]) == .version)

        let streamCmd = try CLIParser.parse([
            "-C", "/tmp/my-proj",
            "--new-opencode-session", "Bug Bash",
            "--unframed", "auto-annotation",
            "--no-auto-screenshot",
            "--annotation-start", "ann, note",
            "--show-partials",
            "-q"
        ])
        guard case .stream(let streamOpts) = streamCmd else {
            Issue.record("Expected .stream command")
            return
        }
        #expect(streamOpts.workingDir == "/tmp/my-proj")
        #expect(streamOpts.output == .openCodeNew(title: "Bug Bash"))
        #expect(streamOpts.unframed == .autoAnnotation)
        #expect(streamOpts.autoScreenshot == false)
        #expect(streamOpts.annotationStart == "ann, note")
        #expect(streamOpts.showPartials == true)
        #expect(streamOpts.quiet == true)

        let frameCmd = try CLIParser.parse(["frame", "--exec", "jq -c .", "--no-flush-on-exit"])
        guard case .frame(let frameOpts) = frameCmd else {
            Issue.record("Expected .frame command")
            return
        }
        #expect(frameOpts.output == .exec("jq -c ."))
        #expect(frameOpts.flushOnExit == false)
        #expect(frameOpts.autoScreenshot == false)

        let sessionsNew = try CLIParser.parse(["sessions", "new", "--dir", "/tmp/repo", "--title", "UI", "--json"])
        #expect(sessionsNew == .sessionsNew(CLISessionsNewOptions(title: "UI", workingDir: "/tmp/repo", openCodeURL: nil, json: true)))

        let sessionsList = try CLIParser.parse(["sessions", "list", "--dir", "/tmp/repo"])
        #expect(sessionsList == .sessionsList(CLISessionsListOptions(directoryFilter: "/tmp/repo", openCodeURL: nil, json: false)))

        #expect(throws: CLIParseError.unknownOption("--bogus")) {
            _ = try CLIParser.parse(["--bogus"])
        }
    }
}
