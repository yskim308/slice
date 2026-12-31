import SwiftUI
import AppKit
import SliceCore

enum GridInputMode: String, Equatable {
    case normal = "NORMAL"
    case visual = "VISUAL"
    case insert = "INSERT"
}

/// Captures `keyDown` events for a specific host window while no text editor (`NSTextView`) is active,
/// preventing SwiftUI `@FocusState` loss when switching apps, clicking sidebars, or using popovers.
@MainActor
final class KeyDownMonitorBox {
    weak var hostWindow: NSWindow?
    var onKeyDown: ((NSEvent) -> Bool)?
    private var monitor: Any?

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self,
                      let win = self.hostWindow,
                      event.window === win,
                      win.isKeyWindow,
                      win.attachedSheet == nil,
                      !(win.firstResponder is NSTextView),
                      let handler = self.onKeyDown else {
                    return false
                }
                return handler(event)
            }
            return handled ? nil : event
        }
    }

    func remove() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        onKeyDown = nil
    }
}

struct WindowHostingProbe: NSViewRepresentable {
    let onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            onResolve(view?.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window {
            onResolve(window)
        }
    }
}

/// Non-observable width storage updated via `.onGeometryChange` so pointer hit-testing reads live width
/// without mutating `@State` or invalidating view bodies on every resize animation frame.
@MainActor
final class LayoutWidthBox {
    var value: CGFloat
    init(_ value: CGFloat = 600) {
        self.value = value
    }
}

struct TimeAxisLayout: Equatable {
    let dayStartMinute: Int
    let dayEndMinute: Int
    let intervalMinutes: Int
    let pixelsPerHour: CGFloat
    let midnightBannerHeight: CGFloat

    var hasMidnightBanner: Bool { dayStartMinute < 1440 && dayEndMinute > 1440 }
    var pixelsPerMinute: CGFloat { pixelsPerHour / 60.0 }
    var rowHeight: CGFloat { CGFloat(intervalMinutes) * pixelsPerMinute }
    var totalHeight: CGFloat {
        CGFloat(max(60, dayEndMinute - dayStartMinute)) * pixelsPerMinute
            + (hasMidnightBanner ? midnightBannerHeight : 0)
    }

    func y(for minute: Int, isEndBoundary: Bool = false) -> CGFloat {
        var offset = CGFloat(minute - dayStartMinute) * pixelsPerMinute
        if hasMidnightBanner && (isEndBoundary ? minute > 1440 : minute >= 1440) {
            offset += midnightBannerHeight
        }
        return offset
    }

    func rowIndex(atY y: CGFloat, slotCount: Int) -> Int? {
        guard slotCount > 0 else { return nil }
        var adjusted = y
        if hasMidnightBanner {
            let midTop = CGFloat(1440 - dayStartMinute) * pixelsPerMinute
            if adjusted >= midTop + midnightBannerHeight {
                adjusted -= midnightBannerHeight
            } else if adjusted >= midTop {
                adjusted = midTop
            }
        }
        let minuteOffset = adjusted / pixelsPerMinute
        return max(0, min(slotCount - 1, Int(minuteOffset / CGFloat(intervalMinutes))))
    }
}

struct DateNavButtons: View {
    let todayTitle: String
    let onPrevious: () -> Void
    let onToday: () -> Void
    let onNext: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onPrevious) { Image(systemName: "chevron.left") }
                .buttonStyle(.bordered).controlSize(.small)
            Button(todayTitle, action: onToday)
                .buttonStyle(.bordered).controlSize(.small)
            Button(action: onNext) { Image(systemName: "chevron.right") }
                .buttonStyle(.bordered).controlSize(.small)
        }
    }
}

struct UndoRedoButtons: View {
    @Environment(SliceStore.self) private var store

    var body: some View {
        HStack(spacing: 3) {
            Button { store.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(!store.canUndo)
                .help(store.undoActionName.map { "Undo \($0) (⌘Z)" } ?? "Undo (⌘Z)")
            Button { store.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(!store.canRedo)
                .help(store.redoActionName.map { "Redo \($0) (⇧⌘Z)" } ?? "Redo (⇧⌘Z)")
        }
    }
}

struct StackedCategoryBar: View {
    let segments: [(colorHex: String, minutes: Int)]
    let totalMinutes: Int
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let total = max(1, totalMinutes)
            let ordered = segments.sorted { $0.minutes > $1.minutes }
            HStack(spacing: 1) {
                if ordered.isEmpty {
                    RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08))
                } else {
                    ForEach(Array(ordered.enumerated()), id: \.offset) { _, seg in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(hex: seg.colorHex))
                            .frame(width: max(3, geo.size.width * CGFloat(seg.minutes) / CGFloat(total)))
                    }
                }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: height / 2))
    }
}

extension NSEvent {
    var isDeleteKey: Bool {
        keyCode == 51 || keyCode == 117
    }

    /// Maps Arrow keys and vim-style `h/j/k/l` (plus `Shift` to extend) while ignoring Cmd/Option/Control chords.
    var navigationDelta: (dDay: Int, dRow: Int)? {
        let mods = modifierFlags.intersection([.command, .control, .option, .shift])
        guard mods.isSubset(of: [.shift]) else { return nil }
        switch keyCode {
        case 123: return (-1, 0) // Left
        case 124: return (1, 0)  // Right
        case 125: return (0, 1)  // Down
        case 126: return (0, -1) // Up
        default:
            switch charactersIgnoringModifiers?.lowercased() {
            case "h": return (-1, 0)
            case "j": return (0, 1)
            case "k": return (0, -1)
            case "l": return (1, 0)
            default: return nil
            }
        }
    }
}
