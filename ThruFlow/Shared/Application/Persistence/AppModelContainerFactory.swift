import Foundation
import Security
import SwiftData

enum AppModelContainerFactory {
#if THRUFLOW_LOCAL_BETA
    static let cloudKitContainerIdentifier = "iCloud.com.shigorefu.thruflow.beta200"
    static let appGroupIdentifier = "group.com.shigorefu.thruflow.beta200"
#else
    static let cloudKitContainerIdentifier = "iCloud.com.shigorefu.thruflow"
    static let appGroupIdentifier = "group.com.shigorefu.thruflow"
#endif
    static let schema: Schema = {
        var models: [any PersistentModel.Type] = [
            Area.self, Project.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self
        ]
#if THRUFLOW_LOCAL_BETA
        models += [DayActivity.self, ActivityInterval.self]
#endif
        return Schema(models)
    }()

#if THRUFLOW_LOCAL_BETA
    private static func makeServerProjection() -> ModelContainer {
        let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do { return try ModelContainer(for: schema, configurations: [memory]) }
        catch { fatalError("Cannot create the isolated server projection: \(error)") }
    }
#endif

    static func make() -> ModelContainer {
#if THRUFLOW_LOCAL_BETA
        if !isRunningTests {
            BetaStorage.isolatePreferences()
            if BetaStorage.usesServer {
                return makeServerProjection()
            }
            do {
                let support = try FileManager.default.url(
                    for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
                )
                return try makeLocalBetaContainer(in: support)
            } catch {
                fatalError("Could not create local beta ModelContainer: \(error)")
            }
        }
#endif
        let configuration: ModelConfiguration
        if isRunningTests {
            configuration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: true,
                cloudKitDatabase: .none
            )
        } else if !usesCloudKitForCurrentProcess {
            configuration = ModelConfiguration(
                schema: schema,
                url: persistentStoreURL,
                cloudKitDatabase: .none
            )
        } else {
            configuration = ModelConfiguration(
                schema: schema,
                url: persistentStoreURL,
                cloudKitDatabase: .private(cloudKitContainerIdentifier)
            )
        }

        do {
            let container = try ModelContainer(for: schema, configurations: [configuration])
#if DEBUG
            if ScreenshotMode.isEnabled() {
                try ScreenshotDataSeeder.seedIfNeeded(in: container, now: ScreenshotMode.referenceDate, language: ScreenshotMode.language())
            } else if usesDemoData {
                try StatisticsDemoData.seed(modelContext: container.mainContext)
            }
#endif
            return container
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }

#if THRUFLOW_LOCAL_BETA || (DEBUG && os(macOS))
    static func makeLocalBetaContainer(in support: URL) throws -> ModelContainer {
#if THRUFLOW_LOCAL_BETA
        try makePersistentBetaContainer(in: support)
#else
        try makeTransientBetaContainer(in: support)
#endif
    }

    static func makePersistentBetaContainer(in support: URL) throws -> ModelContainer {
        let directory = try BetaProductionSnapshot.privateDirectory(in: support)
        let source = support.appendingPathComponent("ProductionPreview-import.store")
        do {
            if let existing = try BetaProductionSnapshot.existingCopy(in: directory) {
                return try localContainer(at: existing)
            }
            if FileManager.default.fileExists(atPath: source.path) {
                let copy = try BetaProductionSnapshot.stageImport(source: source, in: directory)
                do {
                    let container = try localContainer(at: copy)
                    try normalizeImportedTasks(in: container)
                    try BetaProductionSnapshot.commit(copy: copy, in: directory)
                    return container
                } catch {
                    // Only the unpublished generation created above belongs to this attempt.
                    try? FileManager.default.removeItem(at: copy.deletingLastPathComponent())
                    throw error
                }
            }
        } catch {
            PersistenceIssueCenter.shared.report(error, operation: .dataLoad)
        }
        // A failed import never replaces a previous copy or the independent beta store.
        return try localContainer(at: directory.appendingPathComponent("Independent.store"))
    }

    private static func normalizeImportedTasks(in container: ModelContainer) throws {
        let context = ModelContext(container)
        let areas = FetchDescriptor<Area>(predicate: #Predicate {
            $0.typeRawValue == "nice" || $0.typeRawValue == "bonus"
        })
        for area in try context.fetch(areas) { area.type = .neutral }
        let tasks = FetchDescriptor<Todo>(predicate: #Predicate { $0.isRoomIfPossible })
        for task in try context.fetch(tasks) { task.isRoomIfPossible = false }
        if context.hasChanges { try context.save() }
    }

#if DEBUG && os(macOS)
    // Keep the 1.x diagnostic snapshot behavior separate from the persistent 2.0 preview.
    static func makeTransientBetaContainer(in support: URL) throws -> ModelContainer {
        let files = FileManager.default
        let source = support.appendingPathComponent("ProductionPreview-import.store")
        let generations = support.appendingPathComponent("ProductionPreview-copies", isDirectory: true)
        if files.fileExists(atPath: source.path) {
            do {
                let copy = try BetaProductionSnapshot.prepare(source: source, in: generations)
                let container: ModelContainer
                do {
                    container = try localContainer(at: copy)
                } catch {
                    try? files.removeItem(at: copy.deletingLastPathComponent())
                    throw error
                }
                let current = copy.deletingLastPathComponent().lastPathComponent
                let siblings = try? files.contentsOfDirectory(at: generations, includingPropertiesForKeys: nil)
                for previous in siblings ?? [] where previous.lastPathComponent != current
                    && UUID(uuidString: previous.lastPathComponent) != nil {
                    try? files.removeItem(at: previous)
                }
                return container
            } catch {
                // Report the import failure while keeping the beta's independent store usable.
                PersistenceIssueCenter.shared.report(error, operation: .dataLoad)
            }
        }
        return try localContainer(at: support.appendingPathComponent(storeFilename(for: currentStoreEnvironment)))
    }
#endif

    private static func localContainer(at url: URL) throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
#endif

    static var usesCloudKitForCurrentProcess: Bool {
#if THRUFLOW_LOCAL_BETA
        false
#else
        shouldUseCloudKit(
            isRunningTests: isRunningTests,
            isCloudKitDisabled: isCloudKitDisabled,
            isRunningInSimulator: isRunningInSimulator,
            hasCloudKitEntitlement: hasCloudKitEntitlement
        )
#endif
    }

    static var usesDemoData: Bool {
#if DEBUG
        ProcessInfo.processInfo.arguments.contains("--demo-data")
#else
        false
#endif
    }

    private static var isRunningTests: Bool {
        let processInfo = ProcessInfo.processInfo
        return ScreenshotMode.isEnabled() || usesDemoData || processInfo.environment["XCTestConfigurationFilePath"] != nil ||
            processInfo.arguments.contains("--uitesting")
    }

    private static var isCloudKitDisabled: Bool {
        let processInfo = ProcessInfo.processInfo
        return processInfo.environment["THRUFLOW_DISABLE_CLOUDKIT"] == "1" ||
            processInfo.arguments.contains("--local-store")
    }

    private static var isRunningInSimulator: Bool {
#if targetEnvironment(simulator)
        true
#else
        false
#endif
    }

    private static var persistentStoreURL: URL {
        let fileManager = FileManager.default
        let applicationSupportDirectory: URL

        if let appGroupDirectory = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) {
            applicationSupportDirectory = appGroupDirectory
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
        } else if let localApplicationSupportDirectory = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            applicationSupportDirectory = localApplicationSupportDirectory
        } else {
            fatalError("Could not resolve the Application Support directory")
        }

        do {
            try fileManager.createDirectory(
                at: applicationSupportDirectory,
                withIntermediateDirectories: true
            )
        } catch {
            fatalError("Could not create the Application Support directory: \(error)")
        }

        return applicationSupportDirectory.appendingPathComponent(
            storeFilename(for: currentStoreEnvironment),
            isDirectory: false
        )
    }

    private static var currentStoreEnvironment: StoreEnvironment {
#if DEBUG
        .development
#else
        .production
#endif
    }

    enum StoreEnvironment: Sendable {
        case development
        case production
    }

    static func storeFilename(for environment: StoreEnvironment) -> String {
        switch environment {
        case .development:
            "default-development.store"
        case .production:
            "default.store"
        }
    }

    private static var hasCloudKitEntitlement: Bool {
#if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let containerIdentifiers = SecTaskCopyValueForEntitlement(
                  task,
                  "com.apple.developer.icloud-container-identifiers" as CFString,
                  nil
              ) as? [String] else {
            return false
        }

        return containerIdentifiers.contains(cloudKitContainerIdentifier)
#else
        true
#endif
    }

    static func shouldUseCloudKit(
        isRunningTests: Bool,
        isCloudKitDisabled: Bool,
        isRunningInSimulator: Bool,
        hasCloudKitEntitlement: Bool
    ) -> Bool {
        !isRunningTests &&
            !isCloudKitDisabled &&
            !isRunningInSimulator &&
            hasCloudKitEntitlement
    }
}
