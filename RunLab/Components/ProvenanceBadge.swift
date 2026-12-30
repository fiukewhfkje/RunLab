import RunLabCore
import SwiftUI

struct ProvenanceBadge: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let provenance: MeasurementProvenance
    let quality: QualityFlag?
    let compact: Bool

    init(
        provenance: MeasurementProvenance,
        quality: QualityFlag? = nil,
        compact: Bool = false
    ) {
        self.provenance = provenance
        self.quality = quality
        self.compact = compact
    }

    private var provenanceLabel: String {
        compact ? provenance.shortBadge : provenance.displayName
    }

    private var warningQuality: QualityFlag? {
        guard let quality, quality.showsWarningPill else { return nil }
        return quality
    }

    private var combinedAccessibilityLabel: String {
        if let warningQuality {
            return "Source: \(provenance.displayName). Quality flag: \(warningQuality.displayLabel)."
        }
        return "Source: \(provenance.displayName)."
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    provenancePill
                    if let warningQuality {
                        warningPill(for: warningQuality)
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: RunLabSpacing.xs) {
                        provenancePill
                        if let warningQuality {
                            warningPill(for: warningQuality)
                        }
                    }
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        provenancePill
                        if let warningQuality {
                            warningPill(for: warningQuality)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(combinedAccessibilityLabel)
    }

    private var provenancePill: some View {
        Label {
            Text(provenanceLabel)
                .lineLimit(1)
        } icon: {
            Image(systemName: provenance.symbolName)
                .imageScale(.small)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(provenance.badgeTint)
        .padding(.horizontal, RunLabSpacing.sm)
        .padding(.vertical, 3)
        .background(provenance.badgeTint.opacity(0.13), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(provenance.badgeTint.opacity(0.28), lineWidth: 0.75)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func warningPill(for flag: QualityFlag) -> some View {
        Label {
            Text(flag.displayLabel)
                .lineLimit(1)
        } icon: {
            Image(systemName: flag.warningSymbolName)
                .imageScale(.small)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(flag.warningTint)
        .padding(.horizontal, RunLabSpacing.sm)
        .padding(.vertical, 3)
        .background(flag.warningTint.opacity(0.14), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(flag.warningTint.opacity(0.32), lineWidth: 0.75)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}
