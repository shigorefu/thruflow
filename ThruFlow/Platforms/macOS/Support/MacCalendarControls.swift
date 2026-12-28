import SwiftUI

#if os(macOS)
import AppKit

extension View {
    func macCalendarPeriodPicker<Period: Equatable>(selection: Period) -> some View {
        modifier(MacCalendarPeriodPicker(selection: selection))
    }
}

private struct MacCalendarPeriodPicker<Period: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let selection: Period

    func body(content: Content) -> some View {
        content
            .pickerStyle(.segmented)
            .buttonBorderShape(.capsule)
            .labelsHidden()
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: selection)
    }
}

/// Only the replaceable page participates. Keep the picker, editors and
/// composer outside this boundary so a new selection remains interactive.
struct MacCalendarPage<Period: Hashable, Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let period: Period
    var isReady = true
    var loadFailed = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        if loadFailed && !isReady {
            ContentUnavailableView(
                String(localized: "データを読み込めませんでした。"),
                systemImage: "exclamationmark.circle"
            )
        } else {
            ZStack(alignment: .topLeading) {
                if isReady {
                    content()
                        .id(period)
                        .transition(MacCalendarPageTransition())
                } else {
                    // Short queries can finish during the outgoing fade.
                    // Removing this branch also cancels the pending reveal.
                    FeatureLoadingIndicator()
                        .transition(reduceMotion ? .identity : .asymmetric(
                            insertion: .opacity.animation(.easeIn(duration: 0.1).delay(0.24)),
                            removal: .identity
                        ))
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.34), value: isReady ? period : nil)
        }
    }
}

private struct MacCalendarPageTransition: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .allowsHitTesting(phase.isIdentity)
            .accessibilityHidden(!phase.isIdentity)
    }
}

enum MacCalendarSidebarLayout {
    static func width(
        for title: String,
        in containerWidth: CGFloat,
        preferredFraction: CGFloat,
        minimum: CGFloat = 310,
        maximum: CGFloat = 480
    ) -> CGFloat {
        let headlineFont = NSFont.preferredFont(forTextStyle: .headline)
        let bodyFont = NSFont.preferredFont(forTextStyle: .body)
        let titleWidth = (title as NSString).size(withAttributes: [.font: headlineFont]).width
        let todayWidth = (String(localized: "今日") as NSString)
            .size(withAttributes: [.font: bodyFont])
            .width
        let intrinsicWidth = ceil(titleWidth + todayWidth + 148)
        let preferredWidth = containerWidth * preferredFraction
        let availableMaximum = min(maximum, containerWidth * 0.52)

        return min(
            availableMaximum,
            max(minimum, max(preferredWidth, intrinsicWidth))
        )
    }
}

struct MacCalendarNavigation: View {
    let title: String
    let onPrevious: () -> Void
    let onToday: () -> Void
    let onNext: () -> Void
    var canMoveNext = true

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(title).font(.headline).fixedSize()
                Spacer(minLength: 0)
                controls
            }
            VStack(spacing: 8) {
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                controls
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button(action: onPrevious) {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel(String(localized: "前へ"))
            Button(String(localized: "今日"), action: onToday)
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
            Button(action: onNext) {
                Image(systemName: "chevron.right")
            }
            .disabled(!canMoveNext)
            .accessibilityLabel(String(localized: "次へ"))
        }
        .buttonStyle(.borderless)
        .fixedSize()
    }
}

struct MacToolbarSearchControl: View {
    @Binding var text: String
    @Binding var isPresented: Bool

    @FocusState private var isFocused: Bool

    var body: some View {
        Group {
            if isPresented {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)

                    TextField(String(localized: "検索"), text: $text)
                        .textFieldStyle(.plain)
                        .focused($isFocused)

                    Button {
                        text = ""
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isPresented = false
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "閉じる"))
                }
                .padding(.horizontal, 9)
                .frame(width: 220, height: 30)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                .onAppear {
                    isFocused = true
                }
                .onExitCommand {
                    text = ""
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isPresented = false
                    }
                }
            } else {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isPresented = true
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .keyboardShortcut("f", modifiers: .command)
                .help(String(localized: "検索"))
                .accessibilityLabel(String(localized: "検索"))
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: isPresented)
    }
}
#endif
