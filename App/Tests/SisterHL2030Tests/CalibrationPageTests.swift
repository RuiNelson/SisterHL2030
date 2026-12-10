// SPDX-License-Identifier: GPL-2.0-or-later

import CoreGraphics
import Foundation
import ImageIO
@testable import SisterHL2030
import Testing

/// The repository's sister-preview, whose `--toner-table` is the driver's own laser curve.
private let preview = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appending(path: "../../../build/sister-preview")
    .standardizedFileURL

/// The ink calibration page: its size, its patches and how it asks to be printed.
///
/// Set `SISTER_CALIBRATION_PNG` to a path to keep the page the test draws, to look at it.
struct CalibrationPageTests {
    private static let page = CalibrationPage(
        settings: PrinterSettings(
            style: "newspaper",
            tonerSaveDraft: true,
            tonerSaveNormal: false,
            tonerSaveFine: false,
            inkMidPoint: 35.5,
            inkSaturationPoint: 85
        ),
        styleTitle: "Newspaper",
        driverVersion: "1.1.1+0123456789ab",
        date: Date(timeIntervalSince1970: 1_800_000_000)
    )

    @Test func asksForEveryTwoAndAHalfPercentFromPaperToSolid() {
        #expect(CalibrationPage.steps.count == 41)
        #expect(CalibrationPage.steps.first == 0 && CalibrationPage.steps.last == 100)
        #expect(zip(CalibrationPage.steps, CalibrationPage.steps.dropFirst()).allSatisfy { $1 - $0 == 2.5 })
        #expect(CalibrationPage.gray(inkLevel: 0) == 255)
        #expect(CalibrationPage.gray(inkLevel: 100) == 0)
        #expect(CalibrationPage.label(50) == "50.0 %" && CalibrationPage.label(52.5) == "52.5 %")
        #expect(CalibrationPage.label(100) == "100.0 %")
    }

    /// Six rows of seven columns, the last with six; no two patches overlap.
    @Test func laysThePatchesOutInSixRowsOfSeven() {
        let patches = CalibrationPage.steps.indices.map(CalibrationPage.patch)
        let rows = Dictionary(grouping: patches, by: \.minY).values.map(\.count)
        #expect(rows.count == 6 && rows.filter { $0 == 7 }.count == 5 && rows.contains(6))
        #expect(Set(patches.map(\.minX)).count == 7)
        #expect(patches[0].minY == patches[6].minY && patches[7].minY > patches[6].minY)
        #expect(patches[35].minX == patches[0].minX && patches[40].minY == patches[35].minY)
        #expect(patches.allSatisfy { $0.minX >= 0 && $0.maxX <= CalibrationPage.size.width })
        #expect(patches.allSatisfy { $0.maxY <= CalibrationPage.size.height })
        for (index, patch) in patches.enumerated() {
            for other in patches[(index + 1)...] {
                #expect(!patch.intersects(other))
            }
        }
    }

    /// Every ink level's grey is, of all 256, the one the driver itself turns into the toner nearest that level.
    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: preview.path)))
    func asksForTheTonerNearestEachInkLevelAsTheDriverConvertsIt() throws {
        let tool = Process()
        tool.executableURL = preview
        tool.arguments = ["--toner-table"]
        let output = Pipe()
        tool.standardOutput = output
        try tool.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        tool.waitUntilExit()
        let driver = String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            line.split(separator: "\t").last.flatMap { Int($0) }
        }
        try #require(driver.count == 256)
        // The app's copy of the curve agrees with the driver's on every grey.
        for gray in 0 ... 255 {
            #expect(LaserCurve.toner(gray: UInt8(gray)) == driver[gray], "grey \(gray)")
        }
        for level in CalibrationPage.steps {
            let target = lround(level * 255 / 100)
            let nearest = driver.map { abs($0 - target) }.min() ?? 0
            let gray = Int(CalibrationPage.gray(inkLevel: level))
            #expect(abs(driver[gray] - target) == nearest, "ink level \(level) %")
        }
    }

    @Test func drawsFlatPatchesOfOneAndAHalfCentimetres() throws {
        let png = try #require(Self.page.png())
        if let path = ProcessInfo.processInfo.environment["SISTER_CALIBRATION_PNG"] {
            try png.write(to: URL(fileURLWithPath: path))
        }
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        // PAPPL places the image by its resolution, which the PNG must therefore carry.
        #expect(properties[kCGImagePropertyDPIWidth] as? Int == 300)
        #expect(properties[kCGImagePropertyDPIHeight] as? Int == 300)

        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 2250 && image.height == 3000)
        #expect(image.bitsPerPixel == 8)
        let bytes = try #require(image.dataProvider?.data as Data?)
        let scale = CGFloat(CalibrationPage.pixelsPerInch) / 72
        func pixel(_ point: CGPoint) -> UInt8 {
            bytes[Int(point.y * scale) * image.bytesPerRow + Int(point.x * scale)]
        }
        for (index, level) in CalibrationPage.steps.enumerated() {
            let patch = CalibrationPage.patch(index)
            // 1.5 cm square, inside the image.
            #expect(abs(patch.width / 72 * 2.54 - 1.5) < 0.001 && patch.width == patch.height)
            #expect(patch.minX >= 0 && patch.maxX <= CalibrationPage.size.width)
            // Well inside the outline, the patch is exactly its grey.
            for point in [
                CGPoint(x: patch.midX, y: patch.midY),
                CGPoint(x: patch.minX + 4, y: patch.minY + 4),
                CGPoint(x: patch.maxX - 4, y: patch.maxY - 4),
            ] {
                #expect(pixel(point) == CalibrationPage.gray(inkLevel: level), "patch \(level) % at \(point)")
            }
        }
        // Between two patches is paper.
        let first = CalibrationPage.patch(0)
        #expect(pixel(CGPoint(x: first.maxX + CalibrationPage.patchGap / 2, y: first.midY)) == 255)
    }

    @Test func printsWithItsDitheringAndNoInkLevelsInNormalQualityAtItsTrueSize() {
        let attributes = CalibrationPage.jobAttributes(Self.page.settings)
        #expect(attributes.allSatisfy { $0.group == IPPTag.jobAttributes })
        let values = Dictionary(uniqueKeysWithValues: attributes.map { ($0.name, $0.values) })
        #expect(values["print-style"] == [.string(tag: IPPTag.keyword, "newspaper")])
        #expect(values["toner-save-normal"] == [.boolean(false)])
        // The straight line, whatever the settings' own ink levels (35.5 % and 85 % here), in tenths of a percent.
        #expect(values["ink-mid-point"] == [.integer(500)])
        #expect(values["ink-saturation-point"] == [.integer(1000)])
        #expect(values["print-quality"] == [.enumeration(4)])
        #expect(values["print-scaling"] == [.string(tag: IPPTag.keyword, "none")])
    }
}
