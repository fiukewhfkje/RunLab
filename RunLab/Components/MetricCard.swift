import RunLabCore
import SwiftUI

struct MetricReadoutCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let title: String
    let value: String
    let unit: String?
    let subtitle: String?
    let accentColor: Color?
    let provenance: MeasurementProvenance
    let quality: QualityFlag?
    let showsDisclosure: Bool
    let accessibilityValueLabel: String?
    let action: (() -> Void)?

    init(
        title: String,
        value: String,
        unit: String? = nil,
        subtitle: String? = nil,
        accentColor: Color? = nil,
        provenance: MeasurementProvenance,
        quality: QualityFlag? = nil,
        showsDisclosure: Bool = false,
        accessibilityValueLabel: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.title = title
        self.value = value
        self.unit = unit
        self.subtitle = subtitle
        self.accentColor = accentColor
        self.provenance = provenance
        self.quality = quality
        self.showsDisclosure = showsDisclosure
        self.accessibilityValueLabel = accessibilityValueLabel
        self.action = action
    }

    private var shouldShowChevron: Bool {
        showsDisclosure || action != nil
    }

    private var combinedAccessibilityLabel: String {
        var parts: [String] = [title]
        if let accessibilityValueLabel, !accessibilityValueLabel.isEmpty {
            parts.append(accessibilityValueLabel)
        } else if let unit, !unit.isEmpty {
            parts.append("\(value) \(unit)")
        } else {
            parts.append(value)
        }
        if let subtitle, !subtitle.isEmpty {
            parts.append(subtitle)
        }
        parts.append("Source: \(provenance.displayName)")
        if let quality, quality.showsWarningPill {
            parts.append("Quality: \(quality.displayLabel)")
        }
        return parts.joined(separator: ". ")
    }

    var body: some View {
        if let action {
            Button(action: action) {
                cardContent
            }
            .buttonStyle(.plain)
            .contentShape(RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(combinedAccessibilityLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens metric details.")
        } else {
            cardContent
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(combinedAccessibilityLabel)
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: RunLabSpacing.xs)

                if shouldShowChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }

            readoutRow

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ProvenanceBadge(
                provenance: provenance,
                quality: quality,
                compact: true
            )
            .padding(.top, 2)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .runLabSurface()
    }

    @ViewBuilder
    private var readoutRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                valueText
                if let unit, !unit.isEmpty {
                    unitText(unit)
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                valueText
                if let unit, !unit.isEmpty {
                    unitText(unit)
                }
            }
        }
    }

    private var valueText: some View {
        Text(value)
            .font(.title2.weight(.semibold).monospacedDigit())
            .foregroundStyle(accentColor ?? .primary)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
    }

    private func unitText(_ unit: String) -> some View {
        Text(unit)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
    }
}

struct UnavailableMetricRow: View {
    let title: String
    let reason: String
    let guidance: String?
    let methodVersion: String?
    let showsSurface: Bool

    init(
        title: String,
        reason: String,
        guidance: String? = nil,
        methodVersion: String? = nil,
        showsSurface: Bool = true
    ) {
        self.title = title
        self.reason = reason
        self.guidance = guidance
        self.methodVersion = methodVersion
        self.showsSurface = showsSurface
    }

    private var combinedAccessibilityLabel: String {
        var parts: [String] = ["\(title) withheld", reason]
        if let guidance, !guidance.isEmpty {
            parts.append(guidance)
        }
        if let methodVersion, !methodVersion.isEmpty {
            parts.append("Method \(methodVersion)")
        }
        return parts.joined(separator: ". ")
    }

    var body: some View {
        Group {
            if showsSurface {
                rowContent
                    .padding(RunLabSpacing.lg)
                    .runLabSurface()
            } else {
                rowContent
                    .padding(.vertical, RunLabSpacing.xs)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(combinedAccessibilityLabel)
    }

    private var rowContent: some View {
        HStack(alignment: .top, spacing: RunLabSpacing.md) {
            Image(systemName: "info.circle")
                .font(.body)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: RunLabSpacing.xs)

                    Text("Withheld")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, RunLabSpacing.sm)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.14), in: Capsule())
                        .fixedSize(horizontal: true, vertical: false)
                }

                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let guidance, !guidance.isEmpty {
                    Text(guidance)
                        .font(.footnote)
                        .foregroundStyle(.primary.opacity(0.86))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 1)
                }

                if let methodVersion, !methodVersion.isEmpty {
                    Text(methodVersion)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
