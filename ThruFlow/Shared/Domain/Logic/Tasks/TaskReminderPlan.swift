import Foundation

enum TaskTimeFormatting {
    static func parse(_ text: String) -> Int? {
        let bytes = Array(text.utf8)
        guard bytes.count == 4 || bytes.count == 5 else { return nil }
        let colon = bytes.count - 3
        guard bytes[colon] == 58,
              bytes.enumerated().allSatisfy({ $0.offset == colon || (48...57).contains($0.element) }) else { return nil }
        let hour = bytes[..<colon].reduce(0) { $0 * 10 + Int($1 - 48) }
        let minute = Int(bytes[colon + 1] - 48) * 10 + Int(bytes[colon + 2] - 48)
        guard hour < 24, minute < 60 else { return nil }
        return hour * 60 + minute
    }

    static func text(minutes: Int) -> String {
        String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// Uses the selected civil date, not the custom Flow day boundary.
    /// A missing DST clock time advances to the next valid time; a repeated one uses the first.
    static func date(on day: Date, minutes: Int, calendar: Calendar) -> Date? {
        guard (0..<1440).contains(minutes),
              let result = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60,
                                         second: 0, of: day, matchingPolicy: .nextTime,
                                         repeatedTimePolicy: .first),
              calendar.isDate(result, inSameDayAs: day) else { return nil }
        return result
    }
}

struct TaskReminderRequest: Equatable, Sendable {
    static let prefix = "task.reminder."
    let taskID: UUID
    let title: String
    let body: String
    let fireDate: Date
    var identifier: String { Self.prefix + taskID.uuidString }

    static func taskID(for identifier: String) -> UUID? {
        guard identifier.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(prefix.count)))
    }
}

struct TaskReminderPlan {
    /// Independent of the device's display permission and queue capacity.
    /// Keep recent cancellations only while a peer could still have an alarm.
    func serverStates(todos: [Todo], previous: Set<UUID>, calendar: Calendar, now: Date)
        -> (updatedAt: [UUID: Date], active: Set<UUID>) {
        var updatedAt: [UUID: Date] = [:]
        var active = Set<UUID>()
        for todo in todos {
            var eligible = Self.isEligible(todo)
            if eligible || !previous.contains(todo.id) {
                guard todo.reminderEnabled, let day = todo.scheduledDate, let minutes = todo.scheduledTimeMinutes,
                      let fire = TaskTimeFormatting.date(on: day, minutes: minutes, calendar: calendar) else { continue }
                if fire <= now {
                    // Moving a reminder into the past cancels the old future
                    // deadline. Natural expiry must not race an APNs retry.
                    guard previous.contains(todo.id), todo.updatedAt > fire else { continue }
                    eligible = false
                }
            }
            let stamp = max(todo.updatedAt, todo.area?.archivedAt ?? .distantPast)
            if let existing = updatedAt[todo.id], existing > stamp { continue }
            updatedAt[todo.id] = stamp
            if eligible {
                active.insert(todo.id)
            } else {
                active.remove(todo.id)
            }
        }
        return (updatedAt, active)
    }

    static func isEligible(_ todo: Todo) -> Bool {
        todo.reminderEnabled && !todo.isCompleted && !todo.isArchived && !todo.isDeleted &&
            todo.area.map { !$0.isArchived } == true && todo.scheduledDate != nil &&
            todo.scheduledTimeMinutes.map { (0..<1440).contains($0) } == true
    }

    func requests(todos: [Todo], calendar: Calendar, now: Date, limit: Int = 60) -> [TaskReminderRequest] {
        let requests = todos.compactMap { todo -> TaskReminderRequest? in
            guard Self.isEligible(todo),
                  let day = todo.scheduledDate, let minutes = todo.scheduledTimeMinutes,
                  let date = TaskTimeFormatting.date(on: day, minutes: minutes, calendar: calendar),
                  date > now else { return nil }
            return TaskReminderRequest(taskID: todo.id, title: String(localized: "タスクの時間です"),
                                       body: TodoDisplay.title(for: todo), fireDate: date)
        }
        return Array(requests.sorted {
            $0.fireDate == $1.fireDate ? $0.identifier < $1.identifier : $0.fireDate < $1.fireDate
        }.prefix(max(0, limit)))
    }
}

/// Defaults only apply to a newly assigned clock, never to an existing timed Task.
enum TaskTimingDefaults {
    static func reminderEnabled(previousMinutes: Int?, newMinutes: Int?, current: Bool) -> Bool {
        guard newMinutes != nil else { return false }
        return previousMinutes == nil ? true : current
    }
}
