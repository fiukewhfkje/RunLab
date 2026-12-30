import RunLabCore
import SwiftUI

struct ProvenanceBadge: View {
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RunLabSpacing.xs) { labels }
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) { labels }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(combinedAccessibilityLabel)
    }

    @ViewBuilder
    private var labels: some View {
        tag(compact ? provenance.shortBadge : provenance.displayName, symbol: provenance.symbolName, color: provenance.badgeTint)
        if let warningQuality {
            tag(warningQuality.displayLabel, symbol: warningQuality.warningSymbolName, color: warningQuality.warningTint)
        }
    }

    private func tag(_ title: String, symbol: String, color: Color) -> some View {
        HStack(spacing: RunLabSpacing.xs) {
            Image(systemName: symbol).imageScale(.small)
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
        .font(compact ? .caption2.weight(.medium) : .caption.weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, compact ? 6 : RunLabSpacing.sm)
        .padding(.vertical, compact ? 2 : 3)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
    }
}
