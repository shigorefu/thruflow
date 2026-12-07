#if os(iOS)
import SwiftUI
import WidgetKit

struct FlowLockScreenView: View {
    let context: ActivityViewContext<FlowActivityAttributes>

    var body: some View {
        let state = context.state.resolvingLocalPresentation(
            sessionID: context.attributes.sessionID, isStale: context.isStale
        )
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                FlowActivityIdentity(
                    state: state,
                    iconSize: 44,
                    width: 188
                )

                Spacer(minLength: 6)

                FlowActivityClock(state: state, width: 86)
            }

            FlowActivityProgressView(state: state)
                .tint(state.tintColor)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .accessibilityElement(children: .contain)
    }
}
#endif
