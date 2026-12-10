// SPDX-License-Identifier: GPL-2.0-or-later

/// One of the printer's consumables, as the printer application reports it in `marker-names` and `marker-levels`.
///
/// The HL-2030's toner sensor only knows OK, low and empty, which the driver reports as 100, 15 and 0; the drum is
/// its rated life left, in percent.
struct Supply: Codable, Equatable, Sendable {
    /// Its name, such as "Black toner (TN-2000)".
    let name: String
    /// How much is left, from 0 to 100.
    let level: Int

    /// The printer's attributes that hold the supplies, for Get-Printer-Attributes.
    static let attributeNames = ["marker-names", "marker-levels"]

    /// The supplies a Get-Printer-Attributes response reports, leaving out those whose level is unknown.
    static func all(in response: IPPMessage) -> [Supply] {
        let names = response.values("marker-names")?.compactMap(\.text) ?? []
        let levels = response.values("marker-levels")?.compactMap { value -> Int? in
            if case let .integer(level) = value { return Int(level) }
            return nil
        } ?? []
        return zip(names, levels).compactMap { name, level in
            (0 ... 100).contains(level) ? Supply(name: name, level: level) : nil
        }
    }
}
