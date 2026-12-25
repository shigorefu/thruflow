//
//  FlowDashboardBuilder.swift
//  ThruFlow
//
//

import Foundation

struct FlowDashboardSnapshot {
    let date: Date
    let totalFocusSeconds: Int
    let flowCount: Int
    let segments: [FlowDashboardSegment]
    let breaks: [FlowDashboardBreak]
    let seriesSpans: [FlowDashboardSeriesSpan]
    let palette: [String]
    let paletteWeights: [Double]
    let dailyVisualSeed: UInt64

    static func empty(at date: Date = .now) -> FlowDashboardSnapshot {
        FlowDashboardSnapshot(
            date: date,
            totalFocusSeconds: 0,
            flowCount: 0,
            segments: [],
            breaks: [],
            seriesSpans: [],
            palette: ["#0A84FF", "#30D158", "#64D2FF"],
            paletteWeights: [1, 1, 1],
            dailyVisualSeed: 0
        )
    }

    var blocks: Double {
        BlockUnit.blocks(forFocusedSeconds: totalFocusSeconds)
    }

    var intensity: Double {
        min(max(blocks / FlowVisualState.maximumGrowthBlocks, 0), 1)
    }

    func focusShare(for focusSeconds: Int) -> Double {
        guard totalFocusSeconds > 0 else { return 0 }
        return min(max(Double(focusSeconds) / Double(totalFocusSeconds), 0), 1)
    }

    var areaSummaries: [FlowDashboardAreaSummary] {
        Dictionary(grouping: segments, by: \FlowDashboardSegment.areaID)
            .values
            .map { values in
                let first = values[0]
                return FlowDashboardAreaSummary(
                    id: first.areaID,
                    symbol: first.symbol,
                    name: first.areaName,
                    colorHex: first.colorHex,
                    focusSeconds: values.reduce(0) { $0 + $1.focusSeconds }
                )
            }
            .sorted { $0.focusSeconds > $1.focusSeconds }
    }

    var taskSummaries: [FlowDashboardTaskSummary] {
        Dictionary(grouping: segments) { segment in
            segment.taskID?.uuidString ?? "area-\(segment.areaID.uuidString)"
        }
        .map { id, values in
            let first = values[0]
            return FlowDashboardTaskSummary(
                id: id,
                title: first.taskTitle,
                symbol: first.symbol,
                colorHex: first.colorHex,
                focusSeconds: values.reduce(0) { $0 + $1.focusSeconds }
            )
        }
        .sorted {
            if $0.focusSeconds != $1.focusSeconds {
                return $0.focusSeconds > $1.focusSeconds
            }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    var sessionGroups: [FlowDashboardSessionGroup] {
        Dictionary(grouping: segments, by: { $0.session.id })
            .values
            .compactMap { values in
                guard let first = values.min(by: { $0.startedAt < $1.startedAt }),
                      let last = values.max(by: { $0.endedAt < $1.endedAt }) else {
                    return nil
                }

                return FlowDashboardSessionGroup(
                    id: first.session.id,
                    startedAt: first.startedAt,
                    endedAt: last.endedAt,
                    segments: values.sorted { $0.startedAt < $1.startedAt },
                    isActive: values.contains(where: \FlowDashboardSegment.isActive)
                )
            }
            .sorted { $0.startedAt < $1.startedAt }
    }
}

struct FlowDashboardAreaSummary: Identifiable {
    let id: UUID
    let symbol: String
    let name: String
    let colorHex: String
    let focusSeconds: Int
}

struct FlowDashboardTaskSummary: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let colorHex: String
    let focusSeconds: Int
}

struct FlowDashboardSegment: Identifiable {
    let id: UUID
    let session: FlowSession
    let seriesID: UUID
    let storedSegment: FlowSegment?
    let startedAt: Date
    let endedAt: Date
    let startFraction: Double
    let endFraction: Double
    let focusSeconds: Int
    let taskID: UUID?
    let areaID: UUID
    let areaName: String
    let colorHex: String
    let symbol: String
    let taskTitle: String
    let isActive: Bool
}

struct FlowDashboardSessionGroup: Identifiable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date
    let segments: [FlowDashboardSegment]
    let isActive: Bool
}

struct FlowDashboardBreak: Identifiable {
    let id: UUID
    let storedBreak: FlowBreak
    let seriesID: UUID
    let startedAt: Date
    let endedAt: Date
    let plannedDurationSeconds: Int
    let isLongBreak: Bool
    let isActive: Bool

    var durationSeconds: Int {
        max(0, Int(endedAt.timeIntervalSince(startedAt)))
    }
}

nonisolated struct FlowDashboardSeriesSpan: Identifiable, Sendable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date
}

struct FlowTimelineRange: Equatable {
    let start: Date
    let end: Date

    init(
        date: Date,
        segments: [FlowDashboardSegment],
        breaks: [FlowDashboardBreak] = [],
        activeTimerEndAt: Date? = nil,
        calendar: Calendar = .current
    ) {
        let firstDate = (segments.map(\.startedAt) + breaks.map(\.startedAt)).min() ?? date
        let timerEndDates = activeTimerEndAt.map { [$0] } ?? []
        let lastDate = (segments.map(\.endedAt) + breaks.map(\.endedAt) + timerEndDates).max() ?? date
        let firstHour = calendar.dateInterval(of: .hour, for: firstDate)
        let lastHour = calendar.dateInterval(of: .hour, for: lastDate)
        let resolvedStart = firstHour?.start ?? firstDate
        let minimumEnd = calendar.date(byAdding: .hour, value: 2, to: resolvedStart)
            ?? resolvedStart.addingTimeInterval(7_200)
        let resolvedEnd = lastHour?.end ?? lastDate

        start = resolvedStart
        end = max(resolvedEnd, minimumEnd)
    }

    var duration: TimeInterval {
        max(end.timeIntervalSince(start), 1)
    }

    func fraction(for date: Date) -> Double {
        min(max(date.timeIntervalSince(start) / duration, 0), 1)
    }

    func labelDates(calendar: Calendar = .current) -> [Date] {
        let hours = max(1, Int(ceil(duration / 3_600)))
        let step = max(1, Int(ceil(Double(hours) / 4)))
        var labels = stride(from: 0, to: hours, by: step).compactMap {
            calendar.date(byAdding: .hour, value: $0, to: start)
        }

        if labels.last != end {
            labels.append(end)
        }
        return labels
    }
}

nonisolated struct FlowDashboardTodoSorter {
    func sorted(_ todos: [Todo]) -> [Todo] {
        todos.sorted { lhs, rhs in
            if lhs.isCompleted != rhs.isCompleted {
                return !lhs.isCompleted
            }

            let lhsPriority = priorityRank(lhs)
            let rhsPriority = priorityRank(rhs)
            if lhsPriority != rhsPriority {
                return lhsPriority < rhsPriority
            }

            if lhs.sortIndex != rhs.sortIndex {
                return lhs.sortIndex < rhs.sortIndex
            }

            return lhs.createdAt < rhs.createdAt
        }
    }

    private func priorityRank(_ todo: Todo) -> Int {
        switch todo.priority {
        case .high:
            0
        case .medium:
            1
        case .low:
            todo.isRoomIfPossible ? 3 : 2
        }
    }
}

@MainActor
struct FlowDashboardTodoGroups {
    let all: [Todo]
    let standard: [Todo]
    let habits: [Todo]
    let nice: [Todo]

    static let empty = FlowDashboardTodoGroups(
        all: [],
        standard: [],
        habits: [],
        nice: []
    )
}

@MainActor
struct FlowDashboardTodoGroupBuilder {
    let calendar: Calendar
    let dayBoundary: AppDayBoundary

    func build(from todos: [Todo]) -> FlowDashboardTodoGroups {
        let filter = TodayTodoFilter(calendar: calendar, dayBoundary: dayBoundary)
        let sorted = FlowDashboardTodoSorter().sorted(todos.filter { filter.includes($0) })

        let groups = Dictionary(grouping: sorted, by: \.taskGroupType)
        return FlowDashboardTodoGroups(
            all: sorted,
            standard: groups[.neutral] ?? [],
            habits: groups[.habit] ?? [],
            nice: groups[.nice] ?? []
        )
    }
}

@MainActor
struct FlowDashboardBuilder {
    private let calendar: Calendar
    private let dayBoundary: AppDayBoundary

    init(
        calendar: Calendar = .current,
        dayBoundary: AppDayBoundary = .midnight
    ) {
        self.calendar = calendar
        self.dayBoundary = dayBoundary
    }

    func build(
        date: Date,
        sessions: [FlowSession],
        breaks storedBreaks: [FlowBreak] = [],
        activeSessionID: UUID? = nil,
        activeFocusSeconds: Int = 0,
        visualIdentityID: UUID? = nil,
        explicitDay: Date? = nil
    ) -> FlowDashboardSnapshot {
        let input = FlowDashboardProjectionActor.capture(sessions: sessions, breaks: storedBreaks)
        let projection = input.project(
            date: date, calendar: calendar, dayBoundary: dayBoundary,
            activeSessionID: activeSessionID, activeFocusSeconds: activeFocusSeconds,
            visualIdentityID: visualIdentityID, explicitDay: explicitDay
        )
        guard let snapshot = projection.materialize(sessions: sessions, breaks: storedBreaks) else {
            preconditionFailure("A projection must bind to the models used to capture it.")
        }
        return snapshot
    }
}
