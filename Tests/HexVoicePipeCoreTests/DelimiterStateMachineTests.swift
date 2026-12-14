import Foundation
import Testing
@testable import HexVoicePipeCore

@Suite("DelimiterStateMachine")
struct DelimiterStateMachineTests {
    private let sampleContext = ActiveWindowContext(
        appName: "Arc",
        bundleId: "company.thebrowser.Browser",
        windowTitle: "Settings — Local App"
    )

    @Test("Annotation start captures screenshot immediately and buffers across pauses until end annotation")
    func multiSegmentAnnotationWithPauses() {
        var machine = DelimiterStateMachine(
            sessionId: "2026-12-14T09-32-00Z",
            config: DelimiterConfiguration(),
            autoScreenshotOnAnnotation: true
        )

        let t1 = Date(timeIntervalSince1970: 1_797_240_790.120)
        let e1 = machine.processSegment(
            "Annotation, the sidebar spacing feels cramped at 1280px width,",
            at: t1,
            context: sampleContext
        )

        #expect(e1 == [
            .captureScreenshot(sequence: 1, index: 1, attachToActiveBlock: true)
        ])
        if case .bufferingAnnotation(let block) = machine.state {
            #expect(block.sequence == 1)
            #expect(block.joinedText == "the sidebar spacing feels cramped at 1280px width,")
        } else {
            Issue.record("Expected bufferingAnnotation state")
        }

        machine.attachScreenshot(relativePath: "assets/2026-12-14T09-32-00Z/ann-001-1.png", sequence: 1)

        // Long pause -> another segment arrives without delimiter -> stays buffered
        let t2 = t1.addingTimeInterval(42)
        let e2 = machine.processSegment(
            "and the primary CTA wraps onto two lines.",
            at: t2,
            context: sampleContext
        )
        #expect(e2.isEmpty)

        // End delimiter arrives with trailing punctuation
        let t3 = t2.addingTimeInterval(15)
        let e3 = machine.processSegment(
            "End annotation.",
            at: t3,
            context: sampleContext
        )

        #expect(machine.state == .idle)
        #expect(e3.count == 1)
        guard case .emitBlock(let record) = e3.first else {
            Issue.record("Expected emitBlock effect")
            return
        }
        #expect(record.type == .annotation)
        #expect(record.sequence == 1)
        #expect(record.text == "the sidebar spacing feels cramped at 1280px width, and the primary CTA wraps onto two lines.")
        #expect(record.screenshots == ["assets/2026-12-14T09-32-00Z/ann-001-1.png"])
        #expect(record.activeContext == sampleContext)
    }

    @Test("Command start does not auto-screenshot unless snapTrigger is spoken")
    func commandAndInBlockSnapTrigger() {
        var machine = DelimiterStateMachine(
            sessionId: "2026-12-14T09-32-00Z",
            config: DelimiterConfiguration(),
            autoScreenshotOnAnnotation: true
        )

        let t1 = Date(timeIntervalSince1970: 1_797_240_800)
        let e1 = machine.processSegment("Command: refactor the sidebar padding", at: t1, context: sampleContext)
        #expect(e1.isEmpty)

        let e2 = machine.processSegment("take screenshot and wrap buttons in an HStack end command!", at: t1.addingTimeInterval(5), context: sampleContext)
        #expect(e2.count == 2)
        #expect(e2[0] == .captureScreenshot(sequence: 1, index: 1, attachToActiveBlock: true))
        guard case .emitBlock(let record) = e2[1] else {
            Issue.record("Expected emitBlock")
            return
        }
        #expect(record.type == .command)
        #expect(record.text == "refactor the sidebar padding and wrap buttons in an HStack")
        #expect(machine.state == .idle)
    }

    @Test("Same-segment start and end delimiter buffers, snaps, and emits cleanly")
    func singleSegmentAnnotation() {
        var machine = DelimiterStateMachine(
            sessionId: "2026-12-14T09-32-00Z",
            config: DelimiterConfiguration(),
            autoScreenshotOnAnnotation: true
        )

        let effects = machine.processSegment(
            "Note fix header alignment end note.",
            at: Date(timeIntervalSince1970: 1_797_240_900),
            context: sampleContext
        )

        #expect(effects.count == 2)
        #expect(effects[0] == .captureScreenshot(sequence: 1, index: 1, attachToActiveBlock: true))
        guard case .emitBlock(let record) = effects[1] else {
            Issue.record("Expected emitBlock")
            return
        }
        #expect(record.type == .annotation)
        #expect(record.text == "fix header alignment")
        #expect(machine.state == .idle)
    }

    @Test("New start delimiter flushes previous non-empty buffer first")
    func newStartFlushesPreviousBuffer() {
        var machine = DelimiterStateMachine(
            sessionId: "2026-12-14T09-32-00Z",
            config: DelimiterConfiguration(),
            autoScreenshotOnAnnotation: false
        )

        _ = machine.processSegment("Annotation first thought", at: Date(timeIntervalSince1970: 100), context: sampleContext)
        let effects = machine.processSegment("Command run tests end command", at: Date(timeIntervalSince1970: 110), context: sampleContext)

        #expect(effects.count == 2)
        guard case .emitBlock(let first) = effects[0],
              case .emitBlock(let second) = effects[1] else {
            Issue.record("Expected two emitted blocks")
            return
        }
        #expect(first.type == .annotation)
        #expect(first.sequence == 1)
        #expect(first.text == "first thought")
        #expect(second.type == .command)
        #expect(second.sequence == 2)
        #expect(second.text == "run tests")
    }

    @Test("Unframed speech respects Ignore vs Auto-Annotation setting")
    func unframedSpeechModes() {
        var ignoreMachine = DelimiterStateMachine(
            sessionId: "sess-1",
            config: DelimiterConfiguration(unframedSpeechBehavior: .ignore),
            autoScreenshotOnAnnotation: true
        )
        let ignored = ignoreMachine.processSegment("Just thinking out loud", at: Date(), context: nil)
        #expect(ignored == [.ignoredUnframed("Just thinking out loud")])
        #expect(ignoreMachine.state == .idle)

        var autoMachine = DelimiterStateMachine(
            sessionId: "sess-1",
            config: DelimiterConfiguration(unframedSpeechBehavior: .autoAnnotation),
            autoScreenshotOnAnnotation: true
        )
        let autoEffects = autoMachine.processSegment("Button contrast is too low", at: Date(), context: sampleContext)
        #expect(autoEffects.count == 2)
        #expect(autoEffects[0] == .captureScreenshot(sequence: 1, index: 1, attachToActiveBlock: false))
        guard case .emitBlock(let record) = autoEffects[1] else {
            Issue.record("Expected emitBlock")
            return
        }
        #expect(record.type == .annotation)
        #expect(record.text == "Button contrast is too low")
        #expect(autoMachine.state == .idle)
    }

    @Test("Manual flush emits active buffer and ignores empty idle buffer")
    func manualFlushBehavior() {
        var machine = DelimiterStateMachine(
            sessionId: "sess-flush",
            config: DelimiterConfiguration(),
            autoScreenshotOnAnnotation: false
        )
        #expect(machine.flush() == nil)

        _ = machine.processSegment("Annotation manual check", at: Date(timeIntervalSince1970: 500), context: sampleContext)
        let flushed = machine.flush(at: Date(timeIntervalSince1970: 510), context: sampleContext)
        #expect(flushed != nil)
        #expect(flushed?.text == "manual check")
        #expect(machine.state == .idle)
    }
}
