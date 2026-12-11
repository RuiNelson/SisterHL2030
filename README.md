# SisterHL2030

<div align="center">
  <img src="docs/anime_fixing.webp" alt="Anime girl fixing a printer">
</div>

A modern, native driver for the Brother HL-2030 laser printer on Apple
Silicon and Intel Macs, with an app to set it up, AirPrint for every device
on your network, and five ways to print photos and shading.

## Why this exists

The Brother HL-2030 is a great little printer, but Brother stopped updating
its Mac driver years ago. The old driver only runs today because of
**Rosetta 2**, the compatibility layer that lets Intel-only apps run on
Apple Silicon Macs, and Apple has announced that a future version of macOS
will remove Rosetta 2 entirely. When that happens, the official Brother
driver will simply stop working, and an otherwise perfectly good printer
would become e-waste.

SisterHL2030 is a from-scratch driver, built natively for both Apple
Silicon and Intel, so your HL-2030 keeps working long after Rosetta 2 is
gone. Along the way it picked up things Brother's driver never had:
AirPrint, a choice of print styles, lighter or darker printing, and an app
to manage all of it.

On an Intel Mac Brother's driver still runs natively today; SisterHL2030 is
still worth installing there for everything above, and it means nothing
changes if you later move to Apple Silicon.

## Is this for you?

If you have a Brother HL-2030 series printer connected by USB to a Mac
running macOS 11 or later, yes. One installer covers both Apple Silicon and
Intel computers.

## What you get

* **Works on every current Mac**, Apple Silicon or Intel, without Rosetta 2.
* **An app** to check on the printer and change how it prints.
* **AirPrint**: iPhones, iPads and other Macs at home can print to it too.
* **Five print styles** for photos and shaded areas.
* **Toner and drum levels**, in the app and in System Settings.
* **Three quality settings** in the print dialog: Draft, Normal and Fine.
  Draft and Normal save toner.
* **Pages print at their real size**, not shrunk to fit.

## The Sister HL2030 app

Open **Sister HL2030** from your Applications folder to see how the printer
is doing and to choose how it prints. Whatever you change there is used
from the next page you print. The installer adds the app on macOS 12.3 or
later.

<table>
  <tr>
    <td width="50%" align="center" valign="top">
      <img src="docs/screenshots/screenshot-status.webp" alt="Status section" width="100%"><br>
      <b>Status</b><br>
      Toner, drum and connection.
    </td>
    <td width="50%" align="center" valign="top">
      <img src="docs/screenshots/screenshot-dithering.webp" alt="Dithering section" width="100%"><br>
      <b>Dithering</b><br>
      The print style, with a preview.
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <img src="docs/screenshots/screenshot-inklevels.webp" alt="Ink Levels section" width="100%"><br>
      <b>Ink Levels</b><br>
      Lighter or darker prints.
    </td>
    <td width="50%" align="center" valign="top">
      <img src="docs/screenshots/screenshot-airprint.webp" alt="AirPrint section" width="100%"><br>
      <b>AirPrint</b><br>
      Printing from other devices.
    </td>
  </tr>
</table>

**Toner Save** chooses which quality settings save toner. If your prints
come out too dark or too light, go to **Ink Levels**, press **Print
Calibration Page**, and use the squares on it to choose the right levels.
**Reset** puts them back as they were.

On an older Mac without the app, open <http://localhost:8631/> in a web
browser, choose the printer and then **Printing Defaults**: the same
settings are there.

## Five print styles

A laser printer can only print black, so grey areas and photos are made of
tiny dots. The print style decides how those dots are arranged. The samples
below are the previews the app shows, enlarged: on paper each is about
3.4 × 2.4 cm.

| Style | Sample | |
| :--- | :---: | :--- |
| **Sunflower**  | <img src="docs/styles/sunflower.webp" alt="Sunflower sample" width="400"> | The default, and the one that looks best on paper. Round dots set out in spirals, like the seeds of a sunflower. |
| **Atkinson** | <img src="docs/styles/atkinson.webp" alt="Atkinson sample" width="400"> | Scattered dots with a soft, sketchy look, like pencil shading, as on the classic Macs. |
| **Halftone** | <img src="docs/styles/halftone.webp" alt="Halftone sample" width="400"> | Dots on a neat grid, like a photo in a newspaper. Good for documents, drawings and small text. |
| **Floyd-Steinberg** | <img src="docs/styles/floyd-steinberg.webp" alt="Floyd-Steinberg sample" width="400"> | Scattered dots like Atkinson's, but keeping the very palest and darkest greys. |
| **Bayer** | <img src="docs/styles/bayer.webp" alt="Bayer sample" width="400"> | A regular cross-hatch pattern, the look of early computer graphics. |

Every style except Atkinson can be made finer or coarser in the app.

Not sure which? Keep Sunflower. If you mostly print documents, drawings or
text, try Halftone.

Updating from an earlier release keeps the style you had: the Pencil
version becomes Atkinson and the Newspaper version becomes Halftone, which
are the same styles under new names. Try Sunflower in the app whenever you
like.

## Installing

1. Go to the [Releases page](https://github.com/RuiNelson/SisterHL2030/releases)
   and download the latest set of installer packages.
2. Plug the printer into your Mac with a USB cable and turn it on. The
   installer needs it connected so it can find the printer.
3. If you still have Brother's official driver installed, double-click
   **`UninstallBrotherDrivers.pkg`** first and follow the prompts. The two
   drivers can't be installed side by side.
4. Double-click **`InstallSisterDrivers.pkg`** and follow the prompts. macOS
   will ask for your administrator password, which is normal for anything
   that installs system software.

The printer now shows up in System Settings → Printers & Scanners, and you
can print to it right away. The first time you open an installer, macOS may
ask whether you are sure you want to open it, as it does for anything
downloaded from outside the App Store.

<div align="center">
  <img src="docs/anime_printing.webp" alt="Anime girl printing a document">
</div>

### Printing from other devices (AirPrint)

Other Macs, iPhones and iPads on the same Wi-Fi see the printer as
**Brother HL-2030** and can print to it, with nothing to install on them.
The Mac it is plugged into has to be on and awake. In the app's AirPrint
section you can turn this off or change the name they see. The first time
you open that section, macOS asks whether the app may find devices on your
local network: allow it, so the app can check that the printer is visible.

### Uninstalling

Double-click **`UninstallSisterDrivers.pkg`** from the same release. It
removes everything SisterHL2030 installed, the app included.

## How it works, briefly

The HL-2030 is a "host-based" printer: it has no PostScript, PCL or
AirPrint smarts of its own, so whatever computer it's plugged into has to
do all the work: turning the page into dots, choosing which dots become
toner, and speaking Brother's own compressed language over USB. That's what
this driver does. It runs as a small background service (a "printer
application") that does that work and advertises AirPrint on the network.

The wire format was recovered by studying Brother's own Linux drivers and
double-checking the result against the real, official macOS driver on
actual hardware; see [`docs/protocol.md`](docs/protocol.md) if you're
curious about the details. None of Brother's proprietary code is compiled
into this driver; it's a clean-room reimplementation.

## For developers

Building from source requires CMake 3.20+ and a C++17 compiler (Apple
Clang is enough):

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build
ctest --test-dir build --output-on-failure
```

That builds the encoder library, the tests, and the CLI tools. The printer
application itself is built with an extra flag, since it downloads and
builds [PAPPL](https://github.com/michaelrsweet/pappl) 1.4.x (pinned by
checksum) the first time:

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DSISTER_WITH_PAPPL=ON
cmake --build build --target sister-printer-app
```

The app lives in `App/`; see [`App/README.md`](App/README.md). It links the
driver's encoder, so a new dithering style shows up in it, sample and all,
with no app change.

`Scripts/` has the shell-based install/uninstall path used during
development (as opposed to the `.pkg` installers used for releases):

```sh
"Scripts/Uninstall Official Brother Drivers.sh"   # if needed, run first
"Scripts/Install Sister HL2030.sh"
```

Both ask for an administrator password and refuse to run if the official
Brother package is still present; the install script also asks which
print style to make the default. `Scripts/Uninstall Sister HL2030.sh`
reverses it. `Scripts/build_distribution_packages.sh` builds the three
signed `.pkg` files that ship in each release: `InstallSisterDrivers` plus
the two uninstallers. Their binaries are universal (arm64 + x86_64).

The style is the printer application's `print-style` attribute (`pencil`,
which is Atkinson; `newspaper`, which is Halftone, with its cell in
`halftone-cell`; `floyd-steinberg`, with its dot in `floyd-steinberg-dot`;
`bayer`, with its matrix in `bayer-matrix`; or `sunflower`, the default,
with its seed spacing in `sunflower-seed`), read at the start of every job:
the job's own value if it sent one, otherwise the printer's stored default.
From a Terminal:

```sh
/Library/Printers/SisterHL2030/sister-printer-app modify \
    -u ipp://localhost:8631/ipp/print/Brother_HL_2030 \
    -o print-style-default=newspaper
```

Builds target the architecture of the Mac you run them on. To build the
other one, pass `-DCMAKE_OSX_ARCHITECTURES=x86_64` (or `arm64`) to CMake;
the printer application takes one architecture per build directory, since
the static OpenSSL, libpng and libusb it links are single-architecture. For
Intel from an Apple Silicon Mac, `Scripts/build_x86_64_deps.sh` builds static
x86_64 copies of those three libraries from source (Homebrew is arm64-only
on current macOS); configure with `PKG_CONFIG_PATH` pointing at its output.
The packaging script builds pinned static dependencies for both architectures
with `Scripts/build_static_deps.sh`, using macOS 11 as the minimum for the
dependencies, PAPPL and the driver itself, and checks that minimum before
joining the two builds with `lipo`; `SISTER_ARCHS="arm64"` or `"x86_64"`
limits it to one.

For a source build that must also run on macOS 11, build the dependencies first
and configure with `PKG_CONFIG_PATH` pointing at their `lib/pkgconfig` directory;
current Homebrew archives can require a newer macOS even when the driver is
compiled for 11. `SISTER_MACOS_MIN` changes the minimum for distribution builds.
CTest uses the printer application from the selected build directory, including
its architecture.

To turn a bitmap into a HL-2030 job stream directly, without printing:

```sh
python3 Scripts/make_test_pbm.py > page.pbm
./build/sister-rawtobr < page.pbm > job.bin
```

And to decode a job stream back into a bitmap, to check what would land on
paper without spending any:

```sh
python3 Scripts/decode_job.py job.bin out.pbm
```

See [`CLAUDE.md`](CLAUDE.md) for the full architecture writeup, and
[`docs/protocol.md`](docs/protocol.md) /
[`docs/reverse-engineering.md`](docs/reverse-engineering.md) for how the
wire format was recovered.

## Hardware

| | |
| --- | --- |
| Model | Brother HL-2030 series |
| USB | Vendor `0x04f9`, product `0x0027` |
| Connection | USB only |
| Paper | A4, Letter, Legal, Executive, Folio, A5, A6, B5, B6; Com-10 and DL from the manual slot |
| Resolutions | 300, 600, and 1200×600 (Fine) dpi |
| Duplex | Not supported |

## License

GNU GPL v2 or later. See [LICENSE](LICENSE).

Brother's original Linux packages were used locally, during development
only, as a protocol reference; they are not included in this repository and
none of their proprietary code is compiled into this driver. This project's
license matches the GPL-2 CUPS wrapper sources Brother already shipped, and
stays compatible with [brlaser](https://github.com/pdewacht/brlaser), an
independent open-source driver for related Brother models.
