import SwiftUI

#if os(macOS)
import AppKit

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

struct MacWorkspaceCalendarHeader<PeriodPicker: View>: View {
    let title: String
    let onPrevious: () -> Void
    let onToday: () -> Void
    let onNext: () -> Void
    var canMoveNext = true
    var periodControlsWidth: CGFloat? = 180
    @ViewBuilder let periodPicker: PeriodPicker

    var body: some View {
        CenteredPeriodLayout {
            periodPicker.frame(width: periodControlsWidth)
            HStack(spacing: 12) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                HStack(spacing: 8) {
                    Button(action: onPrevious) {
                        Image(systemName: "chevron.left")
                    }
                    .accessibilityLabel(String(localized: "前へ"))
                    Button(String(localized: "今日"), action: onToday)
                        .buttonStyle(.borderedProminent)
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
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

private struct CenteredPeriodLayout: Layout {
    private func fitsInOneRow(_ width: CGFloat, picker: CGSize, navigation: CGSize) -> Bool {
        width >= picker.width + 2 * (navigation.width + 16)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let picker = subviews[0].sizeThatFits(.unspecified)
        let navigation = subviews[1].sizeThatFits(.unspecified)
        let width = proposal.width ?? picker.width + 2 * (navigation.width + 16)
        let height = fitsInOneRow(width, picker: picker, navigation: navigation)
            ? max(picker.height, navigation.height) : picker.height + 10 + navigation.height
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let picker = subviews[0].sizeThatFits(.unspecified)
        let navigation = subviews[1].sizeThatFits(.unspecified)
        let singleRow = fitsInOneRow(bounds.width, picker: picker, navigation: navigation)
        subviews[0].place(at: CGPoint(x: bounds.midX, y: singleRow ? bounds.midY : bounds.minY + picker.height / 2),
                          anchor: .center, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: bounds.maxX, y: singleRow ? bounds.midY : bounds.maxY - navigation.height / 2),
                          anchor: .trailing, proposal: ProposedViewSize(width: min(navigation.width, bounds.width), height: nil))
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
