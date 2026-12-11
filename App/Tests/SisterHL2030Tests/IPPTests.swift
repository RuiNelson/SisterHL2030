// SPDX-License-Identifier: GPL-2.0-or-later

@testable import SisterHL2030
import Foundation
import Testing

/// The IPP encoding, against bytes written out by hand from RFC 8010.
struct IPPTests {
    @Test func encodesARequestAsRFC8010LaysItOut() {
        let message = IPPMessage(code: IPPMessage.getPrinterAttributes, requestID: 7, attributes: [
            IPPAttribute(
                group: IPPTag.operationAttributes,
                name: "attributes-charset",
                values: [.string(tag: IPPTag.charset, "utf-8")]
            ),
            IPPAttribute(
                group: IPPTag.printerAttributes,
                name: "ab",
                values: [.boolean(true), .integer(-2)]
            ),
        ])
        var expected = Data([0x02, 0x00, 0x00, 0x0B, 0x00, 0x00, 0x00, 0x07, 0x01])
        expected += Data([0x47, 0x00, 0x12]) + Data("attributes-charset".utf8) + Data([0x00, 0x05]) + Data("utf-8".utf8)
        expected += Data([0x04])
        expected += Data([0x22, 0x00, 0x02]) + Data("ab".utf8) + Data([0x00, 0x01, 0x01])
        // The second value goes under an empty name.
        expected += Data([0x21, 0x00, 0x00, 0x00, 0x04, 0xFF, 0xFF, 0xFF, 0xFE])
        expected += Data([0x03])
        #expect(message.encoded() == expected)
    }

    @Test func decodesWhatItEncodes() throws {
        let message = IPPMessage(code: 0x0000, requestID: 42, attributes: [
            IPPAttribute(
                group: IPPTag.operationAttributes,
                name: "status-message",
                values: [.string(tag: IPPTag.text, "successful-ok")]
            ),
            IPPAttribute(
                group: IPPTag.printerAttributes,
                name: "print-style-supported",
                values: [.string(tag: IPPTag.keyword, "pencil"), .string(tag: IPPTag.keyword, "newspaper")]
            ),
            IPPAttribute(
                group: IPPTag.printerAttributes,
                name: "ink-saturation-point-supported",
                values: [.range(1, 1000)]
            ),
            IPPAttribute(group: IPPTag.printerAttributes, name: "printer-state", values: [.enumeration(3)]),
        ])
        let decoded = try IPPMessage.decode(message.encoded())
        #expect(decoded == message)
        #expect(decoded.succeeded)
        #expect(decoded.values("print-style-supported")?.map(\.text) == ["pencil", "newspaper"])
    }

    @Test func refusesATruncatedMessage() {
        let bytes = IPPMessage(code: 0, requestID: 1, attributes: [
            IPPAttribute(group: IPPTag.printerAttributes, name: "x", values: [.integer(1)]),
        ]).encoded()
        #expect(throws: IPPError.malformed) {
            try IPPMessage.decode(bytes.dropLast(3))
        }
    }

    @Test func readsTheSettingsAndFallsBackToTheDefaults() {
        let response = IPPMessage(code: 0, requestID: 1, attributes: [
            IPPAttribute(
                group: IPPTag.printerAttributes,
                name: "print-style-default",
                values: [.string(tag: IPPTag.keyword, "newspaper")]
            ),
            IPPAttribute(group: IPPTag.printerAttributes, name: "toner-save-fine-default", values: [.boolean(true)]),
            IPPAttribute(
                group: IPPTag.printerAttributes,
                name: "ink-saturation-point-default",
                values: [.integer(805)]
            ),
        ])
        let settings = PrinterSettings(response: response)
        #expect(settings.style == "newspaper")
        #expect(settings.tonerSaveFine)
        // In tenths of a percent.
        #expect(settings.inkSaturationPoint == 80.5)
        // Absent from the response: the driver's defaults.
        #expect(settings.tonerSaveDraft == PrinterSettings.defaults.tonerSaveDraft)
        #expect(settings.inkMidPoint == PrinterSettings.defaults.inkMidPoint)
    }

    @Test func writesEverySettingItReads() throws {
        var settings = PrinterSettings.defaults
        settings.style = "newspaper"
        settings.tonerSaveNormal = false
        settings.inkMidPoint = 35.5
        settings.inkSaturationPoint = 90
        settings.sizes["halftone-cell"] = 6
        settings.sizes["bayer-matrix"] = 2
        settings.sizes["sunflower-seed"] = 10
        let echoed = IPPMessage(code: 0, requestID: 1, attributes: settings.attributes)
        #expect(try PrinterSettings(response: IPPMessage.decode(echoed.encoded())) == settings)
        #expect(Set(settings.attributes.map(\.name)) == Set(PrinterSettings.attributeNames)
            .subtracting(["print-style-supported"]))
    }

    @Test func readsTheSuppliesAndLeavesOutUnknownLevels() {
        let response = IPPMessage(code: 0, requestID: 1, attributes: [
            IPPAttribute(group: IPPTag.printerAttributes, name: "marker-names", values: [
                .string(tag: IPPTag.name, "Black Toner (TN-2000)"),
                .string(tag: IPPTag.name, "Drum (DR-2000)"),
            ]),
            IPPAttribute(group: IPPTag.printerAttributes, name: "marker-levels", values: [.integer(15), .integer(-1)]),
        ])
        #expect(Supply.all(in: response) == [Supply(name: "Black Toner (TN-2000)", level: 15)])
    }

    @Test func knowsWhichInkCurvesTheDriverCanDraw() {
        var settings = PrinterSettings.defaults
        #expect(settings.isDrawable)
        settings.inkMidPoint = settings.inkSaturationPoint
        #expect(!settings.isDrawable)
        settings.inkMidPoint = 0
        #expect(!settings.isDrawable)
        settings.inkMidPoint = 0.5
        settings.inkSaturationPoint = 1
        #expect(settings.isDrawable)
    }
}
