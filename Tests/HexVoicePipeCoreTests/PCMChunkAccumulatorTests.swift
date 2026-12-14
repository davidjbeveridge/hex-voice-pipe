import Foundation
import Testing
@testable import HexVoicePipeCore

@Suite("PCMChunkAccumulator")
struct PCMChunkAccumulatorTests {
    @Test("Emits exact 150ms 4800-byte frames and drains whole-sample remainder")
    func frameSizingAndDrain() {
        var acc = PCMChunkAccumulator()
        #expect(PCMChunkAccumulator.defaultFrameByteCount == 4_800)

        let first = Data(repeating: 0x01, count: 3_000)
        #expect(acc.append(first).isEmpty)

        let second = Data(repeating: 0x02, count: 7_001) // total 10,001 bytes -> 2 full frames + 401 left
        let frames = acc.append(second)
        #expect(frames.count == 2)
        #expect(frames[0].count == 4_800)
        #expect(frames[1].count == 4_800)

        let drained = acc.drainRemaining()
        #expect(drained?.count == 400) // even sample alignment preserved
        #expect(acc.drainRemaining() == nil)
    }
}
