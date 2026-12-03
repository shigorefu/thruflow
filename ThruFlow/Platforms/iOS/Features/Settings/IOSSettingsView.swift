import SwiftUI

struct IOSSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var onboarding: OnboardingStore

    var body: some View {
        IOSSettingsLayout(onDone: { dismiss() }, onReplayGuide: replayGuide)
    }

    private func replayGuide() {
        dismiss()
        Task { @MainActor in
            await Task.yield()
            onboarding.presentReplay()
        }
    }
}
