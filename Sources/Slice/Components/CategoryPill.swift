import SwiftUI

struct CategoryPill: View {
    let name: String
    let colorHex: String
    var shortcutKey: String? = nil
    var isSelected: Bool = false
    var isCompact: Bool = false
    var showDot: Bool = true
    var action: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let action {
                Button(action: action) {
                    pillBody
                }
                .buttonStyle(.plain)
            } else {
                pillBody
            }
        }
    }

    private var pillBody: some View {
        HStack(spacing: isCompact ? 4 : 6) {
            if showDot {
                Circle()
                    .fill(Color.sliceAccent(hex: colorHex, colorScheme: colorScheme))
                    .frame(width: isCompact ? 7 : 8, height: isCompact ? 7 : 8)
            }

            if let shortcutKey, !shortcutKey.isEmpty, !isCompact {
                Text(shortcutKey)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.sliceInk(hex: colorHex, colorScheme: colorScheme).opacity(0.65))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.black.opacity(colorScheme == .dark ? 0.25 : 0.08))
                    )
            }

            Text(name)
                .font(.system(size: isCompact ? 11 : 12, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(Color.sliceInk(hex: colorHex, colorScheme: colorScheme))
                .lineLimit(1)
        }
        .padding(.horizontal, isCompact ? 7 : 10)
        .padding(.vertical, isCompact ? 3 : 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.sliceFill(hex: colorHex, colorScheme: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Color.accentColor
                        : Color.sliceAccent(hex: colorHex, colorScheme: colorScheme).opacity(0.35),
                    lineWidth: isSelected ? 1.8 : 0.8
                )
        )
    }
}

struct CategorySwatchDot: View {
    let colorHex: String
    var size: CGFloat = 10
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Circle()
            .fill(Color(hex: colorHex))
            .frame(width: size, height: size)
            .overlay(
                Circle()
                    .strokeBorder(Color.sliceAccent(hex: colorHex, colorScheme: colorScheme).opacity(0.5), lineWidth: 0.75)
            )
    }
}
