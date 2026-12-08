import Foundation
import Security
import SwiftData

enum AppModelContainerFactory {
    static let cloudKitContainerIdentifier = "iCloud.com.shigorefu.thruflow"
    static let appGroupIdentifier = "group.com.shigorefu.thruflow"
    static let schema = Schema([
        Area.self,
        Project.self,
        Todo.self,
        FlowSession.self,
        FlowSegment.self,
        FlowBreak.self,
    ])

    static func make() -> ModelContainer {
#if THRUFLOW_LOCAL_BETA
        if !isRunningTests {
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
