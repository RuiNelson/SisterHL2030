# Scripts

The scripts need `sd-cli`, Node.js with `npm` and Python 3. Run them from anywhere: they work from the app's root. SwiftDuet's tool must be on the `PATH`: `sd-cli`, from SwiftDuet 0.6.0, which replaced `sdgen`, `sdcassette` and `sdbundler`.

| Script | What it does and when to use it |
|---|---|
| `BuildFrontend.py` | Compiles the page: generates the TypeScript of the window with `sd-cli generate`, scales the test target the samples are dithered from, writes a stand-in `Sources/SDBundlerMailbox/AppIdentity.swift` if there is none (sd-cli bundle writes the real one, and neither is committed), installs the dependencies if they're missing, and builds it with Vite from `FrontendSource` into `Sources/Frontend`. Use it after changing the page. |
| `Gen.py` | Runs `sd-cli generate` once, which generates the TypeScript of the window from its Swift declarations, into `FrontendSource/src/bridge`. |
| `HotGen.py` | Runs `sd-cli generate` with its watch option, which generates it again whenever those declarations change. |
| `Run.py` | Compiles the page, packs it into the cassette, and runs the debug build, which has no bundle. Use it to try the app. |
| `Distribute.py [profile]` | Compiles the page, packs it, and runs `sd-cli bundle` into `Distributables`. The repository's `Scripts/build_distribution_packages.sh` does the same with the driver's version, for `InstallSisterDrivers.pkg`. |
| `Format.py` | Formats the Swift sources with `swiftformat`, as `.swiftformat` says. |
