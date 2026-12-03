#if os(macOS)
import SwiftUI

struct MacQuickInputLegend: View {
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label(String(localized: "ショートカットを使えます"), systemImage: "command")
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 0)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .help(String(localized: "クイック入力のヒントを非表示"))
            }

            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                GridRow {
                    legendItem(shortcut: "[ ]", label: String(localized: "チェック"))
                    legendItem(shortcut: "@", label: String(localized: "分野"))
                    legendItem(shortcut: "!", label: String(localized: "優先度"))
                }

                GridRow {
                    legendItem(shortcut: "[1b]", label: String(localized: "1ブロック"))
                    legendItem(shortcut: "/", label: String(localized: "日付"))
                    legendItem(shortcut: "#", label: String(localized: "タグ"))
                }

                GridRow {
                    legendItem(shortcut: "[25m]", label: String(localized: "25分"))
                    legendItem(shortcut: "9:00", label: String(localized: "時刻"))
                }
            }
        }
        .foregroundStyle(.secondary)
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Color.primary.opacity(0.1))
        }
    }

    @ViewBuilder
    private func legendItem(shortcut: String, label: String) -> some View {
        HStack(spacing: 7) {
            Text(verbatim: shortcut)
                .font(.caption.monospaced().weight(.semibold))
                .foregroundStyle(.primary)
                .frame(minWidth: 30, alignment: .leading)
            Text(label)
                .font(.caption)
                .lineLimit(1)
        }
    }
}
#endif
