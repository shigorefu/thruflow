#if os(iOS)
import SwiftUI

struct IOSAreasLayout<Board: View, SelectedGroup: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let isEditingOrder: Bool
    private let board: () -> Board
    private let selectedGroup: () -> SelectedGroup

    init(
        isEditingOrder: Bool,
        @ViewBuilder board: @escaping () -> Board,
        @ViewBuilder selectedGroup: @escaping () -> SelectedGroup
    ) {
        self.isEditingOrder = isEditingOrder
        self.board = board
        self.selectedGroup = selectedGroup
    }

    var body: some View {
        if horizontalSizeClass == .regular && !isEditingOrder {
            board()
        } else {
            selectedGroup()
                .frame(maxWidth: 800)
                .frame(maxWidth: .infinity)
        }
    }
}
#endif
