import Foundation
import SwiftData

/// Deliberately separate from FlowSession. These intervals never earn focused Blocks.
@Model
final class DayActivity {
    var id: UUID = UUID()
    var name: String = ""
    var symbol: String = "sparkles"
    var areaID: UUID?
    var createdAt: Date = Date.now

    init(name: String, symbol: String, areaID: UUID? = nil) {
        self.name = name
        self.symbol = symbol
        self.areaID = areaID
    }
}

@Model
final class ActivityInterval {
    var id: UUID = UUID()
    var activityID: UUID = UUID()
    var name: String = ""
    var symbol: String = ""
    var areaID: UUID?
    var startedAt: Date = Date.now
    var endedAt: Date?

    init(activity: DayActivity, at start: Date) {
        activityID = activity.id
        name = activity.name
        areaID = activity.areaID
        symbol = activity.symbol
        startedAt = start
    }
}
