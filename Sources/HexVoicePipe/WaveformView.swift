import SwiftUI

struct WaveformView: View {
    let level: Float
    let isAnimating: Bool
    var barColor: Color = Theme.textSecondary
    var barCount: Int = 5

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isAnimating)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<barCount, id: \.self) { index in
                    let factor = barHeightFactor(index: index, phase: phase)
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(barColor)
                        .frame(width: 2.2, height: max(3, factor * 16))
                }
            }
            .frame(height: 16, alignment: .center)
        }
    }

    private func barHeightFactor(index: Int, phase: TimeInterval) -> CGFloat {
        let baseWeights: [CGFloat] = [0.38, 0.72, 1.0, 0.68, 0.35]
        let base = baseWeights[index % baseWeights.count]
        guard isAnimating else {
            return base * 0.55
        }
        let wave = sin(phase * 7.5 + Double(index) * 1.15) * 0.3 + 0.7
        let energy = max(0.28, CGFloat(level))
        return min(1.0, max(0.2, base * CGFloat(wave) * (0.45 + energy * 0.75)))
    }
}

struct BrandWaveformGlyph: View {
    var body: some View {
        HStack(spacing: 2.2) {
            ForEach([0.42, 0.78, 1.0, 0.70, 0.38], id: \.self) { ratio in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Theme.accentGreen)
                    .frame(width: 2.4, height: 18 * ratio)
            }
        }
    }
}
