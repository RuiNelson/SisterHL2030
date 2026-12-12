// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation
import SwiftDuet

/// A driver release on GitHub, newer than the one installed.
struct DriverRelease: Codable, Equatable, Sendable {
    /// Its version, as tagged without the `v`: "2.1.0".
    let version: String
    /// Its page on GitHub, where its packages are.
    let url: String
}

/// Whether the app looks for new driver releases on GitHub, and what it found, as the page shows it.
struct UpdateStatus: Codable, Equatable, Sendable {
    /// Whether the user hasn't said yet whether the app may look: the page asks, once.
    let asking: Bool
    /// Whether the app looks, at most once a day, when it opens.
    let enabled: Bool
    /// Whether it is looking now.
    let checking: Bool
    /// The newest release, when it is newer than the driver installed.
    let available: DriverRelease?
    /// When the app last looked, in seconds since 1970, or `nil` if it never has.
    let lastChecked: Double?
    /// Why the last look failed, or `nil` if it didn't.
    let failure: String?
}

/// Looks for new driver releases on GitHub, with the user's leave, at most once every 24 hours.
///
/// It only reads the repository's latest release, anonymously, and compares its tag with the driver's `VERSION`. What
/// the user chose, when it last looked and what it found are the app's user settings, so a release found stays shown
/// across launches until the next look.
@MainActor
final class UpdateChecker {
    /// The user settings' keys.
    enum Key {
        /// Whether to look: absent until the user answers the question.
        static let enabled = "checkForDriverUpdates"
        /// When the app last looked, in seconds since 1970.
        static let lastChecked = "lastDriverUpdateCheck"
        /// The tag of the latest release last found, such as "v2.1.0".
        static let latestTag = "latestDriverReleaseTag"
        /// Its page.
        static let latestURL = "latestDriverReleaseURL"
    }

    /// The repository's latest release, in GitHub's REST API.
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/RuiNelson/SisterHL2030/releases/latest")!
    /// The repository's releases, for when the API gives no page.
    static let releasesPage = "https://github.com/RuiNelson/SisterHL2030/releases"
    /// The least time between two automatic looks, in seconds.
    static let interval: TimeInterval = 24 * 60 * 60

    /// Called whenever ``status`` may have changed.
    var onChange: (() -> Void)?

    private let settings: UserSettings
    private var checking = false
    private var failure: String?

    /// - Parameter settings: Where the choice and the findings are kept.
    init(settings: UserSettings = Desktop.shared.userSettings) {
        self.settings = settings
    }

    /// Whether the user has said whether the app may look.
    var answered: Bool {
        settings[Key.enabled]?.bool != nil
    }

    /// Whether the app may look.
    var enabled: Bool {
        settings[Key.enabled]?.bool ?? false
    }

    /// What to show, against the driver installed.
    ///
    /// - Parameter installed: The driver's version, as its `VERSION` file says, or `nil` if there is none.
    func status(installed: String?) -> UpdateStatus {
        UpdateStatus(
            asking: !answered,
            enabled: enabled,
            checking: checking,
            available: enabled ? newerRelease(than: installed) : nil,
            lastChecked: settings[Key.lastChecked]?.double,
            failure: enabled ? failure : nil
        )
    }

    /// Records the user's choice, and looks at once when it is yes and the last look is old enough.
    func setEnabled(_ value: Bool) {
        settings[Key.enabled] = .bool(value)
        failure = nil
        onChange?()
        if value {
            checkIfDue()
        }
    }

    /// Looks if the user allows it and the last look was 24 hours ago or more: when the app opens.
    func checkIfDue(now: Date = Date()) {
        guard enabled, Self.isDue(lastChecked: settings[Key.lastChecked]?.double, now: now) else {
            return
        }
        check()
    }

    /// Whether a look is due: never looked, 24 hours gone, or a last look in the future, as a clock put back leaves.
    static func isDue(lastChecked: Double?, now: Date) -> Bool {
        guard let lastChecked else {
            return true
        }
        let elapsed = now.timeIntervalSince1970 - lastChecked
        return elapsed < 0 || elapsed >= interval
    }

    /// Looks now, whenever it last did: the Settings page's Check Now.
    func check() {
        guard !checking else {
            return
        }
        checking = true
        failure = nil
        onChange?()
        Task {
            do {
                let (tag, page) = try await Self.fetchLatest()
                settings[Key.latestTag] = .string(tag)
                settings[Key.latestURL] = .string(page)
            }
            catch {
                failure = "GitHub couldn't be reached (\(error.localizedDescription))"
            }
            // A failed look counts too: GitHub isn't asked again before the next day.
            settings[Key.lastChecked] = .double(Date().timeIntervalSince1970)
            checking = false
            onChange?()
        }
    }

    /// The latest release found, if it is newer than `installed`. With no driver installed, any release is.
    private func newerRelease(than installed: String?) -> DriverRelease? {
        guard let tag = settings[Key.latestTag]?.string, let latest = Self.versionNumbers(tag) else {
            return nil
        }
        if let installed, let current = Self.versionNumbers(installed), !current.lexicographicallyPrecedes(latest) {
            return nil
        }
        return DriverRelease(
            version: latest.map(String.init).joined(separator: "."),
            url: settings[Key.latestURL]?.string ?? Self.releasesPage
        )
    }

    /// The numbers of a version, a tag or the driver's `VERSION`: "v2.1.0" and "2.1.0+abc1234-dirty" are [2, 1, 0].
    /// Missing numbers are 0, so "2.1" is [2, 1, 0]; `nil` if it doesn't start with a number.
    static func versionNumbers(_ text: String) -> [Int]? {
        var core = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if core.first == "v" || core.first == "V" {
            core = core.dropFirst()
        }
        core = core.prefix { $0.isNumber || $0 == "." }
        let numbers = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !numbers.isEmpty, numbers.allSatisfy({ $0 != nil }) else {
            return nil
        }
        let values = numbers.compactMap(\.self)
        return values.count >= 3 ? values : values + Array(repeating: 0, count: 3 - values.count)
    }

    /// The latest release's tag and page, from GitHub.
    private static func fetchLatest() async throws -> (tag: String, page: String) {
        var request = URLRequest(url: latestReleaseURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // GitHub refuses a request without a User-Agent.
        request.setValue("SisterHL2030-app", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        struct Release: Decodable {
            let tag_name: String
            let html_url: String?
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        return (release.tag_name, release.html_url ?? releasesPage)
    }
}
