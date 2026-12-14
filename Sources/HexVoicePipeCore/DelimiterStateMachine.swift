import Foundation

public enum FramingState: Equatable, Sendable {
    case idle
    case bufferingAnnotation(ActiveBlock)
    case bufferingCommand(ActiveBlock)

    public var activeBlock: ActiveBlock? {
        switch self {
        case .idle:
            return nil
        case .bufferingAnnotation(let block), .bufferingCommand(let block):
            return block
        }
    }

    public var isBuffering: Bool {
        activeBlock != nil
    }
}

public enum StateMachineEffect: Equatable, Sendable {
    case captureScreenshot(sequence: Int, index: Int, attachToActiveBlock: Bool)
    case emitBlock(EmittedRecord)
    case ignoredUnframed(String)
}

public struct DelimiterStateMachine: Sendable {
    public private(set) var state: FramingState = .idle
    public private(set) var sessionId: String
    public private(set) var nextSequence: Int = 1
    public var config: DelimiterConfiguration
    public var autoScreenshotOnAnnotation: Bool

    public init(
        sessionId: String = DateFormatting.sessionIdentifier(),
        config: DelimiterConfiguration = DelimiterConfiguration(),
        autoScreenshotOnAnnotation: Bool = true
    ) {
        self.sessionId = sessionId
        self.config = config
        self.autoScreenshotOnAnnotation = autoScreenshotOnAnnotation
    }

    public mutating func reset(newSessionId: String = DateFormatting.sessionIdentifier()) {
        self.state = .idle
        self.sessionId = newSessionId
        self.nextSequence = 1
    }

    public mutating func attachScreenshot(relativePath: String, sequence: Int) {
        switch state {
        case .idle:
            return
        case .bufferingAnnotation(var block):
            guard block.sequence == sequence else { return }
            if !block.screenshots.contains(relativePath) {
                block.screenshots.append(relativePath)
                state = .bufferingAnnotation(block)
            }
        case .bufferingCommand(var block):
            guard block.sequence == sequence else { return }
            if !block.screenshots.contains(relativePath) {
                block.screenshots.append(relativePath)
                state = .bufferingCommand(block)
            }
        }
    }

    @discardableResult
    public mutating func flush(
        at timestamp: Date = Date(),
        context: ActiveWindowContext? = nil
    ) -> EmittedRecord? {
        guard let block = state.activeBlock else { return nil }
        state = .idle

        let text = block.joinedText
        guard !text.isEmpty || !block.screenshots.isEmpty else {
            return nil
        }

        return EmittedRecord(
            type: block.type,
            sessionId: sessionId,
            sequence: block.sequence,
            startedAt: DateFormatting.iso8601Milliseconds(block.startedAt),
            completedAt: DateFormatting.iso8601Milliseconds(timestamp),
            text: text,
            screenshots: block.screenshots,
            activeContext: context ?? block.activeContext
        )
    }

    public mutating func processSegment(
        _ rawText: String,
        at timestamp: Date = Date(),
        context: ActiveWindowContext? = nil
    ) -> [StateMachineEffect] {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var effects: [StateMachineEffect] = []

        if let remainder = matchLeadingPhrase(in: trimmed, phrases: config.annotationStart) {
            if let flushed = flush(at: timestamp, context: context) {
                effects.append(.emitBlock(flushed))
            }
            let sequence = allocateSequence()
            var block = ActiveBlock(
                type: .annotation,
                sequence: sequence,
                startedAt: timestamp,
                activeContext: context
            )
            state = .bufferingAnnotation(block)

            var nextScreenshotIndex = 1
            if autoScreenshotOnAnnotation {
                effects.append(.captureScreenshot(sequence: sequence, index: nextScreenshotIndex, attachToActiveBlock: true))
                nextScreenshotIndex += 1
            }

            let (cleaned, snapCount, matchedEnd) = processInBlockText(
                remainder,
                endPhrases: config.annotationEnd
            )
            for _ in 0..<snapCount {
                effects.append(.captureScreenshot(sequence: sequence, index: nextScreenshotIndex, attachToActiveBlock: true))
                nextScreenshotIndex += 1
            }

            if !cleaned.isEmpty {
                block.textParts.append(cleaned)
                state = .bufferingAnnotation(block)
            }

            if matchedEnd {
                if let record = flush(at: timestamp, context: context) {
                    effects.append(.emitBlock(record))
                } else {
                    state = .idle
                }
            }
            return effects
        }

        if let remainder = matchLeadingPhrase(in: trimmed, phrases: config.commandStart) {
            if let flushed = flush(at: timestamp, context: context) {
                effects.append(.emitBlock(flushed))
            }
            let sequence = allocateSequence()
            var block = ActiveBlock(
                type: .command,
                sequence: sequence,
                startedAt: timestamp,
                activeContext: context
            )
            state = .bufferingCommand(block)

            var nextScreenshotIndex = 1
            let (cleaned, snapCount, matchedEnd) = processInBlockText(
                remainder,
                endPhrases: config.commandEnd
            )
            for _ in 0..<snapCount {
                effects.append(.captureScreenshot(sequence: sequence, index: nextScreenshotIndex, attachToActiveBlock: true))
                nextScreenshotIndex += 1
            }

            if !cleaned.isEmpty {
                block.textParts.append(cleaned)
                state = .bufferingCommand(block)
            }

            if matchedEnd {
                if let record = flush(at: timestamp, context: context) {
                    effects.append(.emitBlock(record))
                } else {
                    state = .idle
                }
            }
            return effects
        }

        switch state {
        case .idle:
            switch config.unframedSpeechBehavior {
            case .ignore:
                return [.ignoredUnframed(trimmed)]
            case .autoAnnotation:
                let sequence = allocateSequence()
                effects.append(.captureScreenshot(sequence: sequence, index: 1, attachToActiveBlock: false))
                let record = EmittedRecord(
                    type: .annotation,
                    sessionId: sessionId,
                    sequence: sequence,
                    startedAt: DateFormatting.iso8601Milliseconds(timestamp),
                    completedAt: DateFormatting.iso8601Milliseconds(timestamp),
                    text: trimmed,
                    screenshots: [],
                    activeContext: context
                )
                effects.append(.emitBlock(record))
                return effects
            }

        case .bufferingAnnotation(var block):
            var nextScreenshotIndex = block.screenshots.count + 1
            let (cleaned, snapCount, matchedEnd) = processInBlockText(
                trimmed,
                endPhrases: config.annotationEnd
            )
            for _ in 0..<snapCount {
                effects.append(.captureScreenshot(sequence: block.sequence, index: nextScreenshotIndex, attachToActiveBlock: true))
                nextScreenshotIndex += 1
            }
            if !cleaned.isEmpty {
                block.textParts.append(cleaned)
            }
            if block.activeContext == nil, let context {
                block.activeContext = context
            }
            state = .bufferingAnnotation(block)

            if matchedEnd {
                if let record = flush(at: timestamp, context: context) {
                    effects.append(.emitBlock(record))
                } else {
                    state = .idle
                }
            }
            return effects

        case .bufferingCommand(var block):
            var nextScreenshotIndex = block.screenshots.count + 1
            let (cleaned, snapCount, matchedEnd) = processInBlockText(
                trimmed,
                endPhrases: config.commandEnd
            )
            for _ in 0..<snapCount {
                effects.append(.captureScreenshot(sequence: block.sequence, index: nextScreenshotIndex, attachToActiveBlock: true))
                nextScreenshotIndex += 1
            }
            if !cleaned.isEmpty {
                block.textParts.append(cleaned)
            }
            if block.activeContext == nil, let context {
                block.activeContext = context
            }
            state = .bufferingCommand(block)

            if matchedEnd {
                if let record = flush(at: timestamp, context: context) {
                    effects.append(.emitBlock(record))
                } else {
                    state = .idle
                }
            }
            return effects
        }
    }

    // MARK: - Private Matching Helpers

    private mutating func allocateSequence() -> Int {
        let value = nextSequence
        nextSequence += 1
        return value
    }

    private func processInBlockText(
        _ input: String,
        endPhrases: [String]
    ) -> (cleanedText: String, snapCount: Int, matchedEnd: Bool) {
        var working = input
        var matchedEnd = false

        // First strip trailing end delimiter so an end phrase isn't obscured by punctuation.
        if let strippedEnd = stripTrailingPhrase(in: working, phrases: endPhrases) {
            working = strippedEnd
            matchedEnd = true
        }

        let (withoutSnaps, snapCount) = stripSnapTriggers(in: working, phrases: config.snapTrigger)
        working = withoutSnaps

        // Also re-check trailing end delimiter in case a snap trigger followed or preceded it.
        if !matchedEnd, let strippedEnd = stripTrailingPhrase(in: working, phrases: endPhrases) {
            working = strippedEnd
            matchedEnd = true
        }

        let cleaned = cleanResidualSpacing(working)
        return (cleaned, snapCount, matchedEnd)
    }

    private func matchLeadingPhrase(in input: String, phrases: [String]) -> String? {
        let trimmed = trimLeadingPunctuationAndSpace(input)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()

        for phrase in phrases where !phrase.isEmpty {
            guard lowered.hasPrefix(phrase) else { continue }
            let afterPrefixIndex = trimmed.index(trimmed.startIndex, offsetBy: phrase.count)
            if afterPrefixIndex == trimmed.endIndex || !isWordScalar(trimmed[afterPrefixIndex]) {
                let tail = String(trimmed[afterPrefixIndex...])
                return trimLeadingPunctuationAndSpace(tail)
            }
        }
        return nil
    }

    private func stripTrailingPhrase(in input: String, phrases: [String]) -> String? {
        let trimmed = trimTrailingPunctuationAndSpace(input)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()

        for phrase in phrases where !phrase.isEmpty {
            guard lowered.hasSuffix(phrase) else { continue }
            let beforeSuffixIndex = trimmed.index(trimmed.endIndex, offsetBy: -phrase.count)
            let isBoundaryStart: Bool
            if beforeSuffixIndex == trimmed.startIndex {
                isBoundaryStart = true
            } else {
                let prevIndex = trimmed.index(before: beforeSuffixIndex)
                isBoundaryStart = !isWordScalar(trimmed[prevIndex])
            }
            if isBoundaryStart {
                let head = String(trimmed[..<beforeSuffixIndex])
                return trimTrailingSeparatorPunctuationAndSpace(head)
            }
        }
        return nil
    }

    private func stripSnapTriggers(in input: String, phrases: [String]) -> (String, Int) {
        guard !input.isEmpty, !phrases.isEmpty else { return (input, 0) }
        var working = input
        var snapCount = 0

        for phrase in phrases where !phrase.isEmpty {
            let escaped = NSRegularExpression.escapedPattern(for: phrase)
            let pattern = "(?i)(?<![\\p{L}\\p{N}])\(escaped)(?![\\p{L}\\p{N}])[\\s,;:\\-—.]*"
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let nsRange = NSRange(working.startIndex..<working.endIndex, in: working)
            let matches = regex.matches(in: working, range: nsRange)
            if !matches.isEmpty {
                snapCount += matches.count
                working = regex.stringByReplacingMatches(in: working, range: nsRange, withTemplate: " ")
            }
        }

        return (cleanResidualSpacing(working), snapCount)
    }

    private func trimLeadingPunctuationAndSpace(_ s: String) -> String {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.;:!?-—–\"'"))
        var index = s.startIndex
        while index < s.endIndex {
            let scalars = s[index].unicodeScalars
            if scalars.allSatisfy({ trimSet.contains($0) }) {
                index = s.index(after: index)
            } else {
                break
            }
        }
        return String(s[index...])
    }

    private func trimTrailingPunctuationAndSpace(_ s: String) -> String {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?,;:"))
        var end = s.endIndex
        while end > s.startIndex {
            let prev = s.index(before: end)
            if s[prev].unicodeScalars.allSatisfy({ trimSet.contains($0) }) {
                end = prev
            } else {
                break
            }
        }
        return String(s[..<end])
    }

    private func trimTrailingSeparatorPunctuationAndSpace(_ s: String) -> String {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:-—–"))
        var end = s.endIndex
        while end > s.startIndex {
            let prev = s.index(before: end)
            if s[prev].unicodeScalars.allSatisfy({ trimSet.contains($0) }) {
                end = prev
            } else {
                break
            }
        }
        return String(s[..<end])
    }

    private func cleanResidualSpacing(_ s: String) -> String {
        let collapsed = s.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        return collapsed
            .replacingOccurrences(of: "\\s+([,.!?;:])", with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isWordScalar(_ ch: Character) -> Bool {
        ch.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }
}
