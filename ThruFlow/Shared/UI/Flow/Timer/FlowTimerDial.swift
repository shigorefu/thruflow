import SwiftUI

/// The shared timer dial used by the real Flow player and presentation-only previews.
/// Callers provide timer state; this view never starts a timer or writes application data.
struct FlowTimerDial: View {
    enum Style {
        case mobile
        case dashboard

        nonisolated var size: CGFloat {
            switch self {
            case .mobile: 164
            case .dashboard: 158
            }
        }

        nonisolated var minimumSize: CGFloat {
            switch self {
            case .mobile: 144
            case .dashboard: size
            }
        }

        var lineWidth: CGFloat {
            switch self {
            case .mobile: 11
            case .dashboard: 10
            }
        }

        var contentSpacing: CGFloat {
            switch self {
            case .mobile: 3
            case .dashboard: 5
            }
        }

        var timerFont: Font {
            switch self {
            case .mobile:
                .system(size: 34, weight: .semibold, design: .rounded)
            case .dashboard:
                .system(.title, design: .rounded).weight(.bold)
            }
        }

        var trackColor: Color {
            switch self {
            case .mobile: Color.secondary.opacity(0.13)
            case .dashboard: Color.primary.opacity(0.08)
            }
        }
    }

    let progress: Double
    let tint: Color
    let eyebrow: String
    let timeText: String
    let footer: String
    let style: Style

    var slices: [FlowTimerRingSlice] = []
    var ringAnimationMode: FlowMode? = nil

    var body: some View {
        ZStack {
            Circle()
                .stroke(style.trackColor, lineWidth: style.lineWidth)

            FlowTimerProgressRing(
                progress: progress,
                tint: tint,
                slices: slices,
                lineWidth: style.lineWidth,
                animationMode: ringAnimationMode
            )

            VStack(spacing: style.contentSpacing) {
                Text(eyebrow)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text(timeText)
                    .font(style.timerFont)
                    .monospacedDigit()

                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(
            minWidth: style.minimumSize, idealWidth: style.size, maxWidth: style.size,
            minHeight: style.minimumSize, idealHeight: style.size, maxHeight: style.size
        )
    }

}
