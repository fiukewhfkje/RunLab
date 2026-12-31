import Foundation
import Testing
@testable import RunLabCore

@Suite("Formatting and Decimal Parsing")
struct FormattingAndParsingTests {
    private let enUS = Locale(identifier: "en_US")
    private let deDE = Locale(identifier: "de_DE")
    private let frFR = Locale(identifier: "fr_FR")
    private let deCH = Locale(identifier: "de_CH")
    private let posix = Locale(identifier: "en_US_POSIX")

    @Test("parseDecimal avoids grouping single comma or dot decimals into integers")
    func ungroupedCrossLocaleDecimals() {
        #expect(RunLabFormatting.parseDecimal("1,5", locale: enUS) == 1.5)
        #expect(RunLabFormatting.parseDecimal("1,25", locale: enUS) == 1.25)
        #expect(RunLabFormatting.parseDecimal("1.5", locale: enUS) == 1.5)
        #expect(RunLabFormatting.parseDecimal("1.5", locale: deDE) == 1.5)
        #expect(RunLabFormatting.parseDecimal("1,5", locale: deDE) == 1.5)
        #expect(RunLabFormatting.parseDecimal("1,500", locale: deDE) == 1.5)
        #expect(RunLabFormatting.parseDecimal("1.5", locale: frFR) == 1.5)
        #expect(RunLabFormatting.parseDecimal("1,5", locale: frFR) == 1.5)
        #expect(RunLabFormatting.parseDecimal("1,234", locale: posix) == 1234)
        #expect(RunLabFormatting.parseDecimal("1.234", locale: posix) == 1.234)
    }

    @Test("parseDecimal handles valid locale grouping and mixed decimal separators")
    func validGroupingAndMixedSeparators() {
        #expect(RunLabFormatting.parseDecimal("1,234", locale: enUS) == 1234.0)
        #expect(RunLabFormatting.parseDecimal("1,234,567", locale: enUS) == 1234567.0)
        #expect(RunLabFormatting.parseDecimal("1,234.5", locale: enUS) == 1234.5)
        #expect(RunLabFormatting.parseDecimal("1.234,5", locale: enUS) == 1234.5)
        #expect(RunLabFormatting.parseDecimal("1.000", locale: deDE) == 1000.0)
        #expect(RunLabFormatting.parseDecimal("1.234,5", locale: deDE) == 1234.5)
        #expect(RunLabFormatting.parseDecimal("1,234.5", locale: deDE) == 1234.5)
        #expect(RunLabFormatting.parseDecimal("1\u{202F}234,5", locale: frFR) == 1234.5)
        #expect(RunLabFormatting.parseDecimal("1\u{00A0}234,5", locale: frFR) == 1234.5)
        #expect(RunLabFormatting.parseDecimal("1 234.5", locale: enUS) == 1234.5)
        if let chGrouping = deCH.groupingSeparator, !chGrouping.isEmpty {
            #expect(RunLabFormatting.parseDecimal("1\(chGrouping)234.5", locale: deCH) == 1234.5)
            #expect(RunLabFormatting.parseDecimal("1\(chGrouping)5", locale: deCH) == nil)
        }
    }

    @Test("parseDecimal handles signs, leading decimals, and whitespace")
    func signsLeadingAndWhitespace() {
        #expect(RunLabFormatting.parseDecimal(" 3,25 ", locale: enUS) == 3.25)
        #expect(RunLabFormatting.parseDecimal("-2,5", locale: enUS) == -2.5)
        #expect(RunLabFormatting.parseDecimal("\u{2212}2.5", locale: enUS) == -2.5)
        #expect(RunLabFormatting.parseDecimal("+1.5", locale: enUS) == 1.5)
        #expect(RunLabFormatting.parseDecimal(".5", locale: enUS) == 0.5)
        #expect(RunLabFormatting.parseDecimal(",5", locale: enUS) == 0.5)
        #expect(RunLabFormatting.parseDecimal("5.", locale: enUS) == 5.0)
    }

    @Test("parseDecimal rejects malformed inputs")
    func malformedInputs() {
        #expect(RunLabFormatting.parseDecimal("", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal("   ", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal(".", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal(",", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal("-", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal("1 5", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal("1,2,3", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal("1.2.3", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal("1,,5", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal("1,23.4", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal("12,34,567", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal("1,234,567", locale: deDE) == nil)
        #expect(RunLabFormatting.parseDecimal("1e3", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal("nan", locale: enUS) == nil)
        #expect(RunLabFormatting.parseDecimal("inf", locale: enUS) == nil)
    }

    @Test("formatPace prevents 60:00 rollover and sub-second 0:00 pace")
    func formatPaceBoundaries() {
        #expect(RunLabFormatting.formatPace(metersPerSecond: 1000.0 / 3599.6, units: .metric) == "—")
        #expect(RunLabFormatting.formatPace(metersPerSecond: 1000.0 / 3599.51, units: .metric) == "—")
        #expect(RunLabFormatting.formatPace(metersPerSecond: 1000.0 / 3599.4, units: .metric) == "59:59/km")
        #expect(RunLabFormatting.formatPace(metersPerSecond: 1609.344 / 3599.6, units: .imperial) == "—")
        #expect(RunLabFormatting.formatPace(metersPerSecond: 1609.344 / 3599.4, units: .imperial) == "59:59/mi")
        #expect(RunLabFormatting.formatPace(metersPerSecond: 1000.0 / 300.0, units: .metric) == "5:00/km")
        #expect(RunLabFormatting.formatPace(metersPerSecond: 1000.0 / 0.4, units: .metric) == "—")
    }
}
