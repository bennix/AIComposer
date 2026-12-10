import SwiftUI

/// Real task state plus an indeterminate animation; no estimated completion percentage.
struct AIBackgroundStatusView: View {
    let jobs: [AIBackgroundJob]
    private var running: [AIBackgroundJob] { jobs.filter { $0.state == .running } }
    private var ready: Int { jobs.filter { $0.state == .ready }.count }
    private var failed: Int { jobs.filter { $0.state == .failed }.count }

    var body: some View {
        HStack(spacing: 8) {
            if let first = running.min(by: { $0.startedAt < $1.startedAt }) {
                Image(systemName: "sparkles").foregroundStyle(Color(red: 0.62, green: 0.82, blue: 1))
                Text(L10n.format("AI generating · %d tasks", running.count))
                    .foregroundStyle(.primary)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(first.title).lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: 180, alignment: .leading)
                    }
                    EmptyView()
                }
                Text(first.startedAt, style: .timer).monospacedDigit()
                    .fixedSize().accessibilityLabel(L10n.t("Elapsed time"))
            } else if ready > 0 {
                Image(systemName: "checkmark.circle").foregroundStyle(Color.accentColor)
                Text(L10n.format("AI results ready · %d", ready))
            } else if failed > 0 {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                Text(L10n.format("AI tasks failed · %d", failed))
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("aiGenerationStatus")
        .help(L10n.t("Open the AI task button above Layers for details, cancellation and results."))
    }
}

/// Soft blue diagonal stripes scroll continuously across the status bar during actual work.
struct AIStatusStripeBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let blue = Color(red: 0.58, green: 0.80, blue: 1)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(blue.opacity(0.07)))
                let period: CGFloat = 26
                let phase = reduceMotion ? 0 : CGFloat(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6) * period
                for start in stride(from: -size.height - period, through: size.width + size.height + period, by: period) {
                    let x = start + phase
                    var stripe = Path()
                    stripe.move(to: CGPoint(x: x, y: 0))
                    stripe.addLine(to: CGPoint(x: x + 9, y: 0))
                    stripe.addLine(to: CGPoint(x: x + 9 - size.height, y: size.height))
                    stripe.addLine(to: CGPoint(x: x - size.height, y: size.height))
                    stripe.closeSubpath()
                    context.fill(stripe, with: .color(blue.opacity(0.15)))
                }
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(blue.opacity(0.20)).frame(height: 1) }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
