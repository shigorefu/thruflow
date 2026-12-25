#if os(macOS)
import SwiftUI

struct WeekdaySelectionView: View {
    @Binding var selection: Int?

    var body: some View {
        WeekdayButtons(mask: Binding(
            get: { selection ?? 0 },
            set: { selection = $0 == 0 ? nil : $0 }
        ))
    }
}
#endif
