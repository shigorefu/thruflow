import SwiftUI

/// Retains the native History workspace while its visible children own loading and projection.
struct IOSHistoryView: View {
    var isVisible = true
    @Binding var selectedDate: Date

    var body: some View {
        IOSHistoryWorkspace(isVisible: isVisible, selectedDate: $selectedDate)
    }
}
