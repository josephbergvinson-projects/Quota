import QuotaCore
import SwiftUI

struct CapacityBar: View {
    let capacity: AccountCapacity
    var refreshFailed = false
    var thirdPartyRemaining: Double?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title3) private var headingHeight: CGFloat = 20

    var body: some View {
        if capacity.account.kind == .antigravity {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                bar(capacity.remainingFraction, group: "Gemini")
                if let thirdPartyRemaining {
                    bar(thirdPartyRemaining, group: "Claude/GPT")
                }
            }
        } else {
            bar(capacity.remainingFraction)
        }
    }

    private func bar(_ remaining: Double?, group: String? = nil) -> some View {
        let status: CapacityStatus = if let remaining {
            capacity.isStale || refreshFailed ? .stale : .freshStatus(forRemainingFraction: remaining)
        } else {
            .unavailable
        }
        let percentage = remaining.map(QuotaFormat.percentage)
        let description = percentage.map {
            status == .stale ? "\($0) left at last reading" : "\($0) left, \(status.label)"
        } ?? "Unavailable"

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let group {
                    Text(group)
                        .font(.caption.weight(.medium))
                    Spacer(minLength: 0)
                }
                if let percentage {
                    Text(percentage)
                        .font(group == nil ? .title3.weight(.semibold) : .callout.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("left")
                        .font(group == nil ? .body : .caption)
                        .foregroundStyle(.secondary)
                    if group == nil {
                        Spacer(minLength: 0)
                        Text(status.label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(status.color)
                    }
                } else {
                    Text(group == nil ? "Capacity unavailable" : "—")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(status == .stale ? Color.secondary : Color.primary)
            .frame(maxWidth: .infinity, minHeight: headingHeight, alignment: .leading)

            if let remaining {
                CapacityProgressIndicator(remainingFraction: remaining, status: status)
            }
        }
        .frame(maxWidth: .infinity, minHeight: headingHeight + 13, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group ?? "Remaining capacity"), \(description)")
    }
}

struct CapacityProgressIndicator: View {
    let remainingFraction: Double
    let status: CapacityStatus

    private var clampedFraction: Double {
        min(1, max(0, remainingFraction))
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(status.color.opacity(0.18))
                Capsule()
                    .fill(status.color)
                    .frame(width: proxy.size.width * clampedFraction)
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Remaining capacity")
        .accessibilityValue(
            "\(QuotaFormat.percentage(clampedFraction)), \(status.label)"
        )
    }
}
