# Sister HL2030 app

A Mac app that changes the SisterHL2030 driver's settings. It is a [SwiftDuet](https://github.com/SwiftDuet/SwiftDuet) application, whose window is a React page in the system's webview, packed into a cassette linked into the executable. It needs macOS 12.3, the first macOS 12 whose WebKit runs its page (SwiftDuet itself goes back to 12.0); the driver itself still runs on macOS 11.

It never asks for an administrator. `InstallSisterDrivers.pkg` installs the driver and puts the app in `/Applications`, and `UninstallSisterDrivers.pkg` removes both; the app only looks at the driver and talks to it. The settings go to the printer application over IPP, on `127.0.0.1:8631`, as its own web page there does, and it accepts them from any user of the Mac. It keeps them as the defaults of its vendor attributes and reads them at the start of every job, so the next page printed uses them:

- the dithering, Atkinson, Halftone (AM45), Floyd-Steinberg, Bayer or Sunflower, and the size of the chosen one: Halftone's cell, 3 to 7, Floyd-Steinberg's dot, 1 to 3, Bayer's matrix, 2 × 2 to 16 × 16, or Sunflower's seed spacing, 4 to 12. The driver's default, Sunflower, is the one it recommends, and the app marks it and its spacing of 6 with ⭑, as the encoder says;
- in which quality modes, Draft, Normal and Fine, the printer saves toner (PJL `ECONOMODE`);
- AirPrint: whether the printer is announced on the network, which is how iPhones, iPads and other Macs find it, and the name they show, Brother HL-2030 out of the box. This one is PAPPL's own `printer-dns-sd-name`, which the driver's PAPPL patch lets the app set, with none for off; it goes only when it changes.
- the ink levels: no darkness gets no ink, and the user chooses the ink level for mid darkness (the mid point) and for full darkness (the saturation point), in half percents; the driver keeps tenths of a percent. Moving the saturation point keeps the mid point in proportion: at 50 % of a 100 % saturation point, a saturation point of 80 % takes it to 40 %.

The Ink Levels section can put the curve back to a straight line (Reset) and print a calibration page, after a dialog confirms it: 41 squares of 1.5 cm, in six rows of seven, at ink levels every 2.5 % from 0 % to 100 %, in Normal quality, to read off which ink level gives which darkness. So it prints with no ink levels applied, the straight line, but with the dithering, its size and toner saving being edited, saved or not, since those change how an ink level looks; they go as the job's own settings, and the printer's defaults stay as they are. Each square's grey is the one the driver's laser curve turns into that ink level, from the encoder the app links. Errors show in a dialog with OK.

The first time it opens, the app asks whether it may check GitHub for new driver versions; its Settings section turns that on and off and checks at once with Check Now. When on, it reads the repository's latest release, anonymously, at most once every 24 hours when it opens, and compares its tag with the driver's `VERSION`; a newer one shows beside the driver's version on Status, with a button to its page. The answer, the time of the last check and the release found are the app's user settings (`Desktop.shared.userSettings`, in its user defaults), not the printer's.

The AirPrint section also looks for the printer on the network, by Bonjour, for `_ipp._tcp`, as AirPrint devices do, and says whether it finds it under the name the driver announces. macOS asks the first time whether the app may look on the local network; `Distribute.yaml` gives the reason and the one service it looks for.

The window is 900 × 640 and has no frame: the page draws all of it, title bar included, with a sidebar of sections (Status, Dithering, Toner Save, Ink Levels, AirPrint, and the app's own Settings). It follows the Escritório SOHO design system, whose component styles and tokens are copied into `FrontendSource/src/soho/`; Permanent Marker is bundled from `@fontsource/permanent-marker` rather than loaded from Google Fonts, so the app needs no network. The Dithering section shows what each algorithm makes of `test_fixtures/test_target.png`, drawn live by the app with the driver's own encoder, which it links statically (`../src/Package.swift`, through the C interface `src/encoder/include/sister_encoder.h`): 800 × 560 dots, without the transfer curve, shown at 400 × 280, so a 2x screen draws one printed dot per pixel, at 600 dpi. Each style with a size has it on a ruler under the picture (Halftone's cell, Floyd-Steinberg's dot, Bayer's matrix), and moving it redraws the picture. The styles, their names, their sizes and how each size reads all come from the encoder, so a new algorithm there shows up here unchanged. The toolbar and the sidebar move the window (`data-be-drag`). The title bar's lights close the window and minimise it to the Dock (`Window.minimize()`, from SwiftDuet 0.4.0); the third is only drawn, since a window of fixed size has nothing to zoom to.

## Layout

It follows SwiftDuet's [model project organisation](https://github.com/SwiftDuet/CreateAppAssistant/blob/main/Documentation/ModelProjectOrganization.md), with a cassette linked statically into the executable.

```text
Package.swift
Distribute.yaml                 sd-cli bundle's profile, Mac
Artwork/Icon/Icon.png           the icon, from docs/sister.png
FrontendSource/                 the page: React and TypeScript, built by Vite
FrontendSource/src/bridge/      the TypeScript of the window, generated by sd-cli generate
FrontendSource/src/soho/        the Escritório SOHO design system's CSS and tokens
Scripts/                        see Scripts/README.md
Sources/Frontend/               the compiled page, packed into the cassette (not committed)
Sources/FrontendCassette/       the cassette and the C file that embeds it (not committed)
Sources/SDBundlerMailbox/       the app's identity, written by sd-cli bundle, or a stand-in by BuildFrontend.py (not
                                committed)
Sources/SisterHL2030/           the Swift app
Sources/SisterHL2030/Model/     the IPP client, the settings, the supplies, the driver's state, the calibration page, the
                                dithering samples
Sources/SisterHL2030/Resources/ the test target at 800 × 560, which BuildFrontend.py writes (not committed)
Sources/SisterHL2030/Windows/   the window
Tests/SisterHL2030Tests/        the IPP encoding, the calibration page, the samples, and the app's client against the
                                repository's daemon
```

## Building

It needs SwiftDuet's tool, `sd-cli`, on the `PATH`, and Node.js with `npm`.

```bash
Scripts/Run.py             # the page, then the app's debug build
Scripts/Distribute.py Mac  # Distributables/Sister HL2030.app
swift test                 # the daemon tests need build/sister-printer-app (SISTER_WITH_PAPPL)
```

The repository's `Scripts/build_distribution_packages.sh` builds the app too, with the driver's version, and puts it in `InstallSisterDrivers.pkg`.
