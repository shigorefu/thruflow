import AppKit
import SwiftUI

struct MacOSSettingsView: View {
    @AppStorage(MacFlowRenderer.storageKey) private var flowRenderer: MacFlowRenderer = .main

    var body: some View {
        Form {
            AppearanceSettingsSection()
            Section {
                Picker(selection: $flowRenderer) {
                    ForEach(MacFlowRenderer.allCases) { renderer in
                        Text(verbatim: renderer.title).tag(renderer)
                    }
                } label: {
                    Text(verbatim: "Flow")
                }
            }
            LanguageSettingsSection()
            CalendarSettingsSection()
            TimeSettingsSection()
            TimelineSettingsSection()
            TaskSettingsSection()
            NotificationSettingsSection()
            CloudSyncSettingsSection()
            MacSettingsGuideSection()
            SupportSettingsSection()
            MacSettingsDataSection()
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(width: 520)
        .navigationTitle(String(localized: "設定"))
    }
}

private struct MacSettingsGuideSection: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var onboarding: OnboardingStore

    var body: some View {
        Section(String(localized: "ヘルプ")) {
            Button {
                let settingsWindow = NSApp.keyWindow
                openWindow(id: MacOSWindowID.main)
                dismiss()
                settingsWindow?.performClose(nil)
                Task { @MainActor in
                    await Task.yield()
                    NSApp.activate(ignoringOtherApps: true)
                    onboarding.presentReplay()
                }
            } label: {
                Label(String(localized: "使い方を見る"), systemImage: "sparkles.rectangle.stack")
            }
        }
    }
}

#Preview {
    MacOSSettingsView()
        .environmentObject(ActiveFlowStore())
        .environmentObject(AppSettings())
        .environmentObject(OnboardingStore())
}
