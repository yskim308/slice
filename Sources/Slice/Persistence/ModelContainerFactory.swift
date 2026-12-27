import Foundation
import SwiftData

enum ModelContainerFactory {
    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([
            SliceCategory.self,
            TimeEntry.self,
            SavedFilter.self
        ])

        if inMemory {
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try ModelContainer(for: schema, configurations: [config])
        }

        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let sliceDir = appSupport.appendingPathComponent("Slice", isDirectory: true)
        if !FileManager.default.fileExists(atPath: sliceDir.path) {
            try FileManager.default.createDirectory(at: sliceDir, withIntermediateDirectories: true)
        }
        let storeURL = sliceDir.appendingPathComponent("slice.store")
        let config = ModelConfiguration(schema: schema, url: storeURL)
        return try ModelContainer(for: schema, configurations: [config])
    }
}
