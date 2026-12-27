import SwiftUI
import SwiftData
import AppKit

final class SliceAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // Load Resources/AppIcon.png when running unbundled via `swift run Slice`.
        if Bundle.main.bundleURL.pathExtension != "app" {
            let iconURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources/AppIcon.png")
            if let img = NSImage(contentsOf: iconURL) {
                NSApp.applicationIconImage = img
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
struct SliceApp: App {
    @NSApplicationDelegateAdaptor(SliceAppDelegate.self) private var appDelegate

    private let modelContainer: ModelContainer
    @State private var settings: SettingsStore
    @State private var store: SliceStore

    init() {
        do {
            let isDemo = ProcessInfo.processInfo.environment["SLICE_DEMO"] == "1"
                || CommandLine.arguments.contains("--demo")
            let container = try ModelContainerFactory.makeContainer(inMemory: isDemo)
            self.modelContainer = container
            let settingsStore = SettingsStore(defaults: isDemo ? UserDefaults(suiteName: "com.slice.app.demo") ?? .standard : .standard)
            let sliceStore = SliceStore(modelContext: container.mainContext)
            sliceStore.seedDefaultCategoriesIfNeeded()
            if isDemo {
                settingsStore.intervalMinutes = 20
                settingsStore.dayStartMinute = 480
                settingsStore.dayEndMinute = 1560
                settingsStore.weekStartsOnMonday = false
                DemoDataSeeder.seed(into: sliceStore, today: settingsStore.currentLogicalSlot().dayKey)
            }
            _settings = State(initialValue: settingsStore)
            _store = State(initialValue: sliceStore)
        } catch {
            fatalError("Failed to initialize Slice SwiftData container: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup("Slice", id: "main") {
            RootView()
                .environment(settings)
                .environment(store)
                .frame(minWidth: 980, minHeight: 620)
        }
        .modelContainer(modelContainer)
        .defaultSize(width: 1260, height: 800)
        .commands {
            CommandGroup(replacing: .undoRedo) {
                Button(store.undoActionName.map { "Undo \($0)" } ?? "Undo") {
                    if let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
                       let textUndo = textView.undoManager,
                       textUndo.canUndo {
                        textUndo.undo()
                    } else {
                        store.undo()
                    }
                }
                .keyboardShortcut("z", modifiers: .command)

                Button(store.redoActionName.map { "Redo \($0)" } ?? "Redo") {
                    if let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
                       let textUndo = textView.undoManager,
                       textUndo.canRedo {
                        textUndo.redo()
                    } else {
                        store.redo()
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView(settings: settings)
        }

        MenuBarExtra {
            MenuBarPopoverView()
                .environment(settings)
                .environment(store)
                .modelContainer(modelContainer)
        } label: {
            MenuBarLabelView()
                .environment(settings)
                .environment(store)
        }
        .menuBarExtraStyle(.window)
    }
}
