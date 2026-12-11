# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A clean-room, native (Apple Silicon and Intel) driver for the Brother HL-2030, a host-based
laser with no PostScript/PCL-PDL/AirPrint of its own. The host rasterizes and
sends Brother's "mode 1030" compressed stream over USB. GPL-2.0-or-later; every
source file carries the SPDX header and `namespace sisterhl2030`.

`docs/protocol.md` is the normative spec for the wire format (job envelope, PJL
page header, band/line packing). Treat it as the source of truth: change the
encoder and the doc together, and never guess at byte layouts — the format was
recovered from Brother's own Linux i386 driver blobs and confirmed against the
official macOS `rastertobrother2030` on real hardware. Those blobs are
Brother's proprietary material: they are kept on the maintainer's machine
only, gitignored, and never linked into this driver or committed to this
repository.

## Build and test

```bash
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release && cmake --build build -j && ctest --test-dir build --output-on-failure
```

Two test binaries, no framework — they count failures and return non-zero:

```bash
./build/test_encoder   # ctest name: encoder
./build/test_status    # ctest name: status
```

Run one by name with `ctest --test-dir build -R status --output-on-failure`.

`sister-status` and its `-framework IOKit` link are guarded by `if(APPLE)`; the
encoder library, `sister-rawtobr`, and both tests build anywhere.

**Architectures: arm64 and x86_64, one per build tree.** `CMAKE_OSX_ARCHITECTURES`
defaults to the architecture cmake runs as, so a plain build is native.
`-DCMAKE_OSX_ARCHITECTURES=x86_64` cross-compiles the encoder, tools and tests
from an Apple Silicon Mac with no other setup (it builds, but you cannot run
the result without Rosetta). The PAPPL build is the constraint:
`SISTER_WITH_PAPPL` refuses a multi-arch value, because the OpenSSL, libpng and
libusb archives it links statically are single-arch Homebrew files
(`/opt/homebrew` = arm64, `/usr/local` = x86_64) and `CMakeLists.txt` checks
each with `lipo -archs` before linking. `patch_pappl_idle.cmake` keeps only
the matching `-arch` in PAPPL's `OPTIM`, and the arch is part of the
`PAPPL_STAMP_VALUE`. A real x86_64 printer application on Apple Silicon
therefore needs static x86_64 copies of those libraries. Homebrew is
arm64-only on current macOS (its installer refuses Intel), so
`Scripts/build_x86_64_deps.sh` cross-builds pinned OpenSSL, libpng and
libusb from source into `distrib/deps-x86_64` with Apple clang, and the
PAPPL configure runs natively with `PKG_CONFIG_PATH` at that prefix. It
denies `pipe2` to libusb: the SDK declares it for macOS 27+, and libusb
would call it unguarded on older systems where it is a null symbol. Rosetta
is only needed to *run* the x86_64 result (ctest, including
`pappl_features`, passes under it).
`Scripts/build_static_deps.sh` builds the same pinned dependencies for either
architecture with a macOS 11 deployment target. Distribution builds use these
for both slices, since current Homebrew archives may require a newer system.
`Scripts/build_x86_64_deps.sh` remains a compatibility wrapper. The minimum is
also propagated to PAPPL and checked on each binary before packaging.
`Scripts/build_distribution_packages.sh` drives all of this, one tree per
arch in `distrib/build-<arch>`, then `lipo -create`s the two, so the shipped
`.pkg` files carry universal binaries; `assert_system_only` runs on each thin
binary, since `otool -L` on a fat file prints per-slice header lines it would
mistake for stray libraries. `SISTER_ARCHS` narrows the set.

**Nothing in an install may load a library from outside the OS.** PAPPL
needs OpenSSL, libpng and libusb, and its pkg-config line points at whatever
package manager built them; linked as dylibs those become absolute
`LC_LOAD_DYLIB` paths into the *build machine's* Homebrew tree, with no rpath
and no fallback, so the daemon cannot launch on a Mac that does not have the
same formulae — which is every user's Mac. `CMakeLists.txt` therefore links
the four **static archives** by absolute path and lets `-dead_strip` discard
the rest (it costs ~500 KB of binary), and `assert_system_only` in
`Scripts/build_distribution_packages.sh` refuses to package anything whose
`otool -L` names a path outside `/usr/lib` or `/System/Library`. The system
OpenSSL is not an option: macOS keeps LibreSSL inside the dyld shared cache
only, with no file on disk, no SDK stub and no headers, so `ld` answers
`library 'ssl' not found`. Nor can PAPPL drop it — its configure takes
`--with-tls=gnutls|libressl|openssl` with no "none", even though the app
passes `PAPPL_SOPTIONS_NO_TLS` and never serves https.

The driver's settings are ten PAPPL **vendor attributes**, resolved **per
job** by `job_settings()` in `sister_app.cpp`:

| Attribute | Values | Default | What it does |
|---|---|---|---|
| `print-style` | `pencil`, `newspaper`, `floyd-steinberg`, `bayer`, `sunflower` | `sunflower` | the screen, from `kScreens` in `src/encoder/halftone.h`: Atkinson, `AM45` (titled Halftone, the clustered-dot 45° ordered dither), Floyd-Steinberg, Bayer, Sunflower (round clustered dots on a Vogel spiral, this driver's own) |
| `halftone-cell` | 3, 4, 5, 6, 7 | 4 | Halftone's size: its dot radius in device pixels |
| `floyd-steinberg-dot` | 1, 2, 3 | 1 | Floyd-Steinberg's size: the side of its dots in device pixels |
| `bayer-matrix` | 2, 4, 8, 16 | 8 | Bayer's size: the side of its threshold matrix |
| `sunflower-seed` | 4, 5, 6, 8, 10, 12 | 6 | Sunflower's size: the distance between neighbouring seeds in device pixels |
| `toner-save-draft` | boolean | true | PJL `ECONOMODE` in Draft |
| `toner-save-normal` | boolean | true | … in Normal |
| `toner-save-fine` | boolean | false | … in Fine |
| `ink-mid-point` | 1–999 | 500 | ink level for 50 % darkness, in tenths of a percent |
| `ink-saturation-point` | 1–1000 | 1000 | ink level for 100 % darkness, in tenths of a percent |

Each comes from the job's own attribute if it sent one, else the printer's
`xxx-default`, else the built-in default — PAPPL copies only job-supplied
vendor attributes into `options->vendor`, so the second lookup is not
optional. PAPPL keeps the defaults in its state file, shows them on the web
UI's Printing Defaults page, and accepts them from `modify` and from the
app's Set-Printer-Attributes; nothing needs a restart.

**The built-in style is Sunflower** (`kDefaultScreen`), because it printed
best on paper; Pencil was the default until then. The default style is
also the recommended one: the web UI's labels (`web_strings()`) and the
app, through `sister_style.recommended`, mark it and its calibrated size
with ⭑, and PAPPL lists an integer's choices as bare numbers, so on the web
UI the size's star is in its setting's label. Changing `kDefaultScreen`
moves fewer printers than it looks: PAPPL writes every vendor default to
its state file on each save, so a printer that exists keeps the style it
has, chosen or not. Only new printers follow it: a 1.1.x install, from
before `print-style`, is kept by the installers on the style it printed
with, Pencil on Atkinson and Newspaper on Halftone (below).
`rastertosisterhl2030` takes the same names and defaults as CUPS options, so
the reference path still makes the same bits. `sister-preview` renders
every screen side by side, each at its calibrated size or at `--size`.
`SISTER_HALFTONE_SCREEN` is gone; an old
build tree that still has it in its cache gets one warning and the entry is
dropped.

**More dithering algorithms are coming, so nothing outside the encoder lists
the styles or their settings.** `sisterhl2030::kScreens` is the list: each
`ScreenCalibration` carries its `Algorithm`, its `print-style` keyword, its
`title` and its size setting, and from it follow `print-style-supported`,
each size setting's vendor attribute with its `-supported` list and
`-default`, the web UI's labels (`web_strings()`), `sister-preview
--list-styles`, the app's titles, rulers and samples (the app links the
encoder, see "The app") and the app's choices, which come from the
driver's `print-style-supported` at run time. Every caller dithers through
`dither(screen, …)`, so adding a screen is a calibration, its dither, a case
in `dither_algorithm()` (and in `boundary_density()` if its dots are not
single pixels), at most one `SizeSetting`, and one entry in `kScreens`;
keep the keywords and attribute names that exist, since printers store
them as their default, and change only titles (AM45's `newspaper` is
titled Halftone). PAPPL allows 32 vendor attributes, and the six fixed ones
plus one per size setting must stay under that.

**A screen's size is the one setting its calibration does not fix.** A
`SizeSetting` names its attribute (`halftone-cell`, …), what the app and
the web UI call it, the sizes a person can choose, the calibrated one, and
how to describe a size at 600 dpi ("4 (106 lpi)", "8 × 8 (65 levels)",
"2 (300 dpi)"). Every size is in device pixels. `with_size()` puts the
job's size on its screen, the nearest of its sizes (the smaller of two as
near), so the web UI and `modify` can store any integer and a job never
fails over one; only the chosen screen's size is read. Only the calibrated
sizes were ever judged, and only AM45's 4 on paper; the others print with
the same calibration, and a smaller cell, with more boundary per dot,
prints darker. That is deliberate: the app's ink calibration page prints
with the chosen screen at the chosen size, and the ink levels are how a
person corrects it.

The ink curve (`InkCurve` in `halftone.h`) is the **user's preference, not
a calibration**: x → saturation · x^g through 50 % → mid point, composed
*before* the dot transfer table, so the darkness model and the screen's ink
limit still apply on top. Its two points are in tenths of a percent
(`kInkScale` = 1000), since the app's sliders move in half percents; the
attributes got new names with that unit, `ink-mid-point` and
`ink-saturation-point`, so that no stored value of the percent-based
`ink-midpoint`/`ink-maximum` they replaced (never released) can be read as
tenths. Its defaults are the exact identity (`ink_curve_lut` short-circuits
them), which is what keeps an untouched printer byte-identical to the
calibration. PAPPL can't tie the mid point's range to the saturation
point, so a mid point at or above it can be stored; `drawable_ink_curve()`
turns it into a straight line to the saturation point, in the daemon and
the filter alike. Never use it to fix a darkness problem: that is
the suppression length, measured on paper. The toner-save flags only choose
what PJL says — see "ECONOMODE is not an input to the darkness model".

Through 1.1.x each style was its own build and its own `.pkg`. No released
binary names `print-style`, and each names only the screen it was built
with, so the installers (the pkg `preinstall` and `_privileged-install.sh`)
take a binary without `print-style` as one of those: `grep -a` finding
`AM45` and not `Atkinson` makes it Newspaper, and anything else Pencil,
the only screen before AM45. They store `newspaper` or `pencil` as the
default once the printer exists. A current binary names `print-style`, and
keeps its style in PAPPL's state.

The driver version is `project(sisterhl2030 VERSION …)` in `CMakeLists.txt`
plus the git sha (`2.0.0+abc1234def56`). The `sister_version` target checks HEAD
and clean/dirty state on each build, writing the header only if it changed.
Bump the CMake version when shipping
a user-visible driver change. `sister-printer-app --version` prints the full
string; PAPPL advertises the semver half as `printer-firmware-string-version`.
`Scripts/Check Sister HL2030.sh` compares the build, the install, and the
running daemon.

## Releases

Versioning is semver (`MAJOR.MINOR.PATCH`). 1.0.0 ended the beta, so a
change that breaks how an existing install is driven now costs a major bump
rather than a minor one. To cut a release: bump `project(sisterhl2030 VERSION …)` in
`CMakeLists.txt`, update this file if the example version string above is
now stale, and commit; then, from that clean tree, rebuild the three
packages with `Scripts/build_distribution_packages.sh` (it compiles
`sister-printer-app` once per architecture and joins them with `lipo`, and
builds the app; see "The app"), and tag the commit `vMAJOR.MINOR.PATCH`
(e.g. `v0.9.2`) with `git tag`. Build after the commit, never before: the
binaries carry the sha and the dirty flag of the tree they were built from,
so packages built before it ship as the previous commit's `-dirty`. The tag is what `gh release create` attaches the three `.pkg`
files from `distrib/` to.
Release notes are user-facing only — what changed for someone printing to
the HL-2030, in short bullet-point prose — never internal detail like
tests, CI, or documentation changes. Do not hard-wrap the notes: each
bullet is a single line and GitHub wraps it.

## Runtime architecture

The driver is a PAPPL printer application. It owns the USB device end to end:

```
app / CUPS queue "Brother_HL_2030_series" (ipp://localhost:8631/ipp/print)
    → sister-printer-app  (LaunchDaemon com.ruinelson.sisterhl2030.printer, port 8631)
        rasterize → sRGB → luma → the print-style's screen → mode 1030 → USB
    → PJL status on the same device for toner and drum
```

Everything lives in `/Library/Printers/SisterHL2030/`: `sister-printer-app`,
`sister-status`, `icon.png` and `spool/`. PAPPL keeps its printer list in
`/private/var/lib/sister-printer-app.state` when running as root. Logs go to
`/Library/Logs/SisterHL2030.log`. The app serves its own web UI on port 8631
and advertises `_ipp._tcp` with the `_print,_universal` subtypes, which is what
makes AirPrint work. A new printer's Bonjour name is set to "Brother HL-2030"
from `status_cb`, since an IPP printer name cannot contain spaces; after that
the name is the user's (see "The AirPrint name" below).

### The AirPrint name

**It is PAPPL's own `printer-dns-sd-name`, not a vendor attribute,** and an
empty one turns AirPrint off: PAPPL announces a printer under its name and
announces nothing without one, which is what PAPPL's own web UI already does
with an empty name on the printer's configuration page. Upstream accepts it
only on Create-Printer, so `patch_pappl_idle.cmake` makes it settable with
Set-Printer-Attributes (at most 63 bytes, a DNS-SD instance name; an
unchanged name is not announced again) and with `modify -o
printer-dns-sd-name=…`, and saves no name as a bare `DNSSDName` line, which
the loader reads as none. Without that last part a printer with AirPrint off
comes back on at every restart, announced under its IPP name, since a printer
loaded without the line keeps the one it was created with.

`status_cb` names a printer only while it is still announced under its IPP
name, which is to say never named. It used to assert "Brother HL-2030" about
once a second, which undid every name the user chose, every "off", and
PAPPL's own `"<name> (…)"` renames after a collision within a second. A name
the user sets equal to the IPP name ("Brother_HL_2030") is therefore taken as
never named. The event callback cannot apply a setting either: PAPPL calls it
with the printer locked, and `papplPrinterSetDNSSDName` would wait on that
lock for ever.

The app reads and sends it as two settings, `airPrint` and `airPrintName`,
sends it only when it changes (re-announcing a name takes the printer off
the network for a moment), and checks it from the network with an
`NWBrowser` on `_ipp._tcp`, as AirPrint clients look. That browse needs Local
Network access, so `Distribute.yaml` gives the app
`NSLocalNetworkUsageDescription` and `NSBonjourServices`; macOS asks the user
the first time the AirPrint section shows. A debug build run outside its
bundle has neither key and may be refused. Renaming changes what other
devices show, not this Mac's CUPS queue, whose name needs an administrator.

The **ippeveprinter façade is retired**. `sister-ipp-command`,
`printer-attrs.conf`, the `device-uri` file, the `usb.lock` flock and the
`org.sisterhl2030.status` daemon are all gone — PAPPL provides natively what
each of them worked around. `rastertosisterhl2030` still builds as a classic
CUPS filter but is no longer installed; it is the reference path for comparing
encoder output.

All identifiers — the LaunchDaemon label, the pkg identifiers in
`Scripts/build_distribution_packages.sh` — use `com.ruinelson.sisterhl2030`
as their reverse-DNS base. The two exceptions are historical, not current:
`org.sisterhl2030.status` above is the label the retired façade daemon used,
and `org.sisterhl2030.printer` is the label every 1.1.x release used for the
printer daemon before this rename. Both stay hard-coded as cleanup targets
(in `_privileged-install.sh`, `_privileged-sister-uninstall.sh` and their
pkg equivalents) so installing over, or uninstalling, an older copy doesn't
leave one of them running under the old name — do not "fix" them to the new
base.

### Consumables

`status_cb()` opens the device, drains whatever the last transaction left in
the IN pipe, writes `pjl_supply_query()`, reads until
`pjl_response_complete()` or `kStatusReplyMs`, and hands the result to
`papplPrinterSetSupplies()`. Both the drain and the deadline matter — see
"the status poll owns the device" under Traps.
PAPPL derives `marker-levels`/`marker-names` from that itself, so the macOS
Supply Levels panel works with no extra plumbing, and it advertises
`printer-supply-info-uri` over plain http rather than the self-signed https
that made the façade's supplies page unreachable.

CUPS is the awkward half: it copies `marker-*` off the printer only while a
job runs through its backend, so the macOS Supply Levels panel stays empty
until something prints. A job named `.sister-status` (`kStatusJobName`) makes
the app report status and print nothing, which populates the queue without
paper. The installer submits one; to refresh by hand:

```bash
lp -d Brother_HL_2030_series -t .sister-status /etc/hosts
```

Toner is a three-state sensor (OK/low/empty → 100/15/0). Drum remaining is
`DRUMLIFE` against 12 000 rated pages. `Scripts/_fake_printer.py` answers PJL
the way the real device does, so this path can be exercised with no hardware:

```bash
python3 Scripts/_fake_printer.py 9199 --toner=low &
./build/sister-printer-app add -u ipp://localhost:8632/ -d p \
    -m sister-hl2030 -v socket://127.0.0.1:9199
```

### Traps that cost real time here

- **The status poll owns the device, so its budget is the next job's wait.**
  `papplDeviceRead` is a blocking bulk transfer, not a poll: upstream PAPPL
  gives it ten seconds, so a loop counting reads is really counting read
  timeouts. `status_cb`'s old `for (i < 25)` held the device for 252 s against
  a printer that did not answer, and the print dialog asks for printer
  attributes immediately *before* it submits — so the poll reliably lands
  between two jobs and the second one sat in `start_job`'s "Waiting for device
  to become available" loop for the whole four minutes. With
  `max-active-jobs = 1` anything behind it was refused outright as
  `server-error-busy`. Bound this on the wall clock (`kStatusReplyMs`), never
  on an iteration count, and keep the total small — the device is unavailable
  for exactly as long as `status_cb` runs. `patch_pappl_idle.cmake` brings the
  USB *and* socket read timeouts down to 500 ms so a drain is affordable;
  the socket one is patched too so `_fake_printer.py` reproduces the timing
  the hardware has.
- **Nothing but `status_cb` ever reads the printer, so it must leave the pipe
  clean.** The print path only writes, and PAPPL clears no pipe on open, so an
  unread reply block survives across open/close and the next poll reads it as
  a fresh answer. `pjl_supply_query()` ends with `ECHO` — that trailing command
  exists to shake the lagged `DRUMLIFE` reply loose (see `collect_in` in
  `status/usb_printer.cc`: "the reply to command N often arrives after command
  N+1 is sent"), and its own reply is surplus that `pjl_response_complete()`
  stops before. Drain on the way *in*, which also clears whatever the engine
  emitted during the last job; a trailing drain would cost another empty read
  to do less. Do not make `ECHO` the completion sentinel — the hardware path
  deliberately does not, and `docs/protocol.md` never confirmed the device
  answers it. Watch the `stale bytes dropped` count in the debug log.
- **A short write used to lose bytes in silence, and it looked like a
  halftone bug.** Upstream `pappl_write()` handed the buffer to the backend
  once; `papplDeviceWrite()` then zeroed `bufused` on anything not negative
  and `papplDeviceFlush()` ignored the result entirely, so a partial transfer
  discarded the tail and still reported success to the encoder. `libusb` bulk
  writes are what return short (`pappl_socket_write` already loops), and a
  600 dpi page makes ~40 of these 8 KB flushes, each able to drop bytes into
  the middle of a band — after which the printer reads a length or an opcode
  out of raster data and the page comes out with half-printed lines and blank
  gaps that recover at the next band. `patch_pappl_idle.cmake` makes
  `pappl_write()` loop; it is the only caller of `write_cb`, so fixing it
  covers every backend and no backend needs its own retry.
  The symptom points at the encoder and the encoder is innocent — check the
  wire first. `Scripts/Capture a Print Job.sh` gets the real job off a real
  app without paper; if its decode is clean, the fault is past the encoder.
- **`free()` does not give a page buffer back, and
  `malloc_zone_pressure_relief` does not either.** A contone page is ~35 MB at
  600 dpi A4 and ~70 MB at HQ1200, and `resample_to_grid`/`crop_to_imageable`
  hold two at once. libmalloc keeps blocks that size in its large cache, dirty
  and resident: 135 MB freed measured 135 MB still resident afterwards,
  against the null zone and the default zone alike. The daemon therefore sat
  at 76 MB after one Normal page and 173 MB after an HQ1200 one, against ~4 MB
  idle, for as long as it ran — and the `malloc_zone_pressure_relief(nullptr,
  0)` in `rendjob` that was meant to prevent exactly that did nothing at all.
  Allocate every page buffer with `make_page_buffer` and drop it with
  `release_page_buffer` (`encoder/halftone.h`), never a plain
  `std::vector<uint8_t> buf(n)`: they are a pair, `MADV_FREE_REUSABLE` on the
  way out and `MADV_FREE_REUSE` on the way in. Both halves matter — skipping
  the REUSE corrupts nothing, but the process then under-reports its own
  footprint by a whole page buffer while it holds one, which is how this
  stayed invisible. Sunflower's seed index scales with the page too, so it
  is held in page buffers as well. Measure with `footprint <pid>`, not `ps` RSS: the released
  pages stay in RSS, clean and reclaimable, until the kernel wants them.
- **`sister-printer-app modify -u` takes the printer's URI, not the
  system's.** With `-u` the CLI addresses exactly that URI and ignores `-d`,
  so `-u ipp://localhost:8631/ -d Brother_HL_2030` changes nothing; use
  `-u ipp://localhost:8631/ipp/print/Brother_HL_2030`. Upstream (still in
  1.4.13) also puts `printer-uri` in the wrong IPP group for
  `modify`/`pause`/`resume`, so every `-u` form fails with "Unsupported
  printer-uri uri value" —
  `patch_pappl_idle.cmake` fixes that. `modify -v` cannot work at all, with
  any URI: PAPPL accepts `smi55357-device-uri` only on Create-Printer
  (`printer-ipp.c`), so the installers' `modify … -v` refresh is a no-op
  that fails behind `|| true`.
- `papplMainloop`'s `footer_html` argument is **not** optional. Pass null and
  every web page segfaults the daemon inside `papplClientHTMLFooter`.
- `papplLogJob` implements its own printf subset; `%zu` crashes it.
- `papplPrinterCreate` reports every `EINVAL` as "Printer names must start with
  a letter or underscore". Read the server log for the real reason.
- Declaring a raw `format` obliges you to set `printfile_cb`.
- **Whether the driver sees colour at all is decided in the PPD, not the
  code.** PAPPL derives `color-supported` from `ppm_color > 0` alone
  (`printer-driver.c`); Apple's ipp2ppd reads that boolean when the queue is
  created to decide whether to write a `*ColorModel RGB` entry; and that entry
  is what makes CUPS rasterise to sRGB (`cupsColorSpace 19`) instead of an
  8-bit sGray that ColorSync has *already* reduced from colour by luminance.
  With a Gray-only PPD, `rgb_to_toner` is never called and saturated yellow
  and cyan arrive very nearly white — pure yellow really is 93% as luminous as
  white — and **no change to the encoder can bring them back**.
  `ppm_color` is therefore **set**, and the price is a Color/Grayscale control
  in the print dialog of a mono printer. Two ways round that were tried and
  both fail: a gray ICC profile cannot carry chroma at all (ColorSync rejects
  a GRAY profile whose only transform is a LUT, and ignores the LUT if you add
  `grayTRC` beside it), and an RGB→GRAY **device link**, though ColorSync's own
  API applies it correctly, is silently ignored by `cgpdftoraster` — wire one
  in as `*cupsICCProfile` and the raster comes out byte-identical to Generic
  Gray. Don't spend a day rediscovering either.
  The trap to remember: the two halves are latched at different times. The PPD
  is fixed when `_privileged-create-queue.sh` runs, the driver's answer
  whenever it restarts, so they can disagree — and a queue generated while
  `ppm_color` was set keeps working after it is unset, until something
  regenerates it and colour silently reverts to luminance with no error.
  Check what the chain actually produces, without printing:

  ```bash
  cupsfilter -p /etc/cups/ppd/Brother_HL_2030_series.ppd \
      -m application/vnd.cups-raster test_fixtures/calibration.pdf > /tmp/x.raster
  ```

  `cupsColorSpace` in the header is 19 for sRGB (driver converts, `kChromaFloor`
  applies) or 18 for sGray (ColorSync converted, nothing here can help).
- Never advertise `black_1`. PAPPL (and some clients) then threshold with a
  clustered-dot screen, and Atkinson has nothing to spread. 8-bit sGray/sRGB
  only; we dither.
- PJL `RESOLUTION` must match the bitmap dpi. A 300 dpi raster with
  `RESOLUTION = 600` prints at half size — that is the 100%-scale bug.
- Darkness is a **model**, not a table of per-mode multipliers. The old
  1.28×/1.18× `scale_coverage` gains are gone. `DotTransfer` in
  `src/encoder/halftone.h` says everything within `suppression_um` of a
  toner/paper boundary develops toward whichever phase surrounds it — so
  isolated black dots never develop and isolated white holes fill in, and
  what lands on paper has *more contrast* than was asked for. How much of the
  pattern sits in that band is set by its boundary length, which is what
  makes the effect depend on resolution and on the screen. It enters as a
  gain on the pattern's log-odds; `dot_transfer_lut()` inverts that into a
  256-entry table applied before the dither, and one measured length covers
  300, 600 and 1200×600.
- The suppression length is **measured**, and measured the whole way: fitted
  to one patch of a Normal-quality `test_fixtures/calibration.pdf` print, it
  then reproduced the rest of the sheet — where the crush starts, which
  highlight patches vanish, and all six colour ramps — with nothing else
  adjusted. If prints come out wrong, re-measure it. Do not add a per-mode
  fudge factor back, and do not reach for `density` to fix a *shape* problem:
  `density` is the overall light/dark knob and nothing else.
- **ECONOMODE is not an input to the darkness model.** `engine_transfer()`
  takes a screen and a grid, and nothing else — the same grid always yields
  the same tone curve. Compensating for ECONOMODE would mean asking for *more*
  coverage in exactly the modes picked to lay down less, i.e. spending the
  toner the setting exists to save. The flag is still sent as PJL (`job.cc`)
  and still selects the engine's own behaviour; it just never feeds back into
  the halftone. The old `kAtkinsonEconomodeGain` was never measured anyway —
  it was the ratio of the two hand-tuned gains this model replaced. Don't
  reintroduce it.
- **The screens are calibrated separately and must stay that way.**
  `kAtkinsonSuppressionUm`/`kAtkinsonDensity`/`kAtkinsonMaxToner*` and
  the `kAm45*`, `kFloydSteinberg*`, `kBayer*` and `kSunflower*` equivalents are independent
  sets in `halftone.h`; `screen_for_style()` picks one per job. AM45 was
  judged right on paper as it is, so its numbers make `dot_transfer_lut()`
  short-circuit to an exact identity — a real calibration result, not a
  placeholder. `test_encoder` asserts that identity on every grid, so editing
  the Atkinson numbers can never move an AM45
  pixel. Don't merge the sets back together, and don't "fix" AM45 by
  copying Atkinson's numbers over. Floyd-Steinberg and Bayer were never
  measured: their dots are dispersed like Atkinson's, and the suppression
  length is the engine's rather than a screen's, so they start from the
  same measured 58.4 µm, as constants of their own, linearized against
  their own flat-field response and uncapped. Measure them with the sheet
  before trusting their darkness more than that. Sunflower was not
  measured with the sheet, but judged on paper by eye, as AM45 was, and it
  printed best of the five as it is. Its dots are clustered like AM45's, as
  many to the inch at its calibrated spacing, and the screen is linear by
  construction (its thresholds are its own distance distribution), so it
  started from AM45's calibration, no correction at all, and that is now a
  result; `test_encoder` asserts its identity on every grid as well.
- **Ink limit is intent, not physics.** `kAtkinsonMaxTonerDraftNormal` (80 %)
  and `kAtkinsonMaxTonerFine` (90 %) clip the top of the transfer table, so
  even a nominal 255 dithers rather than printing a flat solid. They are keyed
  on the print *mode* via `ink_limit()`, which reads it off the grid (fine is
  the only one with non-square pixels), **not** on the ECONOMODE flag those
  modes happen to set — the two agree today and must not be conflated. AM45 is
  uncapped at 100 %.

## Source layout

- `src/encoder/` — portable, no CUPS or macOS dependency. `job.cc` writes the
  PJL/PCL envelope and drives banding (flush every 128 lines or when a band
  would exceed 16 384 payload bytes); `line.cc` packs a scanline (white / absolute
  / delta-vs-previous with substitute and repeat edits); `block.h` is the band
  buffer; `halftone.cc` is serpentine Atkinson and Floyd-Steinberg error
  diffusion, the AM45 45° clustered-dot and Bayer ordered dithers, the
  Sunflower clustered dots on a Vogel spiral, the colorspace → toner
  curves, and the 600→300 box downsample.
- `src/cups/rastertosisterhl2030.cpp` — the only CUPS-linked code. Reads
  `cups_page_header2_t`, maps colorspaces, resolves quality → `PageParams`.
- `src/status/` — PJL parsing (`pjl.cc`, pure, unit-tested) split from IOKit USB
  transport (`usb_printer.cc`, macOS-only).
- `src/tools/` — `sister-rawtobr` (PBM `P4` on stdin → job stream on stdout,
  the hardware smoke test), `sister-preview` (halftone preview to BMP, no
  printing), `sister-status`.

Quality mapping lives in `requested_resolution()` in the filter and
`write_page_header()` in `job.cc`: draft = 300 dpi, normal = 600 dpi, high =
`RAS1200MODE = TRUE` with `RESOLUTION = 600`. ECONOMODE follows the
`toner-save-*` settings, by default ON for draft and normal and OFF for high.

## The app

`App/` is the Sister HL2030 app, a SwiftDuet (macOS 12.3) package with a
Vite/React-TS page in a static cassette; `App/README.md` has its layout and
`App/Scripts/README.md` its scripts. It **never runs as root and never
installs anything**: it reads `/Library/Printers/SisterHL2030/VERSION`, and
reads and writes the ten settings and the AirPrint name over IPP on `127.0.0.1:8631` with its own
small encoder (`App/Sources/SisterHL2030/Model/IPP.swift`), which PAPPL
accepts from any local user without authentication.

**The app links the driver's encoder.** `src/Package.swift` makes
`src/encoder` a Swift package, `SisterEncoder`, from the same sources CMake
builds into `sisterhl2030_encoder` (both static). Swift reaches it through a
small C interface, `src/encoder/include/sister_encoder.h`, which lists the
styles from `kScreens` with their size settings and which one is the
recommended default, describes a size, gives
the grey-to-toner table, and dithers an RGB image through `dither()`. The package sits at `src/`, not
in `encoder/`, because the sources include each other as `encoder/…`. With
it the app draws each style's sample live (`Dithering.swift`): the test
target, which `App/Scripts/BuildFrontend.py` scales to 800 × 560 into the
app's one resource, dithered at the chosen size without the transfer curve,
one pixel per dot. Each style with a size setting gets a ruler under its
sample, and the settings keep every style's size in one dictionary keyed by
its attribute (`PrinterSettings.sizes`). A new algorithm in the encoder
therefore appears in the app, title, ruler and sample, with no app change. It also prints the ink
calibration page (`CalibrationPage.swift`), which the user reads the ink
levels off: a greyscale PNG it draws, 41 patches of 1.5 cm at ink levels
every 2.5 % from 0 % to 100 %, in six rows of seven, sent with Print-Job.
The job carries its own attributes: the dithering, its size and
Normal's toner saving being edited, saved or not, and the straight ink line
(50/100) whatever the ink levels, so the defaults are left alone. Each
patch's grey is the one the linked encoder's `device_gray_to_toner` turns
into the toner nearest its ink level. Installing and removing
stay the packages' job: `InstallSisterDrivers.pkg` has a second component,
`com.ruinelson.sisterhl2030.pkg.app`, that puts the app in `/Applications`,
and the uninstall scripts delete it. The distribution selects that
component only on macOS 12.3 or later, so the driver still installs from 11.
12.3 rather than SwiftDuet's own 12.0 because the page needs `<dialog>`,
which macOS 12's WebKit gained in 12.3; Vite builds the page for that
WebKit (`build.target` is `safari15.4`), so a newer CSS or JS feature is
lowered or must be spelled out, as the dialog backdrop's `color-mix()` was.
The app keeps to macOS 12's APIs too: time is `TimeInterval`, not
`Duration`, which is macOS 13.
Its component plist sets `BundleIsRelocatable` to false; without that,
Installer.app "upgrades" any other copy of the bundle it finds on the disk
and leaves `/Applications` empty.

`Scripts/build_distribution_packages.sh` builds the app universal with
`sdbundler`, from a copy of `App/Distribute.yaml` whose `Version` is the
driver's (`#GitTag` would read the previous release, since packages are
built before the tag), and signs it with the binaries' identity. So the
packaging script now also needs `sdgen`, `sdcassette`, `sdbundler` and
`npm` on the `PATH`, and it rewrites
`App/Sources/SDBundlerMailbox/AppIdentity.swift` with that version. That
file is not committed, since its version carries the commit; when it is
missing, `App/Scripts/BuildFrontend.py` writes a stand-in so a clone
compiles. It
deletes `App/.bundlerBuild` first, so a release builds the app from
nothing, and refuses an app whose resources are anything but its one
`test_target.png`.

The app treats a daemon whose answer lacks any of the ten `xxx-default`
attributes as too old for the settings, rather than showing defaults it
doesn't have and failing to save them. `swift test`
in `App/` starts `build/sister-printer-app` on a free port, with its state
in a temporary directory, and round-trips all ten settings and the
AirPrint name, off and renamed, through the app's client; it skips that
suite until the driver is built with
`SISTER_WITH_PAPPL`.

## Calibrating darkness

`test_fixtures/calibration.pdf` (regenerate with
`python3 Scripts/make_calibration_pdf.py`) is the target for measuring the
two constants the darkness model rests on. It is two vector A4 pages: step
wedges at 5 % and at 1 % in the highlights and shadows, continuous K/R/G/B/
C/M/Y ramps with a printed 5 % scale and white index lines every 10 %,
colour swatches, a rules/type/converging-wedge detail block, and a form to
write the answers on. Each sheet is stamped with the driver version and the
constants it was printed with, so a stack of them stays readable.

Colour is calibrated separately from tone by `kChromaFloor` and
`kChromaKnee`. Both are scaled by saturation, so they cannot move a neutral
and the grey calibration is safe from them by construction; they only do
anything when the raster arrives as sRGB (see the PPD note under Gotchas).
The knee is below 1 because a white-to-green ramp had to reach full-strength
density by 8.5% of its length, which is a strong ask — saturation is all the
floor knows, so pale tints of any hue are lifted just as far. Raise the knee
toward 1 to give that back.

The highlight wedge is the sensitive one: suppression costs the most where
the dots are most isolated, so where the first patch becomes visible pins the
suppression length far better than any midtone does. Read it as a pair with
the shadow wedge — one end going light while the other crushes is the
signature of a contrast error, not a darkness error, and only the first is
the model's business.

## Checking output without printing

`Scripts/decode_job.py` decodes a mode-1030 job back into a bitmap, so you can
see what would land on paper without spending any. It round-trips
`sister-rawtobr` output exactly, so its results are trustworthy.

```bash
python3 Scripts/make_test_pbm.py > page.pbm   # 600 dpi A4 imageable area
./build/sister-rawtobr < page.pbm > job.prn
python3 Scripts/decode_job.py job.prn out.pbm
```

`make_test_pbm.py` writes the 4658x6817 `P4` page the encoder expects, so the
round trip needs nothing else. The decoded header reads 4664 wide -- the
packed line is 583 bytes and a decoder cannot know the last six bits were
padding -- but the raster bytes come back identical.

`mixed bytes` is the halftone signal: packed bytes that are neither `0x00` nor
`0xFF`. A dithered photo runs ~90%; a page that lost its tone is near 0%.

To capture a whole PAPPL job without a printer, point a printer at a socket
(`-v socket://127.0.0.1:9100`) and listen on that port — the `file://` scheme
is rejected by the server's device-type check, so socket is the way in.

## Iterating on an installed system

After changing the encoder or the printer application, rebuild then copy into
the live install. The daemon is long-lived and holds the USB device, so a new
binary only takes effect once it comes back — which is why the script ends in
`launchctl kickstart -k`:

```bash
cmake --build build -j && sudo bash Scripts/_privileged-update-filter.sh "$PWD"
```

macOS Tahoe kills an unsigned binary under `/Library/Printers` (`OS_REASON_CODESIGNING`). The privileged scripts ad-hoc sign after copy (`codesign --force --sign -`). Confirm with `Scripts/Check Sister HL2030.sh`.

Changes to the `launchd/*.plist` files need the job **re-registered**, not just
restarted, and that is the whole difference between the two scripts:
update-filter kickstarts the job launchd already has, while restart-ipp copies
the plist over and does `bootout` + `bootstrap` (then reloads cupsd):

```bash
sudo bash Scripts/_privileged-restart-ipp.sh "$PWD"
```

The `_privileged-` scripts all write under `/Library/Printers`, so running one
by hand takes `sudo`, and most of them take an argument the caller normally
supplies: `icon`, `restart-ipp` and `update-filter` want the repository root
(`sudo bash Scripts/_privileged-update-filter.sh "$PWD"`) and answer
`Internal use: … ROOT` with exit 2 without it; `install` wants
`ROOT QUEUE USB_URI [STYLE]`; `create-queue` and `sister-uninstall` take a queue name
that defaults to `Brother_HL_2030_series`; `uninstall` takes none.
`Scripts/*.sh` without the `_privileged-` prefix are the novice-facing entry
points (`Install Sister HL2030.sh`, `Uninstall Sister HL2030.sh`,
`Uninstall Official Brother Drivers.sh`, `Preview Halftone.sh`,
`Preview PAPPL Render.sh`); they source `_common.sh` and escalate through
`osascript … with administrator privileges`. Install refuses to proceed while
the official Intel Brother package is present, so the two filters can never
stack.

Everything in this repository — code, comments, scripts, user-facing prompts,
docs, commit messages — is written in **English**, and that includes strings
compared against device output. PJL `DISPLAY` text follows the printer's own
front-panel language setting, so it is never a reliable discriminator: map
supply state from `CODE`, and treat the English `DISPLAY` matching in
`toner_from_code_and_display()` as a last-resort fallback for unmapped codes.
Shell helpers that parse `lpstat`/`lpinfo` run them under `LC_ALL=C` so CUPS
output is English whatever the user's locale is.

## Gotchas

- Bit polarity is 1 = black, MSB-first, rows byte-padded. A blank or inverted
  page almost always means polarity or the halftone direction, not banding.
- `driver_data->left_right` / `bottom_top` are `1` (0.01 mm), never `0`: a zero
  margin reads as borderless and the print dialog then silently scale-to-fits
  at ~96%. `scaling_default` is `PAPPL_SCALING_NONE` for the same reason —
  together they are the README's "defaults to 100% scale".
- **Those margins are a lie to the print dialog, so the raster must be cropped
  before it goes out.** Claiming 0.01 mm makes CUPS rasterise the whole
  *sheet* — 5100×6600 for Letter, 4960×7015 for A4 — while the engine images
  4800×6400 and 4658×6817 (18 pt left/right, 12 pt top/bottom; see "Imageable
  area" in `docs/protocol.md`). The surplus is 38 bytes on every line and 200
  lines on every page, it overruns the band decoder's line buffer, and what
  comes out is **blank scanlines** that look exactly like a halftone or a
  short-write bug and are neither. `crop_to_imageable` in
  `src/encoder/halftone.cc` cuts the page back, centred, between
  `resample_to_grid` and the dither. Do not remove it without also giving the
  driver real margins, and do not "simplify" it into a plain truncate — the
  box is centred and a truncate shifts the whole page up and left.
  Two captures pin the numbers: `captures/official-hello-letter-600.bin`
  (Brother's own driver) is 6400 rows for Letter, and `captures/sister-a4.bin`
  is 583 bytes/line × 6817 rows for A4.
- No classic Sister PPD is shipped. The installer deletes copies left by
  earlier versions so CUPS cannot pick the legacy PPD path. Advertised
  attributes come from `driver_cb()` in `sister_app.cpp` — change them there.
- The CUPS queue must be an **AirPrint PPD** (`lpadmin -P` of Apple's
  ipp2ppd output), not `lpadmin -m everywhere`. Everywhere makes System
  Settings list the printer, but on macOS Tahoe its print dialog has no
  Quality control, and its PPD maps Normal to 300 dpi (half-size pages).
  ipp2ppd maps Draft=300 + `print-quality=3`, Normal=600 + 4, High=600 + 5
  (HQ1200). It only emits the Fine `APPrinterPreset` when High uses a
  different resolution than Normal; ours does not, so
  `_privileged-create-queue.sh` adds `Black and White - Fine` itself.
  Tahoe's Quality popup is those three presets
  (`com.apple.print.preset.quality` draft/mid/high), not the OpenUI
  `cupsPrintQuality` keyword. CUPS may warn that PPDs are deprecated;
  every AirPrint printer on macOS is this path. Check MakeModel is
  `…-AirPrint`, not `…- IPP Everywhere`.
- Only one CUPS queue should exist, and it must stay on `ipp://localhost:8631`
  with `printer-is-shared=false`. `remove_duplicate_sister_queues` in
  `_common.sh` prunes the extras Bonjour/AirPrint discovery creates — its glob
  says `HL-2030._ipp` on purpose, so it also catches the `_ipps._tcp` variant
  macOS discovers first. A queue left on a `dnssd://` URI *and* shared is the
  bad case: CUPS advertises it back on Bonjour, the URI resolves into that copy
  of itself, and jobs hang on "looking for the printer" — which also starves
  the queue of `marker-*`, so Supply Levels goes blank. The glob only knows
  the default AirPrint name; a printer the user renamed is discovered under
  the new one.
- Commit messages in this repo are a single imperative sentence ending in a
  period ("Map print quality to resolution and toner save.").
