// SPDX-License-Identifier: GPL-2.0-or-later

/// The driver's settings, the printer's defaults that the app shows and changes.
///
/// Each is one of the printer application's vendor attributes, stored by PAPPL as `xxx-default` and read at the start
/// of every job, so a change applies to the next page printed.
struct PrinterSettings: Codable, Equatable, Sendable {
    /// The halftone style: one of the driver's `print-style-supported` keywords, such as `sunflower`. The driver may
    /// gain more, so it's a keyword, not a closed list.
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
    /// The size each style with a size setting dithers at, in printer dots, by the setting's attribute: such as
    /// `halftone-cell` for Halftone's cell. Every style the encoder lists has its own, kept while another is chosen.
    var sizes: [String: Int]
    /// Whether the printer is announced on the network by Bonjour, which is how iPhones, iPads and other Macs find it
    /// for AirPrint. Printing from this Mac doesn't need it.
    var airPrint: Bool
    /// The name it is announced under, which AirPrint shows. Kept while AirPrint is off, for turning it back on.
    var airPrintName: String

    /// The name the driver announces a printer under until someone changes it.
    static let defaultAirPrintName = "Brother HL-2030"
    /// The longest name Bonjour takes, in bytes of UTF-8: a DNS-SD instance name is one DNS label.
    static let airPrintNameLimit = 63

    /// What a printer nobody has adjusted prints with: the driver's own defaults.
    static let defaults = PrinterSettings(
        style: Dithering.recommended?.style ?? "sunflower",
        tonerSaveDraft: true,
        tonerSaveNormal: true,
        tonerSaveFine: false,
        inkMidPoint: 50,
        inkSaturationPoint: 100,
        sizes: Dictionary(uniqueKeysWithValues: Dithering.sizes.map { ($0.attribute, $0.calibrated) }),
        airPrint: true,
        airPrintName: defaultAirPrintName
    )

    /// The printer's attributes that hold the settings, for Get-Printer-Attributes. `print-style-supported` comes
    /// along: it lists the styles to choose from.
    static let attributeNames = [
        "print-style-supported",
        "print-style-default",
        "toner-save-draft-default",
        "toner-save-normal-default",
        "toner-save-fine-default",
        "ink-mid-point-default",
        "ink-saturation-point-default",
        "printer-dns-sd-name",
    ] + Dithering.sizes.map { "\($0.attribute)-default" }

    /// The styles the driver offers, in its order, from a Get-Printer-Attributes response.
    static func styles(in response: IPPMessage) -> [String] {
        response.values("print-style-supported")?.compactMap(\.text) ?? []
    }

    /// The size `style` dithers at, or `nil` for a style without a size setting.
    func size(of style: String) -> Int? {
        Dithering.size(of: style).map { sizes[$0.attribute] ?? $0.calibrated }
    }

    /// What the driver announces the printer as: the name without the spaces around it, or the default name for none;
    /// "" when AirPrint is off. This is `printer-dns-sd-name`.
    var announcedName: String {
        guard airPrint else {
            return ""
        }
        let name = airPrintName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? Self.defaultAirPrintName : name
    }

    /// Whether Bonjour takes `announcedName`: at most 63 bytes.
    var isAirPrintNameValid: Bool {
        announcedName.utf8.count <= Self.airPrintNameLimit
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
        .init((percent * 10).rounded())
    }

    /// The settings as Set-Printer-Attributes takes them, in the printer-attributes group.
    var attributes: [IPPAttribute] {
        func attribute(_ name: String, _ value: IPPValue) -> IPPAttribute {
            .init(group: IPPTag.printerAttributes, name: name, values: [value])
        }
        return [
            attribute("print-style-default", .string(tag: IPPTag.keyword, style)),
            attribute("toner-save-draft-default", .boolean(tonerSaveDraft)),
            attribute("toner-save-normal-default", .boolean(tonerSaveNormal)),
            attribute("toner-save-fine-default", .boolean(tonerSaveFine)),
            attribute("ink-mid-point-default", .integer(Self.tenths(inkMidPoint))),
            attribute("ink-saturation-point-default", .integer(Self.tenths(inkSaturationPoint))),
            attribute("printer-dns-sd-name", .string(tag: IPPTag.name, announcedName)),
        ] + Dithering.sizes.map { size in
            attribute("\(size.attribute)-default", .integer(Int32(clamping: sizes[size.attribute] ?? size.calibrated)))
        }
    }

    /// The settings as Set-Printer-Attributes takes them to replace `current`, the printer's as last read: all of
    /// them, but the Bonjour name only when it changes, since announcing the same name again takes the printer off
    /// the network for a moment.
    func attributes(changing current: PrinterSettings?) -> [IPPAttribute] {
        guard let current, current.announcedName == announcedName else {
            return attributes
        }
        return attributes.filter { $0.name != "printer-dns-sd-name" }
    }

    /// Creates settings from their values.
    init(
        style: String,
        tonerSaveDraft: Bool,
        tonerSaveNormal: Bool,
        tonerSaveFine: Bool,
        inkMidPoint: Double,
        inkSaturationPoint: Double,
        sizes: [String: Int],
        airPrint: Bool = true,
        airPrintName: String = defaultAirPrintName
    ) {
        self.style = style
        self.tonerSaveDraft = tonerSaveDraft
        self.tonerSaveNormal = tonerSaveNormal
        self.tonerSaveFine = tonerSaveFine
        self.inkMidPoint = inkMidPoint
        self.inkSaturationPoint = inkSaturationPoint
        self.sizes = sizes
        self.airPrint = airPrint
        self.airPrintName = airPrintName
    }

    /// Reads the settings from a Get-Printer-Attributes response.
    ///
    /// A setting the response lacks, or has in a syntax it shouldn't, keeps its default: a driver from before these
    /// settings existed answers without them.
    init(response: IPPMessage) {
        let defaults = Self.defaults
        func boolean(_ name: String, _ fallback: Bool) -> Bool {
            switch response.values(name)?.first {
            case let .boolean(value):
                value
            default:
                fallback
            }
        }
        func percent(_ name: String, _ fallback: Double) -> Double {
            switch response.values(name)?.first {
            case let .integer(tenths):
                Double(tenths) / 10
            default:
                fallback
            }
        }
        style = response.values("print-style-default")?.first?.text ?? defaults.style
        tonerSaveDraft = boolean("toner-save-draft-default", defaults.tonerSaveDraft)
        tonerSaveNormal = boolean("toner-save-normal-default", defaults.tonerSaveNormal)
        tonerSaveFine = boolean("toner-save-fine-default", defaults.tonerSaveFine)
        inkMidPoint = percent("ink-mid-point-default", defaults.inkMidPoint)
        inkSaturationPoint = percent("ink-saturation-point-default", defaults.inkSaturationPoint)
        sizes = Dictionary(uniqueKeysWithValues: Dithering.sizes.map { size in
            switch response.values("\(size.attribute)-default")?.first {
            case let .integer(value):
                (size.attribute, Int(value))
            default:
                (size.attribute, size.calibrated)
            }
        })
        // No name is AirPrint off. The name is kept as the driver reports it, which may be one PAPPL chose after
        // another device took the one asked for, such as "Brother HL-2030 (2)".
        let announced = response.values("printer-dns-sd-name")?.first?.text ?? defaults.airPrintName
        airPrint = !announced.isEmpty
        airPrintName = announced.isEmpty ? defaults.airPrintName : announced
    }
}
