import SwiftUI
import SwiftData
import AppKit

final class SliceAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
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
            let container = try ModelContainerFactory.makeContainer()
            self.modelContainer = container
            let settingsStore = SettingsStore()
            let sliceStore = SliceStore(modelContext: container.mainContext)
            sliceStore.seedDefaultCategoriesIfNeeded()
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
                .modelContainer(modelContainer)
        }
        .menuBarExtraStyle(.window)
    }
}
