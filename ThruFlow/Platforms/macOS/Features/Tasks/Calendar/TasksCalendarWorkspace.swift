#if os(macOS)
import SwiftUI

struct TasksCalendarWorkspace<Content: View>: View {
    let showsCalendar: Bool
    let title: String
    let snapshot: TaskCalendarSnapshot?
    let taskFilter: TaskCalendarFilter
    let calendarRange: TaskCalendarRange
    @Binding var selectedDate: Date
    let onPrevious: () -> Void
    let onToday: () -> Void
    let onNext: () -> Void
    let onDropPayload: (String, Date) -> Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                content()

                if showsCalendar {
                    Divider()
                    VStack(spacing: 0) {
                        MacCalendarNavigation(title: title, onPrevious: onPrevious, onToday: onToday, onNext: onNext)
                            .padding([.top, .horizontal], 16)
                        ScrollView {
                            MacCalendarPage(period: calendarRange) {
                                taskPeriodPicker
                            }
                            .padding(16)
                        }
                    }
                    .frame(
                        width: MacCalendarSidebarLayout.width(
                            for: title,
                            in: geometry.size.width,
                            preferredFraction: 0.29,
                            minimum: 300
                        )
                    )
                    .background(Color.secondary.opacity(0.035))
                }
            }
        }
    }

    @ViewBuilder
    private var taskPeriodPicker: some View {
        switch calendarRange {
        case .oneDay, .sevenDays:
            if let snapshot {
                HistoryMiniCalendar(
                    selectedDate: $selectedDate,
                    selectionMode: calendarRange == .sevenDays ? .week : .day,
                    indicatorSource: .tasks(taskFilter),
                    taskSnapshot: snapshot,
                    onDropPayload: onDropPayload
                )
            }
        case .month:
            HistoryYearMonthPicker(selectedDate: $selectedDate)
        }
    }
}
#endif
