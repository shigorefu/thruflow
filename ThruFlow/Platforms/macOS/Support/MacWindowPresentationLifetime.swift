#if os(macOS)
import AppKit
import SwiftUI

/// Window-style MenuBarExtra retains its view when ordered out. Follow the
/// actual host window rather than treating SwiftUI disappearance or key focus
/// as proof that an owned presentation must close.
@MainActor
final class MacWindowPresentationLifetime {
    private var observations: [NSKeyValueObservation] = []
    private var notifications: [NSObjectProtocol] = []

    init(window: NSWindow, onHidden: @escaping @MainActor () -> Void) {
        observations.append(window.observe(\.isVisible, options: [.new]) { window, _ in
            MainActor.assumeIsolated {
                if !window.isVisible { onHidden() }
            }
        })
        observations.append(window.observe(\.isMiniaturized, options: [.new]) { window, _ in
            MainActor.assumeIsolated {
                if window.isMiniaturized { onHidden() }
            }
        })
        for (name, object) in [
            (NSWindow.willCloseNotification, window as AnyObject),
            (NSApplication.didHideNotification, NSApp as AnyObject)
        ] {
            notifications.append(NotificationCenter.default.addObserver(
                forName: name, object: object, queue: .main
            ) { _ in
                MainActor.assumeIsolated { onHidden() }
            })
        }
    }

    func invalidate() {
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        notifications.forEach(NotificationCenter.default.removeObserver)
        notifications.removeAll()
    }
}

struct MacWindowPresentationAnchor: NSViewRepresentable {
    let onHidden: () -> Void

    func makeNSView(context: Context) -> MacWindowPresentationAnchorView {
        let view = MacWindowPresentationAnchorView()
        view.onHidden = onHidden
        return view
    }

    func updateNSView(_ view: MacWindowPresentationAnchorView, context: Context) {
        view.onHidden = onHidden
    }

    static func dismantleNSView(_ view: MacWindowPresentationAnchorView, coordinator: ()) {
        view.invalidate()
    }
}

final class MacWindowPresentationAnchorView: NSView {
    var onHidden: () -> Void = {}
    private var lifetime: MacWindowPresentationLifetime?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        invalidate()
        if let window {
            lifetime = MacWindowPresentationLifetime(window: window) { [weak self] in
                self?.onHidden()
            }
        }
    }

    func invalidate() {
        lifetime?.invalidate()
        lifetime = nil
    }
}

/// Presentation clocks follow actual exposure, independently of key focus.
/// A retained MenuBarExtra can be ordered out without SwiftUI disappearing.
struct MacWindowVisibilityAnchor: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> MacWindowVisibilityAnchorView {
        let view = MacWindowVisibilityAnchorView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: MacWindowVisibilityAnchorView, context: Context) {
        view.onChange = onChange
    }

    static func dismantleNSView(_ view: MacWindowVisibilityAnchorView, coordinator: ()) {
        view.invalidate()
    }
}

@MainActor
final class MacWindowVisibilityAnchorView: NSView {
    var onChange: (Bool) -> Void = { _ in }
    private var observations: [NSKeyValueObservation] = []
    private var notifications: [NSObjectProtocol] = []
    private var lastVisibility: Bool?

    static func isRenderingEligible(
        isVisible: Bool,
        isMiniaturized: Bool,
        isOccluded: Bool,
        isApplicationHidden: Bool
    ) -> Bool {
        isVisible && !isMiniaturized && !isOccluded && !isApplicationHidden
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        invalidate()
        guard let window else {
            scheduleVisibilityUpdate()
            return
        }
        observations.append(window.observe(\.isVisible, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scheduleVisibilityUpdate() }
        })
        observations.append(window.observe(\.isMiniaturized, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scheduleVisibilityUpdate() }
        })
        for (name, object) in [
            (NSWindow.didChangeOcclusionStateNotification, window as AnyObject),
            (NSWindow.didMiniaturizeNotification, window as AnyObject),
            (NSWindow.didDeminiaturizeNotification, window as AnyObject),
            (NSApplication.didHideNotification, NSApp as AnyObject),
            (NSApplication.didUnhideNotification, NSApp as AnyObject)
        ] {
            notifications.append(NotificationCenter.default.addObserver(
                forName: name, object: object, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleVisibilityUpdate() }
            })
        }
        scheduleVisibilityUpdate()
    }

    private func scheduleVisibilityUpdate() {
        // Defer binding writes until AppKit finishes attaching/updating the view.
        Task { @MainActor [weak self] in
            guard let self else { return }
            let visible = window.map {
                Self.isRenderingEligible(
                    isVisible: $0.isVisible,
                    isMiniaturized: $0.isMiniaturized,
                    isOccluded: !$0.occlusionState.contains(.visible),
                    isApplicationHidden: NSApp.isHidden
                )
            } ?? false
            guard visible != lastVisibility else { return }
            lastVisibility = visible
            onChange(visible)
        }
    }

    func invalidate() {
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        notifications.forEach(NotificationCenter.default.removeObserver)
        notifications.removeAll()
    }
}
#endif
