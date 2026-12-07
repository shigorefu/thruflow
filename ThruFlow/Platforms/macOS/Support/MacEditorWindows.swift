#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Transient presentation requests only: editor windows never restore stale model references.
@MainActor
final class MacEditorWindows: ObservableObject {
    struct TaskRequest {
        let mode: TodoFormView.Mode
        var fixedArea: Area? = nil
        var project: Project? = nil
        var scheduledDate: Date? = nil
        var onSave: ((Todo) -> Void)? = nil
    }

    enum Request {
        case task(TaskRequest)
        case history(startedAt: Date, context: HistoryRecordContext)
    }

    static let sceneID = "editor"
    @Published private(set) var flowDraftIntervals: [UUID: DateInterval] = [:]
    @Published private(set) var requests: [UUID: Request] = [:]

    func open(_ request: Request, using openWindow: OpenWindowAction) {
        openWindow(id: Self.sceneID, value: register(request))
    }

    /// Register once per explicit user action; source-view updates do not create requests.
    @discardableResult
    func register(_ request: Request) -> UUID {
        // Editing the same saved Task brings its existing draft forward.
        if case .task(let task) = request, case .edit(let todo) = task.mode,
           let existingID = requests.first(where: { entry in
               guard case .task(let existing) = entry.value,
                     case .edit(let editedTodo) = existing.mode else { return false }
               return editedTodo.id == todo.id
           })?.key {
            return existingID
        }
        let id = UUID()
        requests[id] = request
        if case .history(let startedAt, .flow) = request {
            updateFlowDraft(id, startedAt: startedAt, endedAt: startedAt.addingTimeInterval(25 * 60))
        }
        return id
    }

    var flowDrafts: [MacHistoryRecordDraft] {
        flowDraftIntervals.map { MacHistoryRecordDraft(id: $0.key, interval: $0.value) }
            .sorted { $0.interval.start == $1.interval.start
                ? $0.id.uuidString < $1.id.uuidString : $0.interval.start < $1.interval.start }
    }

    func updateFlowDraft(_ id: UUID, startedAt: Date, endedAt: Date) {
        guard case .history(_, .flow) = requests[id] else { return }
        guard endedAt > startedAt else {
            flowDraftIntervals[id] = nil
            return
        }
        let interval = DateInterval(start: startedAt, end: endedAt)
        if flowDraftIntervals[id] != interval { flowDraftIntervals[id] = interval }
    }

    func remove(_ id: UUID) {
        flowDraftIntervals[id] = nil
        requests[id] = nil
    }
}

/// A presentation projection, deliberately separate from persisted history records.
struct MacHistoryRecordDraft: Identifiable, Equatable {
    let id: UUID
    let interval: DateInterval

    func clipped(to visible: DateInterval) -> DateInterval? {
        let start = max(interval.start, visible.start)
        let end = min(interval.end, visible.end)
        return end > start ? DateInterval(start: start, end: end) : nil
    }
}

struct MacEditorWindow: View {
    let id: UUID?
    @EnvironmentObject private var editors: MacEditorWindows
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let id, let request = editors.requests[id] {
                switch request {
                case .task(let task):
                    TodoFormView(mode: task.mode, fixedArea: task.fixedArea,
                                 project: task.project, scheduledDate: task.scheduledDate,
                                 onSave: task.onSave)
                case .history(let startedAt, let context):
                    HistoryTaskRecordForm(startedAt: startedAt, context: context,
                                          onTimeChange: { start, end in
                                              editors.updateFlowDraft(id, startedAt: start, endedAt: end)
                                          },
                                          onDismiss: {
                                              editors.remove(id)
                                              dismiss()
                                          })
                        .frame(minWidth: 580, idealWidth: 620, minHeight: 620, idealHeight: 700)
                }
            } else {
                // Requests deliberately do not survive relaunch or a closed window.
                Color.clear.task { dismiss() }
            }
        }
        .background {
            MacEditorWindowCloseAnchor {
                if let id { editors.remove(id) }
            }
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }
}

/// SwiftUI can retain a closed WindowGroup's root; observe its actual native host.
private struct MacEditorWindowCloseAnchor: NSViewRepresentable {
    let onClose: () -> Void

    func makeNSView(context: Context) -> MacEditorWindowCloseView {
        let view = MacEditorWindowCloseView()
        view.onClose = onClose
        return view
    }

    func updateNSView(_ view: MacEditorWindowCloseView, context: Context) {
        view.onClose = onClose
    }

    static func dismantleNSView(_ view: MacEditorWindowCloseView, coordinator: ()) {
        view.invalidate()
    }
}

private final class MacEditorWindowCloseView: NSView {
    var onClose: () -> Void = {}
    private weak var observedWindow: NSWindow?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard observedWindow !== window else { return }
        invalidate()
        guard let window else { return }
        observedWindow = window
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowWillClose),
            name: NSWindow.willCloseNotification, object: window
        )
    }

    @objc private func windowWillClose(_ notification: Notification) {
        onClose()
    }

    func invalidate() {
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: observedWindow)
        observedWindow = nil
    }

    deinit { NotificationCenter.default.removeObserver(self) }
}

private struct MacTaskEditorPresentation: ViewModifier {
    @Binding var todo: Todo?
    @EnvironmentObject private var editors: MacEditorWindows
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onChange(of: todo?.id) { _, _ in
            guard let todo else { return }
            editors.open(.task(.init(mode: .edit(todo))), using: openWindow)
            self.todo = nil
        }
    }
}

extension View {
    func macTaskEditor(item: Binding<Todo?>) -> some View {
        modifier(MacTaskEditorPresentation(todo: item))
    }
}
#endif
