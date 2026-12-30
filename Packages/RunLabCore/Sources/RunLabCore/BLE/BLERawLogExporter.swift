import Foundation

public struct BLERawLogHeader: Codable, Sendable, Equatable {
    public var schema: String
    public var exportedAtISO8601: String
    public var deviceLabel: String
    public var isReplay: Bool
    public var machineFeaturesHex: String?
    public var targetSettingFeaturesHex: String?
    public var supportedCapabilities: [String]
    public var parserWarnings: [String]
    public var packetCount: Int

    public init(
        schema: String = BLERawLogExporter.schemaVersion,
        exportedAtISO8601: String,
        deviceLabel: String,
        isReplay: Bool,
        machineFeaturesHex: String?,
        targetSettingFeaturesHex: String?,
        supportedCapabilities: [String],
        parserWarnings: [String],
        packetCount: Int
    ) {
        self.schema = schema
        self.exportedAtISO8601 = exportedAtISO8601
        self.deviceLabel = deviceLabel
        self.isReplay = isReplay
        self.machineFeaturesHex = machineFeaturesHex
        self.targetSettingFeaturesHex = targetSettingFeaturesHex
        self.supportedCapabilities = supportedCapabilities
        self.parserWarnings = parserWarnings
        self.packetCount = packetCount
    }
}

public struct BLERawLogEntry: Codable, Sendable, Equatable {
    public var timestampISO8601: String
    public var characteristicUUID: String
    public var rawHex: String
    public var summary: String
    public var warning: String?

    public init(
        timestampISO8601: String,
        characteristicUUID: String,
        rawHex: String,
        summary: String,
        warning: String? = nil
    ) {
        self.timestampISO8601 = timestampISO8601
        self.characteristicUUID = characteristicUUID
        self.rawHex = rawHex
        self.summary = summary
        self.warning = warning
    }
}

public struct BLERawLogExporter: Sendable {
    public static let schemaVersion = "runlab_ble_probe_v1"
    private static let tempDirectoryPrefix = "runlab-ble-log-"
    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let bluetoothSIGSuffix = "-0000-1000-8000-00805F9B34FB"

    public init() {}

    public func exportJSONL(
        deviceLabel: String,
        featureFlags: TreadmillFeatureFlags?,
        packets: [BLEDiagnosticPacket],
        parserWarnings: [String],
        isReplay: Bool,
        exportedAt: Date = Date()
    ) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        let sortedPackets = packets.sorted { lhs, rhs in
            if lhs.receivedAt != rhs.receivedAt {
                return lhs.receivedAt < rhs.receivedAt
            }
            if lhs.characteristicUUID != rhs.characteristicUUID {
                return lhs.characteristicUUID < rhs.characteristicUUID
            }
            return lhs.rawHex < rhs.rawHex
        }

        let header = BLERawLogHeader(
            schema: Self.schemaVersion,
            exportedAtISO8601: formatISO8601(exportedAt),
            deviceLabel: ExportPrivacySanitizer.sanitizeDeviceLabel(
                deviceLabel,
                fallback: isReplay ? "Synthetic Replay Treadmill" : "FTMS Treadmill"
            ),
            isReplay: isReplay,
            machineFeaturesHex: featureFlags.map { formatHexUInt32($0.rawMachineFeatures) },
            targetSettingFeaturesHex: featureFlags.map { formatHexUInt32($0.rawTargetSettingFeatures) },
            supportedCapabilities: featureFlags.map(decodedCapabilities) ?? [],
            parserWarnings: parserWarnings.map { ExportPrivacySanitizer.sanitizeText($0) }.filter { !$0.isEmpty },
            packetCount: sortedPackets.count
        )

        var lines: [String] = []
        lines.reserveCapacity(sortedPackets.count + 1)
        lines.append(String(decoding: try encoder.encode(header), as: UTF8.self))

        for packet in sortedPackets {
            let cleanWarning = packet.warning
                .map { ExportPrivacySanitizer.sanitizeText($0) }
                .flatMap { $0.isEmpty ? nil : $0 }

            let entry = BLERawLogEntry(
                timestampISO8601: formatISO8601(packet.receivedAt),
                characteristicUUID: sanitizeCharacteristicUUID(packet.characteristicUUID),
                rawHex: ExportPrivacySanitizer.sanitizeText(packet.rawHex).uppercased(),
                summary: ExportPrivacySanitizer.sanitizeText(packet.summary),
                warning: cleanWarning
            )
            lines.append(String(decoding: try encoder.encode(entry), as: UTF8.self))
        }

        return lines.joined(separator: "\n") + "\n"
    }

    public func exportToTemporaryFile(
        jsonl: String,
        isReplay: Bool,
        exportedAt: Date = Date()
    ) throws -> URL {
        let stamp = ExportPrivacySanitizer.exportTimestampSlug(exportedAt)
        let prefix = isReplay ? "runlab-ble-replay" : "runlab-ble-probe"
        let fileURL = try ExportPrivacySanitizer.safeTempFileURL(
            directoryPrefix: Self.tempDirectoryPrefix,
            filename: "\(prefix)-\(stamp).jsonl"
        )
        try ExportPrivacySanitizer.writeProtectedTempFile(content: jsonl, to: fileURL)
        return fileURL
    }

    public func cleanup(at url: URL) {
        ExportPrivacySanitizer.cleanupTempFile(at: url, directoryPrefix: Self.tempDirectoryPrefix)
    }

    // MARK: - Private Helpers

    private func decodedCapabilities(_ flags: TreadmillFeatureFlags) -> [String] {
        var caps: [String] = []
        if flags.supportsAverageSpeed { caps.append("Average Speed") }
        if flags.supportsCadence { caps.append("Cadence") }
        if flags.supportsTotalDistance { caps.append("Total Distance") }
        if flags.supportsInclination { caps.append("Inclination") }
        if flags.supportsElevationGain { caps.append("Elevation Gain") }
        if flags.supportsPace { caps.append("Pace") }
        if flags.supportsStepCount { caps.append("Step Count") }
        if flags.supportsExpendedEnergy { caps.append("Expended Energy") }
        if flags.supportsHeartRate { caps.append("Heart Rate") }
        if flags.supportsElapsedTime { caps.append("Elapsed Time") }
        if flags.supportsForceAndPower { caps.append("Force & Power") }
        return caps
    }

    private func sanitizeCharacteristicUUID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if trimmed.count <= 8,
           !trimmed.isEmpty,
           trimmed.allSatisfy({ $0.isHexDigit }) {
            return trimmed
        }
        if trimmed.hasSuffix(Self.bluetoothSIGSuffix),
           trimmed.count == 36 {
            let shortStart = trimmed.index(trimmed.startIndex, offsetBy: 4)
            let shortEnd = trimmed.index(trimmed.startIndex, offsetBy: 8)
            let shortCode = String(trimmed[shortStart..<shortEnd])
            if shortCode.allSatisfy({ $0.isHexDigit }) {
                return shortCode
            }
        }
        return ExportPrivacySanitizer.sanitizeText(trimmed, fallback: "UNKNOWN")
    }

    private func formatHexUInt32(_ value: UInt32) -> String {
        String(format: "0x%08X", locale: Self.posixLocale, value)
    }

    private func formatISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
}
