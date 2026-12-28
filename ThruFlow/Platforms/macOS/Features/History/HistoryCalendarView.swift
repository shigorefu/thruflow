//
//  HistoryCalendarView.swift
//  ThruFlow
//
//

import SwiftData
import SwiftUI

struct HistoryCalendarView: View {
    @EnvironmentObject private var editorWindows: MacEditorWindows
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.calendar) private var calendar
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore

    @Binding var selectedDate: Date
    @Binding var range: HistoryCalendarRange

    let sessions: [FlowSession]
    let calendarItems: [HistoryCalendarItem]
    let hasLoaded: Bool
    let loadFailed: Bool
    let navigation: MacCalendarNavigation
    let sidebarSummary: AnyView?
    let onAddRecord: (Date) -> Void

    @State private var inspectedItem: HistoryCalendarItem?
    @State private var editedBreak: FlowBreak?
    @State private var inspectedSeries: HistoryCalendarSeriesBlock?
    @State private var inspectedDay: HistoryDayTimelineSelection?
    @State private var selectedDayItemID: String?
    @State private var manualFlowDraft: HistoryFlowCreationDraft?

    private let historyEditor = FlowHistoryEditor()

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width >= 900 {
                HStack(spacing: 0) {
                    MacCalendarPage(period: range, isReady: hasLoaded, loadFailed: loadFailed) {
                        widePrimaryContent
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Divider()

                    wideSidebarContent
                        .frame(
                            width: MacCalendarSidebarLayout.width(
                                for: navigation.title,
                                in: geometry.size.width,
                                preferredFraction: 0.30
                            )
                        )
                }
            } else {
                VStack(spacing: 0) {
                    navigation
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    MacCalendarPage(period: range, isReady: hasLoaded, loadFailed: loadFailed) {
                        compactContent
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .sheet(item: $inspectedItem) { item in
            if let session = item.session {
                FlowHistoryInspectorView(
                    session: session,
                    segment: item.flowSegment
                )
            }
        }
        .sheet(item: $editedBreak) { flowBreak in
            HistoryBreakEditorView(flowBreak: flowBreak)
                .environmentObject(activeFlowStore)
        }
        .sheet(item: $inspectedSeries) { block in
            let selectedIDs = Set(block.items.map(\.id))
            HistorySeriesTimelineView(block: block, items: calendarItems.filter { selectedIDs.contains($0.id) })
                .environmentObject(activeFlowStore)
        }
        .sheet(item: $inspectedDay) { selection in
            HistoryDayTimelineSheet(
                date: selection.date,
                items: calendarItems.filter { calendar.isDate($0.startedAt, inSameDayAs: selection.date) }
            )
            .environmentObject(activeFlowStore)
        }
        .sheet(
            isPresented: Binding(
                get: { range == .week && manualFlowDraft != nil },
                set: { if !$0 { manualFlowDraft = nil } }
            )
        ) {
            if let draft = manualFlowDraft {
                ManualFlowCreationView(
                    startedAt: draft.startedAt,
                    onTimeChange: updateManualFlowDraft
                ) {
                    manualFlowDraft = nil
                }
                .id(draft.id)
            }
        }
    }

    @ViewBuilder
    private var widePrimaryContent: some View {
        switch range {
        case .day:
            HistoryDayWorkspaceView(
                selectedDate: $selectedDate,
                items: calendarItems,
                recordDrafts: editorWindows.flowDrafts,
                selectedItemID: $selectedDayItemID,
                manualFlowDraft: $manualFlowDraft,
                historySessions: sessions,
                showsInspector: false,
                onEdit: openEditor,
                onMove: moveHistoryItem,
                onDropOnDay: moveHistoryPayload
            )
        case .week:
            HistoryTimeGrid(
                selectedDate: selectedDate,
                range: range,
                items: calendarItems,
                recordDrafts: editorWindows.flowDrafts,
                hourRange: 0..<24,
                hourHeight: 64,
                selectedItemID: nil,
                manualFlowDraft: $manualFlowDraft,
                onSelectSeries: openSeries,
                onSelect: openEditor,
                onMove: moveHistoryItem,
                onAddRecord: onAddRecord
            )
        case .month:
            HistoryMonthGrid(
                selectedDate: $selectedDate,
                items: calendarItems,
                recordDrafts: editorWindows.flowDrafts,
                onSelect: openEditor,
                onShowDay: openDayTimeline,
                onMove: moveHistoryItem
            )
        }
    }

    private var wideSidebarContent: some View {
        VStack(spacing: 0) {
            navigation
                .padding([.top, .horizontal], 16)
            ScrollView {
                MacCalendarPage(period: range) {
                    VStack(spacing: 0) {
                        switch range {
                        case .day, .week:
                            HistoryMiniCalendar(
                                selectedDate: $selectedDate,
                                selectionMode: range == .week ? .week : .day,
                                historySessions: sessions,
                                onDropPayload: moveHistoryPayload
                            )
                            .padding(16)
                        case .month:
                            HistoryYearMonthPicker(selectedDate: $selectedDate)
                                .padding(16)
                        }
                        if let sidebarSummary {
                            Divider()
                            sidebarSummary.padding(16)
                        }
                    }
                }
            }
        }
        .background(Color.secondary.opacity(0.035))
    }

    @ViewBuilder
    private var compactContent: some View {
        switch range {
        case .day:
            HistoryDayWorkspaceView(
                selectedDate: $selectedDate,
                items: calendarItems,
                recordDrafts: editorWindows.flowDrafts,
                selectedItemID: $selectedDayItemID,
                manualFlowDraft: $manualFlowDraft,
                historySessions: sessions,
                onEdit: openEditor,
                onMove: moveHistoryItem,
                onDropOnDay: moveHistoryPayload
            )
        case .week:
            HistoryCalendarPeriodWorkspace {
                HistoryTimeGrid(
                    selectedDate: selectedDate,
                    range: range,
                    items: calendarItems,
                    recordDrafts: editorWindows.flowDrafts,
                    hourRange: 0..<24,
                    hourHeight: 64,
                    selectedItemID: nil,
                    manualFlowDraft: $manualFlowDraft,
                    onSelectSeries: openSeries,
                    onSelect: openEditor,
                    onMove: moveHistoryItem,
                    onAddRecord: onAddRecord
                )
            } inspector: {
                HistoryMiniCalendar(
                    selectedDate: $selectedDate,
                    selectionMode: .week,
                    historySessions: sessions,
                    onDropPayload: moveHistoryPayload
                )
            }
        case .month:
            HistoryCalendarPeriodWorkspace {
                HistoryMonthGrid(
                    selectedDate: $selectedDate,
                    items: calendarItems,
                    recordDrafts: editorWindows.flowDrafts,
                    onSelect: openEditor,
                    onShowDay: openDayTimeline,
                    onMove: moveHistoryItem
                )
            } inspector: {
                HistoryYearMonthPicker(selectedDate: $selectedDate)
            }
        }
    }

    private func openEditor(_ item: HistoryCalendarItem) {
        manualFlowDraft = nil
        switch item.kind {
        case .flow:
            guard let session = item.session,
                  activeFlowStore.activeSession?.id != session.id else { return }
            inspectedItem = item
        case .rest:
            editedBreak = item.flowBreak
        }
    }

    private func openSeries(_ block: HistoryCalendarSeriesBlock) {
        manualFlowDraft = nil
        inspectedSeries = block
    }

    private func openDayTimeline(_ date: Date) {
        manualFlowDraft = nil
        let day = calendar.startOfDay(for: date)
        selectedDate = day
        inspectedDay = HistoryDayTimelineSelection(date: day)
    }

    private func updateManualFlowDraft(startedAt: Date, endedAt: Date) {
        manualFlowDraft?.startedAt = startedAt
        manualFlowDraft?.endedAt = endedAt
    }

    private func moveHistoryPayload(_ payload: String, to day: Date) -> Bool {
        guard let item = historyItem(for: payload) else { return false }
        let components = calendar.dateComponents([.hour, .minute, .second], from: item.startedAt)
        guard let target = calendar.date(
            bySettingHour: components.hour ?? 0,
            minute: components.minute ?? 0,
            second: components.second ?? 0,
            of: day
        ) else { return false }
        return moveHistoryItem(item, target)
    }

    private func moveHistoryItem(_ item: HistoryCalendarItem, _ targetDate: Date) -> Bool {
        guard item.kind == .flow,
              let session = item.session,
              activeFlowStore.activeSession?.id != session.id else { return false }

        do {
            try historyEditor.move(
                session: session,
                itemStartedAt: item.startedAt,
                to: targetDate,
                modelContext: modelContext
            )
            try modelContext.save()
            selectedDate = calendar.startOfDay(for: targetDate)
            selectedDayItemID = item.id
            return true
        } catch {
            modelContext.rollback()
            PersistenceIssueCenter.shared.report(error, operation: .historyUpdate)
            return false
        }
    }

    private func historyItem(for payload: String) -> HistoryCalendarItem? {
        guard payload.hasPrefix("history-flow:") else { return nil }
        return calendarItems.first { "history-flow:\($0.id)" == payload }
    }
}

private struct HistoryDayTimelineSelection: Identifiable {
    let date: Date

    var id: Date { date }
}
