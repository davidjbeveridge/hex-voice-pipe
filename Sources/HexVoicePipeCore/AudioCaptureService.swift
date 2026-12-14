@preconcurrency import AVFoundation
import Foundation

public struct AudioChunk: Sendable, Equatable {
    public let pcmData: Data
    public let rmsLevel: Float

    public init(pcmData: Data, rmsLevel: Float) {
        self.pcmData = pcmData
        self.rmsLevel = rmsLevel
    }
}

/// Accumulates 16 kHz, 1-channel, s16le PCM bytes and emits fixed ~150ms frames (4,800 bytes).
public struct PCMChunkAccumulator: Sendable {
    public static let defaultFrameByteCount = 4_800 // 16,000 Hz * 0.150 s * 2 bytes

    public let frameByteCount: Int
    private var buffer = Data()

    public init(frameByteCount: Int = defaultFrameByteCount) {
        self.frameByteCount = max(2, frameByteCount - (frameByteCount % 2))
    }

    public mutating func append(_ data: Data) -> [Data] {
        guard !data.isEmpty else { return [] }
        buffer.append(data)

        var frames: [Data] = []
        while buffer.count >= frameByteCount {
            let chunk = Data(buffer.prefix(frameByteCount))
            buffer.removeFirst(frameByteCount)
            frames.append(chunk)
        }
        return frames
    }

    public mutating func drainRemaining() -> Data? {
        // Ensure whole 16-bit samples only
        let usableBytes = buffer.count - (buffer.count % 2)
        guard usableBytes > 0 else {
            buffer.removeAll()
            return nil
        }
        let remainder = Data(buffer.prefix(usableBytes))
        buffer.removeAll()
        return remainder
    }

    public static func computeNormalizedRMS(s16leData: Data) -> Float {
        let sampleCount = s16leData.count / 2
        guard sampleCount > 0 else { return 0 }

        var sumSquares: Double = 0
        s16leData.withUnsafeBytes { rawBuffer in
            let samples = rawBuffer.bindMemory(to: Int16.self)
            for i in 0..<sampleCount {
                let normalized = Double(samples[i]) / Double(Int16.max)
                sumSquares += normalized * normalized
            }
        }
        let rms = sqrt(sumSquares / Double(sampleCount))
        return Float(min(max(rms * 4.5, 0), 1))
    }
}

public enum AudioCaptureError: Error, LocalizedError, Sendable {
    case unsupportedAudioFormat
    case microphoneNotAuthorized
    case noInputAvailable

    public var errorDescription: String? {
        switch self {
        case .unsupportedAudioFormat:
            return "Could not configure 16 kHz mono s16le audio format converter."
        case .microphoneNotAuthorized:
            return "Microphone access is not granted. Enable it in System Settings → Privacy & Security → Microphone."
        case .noInputAvailable:
            return "No active audio input device detected."
        }
    }
}

public final class AudioCaptureService: @unchecked Sendable {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var accumulator = PCMChunkAccumulator()

    public init() {}

    public func start() throws -> AsyncStream<AudioChunk> {
        let auth = AVCaptureDevice.authorizationStatus(for: .audio)
        if auth == .denied || auth == .restricted {
            throw AudioCaptureError.microphoneNotAuthorized
        }

        stop()

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioCaptureError.noInputAvailable
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16_000,
            channels: 1,
            interleaved: true
        ) else {
            throw AudioCaptureError.unsupportedAudioFormat
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureError.unsupportedAudioFormat
        }

        var streamContinuation: AsyncStream<AudioChunk>.Continuation?
        let stream = AsyncStream<AudioChunk>(bufferingPolicy: .bufferingNewest(64)) { continuation in
            streamContinuation = continuation
        }

        lock.lock()
        self.engine = engine
        self.continuation = streamContinuation
        self.accumulator = PCMChunkAccumulator()
        lock.unlock()

        let ratio = 16_000.0 / inputFormat.sampleRate
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let estimatedFrames = AVAudioFrameCount(max(1024, Int(ceil(Double(buffer.frameLength) * ratio)) + 128))
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: estimatedFrames) else {
                return
            }

            final class InputFlag: @unchecked Sendable {
                var consumed = false
            }
            let inputFlag = InputFlag()
            var error: NSError?
            let status = converter.convert(to: converted, error: &error) { _, outStatus in
                if inputFlag.consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                inputFlag.consumed = true
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error, error == nil, converted.frameLength > 0,
                  let int16Channels = converted.int16ChannelData else {
                return
            }

            let byteCount = Int(converted.frameLength) * MemoryLayout<Int16>.size
            let rawData = Data(bytes: int16Channels[0], count: byteCount)

            self.lock.lock()
            let chunks = self.accumulator.append(rawData)
            let cont = self.continuation
            self.lock.unlock()

            for chunk in chunks {
                let rms = PCMChunkAccumulator.computeNormalizedRMS(s16leData: chunk)
                cont?.yield(AudioChunk(pcmData: chunk, rmsLevel: rms))
            }
        }

        engine.prepare()
        try engine.start()
        return stream
    }

    public func stop() {
        lock.lock()
        let activeEngine = self.engine
        let cont = self.continuation
        let remaining = self.accumulator.drainRemaining()
        self.engine = nil
        self.continuation = nil
        lock.unlock()

        if let activeEngine {
            activeEngine.inputNode.removeTap(onBus: 0)
            activeEngine.stop()
        }

        if let remaining, !remaining.isEmpty {
            let rms = PCMChunkAccumulator.computeNormalizedRMS(s16leData: remaining)
            cont?.yield(AudioChunk(pcmData: remaining, rmsLevel: rms))
        }
        cont?.finish()
    }
}
