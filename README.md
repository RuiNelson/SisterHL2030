# SisterHL2030

<div align="center">
  <img src="docs/anime_fixing.webp" alt="Anime girl fixing a printer">
</div>

A modern, native driver for the Brother HL-2030 laser printer on Apple
Silicon and Intel Macs.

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
gone.

While rebuilding the driver, it also picked up a feature Brother's own
driver never had: **AirPrint**. With the printer connected to your Mac over
USB, every device on your network (other Macs, iPhones, iPads) can print
to it wirelessly, no drivers required on their end. This Mac has to stay
awake. The Sister HL2030 app can turn it off, change the name those
devices show, and check whether they can find the printer.

On an Intel Mac Brother's driver still runs natively today; SisterHL2030 is
still worth installing there for AirPrint and the supply levels panel, and
it means nothing changes if you later move to Apple Silicon.

## Is this for you?

If you have a Brother HL-2030 series printer connected by USB to a Mac,
yes: running macOS 11 or later. One installer covers both Apple Silicon and
Intel computers.

## Five print styles

SisterHL2030 can turn photos and shaded areas into the dots this laser
actually prints in five ways. All come with every install, and you can
switch between them whenever you like, with no reinstall. Everything else —
quality modes, AirPrint, supply levels — is identical either way.

* **Sunflower** ⭑ — the default, and the recommended one: of the five, it
  has printed best on paper. This driver's own: dots grouped like
  Halftone's, but set out the way a sunflower sets out its seeds, each a
  golden-angle turn from the last, so instead of a straight grid they fall
  in spirals that sweep round the middle of the page. Neighbouring dots
  each take a slightly different share of a grey, so it keeps nearly every
  shade where a grid of the same coarseness has a few dozen. Its seed
  spacing, 4 to 12 pixels, sets how coarse the dots are: 6 ⭑, out of the
  box and recommended, is about 100 lines per inch, as fine as Halftone's;
  the wider the spacing, the more the spirals show.
* **Atkinson** — dots scattered individually (Atkinson
  dithering, the technique classic Mac graphics software used), giving a
  soft, sketchy texture like pencil shading. Smoother gradients on photos;
  softer edges on line art and text.
* **Halftone** — dots are grouped into a crisp, evenly-spaced grid,
  the way a photo looks in a printed newspaper. Better for
  documents, line art, small text, and color graphics: the pattern is
  clearer on this printer, at the cost of a coarser look on photos. Its
  cell size sets how coarse the grid is, from 3 (a fine 141 lines per inch,
  fewer greys) to 7 (a coarse 61, more greys); out of the box it is 4, about
  106 lines per inch.
* **Floyd-Steinberg** — dots scattered individually like Atkinson's, but
  keeping every shade, the palest and darkest included, where Atkinson
  lets them go to paper or to black. Its dot size, 1 to 3 pixels, sets how
  big each dot is: 1, out of the box, is the classic look at 600 dpi;
  bigger dots hold up better in light areas, at a coarser 300 or 200 dpi.
* **Bayer** — dots spread in a regular cross-hatch pattern, the look of
  early computer graphics. Its matrix size, 2 × 2 to 16 × 16, sets how many
  greys it has, from 5 to 257; out of the box it is 8 × 8, with 65.

To switch, open **Sister HL2030** from Applications on the Mac the printer is
plugged into; the installer puts it there on macOS 12.3 or later, and it needs
no administrator password. On any version, the driver's own page at
<http://localhost:8631/> does the same: choose the printer, then **Printing
Defaults**, and change **Print style**. The next page you print uses it.

All five have the other settings too:

* **Toner save in Draft, Normal and Fine**: whether each quality mode uses
  the printer's own toner saving. Out of the box, Draft and Normal do and
  Fine does not.
* **Ink levels**: how much toner 50 % darkness (the mid point) and full
  darkness (the saturation point) ask for; no darkness always gets none.
  Out of the box they are 50 % and 100 %, which prints exactly as the
  driver is calibrated. The app moves them in half percents and prints a
  calibration page of squares from 0 % to 100 % ink to choose them by.

Not sure which? Keep Sunflower, the one marked ⭑ in the app and on the
driver's page. Atkinson is the one this driver shipped with until now;
reach for Halftone if what you print is mostly documents, line art, text,
or color graphics rather than photos. Floyd-Steinberg and Bayer are new
and have not been tuned on paper; the app's calibration page is how to set
the ink levels for any style. If you had installed the Newspaper style
package from an earlier release, updating keeps it, as Halftone; printers
from the Pencil style package move to Sunflower, so choose Atkinson to keep
the old look.

| Halftone | Atkinson |
| :---: | :---: |
| ![Halftone](docs/am_ht.png) | ![Atkinson](docs/fm_ht.png) |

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

The printer will now show up in System Settings → Printers & Scanners on
this Mac, and you can print to it right away from here.

All installers are signed with a Developer ID certificate, so macOS will let
you open them normally (you may still see a first-run Gatekeeper prompt,
which is expected for software from outside the App Store).

<div align="center">
  <img src="docs/anime_printing.webp" alt="Anime girl printing a document">
</div>

### Printing from other devices (AirPrint)

Once the driver is installed, the printer is plugged in, and this Mac is
awake, other Macs, iPhones, and iPads on the same network see it as
**Brother HL-2030** and can print to it with no extra software.

### Uninstalling

Double-click **`UninstallSisterDrivers.pkg`** from the same release. It
removes the driver, its background service, the printer queue, and the
Sister HL2030 app.

## What you get

* **Native on Apple Silicon and Intel**: one universal build, no Rosetta 2,
  no emulation.
* **AirPrint**: print from any Mac, iPhone, or iPad on the network, once
  the printer is connected to one Mac over USB and that Mac is awake. The
  app turns it on and off, names the printer as they show it, and checks
  that they can find it.
* **Correct scaling**: pages print at 100% by default.
* **Good-looking output**: a choice of five dithering styles for photos
  and shading, Sunflower ⭑ (recommended), Atkinson, Halftone,
  Floyd-Steinberg or Bayer (see above),
  modelled on how this printer develops dots at each resolution, and
  switchable at any time.
* **Toner and drum levels**: shown right in System Settings' Supply Levels
  panel, same as a modern printer.
* **Three quality modes**: Draft (300 dpi), Normal (600 dpi), and Fine
  (1200×600 dpi).
* **Implicit tonner saving mode**: Draft and Normal quality modes
  automatically active the tonner saving mode.

## How it works, briefly

The HL-2030 is a "host-based" printer: it has no PostScript, PCL, or
AirPrint smarts of its own, so whatever computer it's plugged into has to
do all the work: turning the page into dots, choosing which dots become
toner, and speaking Brother's own compressed language over USB. That's what
this driver does. It runs as a small background service (a "printer
application") that takes over the job the manual work would otherwise
require, then advertises AirPrint on the network.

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

`Scripts/` has the shell-based install/uninstall path used during
development (as opposed to the `.pkg` installers used for releases):

```sh
"Scripts/Uninstall Official Brother Drivers.sh"   # if needed, run first
"Scripts/Install Sister HL2030.sh"
```

Both ask for an administrator password and refuse to run if the official
Brother package is still present; the install script also asks which
print style to make the default (see [Five print styles](#five-print-styles)
above). `Scripts/Uninstall Sister HL2030.sh` reverses it.
`Scripts/build_distribution_packages.sh` builds the three signed `.pkg`
files that ship in each release: `InstallSisterDrivers` plus the two
uninstallers. Their binaries are universal (arm64 + x86_64).

The style is the printer application's `print-style` attribute (`pencil`,
which is Atkinson; `newspaper`, which is Halftone, with its cell in
`halftone-cell`; `floyd-steinberg`, with its dot in `floyd-steinberg-dot`;
`bayer`, with its matrix in `bayer-matrix`; or `sunflower`, the default,
with its seed spacing in `sunflower-seed`), read at the start of every
job: the job's own value if it
sent one, otherwise the printer's stored default. From a Terminal:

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
dependencies, PAPPL and the driver itself. It checks that minimum before joining
the two builds with `lipo`;
`SISTER_ARCHS="arm64"` or `"x86_64"` limits it to one.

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
