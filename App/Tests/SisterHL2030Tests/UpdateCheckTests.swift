// SPDX-License-Identifier: GPL-2.0-or-later

@testable import SisterHL2030
import Foundation
import Testing

/// Reading versions and deciding when the app looks for driver releases on GitHub.
@MainActor
struct UpdateCheckTests {
    @Test func readsTagsAndTheDriversVersionAlike() {
        #expect(UpdateChecker.versionNumbers("v2.1.0") == [2, 1, 0])
        #expect(UpdateChecker.versionNumbers("2.0.0+abc1234def56") == [2, 0, 0])
        #expect(UpdateChecker.versionNumbers("2.0.0+abc1234def56-dirty\n") == [2, 0, 0])
        #expect(UpdateChecker.versionNumbers("v2.1") == [2, 1, 0])
        #expect(UpdateChecker.versionNumbers("v10.0.1") == [10, 0, 1])
        #expect(UpdateChecker.versionNumbers("nightly") == nil)
        #expect(UpdateChecker.versionNumbers("") == nil)
    }

    @Test func comparesVersionsByNumberNotByText() {
        let installed = UpdateChecker.versionNumbers("2.9.0+abc")!
        let latest = UpdateChecker.versionNumbers("v2.10.0")!
        #expect(installed.lexicographicallyPrecedes(latest))
        #expect(!latest.lexicographicallyPrecedes(latest))
    }

    @Test func looksAtMostOnceADay() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(UpdateChecker.isDue(lastChecked: nil, now: now))
        #expect(!UpdateChecker.isDue(lastChecked: 1_000_000 - 60, now: now))
        #expect(!UpdateChecker.isDue(lastChecked: 1_000_000 - UpdateChecker.interval + 1, now: now))
        #expect(UpdateChecker.isDue(lastChecked: 1_000_000 - UpdateChecker.interval, now: now))
        // A clock put back leaves the last look in the future: look again rather than wait for it.
        #expect(UpdateChecker.isDue(lastChecked: 1_000_000 + 3600, now: now))
    }
}
