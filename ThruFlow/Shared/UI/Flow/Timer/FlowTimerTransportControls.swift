import SwiftUI

enum FlowTimerPanelAction: Equatable, Sendable {
    case seekBackward
    case primary
    case seekForward
    case destroy
    case stop
    case startBreak
}

enum FlowTimerPrimaryTintRole: Equatable, Sendable {
    case area
    case paused
    case breakTime

    init(phase: FlowPhase, isFocusOvertime: Bool) {
        switch phase {
        case .paused:
            self = .paused
        case .breakTime:
            self = .breakTime
        case .focusing where isFocusOvertime:
            self = .area
        default:
            self = .area
        }
    }
}

struct FlowTimerTransportPresentation {
    let primarySymbol: String
    let primaryLabel: String
    let primaryTint: Color
    let isPrimaryEnabled: Bool
    let canSeek: Bool
    let canDestroy: Bool
    let canStop: Bool
    let canStartBreak: Bool
    let destroyLabel: String
    let visuallyPressedAction: FlowTimerPanelAction?
}

struct FlowTimerTransportControls: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let style: FlowTimerPanelStyle
    let presentation: FlowTimerTransportPresentation
    var animatesVisualPress = false
    var animatesPrimarySymbol = false
    let action: (FlowTimerPanelAction) -> Void

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            controls
        }
    }

    @ViewBuilder private var controls: some View {
        switch style {
        case .mobile:
            VStack(spacing: 10) {
                HStack(spacing: 5) {
                    mobileControl("gobackward.5", action: .seekBackward)
                        .disabled(!presentation.canSeek)
                        .accessibilityLabel(String(localized: "残り時間を5分短縮"))

                    primaryButton(size: 62, font: .title2.weight(.bold))

                    mobileControl("goforward.5", action: .seekForward)
                        .disabled(!presentation.canSeek)
                        .accessibilityLabel(String(localized: "残り時間を5分延長"))
                }

                HStack(spacing: 8) {
                    mobileControl("trash.fill", action: .destroy, role: .destructive)
                        .disabled(!presentation.canDestroy)
                        .accessibilityLabel(presentation.destroyLabel)

                    mobileControl("stop.fill", action: .stop)
                        .disabled(!presentation.canStop)
                        .accessibilityLabel(String(localized: "Flowを停止して保存"))

                    mobileControl("cup.and.saucer.fill", action: .startBreak)
                        .disabled(!presentation.canStartBreak)
                        .accessibilityLabel(String(localized: "休憩を開始"))
                }
            }
            .frame(maxWidth: .infinity)

        case .dashboard:
            HStack(spacing: 6) {
                dashboardSlot(isEnabled: presentation.canDestroy) {
                    dashboardControl(
                        "trash.fill",
                        action: .destroy,
                        role: .destructive,
                        foreground: .red
                    )
                        .accessibilityLabel(presentation.destroyLabel)
                }
                dashboardSlot(isEnabled: presentation.canStop) {
                    dashboardControl("stop.fill", action: .stop)
                        .accessibilityLabel(String(localized: "Flowを停止して保存"))
                }
                dashboardSlot(isEnabled: presentation.canStartBreak) {
                    dashboardControl("cup.and.saucer.fill", action: .startBreak)
                        .accessibilityLabel(String(localized: "休憩を開始"))
                }
                dashboardSlot(isEnabled: presentation.canSeek) {
                    dashboardControl("gobackward.5", action: .seekBackward)
                        .accessibilityLabel(String(localized: "残り時間を5分短縮"))
                }

                primaryButton(size: 42, font: .title3.weight(.semibold))

                dashboardSlot(isEnabled: presentation.canSeek) {
                    dashboardControl("goforward.5", action: .seekForward)
                        .accessibilityLabel(String(localized: "残り時間を5分延長"))
                }
            }
            .padding(3)
            .glassEffect(.regular, in: .capsule)
        }
    }

    private func primaryButton(size: CGFloat, font: Font) -> some View {
        TimerTransportButton(symbol: presentation.primarySymbol, font: font, replacesSymbol: animatesPrimarySymbol) {
            action(.primary)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.circle)
        .tint(presentation.primaryTint)
        .controlSize(.large)
        .frame(width: size, height: size)
        .disabled(!presentation.isPrimaryEnabled)
        .scaleEffect(presentation.visuallyPressedAction == .primary ? 0.88 : 1)
        .opacity(presentation.visuallyPressedAction == .primary ? 0.82 : 1)
        .transaction(configurePressTransaction)
        .accessibilityLabel(presentation.primaryLabel)
    }

    private func mobileControl(
        _ systemName: String,
        action panelAction: FlowTimerPanelAction,
        role: ButtonRole? = nil
    ) -> some View {
        TimerTransportButton(symbol: systemName, font: .body.weight(.semibold), role: role) {
            action(panelAction)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .frame(minWidth: 44, minHeight: 44)
        .scaleEffect(presentation.visuallyPressedAction == panelAction ? 0.88 : 1)
        .opacity(presentation.visuallyPressedAction == panelAction ? 0.72 : 1)
        .transaction(configurePressTransaction)
    }

    private func dashboardControl(
        _ systemName: String,
        action panelAction: FlowTimerPanelAction,
        role: ButtonRole? = nil,
        foreground: Color = .secondary
    ) -> some View {
        TimerTransportButton(symbol: systemName, font: .callout.weight(.semibold), role: role, hitSize: 34) {
            action(panelAction)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(foreground)
        .scaleEffect(presentation.visuallyPressedAction == panelAction ? 0.86 : 1)
        .opacity(presentation.visuallyPressedAction == panelAction ? 0.68 : 1)
        .transaction(configurePressTransaction)
    }

    private func dashboardSlot<Content: View>(
        isEnabled: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .disabled(!isEnabled)
    }

    private func configurePressTransaction(_ transaction: inout Transaction) {
        guard animatesVisualPress, !reduceMotion else { return }
        transaction.animation = .easeOut(duration: 0.1)
    }
}

/// Keep each symbol's feedback local so one press never animates its neighbours.
struct TimerTransportButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activation = false
    let symbol: String
    let font: Font
    var role: ButtonRole?
    var hitSize: CGFloat?
    var replacesSymbol = false
    let action: () -> Void

    var body: some View {
        Button(role: role) {
            if !reduceMotion { activation.toggle() }
            action()
        } label: {
            Image(systemName: symbol)
                .font(font)
                .contentTransition(reduceMotion || !replacesSymbol ? .identity : .symbolEffect(.replace))
                .animation(reduceMotion || !replacesSymbol ? nil : .snappy(duration: 0.2), value: symbol)
                .symbolEffect(.bounce, options: .speed(1.8), value: activation)
                .frame(width: hitSize, height: hitSize)
                .contentShape(Circle())
        }
    }
}
