#if os(iOS)
import SwiftUI

struct IOSOnboardingAreaLayout<Editor: View>: View {
    let onSkip: () -> Void
    @ViewBuilder let editor: () -> Editor

    var body: some View {
        NavigationStack {
            editor()
                .toolbar {
                    ToolbarItem(placement: .bottomBar) {
                        Button(String(localized: "ガイドをスキップ"), action: onSkip)
                    }
                }
        }
        .interactiveDismissDisabled(false)
    }
}

struct IOSOnboardingTaskLayout<Composer: View>: View {
    let onCancel: () -> Void
    let onSkip: () -> Void
    @ViewBuilder let composer: () -> Composer

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                composer()
            }
            .background(Color(.systemGroupedBackground))
            .iosCenteredNavigationTitle(String(localized: "最初のタスクを作る"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "キャンセル"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "ガイドをスキップ"), action: onSkip)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(false)
    }
}
#endif
