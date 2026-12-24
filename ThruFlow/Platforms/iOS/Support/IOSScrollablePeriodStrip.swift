import SwiftUI

enum IOSPeriodStripUnit {
    case day
    case week

    var calendarComponent: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        }
    }

    var windowRadius: Int {
        switch self {
        case .day: 21
        case .week: 12
        }
    }

    func normalized(_ date: Date, calendar: Calendar) -> Date {
        switch self {
        case .day:
            calendar.startOfDay(for: date)
        case .week:
            calendar.dateInterval(of: .weekOfYear, for: date)?.start
                ?? calendar.startOfDay(for: date)
        }
    }

    func contains(_ date: Date, selectedDate: Date, calendar: Calendar) -> Bool {
        switch self {
        case .day:
            calendar.isDate(date, inSameDayAs: selectedDate)
        case .week:
            normalized(date, calendar: calendar) == normalized(selectedDate, calendar: calendar)
        }
    }
}

struct IOSScrollablePeriodStrip<Content: View>: View {
    @Environment(\.calendar) private var calendar

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let animatesAdjacentDays: Bool
    @Binding private var selectedDate: Date
    private let unit: IOSPeriodStripUnit
    private let visibleItemCount: Int
    private let spacing: CGFloat
    private let height: CGFloat
    private let onWindowChange: ((DateInterval) -> Void)?
    private let content: (Date, Bool) -> Content

    @State private var anchorDate: Date
    @State private var scrollTarget: Date?
    @State private var pendingSelection: Date?
    @State private var fallbackIsDragging = false
    @State private var fallbackCommitRevision = 0

    init(
        selectedDate: Binding<Date>,
        unit: IOSPeriodStripUnit,
        visibleItemCount: Int,
        spacing: CGFloat,
        height: CGFloat,
        animatesAdjacentDays: Bool = false,
        onWindowChange: ((DateInterval) -> Void)? = nil,
        @ViewBuilder content: @escaping (Date, Bool) -> Content
    ) {
        _selectedDate = selectedDate
        self.unit = unit
        self.visibleItemCount = visibleItemCount
        self.spacing = spacing
        self.height = height
        self.animatesAdjacentDays = animatesAdjacentDays
        self.onWindowChange = onWindowChange
        self.content = content
        _anchorDate = State(initialValue: selectedDate.wrappedValue)
        _scrollTarget = State(initialValue: nil)
    }

    private var dates: [Date] {
        let reference = unit.normalized(anchorDate, calendar: calendar)
        return (-unit.windowRadius...unit.windowRadius).compactMap { offset in
            calendar.date(
                byAdding: unit.calendarComponent,
                value: offset,
                to: reference
            )
            .map { unit.normalized($0, calendar: calendar) }
        }
    }

    var body: some View {
        let window = dates
        periodStrip(window)
            .onChange(of: visibleWindow(in: window), initial: true) { _, interval in
                if let interval { onWindowChange?(interval) }
            }
    }

    private func visibleWindow(in dates: [Date]) -> DateInterval? {
        guard onWindowChange != nil,
              let first = dates.first, let last = dates.last,
              let end = calendar.date(byAdding: unit.calendarComponent, value: 1, to: last) else {
            return nil
        }
        return DateInterval(start: first, end: end)
    }

    @ViewBuilder
    private func periodStrip(_ dates: [Date]) -> some View {
        if #available(iOS 18.0, *) {
            scrollView(dates)
                .onScrollPhaseChange { _, phase in
                    guard phase == .idle else { return }
                    commitPendingSelection()
                }
        } else {
            scrollView(dates)
                .simultaneousGesture(fallbackDragGesture)
        }
    }

    private func scrollView(_ dates: [Date]) -> some View {
        let selection = unit.normalized(selectedDate, calendar: calendar)
        return ScrollView(.horizontal) {
            LazyHStack(spacing: spacing) {
                ForEach(dates, id: \.self) { date in
                    content(date, date == selection)
                    .containerRelativeFrame(
                        .horizontal,
                        count: visibleItemCount,
                        span: 1,
                        spacing: spacing
                    )
                    .id(date)
                }
            }
            .scrollTargetLayout()
        }
        .frame(height: height)
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: scrollPosition, anchor: .center)
        .onAppear {
            scrollTarget = unit.normalized(selectedDate, calendar: calendar)
        }
        .onChange(of: selectedDate) { oldDate, date in
            invalidatePendingSelection()
            let normalizedDate = unit.normalized(date, calendar: calendar)
            // Keep the same date identities and indicator query until the
            // selected cell actually approaches either end of the window.
            let margin = visibleItemCount / 2 + 1
            if !dates.dropFirst(margin).dropLast(margin).contains(normalizedDate) {
                recenterWindow(around: normalizedDate)
            }
            guard scrollTarget != normalizedDate else { return }
            // iOS 17 estimates scroll completion after 140 ms and could
            // commit an intermediate date during a longer animated scroll.
            if #available(iOS 18.0, *), animatesAdjacentDays, !reduceMotion,
               IOSPeriodSwipe.adjacentDays(oldDate, date, calendar: calendar) {
                withAnimation(IOSPeriodSwipe.animation) { scrollTarget = normalizedDate }
            } else {
                scrollTarget = normalizedDate
            }
        }
    }

    // Observe native scrolling at the binding boundary. Do not rebuild the
    // calendar and its indicators for every intermediate scroll target.
    private var scrollPosition: Binding<Date?> {
        Binding(get: { scrollTarget }, set: { date in
            guard date != scrollTarget else { return }
            scrollTarget = date
            guard let date else {
                pendingSelection = nil
                return
            }
            guard !unit.contains(date, selectedDate: selectedDate, calendar: calendar) else {
                pendingSelection = nil
                return
            }
            pendingSelection = date
            if #unavailable(iOS 18.0), !fallbackIsDragging {
                scheduleFallbackCommit()
            }
        })
    }

    private var fallbackDragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { _ in
                guard !fallbackIsDragging else { return }
                fallbackIsDragging = true
                fallbackCommitRevision += 1
            }
            .onEnded { _ in
                fallbackIsDragging = false
                scheduleFallbackCommit()
            }
    }

    private func scheduleFallbackCommit() {
        fallbackCommitRevision += 1
        let revision = fallbackCommitRevision

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            guard revision == fallbackCommitRevision, !fallbackIsDragging else { return }
            commitPendingSelection()
        }
    }

    private func commitPendingSelection() {
        guard let date = pendingSelection else { return }
        pendingSelection = nil
        guard !unit.contains(date, selectedDate: selectedDate, calendar: calendar) else { return }
        selectedDate = date
    }

    private func invalidatePendingSelection() {
        fallbackCommitRevision += 1
        pendingSelection = nil
    }

    private func recenterWindow(around date: Date) {
        let normalizedDate = unit.normalized(date, calendar: calendar)
        guard anchorDate != normalizedDate else { return }

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            anchorDate = normalizedDate
            scrollTarget = normalizedDate
        }
    }
}
