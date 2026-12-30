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
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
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
                    .font(.caption.monospacedDigit())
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
        .padding(RunLabSpacing.md)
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
            .font(.title2.bold().monospacedDigit())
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

    var body: some View {
        Group {
            if showsSurface {
                rowContent
                    .padding(RunLabSpacing.md)
                    .runLabSurface()
            } else {
                rowContent
                    .padding(.vertical, RunLabSpacing.xs)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) unavailable. \(reason)")
        .accessibilityHint(guidance ?? "")
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer(minLength: RunLabSpacing.xs)
                Text("—").foregroundStyle(.secondary)
            }
            Text(reason)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
