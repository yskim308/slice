import SwiftUI
import SliceCore

struct TimeRangeSlider: View {
    @Binding var lowerMinute: Int
    @Binding var upperMinute: Int
    let minBound: Int
    let maxBound: Int
    let step: Int

    @State private var activeThumb: Thumb? = nil

    private enum Thumb {
        case lower, upper
    }

    private let thumbSize: CGFloat = 16
    private let trackHeight: CGFloat = 6

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let usableWidth = max(1, geo.size.width - thumbSize)
                let span = max(1, maxBound - minBound)

                let lowerRatio = CGFloat(lowerMinute - minBound) / CGFloat(span)
                let upperRatio = CGFloat(upperMinute - minBound) / CGFloat(span)
                let lowerX = lowerRatio * usableWidth
                let upperX = upperRatio * usableWidth

                ZStack(alignment: .leading) {
                    // Background track
                    Capsule()
                        .fill(Color.primary.opacity(0.12))
                        .frame(height: trackHeight)
                        .padding(.horizontal, thumbSize / 2)

                    // Active selected range
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(4, upperX - lowerX), height: trackHeight)
                        .offset(x: lowerX + thumbSize / 2)

                    // Midnight marker if range crosses 1440
                    if minBound < 1440 && maxBound > 1440 {
                        let midRatio = CGFloat(1440 - minBound) / CGFloat(span)
                        let midX = midRatio * usableWidth + thumbSize / 2
                        Rectangle()
                            .fill(Color.orange.opacity(0.85))
                            .frame(width: 2, height: 14)
                            .offset(x: midX - 1)
                            .help("Midnight (00:00)")
                    }

                    // Lower thumb
                    thumbView(isActive: activeThumb == .lower)
                        .offset(x: lowerX)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    activeThumb = .lower
                                    let ratio = max(0, min(1, (value.location.x - thumbSize / 2) / usableWidth))
                                    let rawMin = minBound + Int((Double(ratio) * Double(span)).rounded())
                                    let snapped = TimeSlotMath.snap(rawMin, intervalMinutes: step, minMinute: minBound, maxMinute: upperMinute - step)
                                    lowerMinute = snapped
                                }
                                .onEnded { _ in activeThumb = nil }
                        )

                    // Upper thumb
                    thumbView(isActive: activeThumb == .upper)
                        .offset(x: upperX)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    activeThumb = .upper
                                    let ratio = max(0, min(1, (value.location.x - thumbSize / 2) / usableWidth))
                                    let rawMin = minBound + Int((Double(ratio) * Double(span)).rounded())
                                    let snapped = TimeSlotMath.snap(rawMin, intervalMinutes: step, minMinute: lowerMinute + step, maxMinute: maxBound)
                                    upperMinute = snapped
                                }
                                .onEnded { _ in activeThumb = nil }
                        )
                }
                .frame(height: 22)
            }
            .frame(height: 22)

            // Subtle axis labels
            HStack {
                Text(TimeSlotMath.formatCompact(minBound))
                Spacer()
                if minBound < 1440 && maxBound > 1440 {
                    Text("00:00")
                        .foregroundStyle(Color.orange)
                    Spacer()
                }
                Text(TimeSlotMath.formatCompact(maxBound))
            }
            .font(.system(size: 9.5, design: .monospaced))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, thumbSize / 2)
        }
    }

    private func thumbView(isActive: Bool) -> some View {
        Circle()
            .fill(Color(nsColor: .controlBackgroundColor))
            .frame(width: thumbSize, height: thumbSize)
            .overlay(
                Circle()
                    .strokeBorder(isActive ? Color.accentColor : Color.primary.opacity(0.3), lineWidth: isActive ? 2.5 : 1.5)
            )
            .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
    }
}
