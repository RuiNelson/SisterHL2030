// SPDX-License-Identifier: GPL-2.0-or-later

/// The driver's settings, the printer's defaults that the app shows and changes.
///
/// Each is one of the printer application's vendor attributes, stored by PAPPL as `xxx-default` and read at the
/// start of every job, so a change applies to the next page printed.
struct PrinterSettings: Codable, Equatable, Sendable {
    /// The halftone style: one of the driver's `print-style-supported` keywords, such as `pencil` (Atkinson). The
    /// driver may gain more, so it's a keyword, not a closed list.
    var style: String
    /// Whether Draft sends the printer's own toner saving, PJL `ECONOMODE`.
    var tonerSaveDraft: Bool
    /// Whether Normal does.
    var tonerSaveNormal: Bool
    /// Whether Fine does.
    var tonerSaveFine: Bool
    /// The ink level for 50 % darkness, in percent to a tenth: above 0 and below `inkSaturationPoint`.
    var inkMidPoint: Double
    /// The ink level for 100 % darkness, in percent to a tenth: above 0 and up to 100. No darkness always gets no ink.
    var inkSaturationPoint: Double
    /// The halftone cell, the dot radius in printer dots, for a style that takes one: see ``Dithering/cells``.
    var halftoneCell: Int

    /// What a printer nobody has adjusted prints with: the driver's own defaults.
    static let defaults = PrinterSettings(
        style: "pencil",
        tonerSaveDraft: true,
        tonerSaveNormal: true,
        tonerSaveFine: false,
        inkMidPoint: 50,
        inkSaturationPoint: 100,
        halftoneCell: 4
    )

    /// The printer's attributes that hold the settings, for Get-Printer-Attributes. `print-style-supported` comes along:
    /// it lists the styles to choose from.
    static let attributeNames = [
        "print-style-supported",
        "print-style-default",
        "toner-save-draft-default",
        "toner-save-normal-default",
        "toner-save-fine-default",
        "ink-mid-point-default",
        "ink-saturation-point-default",
        "halftone-cell-default",
    ]

    /// The styles the driver offers, in its order, from a Get-Printer-Attributes response.
    static func styles(in response: IPPMessage) -> [String] {
        response.values("print-style-supported")?.compactMap(\.text) ?? []
    }

    /// Whether the driver can draw the ink curve: a saturation point above 0 and up to 100 %, and a mid point above 0
    /// and below it, as the driver sees them, in tenths of a percent.
    var isDrawable: Bool {
        let mid = Self.tenths(inkMidPoint)
        let saturation = Self.tenths(inkSaturationPoint)
        return (1 ... 1000).contains(saturation) && mid > 0 && mid < saturation
    }

    /// An ink level as the driver's attributes hold it: in tenths of a percent.
    static func tenths(_ percent: Double) -> Int32 {
        Int32((percent * 10).rounded())
    }

    /// The settings as Set-Printer-Attributes takes them, in the printer-attributes group.
    var attributes: [IPPAttribute] {
        func attribute(_ name: String, _ value: IPPValue) -> IPPAttribute {
            IPPAttribute(group: IPPTag.printerAttributes, name: name, values: [value])
        }
        return [
            attribute("print-style-default", .string(tag: IPPTag.keyword, style)),
            attribute("toner-save-draft-default", .boolean(tonerSaveDraft)),
            attribute("toner-save-normal-default", .boolean(tonerSaveNormal)),
            attribute("toner-save-fine-default", .boolean(tonerSaveFine)),
            attribute("ink-mid-point-default", .integer(Self.tenths(inkMidPoint))),
            attribute("ink-saturation-point-default", .integer(Self.tenths(inkSaturationPoint))),
            attribute("halftone-cell-default", .integer(Int32(halftoneCell))),
        ]
    }

    /// Creates settings from their values.
    init(
        style: String,
        tonerSaveDraft: Bool,
        tonerSaveNormal: Bool,
        tonerSaveFine: Bool,
        inkMidPoint: Double,
        inkSaturationPoint: Double,
        halftoneCell: Int
    ) {
        self.style = style
        self.tonerSaveDraft = tonerSaveDraft
        self.tonerSaveNormal = tonerSaveNormal
        self.tonerSaveFine = tonerSaveFine
        self.inkMidPoint = inkMidPoint
        self.inkSaturationPoint = inkSaturationPoint
        self.halftoneCell = halftoneCell
    }

    /// Reads the settings from a Get-Printer-Attributes response.
    ///
    /// A setting the response lacks, or has in a syntax it shouldn't, keeps its default: a driver from before these
    /// settings existed answers without them.
    init(response: IPPMessage) {
        let defaults = Self.defaults
        func boolean(_ name: String, _ fallback: Bool) -> Bool {
            if case let .boolean(value) = response.values(name)?.first {
                return value
            }
            return fallback
        }
        func percent(_ name: String, _ fallback: Double) -> Double {
            if case let .integer(tenths) = response.values(name)?.first {
                return Double(tenths) / 10
            }
            return fallback
        }
        style = response.values("print-style-default")?.first?.text ?? defaults.style
        tonerSaveDraft = boolean("toner-save-draft-default", defaults.tonerSaveDraft)
        tonerSaveNormal = boolean("toner-save-normal-default", defaults.tonerSaveNormal)
        tonerSaveFine = boolean("toner-save-fine-default", defaults.tonerSaveFine)
        inkMidPoint = percent("ink-mid-point-default", defaults.inkMidPoint)
        inkSaturationPoint = percent("ink-saturation-point-default", defaults.inkSaturationPoint)
        if case let .integer(cell) = response.values("halftone-cell-default")?.first {
            halftoneCell = Int(cell)
        } else {
            halftoneCell = defaults.halftoneCell
        }
    }
}
