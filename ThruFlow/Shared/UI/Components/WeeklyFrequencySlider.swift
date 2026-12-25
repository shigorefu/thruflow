import SwiftUI

#if os(iOS) || os(macOS)
struct WeeklyFrequencySlider: View {
    @Binding var value: Int

    private var count: Int { min(7, max(1, value)) }

    var body: some View {
        HStack {
            Slider(value: Binding(
                get: { Double(count) },
                set: { value = Int($0.rounded()) }
            ), in: 1...7, step: 1) {
                Text(String(localized: "週回"))
            }
            .labelsHidden()
            .accessibilityValue(Text(count, format: .number))

            Text(count, format: .number)
                .monospacedDigit()
                .accessibilityHidden(true)
        }
    }
}
#endif
