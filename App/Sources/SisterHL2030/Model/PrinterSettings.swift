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
    /// The percentage of black that mid-grey asks for, above 0 and below `inkMaximum`.
    var inkMidpoint: Int
    /// The percentage of black that black asks for, from 1 to 100. Zero always stays zero.
    var inkMaximum: Int

    /// What a printer nobody has adjusted prints with: the driver's own defaults.
    static let defaults = PrinterSettings(
        style: "pencil",
        tonerSaveDraft: true,
        tonerSaveNormal: true,
        tonerSaveFine: false,
        inkMidpoint: 50,
        inkMaximum: 100
    )

    /// The printer's attributes that hold the settings, for Get-Printer-Attributes. `print-style-supported` comes along:
    /// it lists the styles to choose from.
    static let attributeNames = [
        "print-style-supported",
        "print-style-default",
        "toner-save-draft-default",
        "toner-save-normal-default",
        "toner-save-fine-default",
        "ink-midpoint-default",
        "ink-maximum-default",
    ]

    /// The styles the driver offers, in its order, from a Get-Printer-Attributes response.
    static func styles(in response: IPPMessage) -> [String] {
        response.values("print-style-supported")?.compactMap(\.text) ?? []
    }

    /// Whether the driver can draw the ink curve: a maximum from 1 to 100, and a midpoint above 0 and below it.
    var isDrawable: Bool {
        (1 ... 100).contains(inkMaximum) && inkMidpoint > 0 && inkMidpoint < inkMaximum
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
            attribute("ink-midpoint-default", .integer(Int32(inkMidpoint))),
            attribute("ink-maximum-default", .integer(Int32(inkMaximum))),
        ]
    }

    /// Creates settings from their values.
    init(
        style: String,
        tonerSaveDraft: Bool,
        tonerSaveNormal: Bool,
        tonerSaveFine: Bool,
        inkMidpoint: Int,
        inkMaximum: Int
    ) {
        self.style = style
        self.tonerSaveDraft = tonerSaveDraft
        self.tonerSaveNormal = tonerSaveNormal
        self.tonerSaveFine = tonerSaveFine
        self.inkMidpoint = inkMidpoint
        self.inkMaximum = inkMaximum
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
        func integer(_ name: String, _ fallback: Int) -> Int {
            if case let .integer(value) = response.values(name)?.first {
                return Int(value)
            }
            return fallback
        }
        style = response.values("print-style-default")?.first?.text ?? defaults.style
        tonerSaveDraft = boolean("toner-save-draft-default", defaults.tonerSaveDraft)
        tonerSaveNormal = boolean("toner-save-normal-default", defaults.tonerSaveNormal)
        tonerSaveFine = boolean("toner-save-fine-default", defaults.tonerSaveFine)
        inkMidpoint = integer("ink-midpoint-default", defaults.inkMidpoint)
        inkMaximum = integer("ink-maximum-default", defaults.inkMaximum)
    }
}
