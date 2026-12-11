// SPDX-License-Identifier: GPL-2.0-or-later

import Cassette
import SwiftDuet

/// The page of a window: one of the HTML files of the frontend, in the cassette Main, linked into the executable.
///
/// - Parameter file: The HTML file, such as `main.html`, at the root of the frontend.
/// - Returns: The page.
func frontendPage(_ file: String) -> any Page {
    CassettePage(embedded: "Main", index: file)
}
