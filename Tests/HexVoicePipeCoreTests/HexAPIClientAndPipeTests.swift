import Foundation
import Testing
@testable import HexVoicePipeCore

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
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

private func readBody(from request: URLRequest) -> Data {
    if let body = request.httpBody {
        return body
    }
    guard let stream = request.httpBodyStream else {
        return Data()
    }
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

@Suite("HexAPIClient & PipeDispatcher", .serialized)
struct HexAPIClientAndPipeTests {
    private func makeStubSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    @Test("HexAPIClient sends Bearer auth, Content-Length, sampleFormat s16le, and X-Hex-Stream-Token")
    func hexStreamCreateAndAudioHeaders() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let discoveryFile = tempDir.appendingPathComponent("local-api.json")
        let discoveryJSON = #"{"port":51234,"token":"secret-bearer","apiVersion":"2","pid":999}"#
        try discoveryJSON.data(using: .utf8)!.write(to: discoveryFile)

        StubURLProtocol.handler = { request in
            let url = request.url!
            let auth = request.value(forHTTPHeaderField: "Authorization")
            #expect(auth == "Bearer secret-bearer")

            if url.path == "/streams" {
                let body = readBody(from: request)
                let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                #expect(obj?["sampleFormat"] as? String == "s16le")
                #expect(obj?["sampleRate"] as? Int == 16_000)
                #expect(request.value(forHTTPHeaderField: "Content-Length") == String(body.count))

                let respBody = #"{"id":7,"ownerToken":"hex_owner_7","model":"parakeet_v3","language":"en","sampleRate":16000,"sampleFormat":"s16le","partials":true,"leaseMs":10000}"#
                let resp = HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!
                return (resp, Data(respBody.utf8))
            } else if url.path == "/streams/7/audio" {
                let body = readBody(from: request)
                #expect(request.value(forHTTPHeaderField: "X-Hex-Stream-Token") == "hex_owner_7")
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/octet-stream")
                #expect(request.value(forHTTPHeaderField: "Content-Length") == String(body.count))
                let resp = HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            } else {
                let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            }
        }

        let client = HexAPIClient(discoveryURL: discoveryFile, session: makeStubSession())
        let (session, discovery) = try await client.createStream()
        #expect(session.id == "7")
        #expect(session.ownerToken == "hex_owner_7")

        let pushResult = try await client.sendAudio(
            stream: session,
            discovery: discovery,
            pcmData: Data(repeating: 0x05, count: 4_800)
        )
        #expect(pushResult == .queued)
    }

    @Test("HexAPIClient checkStatus reports modelNotLoaded on HTTP 503")
    func hexStatus503MapsToModelNotLoaded() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let discoveryFile = tempDir.appendingPathComponent("local-api.json")
        try #"{"port":51234,"token":"tok"}"#.data(using: .utf8)!.write(to: discoveryFile)

        StubURLProtocol.handler = { request in
            let resp = HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!
            return (resp, Data(#"{"code":"model-not-loaded"}"#.utf8))
        }

        let client = HexAPIClient(discoveryURL: discoveryFile, session: makeStubSession())
        let state = await client.checkStatus()
        #expect(state == .modelNotLoaded(port: 51234))
    }

    @Test("PipeDispatcher emits valid NDJSON to Unix stdin pipe and HTTP webhook")
    func pipeDispatcherSubprocessAndWebhook() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outFile = tempDir.appendingPathComponent("received-{{sessionId}}.ndjson")
        let record = EmittedRecord(
            type: .annotation,
            sessionId: "2026-12-14T09-32-00Z",
            sequence: 2,
            startedAt: "2026-12-14T09:33:10.120Z",
            completedAt: "2026-12-14T09:33:24.890Z",
            text: "The sidebar spacing feels cramped at 1280px width.",
            screenshots: ["assets/2026-12-14T09-32-00Z/ann-002-1.png"],
            activeContext: ActiveWindowContext(
                appName: "Arc",
                bundleId: "company.thebrowser.Browser",
                windowTitle: "Settings — Local App"
            )
        )

        var settings = AppSettings.default
        settings.annotationsFolderPath = tempDir.path
        settings.openCodeSessionId = "ses_abc123"
        settings.receiverMode = .unixPipe
        settings.pipeCommandTemplate = "/bin/cat >> '\(outFile.path)'"

        let dispatcher = PipeDispatcher(urlSession: makeStubSession())
        let receipt = try await dispatcher.dispatch(record, settings: settings)
        #expect(receipt.sequence == 2)

        let expectedOutFile = tempDir.appendingPathComponent("received-ses_abc123.ndjson")
        let rawLine = try String(contentsOf: expectedOutFile, encoding: .utf8)
        #expect(rawLine.hasSuffix("\n"))
        let lines = rawLine.split(separator: "\n")
        #expect(lines.count == 1)

        let decoded = try JSONDecoder().decode(EmittedRecord.self, from: Data(lines[0].utf8))
        #expect(decoded == record)

        // Verify HTTP webhook mode
        StubURLProtocol.handler = { request in
            #expect(request.url?.absoluteString == "http://127.0.0.1:4096/session/ses_abc123/message")
            let body = readBody(from: request)
            #expect(request.value(forHTTPHeaderField: "Content-Length") == String(body.count))
            let webhookDecoded = try JSONDecoder().decode(EmittedRecord.self, from: body)
            #expect(webhookDecoded == record)
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data("{\"ok\":true}".utf8))
        }

        settings.receiverMode = .httpWebhook
        let httpReceipt = try await dispatcher.dispatch(record, settings: settings)
        #expect(httpReceipt.mode == .httpWebhook)
    }
}
