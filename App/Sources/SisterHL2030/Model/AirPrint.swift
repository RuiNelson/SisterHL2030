// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation
import Network

/// Whether other devices can find the printer for AirPrint, as the page shows it.
struct AirPrintStatus: Codable, Equatable, Sendable {
    /// What the app found looking for the printer on the network.
    enum Visibility: String, Codable, Sendable {
        /// The driver's answer hasn't come yet.
        case unknown
        /// The driver announces the printer under no name: AirPrint is off.
        case off
        /// Not found yet: Bonjour takes a few seconds to see a new name.
        case looking
        /// Found, under the name the driver announces.
        case visible
        /// Not found, though the driver announces it.
        case missing
        /// macOS doesn't let the app look: its Local Network access is off.
        case notAllowed
    }

    /// What the app found.
    var visibility: Visibility
    /// The name the driver announces, as it reports it; `nil` before it answers, "" when AirPrint is off.
    var name: String?

    /// Nothing known yet.
    static let unknown = AirPrintStatus(visibility: .unknown, name: nil)
}

/// Looks for printers on the network as iPhones and iPads do, by Bonjour, for the IPP printers that AirPrint lists:
/// `_ipp._tcp`. The printer application announces itself there, so seeing its name here is seeing what they see.
///
/// macOS asks the user, the first time, whether the app may find devices on the local network; the app's Info.plist
/// says why, and names the one service it looks for.
@MainActor
final class AirPrintBrowser {
    /// The service names seen, over every network interface.
    private(set) var names: Set<String> = []
    /// Whether macOS refused the app the local network.
    private(set) var denied = false
    /// Whether it is looking.
    var isLooking: Bool {
        browser != nil
    }

    /// Called whenever `names` or `denied` changes.
    var onChange: (() -> Void)?

    private var browser: NWBrowser?

    /// Starts looking, if it isn't yet. It looks until the app quits.
    func start() {
        guard browser == nil else {
            return
        }
        let browser = NWBrowser(for: .bonjour(type: "_ipp._tcp", domain: nil), using: .tcp)
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                self?.update(state)
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let names = Set(results.compactMap { result -> String? in
                if case let .service(name, _, _, _) = result.endpoint {
                    return name
                }
                return nil
            })
            MainActor.assumeIsolated {
                self?.found(names)
            }
        }
        // The main queue, so the handlers above run on the main actor.
        browser.start(queue: .main)
        self.browser = browser
    }

    private func update(_ state: NWBrowser.State) {
        switch state {
        case let .waiting(error), let .failed(error):
            // kDNSServiceErr_PolicyDenied: Local Network access is off for the app.
            denied = error == .dns(-65570)
        default:
            denied = false
        }
        onChange?()
    }

    private func found(_ names: Set<String>) {
        self.names = names
        onChange?()
    }
}
