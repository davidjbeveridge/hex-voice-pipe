import Foundation
import Testing
@testable import HexVoicePipeCore

@Suite("SSEParser")
struct SSEParserTests {
    @Test("Parses ready, partial, segment, final, paused, resumed, error, cancelled and ignores keep-alives")
    func parseAllEventTypes() {
        var parser = SSEParser()
        let streamText = """
        : keep-alive

        data: {"type":"ready","id":3,"model":"parakeet_v3","language":"en","sampleFormat":"s16le","partials":true}

        data: {"type":"partial","segment":0,"stable":"the sidebar","tentative":" spacing"}

        data: {"type":"paused","reason":"dictation"}

        data: {"type":"resumed"}

        data: {"type":"segment","segment":0,"startMs":0,"endMs":4120,"text":"The sidebar spacing feels cramped."}

        data: {"type":"final","text":"The sidebar spacing feels cramped.","segments":[{"segment":0,"startMs":0,"endMs":4120,"text":"The sidebar spacing feels cramped."}],"durationMs":4120}

        data: {"type":"error","code":"lease-expired","message":"Lease timed out"}

        data: {"type":"cancelled"}

        """

        // Feed in small irregular byte slices to test chunk boundary accumulation
        let fullData = Data(streamText.utf8)
        var parsed: [HexSSEEvent] = []
        var offset = 0
        while offset < fullData.count {
            let end = min(offset + 17, fullData.count)
            parsed.append(contentsOf: parser.feed(Data(fullData[offset..<end])))
            offset = end
        }
        parsed.append(contentsOf: parser.finish())

        #expect(parsed == [
            .ready(id: "3", model: "parakeet_v3", language: "en", partials: true),
            .partial(segment: 0, stable: "the sidebar", tentative: " spacing"),
            .paused(reason: "dictation"),
            .resumed,
            .segment(HexSegmentPayload(segment: 0, startMs: 0, endMs: 4120, text: "The sidebar spacing feels cramped.")),
            .final(
                text: "The sidebar spacing feels cramped.",
                segments: [HexSegmentPayload(segment: 0, startMs: 0, endMs: 4120, text: "The sidebar spacing feels cramped.")],
                durationMs: 4120
            ),
            .error(code: "lease-expired", message: "Lease timed out"),
            .cancelled
        ])
    }
}
