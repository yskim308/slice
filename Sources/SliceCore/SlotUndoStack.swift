import Foundation

/// Immutable value snapshot of a discrete slot's persisted content.
public struct SlotState: Sendable, Equatable {
    public let durationMinutes: Int
    public let categoryID: UUID?
    public let note: String

    public init(durationMinutes: Int, categoryID: UUID?, note: String) {
        self.durationMinutes = durationMinutes
        self.categoryID = categoryID
        self.note = note
    }
}

/// Before/after diff for a single slot address.
public struct SlotChange: Sendable, Equatable {
    public let address: SlotAddress
    public let before: SlotState?
    public let after: SlotState?

    public init(address: SlotAddress, before: SlotState?, after: SlotState?) {
        self.address = address
        self.before = before
        self.after = after
    }
}

/// Atomic user edit covering one or more discrete slots.
public struct SlotEditCommand: Sendable, Equatable {
    public let actionName: String
    public let changes: [SlotChange]

    public init(actionName: String, changes: [SlotChange]) {
        self.actionName = actionName
        self.changes = changes
    }
}

/// Bounded undo/redo stack for discrete slot mutations.
public struct SlotUndoStack: Sendable {
    public let maxDepth: Int
    private var undoStack: [SlotEditCommand] = []
    private var redoStack: [SlotEditCommand] = []

    public init(maxDepth: Int = 100) {
        self.maxDepth = max(1, maxDepth)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoActionName: String? { undoStack.last?.actionName }
    public var redoActionName: String? { redoStack.last?.actionName }
    public var undoCount: Int { undoStack.count }
    public var redoCount: Int { redoStack.count }

    public mutating func record(_ command: SlotEditCommand) {
        guard !command.changes.isEmpty else { return }
        undoStack.append(command)
        if undoStack.count > maxDepth {
            undoStack.removeFirst(undoStack.count - maxDepth)
        }
        redoStack.removeAll()
    }

    public mutating func popUndo() -> SlotEditCommand? {
        guard let command = undoStack.popLast() else { return nil }
        redoStack.append(command)
        return command
    }

    public mutating func popRedo() -> SlotEditCommand? {
        guard let command = redoStack.popLast() else { return nil }
        undoStack.append(command)
        return command
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
