#if os(macOS) || os(iOS)
import Combine
import CoreData
import SwiftData
import SwiftUI

extension View {
    /// Keep track of committed changes across tab switches and iPad detail replacement.
    /// A hidden report only advances its revision. Its queries live on the visible screen.
    func trackStatisticsChanges(in cache: StatisticsPresentationCache) -> some View {
        onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)
            .merge(with: NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange))
            .receive(on: RunLoop.main)) { notification in
            cache.recordChange(notification)
        }
    }
}
#endif
