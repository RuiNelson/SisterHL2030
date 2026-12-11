// Copyright (C) 2026 Rui Nelson
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Colour → toner, engine darkness model, and the halftone screens
// (Atkinson and Floyd-Steinberg error diffusion, AM45 clustered-dot and Bayer
// ordered dither, and Sunflower, clustered dots on a spiral). Public
// constants are
// the calibrated numbers; change them with the calibration sheet, not by
// adding per-mode fudge factors.

#ifndef SISTERHL2030_HALFTONE_H
#define SISTERHL2030_HALFTONE_H

#include <cstddef>
#include <cstdint>
#include <vector>

namespace sisterhl2030 {

// Atkinson error diffusion with serpentine scanning.
// `toner` is width*height samples, 0 = paper white, 255 = solid black.
// On return each sample is 0 or 255.
void atkinson(uint8_t* toner, unsigned width, unsigned height);

// Clustered-dot ordered dither (AM halftoning), screen angle 45°.
// `toner` is width*height samples, 0 = paper white, 255 = solid black.
// On return each sample is 0 or 255. `cell` is the screen's dot radius in
// device pixels: the growing round dot is built from a 2*cell*cell-pixel
// rotated cell, so gray levels = 2*cell*cell and the centre-to-centre
// spacing is cell*sqrt(2) pixels (screen ruling ~= dpi / (cell*sqrt(2)) lpi).
// Smaller cell trades fewer gray levels for a finer, sharper screen -- at a
// fixed output dpi those two move in lockstep, there is no free lunch.
//
// The default, cell=4, favours graphic precision over smooth tone: ~106 lpi
// at this driver's 600 dpi normal/high-quality output, 32 gray levels. That
// is a deliberate trade for a document/line-art printer, not a photo one --
// a coarser, higher-level screen (try cell=5: ~85 lpi, 50 levels) reads
// smoother on continuous-tone photos but blurs fine lines and small text
// into its coarser grid; a finer one (cell=3: ~141 lpi, 18 levels) trades
// further the other way. Draft quality halftones its already-downsampled
// 300 dpi buffer through the same default, landing near 53 lpi at the same
// 32 levels -- coarser dots are expected at draft, gray-level count is not
// resolution-dependent.
void clustered_dot_45(uint8_t* toner, unsigned width, unsigned height,
                      unsigned cell = 4);

// Floyd-Steinberg error diffusion with serpentine scanning: all of each
// dot's error goes on, 7/16 ahead and 3/16, 5/16 and 1/16 to the row below,
// so a flat field reproduces its level, unlike Atkinson, which drops a
// quarter. `dot` is the side of a dot in device pixels: the page is averaged
// onto a grid `dot` times coarser, dithered there, and each dot drawn as a
// `dot` x `dot` square. 1 is the classic dither, every pixel its own dot. A
// bigger dot has less edge for its area, so it survives the engine's
// suppression (see DotTransfer) where a lone pixel would not, at the cost of
// resolution: 2 is a 300 dpi pattern on a 600 dpi page.
void floyd_steinberg(uint8_t* toner, unsigned width, unsigned height,
                     unsigned dot = 1);

// Bayer ordered dither: each pixel compared with its place in a `matrix` x
// `matrix` threshold matrix, tiled from the page's corner, which spreads the
// dots of every level as evenly as an ordered screen can. `matrix` is 2, 4, 8
// or 16 (anything else is rounded down to one of those) and gives matrix^2 + 1
// levels; a larger one has more levels and a coarser cross-hatch.
void bayer(uint8_t* toner, unsigned width, unsigned height,
           unsigned matrix = 8);

// Sunflower: this driver's own screen. Round dots, clustered like AM45's, but
// seeded where a sunflower puts its seeds rather than on a grid: seed n sits
// at angle n times the golden angle (pi * (3 - sqrt(5)), about 137.5°) and
// radius c * sqrt(n + 1/2) from the middle of the page, Vogel's 1979 model of
// the flower head. Every seed gets the same area, so the dots are as evenly
// spread as a hexagonal screen's, but the rows they fall in are spirals, a
// Fibonacci number of them winding each way, and the angle they run at turns
// all the way round the page. A regular screen has one angle everywhere for a
// pattern in the image to beat against; this one never keeps one for long.
//
// Each pixel's threshold is its distance to the nearest seed, so a dot grows
// as a disc until it meets its neighbours, and the last paper to go is the
// point furthest from every seed, a small hole between three dots. Distances
// become thresholds through their own distribution over the spiral, so a flat
// field blackens the share of pixels it asks for, from the middle of the page
// to its corners. And since no two seeds sit alike on the pixel grid,
// neighbouring dots round each level differently: a patch 128 pixels square
// has a distinct number of black pixels for nearly all 256 levels, where
// AM45's calibrated cell has 33.
//
// `spacing` is the distance between neighbouring seeds in device pixels, 2 to
// 16 (anything else is clamped): 6 is 100 lpi at 600 dpi and puts a dot on
// as many pixels as AM45's calibrated cell does.
void sunflower(uint8_t* toner, unsigned width, unsigned height,
               unsigned spacing = 6);

// Pack one 0/255 toner row to 1-bit MSB-first (1 = black).
void pack_toner_row(const uint8_t* toner_row, unsigned width, uint8_t* packed);

// sRGB 8-bit RGB → toner 0..255.
//
// Rec.709 luminance in linear light, then the laser curve -- and then a floor
// that keeps saturated colour legible. The luminance part is the standard
// colorimetric answer and it is exactly right for "how bright is this?":
// pure yellow really does reflect 93 % as much light as white. It is the
// WRONG question for a printer with one black toner, because it maps yellow,
// cyan and light greens onto bare paper and a chart that was readable in
// colour comes out blank.
//
// So a fully saturated colour is not allowed to print lighter than
// `kChromaFloor`, and the floor scales with saturation, which means neutrals
// are untouched: greys, text and the neutral parts of photographs come out
// bit for bit as they did before, and only actual colour is lifted. A
// deliberate departure from colorimetry, in the direction of keeping colours
// off the paper -- which is what a mono print is for.
//
// Reached only when the raster arrives as sRGB. That depends on the queue's
// PPD carrying a `*ColorModel RGB` entry, which in turn depends on
// `ppm_color` at the time the queue was generated -- see sister_app.cpp.
// Confirm with:
//   cupsfilter -p /etc/cups/ppd/<queue>.ppd -m application/vnd.cups-raster \
//       file.pdf | ...   (cupsColorSpace 19 = sRGB, 18 = ColorSync already
//                         reduced it to grey and this function never runs)
uint8_t rgb_to_toner(uint8_t r, uint8_t g, uint8_t b);

// Minimum toner coverage for a fully saturated colour, 0..1, reached as
// `kChromaFloor * saturation^kChromaKnee`. Setting the floor to 0 restores
// pure colorimetric luminance.
//
// Both are measured from Normal prints. The floor: of the six primary ramps,
// red (33 %), blue (53 %) and magenta (29 %) were judged right while green
// (15 %), cyan (11 %) and yellow (3 %) were called too light, so it sits at
// the bottom of the range that was accepted -- lifting exactly the three that
// failed and leaving the three that passed alone.
//
// The knee: on the white-to-green ramp the density that used to appear only
// at full strength was wanted by about 8.5 % of the way along. An exponent
// below 1 bends the curve up steeply out of white to put it there. That is a
// strong choice and it is not free -- at 2 % saturation a barely-tinted
// near-white already carries 9 % coverage, so pale tints in photographs go
// greyer than luminance would make them. Raise the knee toward 1 to soften
// it (1.0 makes the floor simply proportional to saturation).
constexpr float kChromaFloor = 0.29f;
constexpr float kChromaKnee = 0.3042f;

// DeviceGray / sGray (0 = black, 255 = white) → toner 0..255. Equal-RGB
// path through rgb_to_toner, so a page of greys matches the sRGB path.
uint8_t device_gray_to_toner(uint8_t gray);

// DeviceK (0 = white, 255 = black) → toner 0..255. Skips the sRGB
// round-trip; only the laser curve is applied.
uint8_t device_k_to_toner(uint8_t k);

// Double width by pixel replication: the 600 dpi raster resampled onto
// HQ1200's 1200x600 addressable grid, so the halftone runs at the device's
// own pitch instead of being computed at 600 and stretched afterwards.
// Replication and not interpolation on purpose -- there is no extra detail
// in the source to recover, and interpolating would put a half-pixel ramp on
// every glyph edge for nothing. `resample_to_grid` is the usual way in.
void nn_upsample_2x_x(std::vector<uint8_t>& toner, unsigned& width,
                      unsigned height);

// ---------------------------------------------------------------------------
// Engine dot transfer
// ---------------------------------------------------------------------------
//
// The addressable grid the halftone is computed on. HQ1200's bitmap is twice
// the 600 dpi page in BOTH axes (docs/protocol.md, `paperinf`), but the engine
// only resolves 1200 along the scan line -- Brother's own PPD calls the mode
// `1200x600dpi`. So the halftone is computed at 1200x600 and each dithered row
// is emitted twice to fill the doubled bitmap.
// The dithering algorithms the encoder has, one per screen in kScreens below.
enum class Algorithm { kAtkinson, kAm45, kFloydSteinberg, kBayer, kSunflower };

struct DeviceGrid {
  int dpi_x = 600;  // samples per inch along the scan line
  int dpi_y = 600;  // samples per inch down the page
};

// Addressable grid for `pjl_resolution` (PageParams::resolution):
// 300 → 300×300, 600 → 600×600, 1200 (RAS1200MODE) → 1200×600.
DeviceGrid device_grid(int pjl_resolution);

// Resample a square `src_dpi` contone page onto `grid`, in place. Box-average
// going down, pixel-replicate going up, each axis independently. Call this
// BEFORE the halftone so the dither runs at the pitch the engine actually
// addresses -- halftoning first and rescaling the 1-bit result afterwards
// throws away exactly the precision the finer grid was for.
void resample_to_grid(std::vector<uint8_t>& toner, unsigned& width,
                      unsigned& height, int src_dpi, const DeviceGrid& grid);

// The engine's unprintable margins, in hundredths of a millimetre. Brother's
// own PPD declares the same box for every cassette size -- 18 pt left/right
// and 12 pt top/bottom, symmetric on both axes (LinuxDrivers/
// cupswrapperHL2030-2.0.1, `*ImageableArea`) -- and its driver never puts
// more than that on the wire: captures/official-hello-letter-600.bin is
// 6400 lines for Letter, which is 768 pt to the line.
constexpr int kEngineMarginLeftRight = 635;  // 18 pt
constexpr int kEngineMarginTopBottom = 423;  // 12 pt

// Crop a full-sheet page down to that imageable box, in place and centred.
// `sheet_w`/`sheet_h` are the media size in hundredths of a millimetre.
//
// Sister advertises 0.01 mm margins so the print dialog cannot decide to
// scale-to-fit (see `driver_cb`), and the price is that CUPS rasterises the
// WHOLE sheet: 5100x6600 for Letter against an engine that images 4800x6400,
// 4960x7015 for A4 against 4658x6817. Those extra bytes overrun the band
// decoder's line buffer and scanlines come back blank -- so the crop happens
// here instead, before the halftone, and the wire carries only what the
// engine can paint.
//
// A page already at or inside the box is left alone, so this is a no-op if
// the raster ever starts arriving correctly sized.
void crop_to_imageable(std::vector<uint8_t>& toner, unsigned& width,
                       unsigned& height, int sheet_w, int sheet_h,
                       const DeviceGrid& grid);

// Allocate a zeroed contone page buffer of `n` samples, and release one.
//
// Always as a pair, and never plain `std::vector<uint8_t> buf(n)` for a page:
// on macOS `free()` does not give those pages back. A page is ~35 MB at 600
// dpi A4 and twice that at HQ1200, and the resample and crop steps hold two
// of them at once; libmalloc keeps blocks that size in its large cache, dirty
// and resident, and `malloc_zone_pressure_relief()` does NOT flush it -- 135
// MB freed stayed 135 MB against both the null zone and the default one.
// Measured on the printer application, that left it holding 77 MB after one
// Normal page and 173 MB after an HQ1200 one, against ~4 MB idle, for as long
// as the daemon ran.
//
// `MADV_FREE_REUSABLE` does hand them back, at once and in full. It is the
// mechanism libmalloc itself uses, and it comes as a pair: the matching
// `MADV_FREE_REUSE` on the way in charges the pages to us again before
// anything writes to them. Skipping it does not corrupt anything -- the
// contents survive either way -- but the process then under-reports its own
// footprint by a whole page buffer for as long as it holds one, which is how
// this went unnoticed. Off macOS both are an ordinary allocate and free.
std::vector<uint8_t> make_page_buffer(size_t n);

// Give `buf`'s pages back to the OS and free it. `buf` is left empty.
void release_page_buffer(std::vector<uint8_t>& buf);

// Physical size of one device pixel, in micrometres.
inline float pixel_um(int dpi) { return 25400.0f / static_cast<float>(dpi); }

// How this engine turns a requested area coverage into toner on paper.
//
// Electrophotography does not reproduce the pattern it is handed. The latent
// image is the laser spot convolved with the pattern and then developed
// against a threshold, and the practical consequence for a halftone is that
// EVERYTHING WITHIN `suppression_um` OF A TONER/PAPER BOUNDARY RESOLVES
// TOWARD WHICHEVER PHASE SURROUNDS IT. An isolated black dot is all boundary,
// so it never reaches threshold and does not develop -- highlights die. An
// isolated white hole is all boundary too, so its neighbours' toner closes it
// -- shadows fill. Both push the same way: what lands on paper has MORE
// contrast than what was asked for.
//
// That is measured, not assumed. Printed at Normal on the HL-2030, an 11 %
// patch that laid 23 % of its pixels down came back looking like 5 %, while
// an 80 % patch that laid 82 % down came back solid. A single suppression
// length reproduces both, and also -- with nothing further fitted -- the
// crush point, the invisible 5 % patch, the 90 %/100 % patches being
// indistinguishable, and all six colour ramps.
//
// How much of the pattern is inside that band is set by its BOUNDARY LENGTH,
// which is why the effect depends on resolution and on the screen: a
// dispersed 600 dpi screen is nearly all boundary, a 300 dpi one much less,
// and a clustered AM dot has the least of all. So one length predicts every
// mode instead of each being measured separately. It enters as a gain on the
// pattern's log-odds -- the standard shape for a threshold process, monotone
// for any gain, and fixed at 0, 0.5 and 1.
//
// ECONOMODE IS NOT PART OF THIS MODEL, deliberately. It thins the toner layer
// on the printer's side of the wire, and the driver's job is to ask for the
// coverage it wants, not to chase what the engine then does with the request.
// Compensating for it here would mean asking for MORE coverage precisely in
// the modes chosen to use less -- fighting the setting instead of honouring
// it. So the model is purely geometric: grid and screen in, tone curve out,
// identical whether or not the page will be printed with ECONOMODE on. The
// PJL flag is still sent (see job.cc); it just does not feed back into the
// halftone.
//
// `density` is not the engine at all -- it is intent. It is a gamma on the
// requested coverage, and the one knob for "the page should be darker or
// lighter overall" once the shape above is right. Keep it out of the physics.
//
// The numbers live per screen in ScreenCalibration below, not here -- build
// one of these with `engine_transfer()`.
struct DotTransfer {
  float pixel_w_um = 42.333f;
  float pixel_h_um = 42.333f;
  float suppression_um = 0.0f;
  float density = 1.0f;  // >1 darker, <1 lighter; 1 = reproduce what was asked
  // Ink limit: the transfer table never asks the screen for more than this
  // fraction of full black, however dark the page requests. 1.0 (the
  // default) leaves solid black solid; below that, even a nominal 255
  // dithers at the capped level instead of printing flat. Unlike `density`,
  // which bends the whole tone curve, this only clips the top of it.
  float max_toner = 1.0f;
  Algorithm algorithm = Algorithm::kAtkinson;
  // The screen's size setting (see SizeSetting): AM45's dot radius, Floyd-
  // Steinberg's dot side, Bayer's matrix side, Sunflower's seed spacing, in
  // device pixels; 1 for a screen without one.
  unsigned size = 1;
  // Whether to invert the screen's own flat-field response as well as the
  // engine's erosion. Worth doing for a screen that clips its own tone scale
  // (Atkinson), pointless for one that is already linear (AM45).
  bool linearize = false;
};

// Boundary length of the halftone pattern per unit area, in 1/um, when the
// pattern covers fraction `c` (0..1) of the paper. This is the whole
// geometric content of the model.
float boundary_density(const DotTransfer& dt, float c);

// Flat-field response of the SCREEN itself, measured rather than assumed:
// `[i]` is the fraction of pixels (0..255) that come out black when a field
// of constant value `i` is dithered. An ordered screen is very nearly the
// identity here -- it blackens exactly as many pixels per cell as asked. A
// dispersed error-diffusion screen is not: Atkinson throws away two eighths
// of its error, so a flat field below about 13 % produces no dots at all and
// one above about 87 % goes fully solid, with roughly 1.45x contrast in
// between. That is Atkinson's signature crispness, and also a real loss of
// highlight and shadow -- folding it into the model means the requested tone
// survives while the scattered-dot texture stays exactly as it was.
//
// `size` is the screen's size setting; a screen without one ignores it, so
// any `size` gives the same table there.
//
// Computed once per thread per screen and size by actually dithering flat
// patches, so it can never drift away from what the dithers do.
const std::vector<uint8_t>& screen_response(Algorithm algorithm, unsigned size);

// The engine's contrast gain: 1 means it reproduces patterns faithfully,
// higher means it suppresses the minority phase harder. Derived from the
// suppression length and the pattern's boundary density, so it falls out of
// the grid and the screen rather than being a per-mode number.
float contrast_gain(const DotTransfer& dt);

// Forward model of the ENGINE alone: the coverage of a pattern handed to the
// drum in, the coverage that develops out.
float printed_coverage(const DotTransfer& dt, float pattern_coverage);

// The whole chain: nominal coverage in, coverage on paper out. This is
// `printed_coverage` composed with `screen_response`.
float paper_coverage(const DotTransfer& dt, float nominal);

// Inverse of `paper_coverage`, tabulated: `lut[i]` is the nominal coverage
// to ask the dither for when `i/255` is the coverage wanted on paper. Built by
// sampling the forward model and inverting it, under a running maximum so a
// non-monotonic forward curve (possible when the erosion approaches the pixel
// pitch, e.g. a dispersed screen at 1200 dpi) still yields a usable table.
//
// Both ends are anchored rather than inverted: 0 stays 0 and 255 stays 255.
// A dispersed screen saturates well before 255, so a pure inversion would map
// full black to whatever first went solid on a flat field -- the same result
// on a flat field, but on text and edges it would hand error diffusion a
// value to dither instead of a solid. `max_toner` below 1 overrides that
// anchor on purpose: it caps the whole table, 255 included, at that fraction
// of black so the darkest the screen ever asks for is the ink limit rather
// than a flat solid.
std::vector<uint8_t> dot_transfer_lut(const DotTransfer& dt);

// Apply such a table to a toner buffer, in place.
void apply_transfer(uint8_t* toner, size_t n, const std::vector<uint8_t>& lut);

// ---------------------------------------------------------------------------
// The user's ink curve
// ---------------------------------------------------------------------------
//
// A preference, not a calibration: the ink level the person printing wants
// for each darkness. It reshapes the requested coverage BEFORE the dot
// transfer table above, so the calibrated model still decides how that
// coverage is laid down -- and still applies the screen's ink limit on top.
// No darkness always gets no ink; 50 % darkness asks for `mid_point` and
// 100 % for `saturation_point`, both in tenths of a percent (0 to
// kInkScale), through x -> saturation * x^g, with g chosen so that 0.5 lands
// on the mid point. One power curve is monotonic for every mid point between
// 0 and the saturation point, so no setting can invert a gradient.
//
// The defaults, 50 % and 100 %, are the identity, which is what keeps a
// printer nobody has adjusted printing exactly the calibrated output. This is
// not a place to correct the darkness model: that is `kAtkinsonSuppressionUm`
// and friends, measured on paper.
inline constexpr int kInkScale = 1000;  // 100 %, in tenths of a percent
inline constexpr int kInkMidPointDefault = 500;
inline constexpr int kInkSaturationPointDefault = 1000;

struct InkCurve {
  int mid_point = kInkMidPointDefault;  // ink for 50 % darkness, in 0.1 %
  int saturation_point = kInkSaturationPointDefault;  // for 100 %, in 0.1 %
};

// Whether `curve` can be drawn: 1 <= saturation_point <= kInkScale and
// 0 < mid_point < saturation_point.
bool ink_curve_valid(const InkCurve& curve);

// What to print with when `curve` is not drawable, which the web UI and
// `modify` can store, since PAPPL cannot tie one setting's range to another:
// keep the saturation point the user asked for, clamped to 1..kInkScale, and
// draw a straight line up to it. A drawable curve comes back unchanged.
InkCurve drawable_ink_curve(const InkCurve& curve);

// The 256-entry table for `curve`, exactly the identity at the defaults.
// An invalid curve gets the identity too: callers check ink_curve_valid()
// first and decide what to say about it.
std::vector<uint8_t> ink_curve_lut(const InkCurve& curve);

// `first` and then `then`, as one table: out[i] = then[first[i]].
std::vector<uint8_t> compose_luts(const std::vector<uint8_t>& first,
                                  const std::vector<uint8_t>& then);

// ---------------------------------------------------------------------------
// Per-screen calibration
// ---------------------------------------------------------------------------
//
// Independent sets of numbers, deliberately, one per screen. The screens lay
// ink down by different geometry and were calibrated by different means, so
// re-measuring one must never move another: editing the Atkinson numbers
// below cannot change a single bit of AM45, Floyd-Steinberg, Bayer or
// Sunflower output, and the reverse.

// Atkinson (dispersed / FM): "Pencil style", `print-style=pencil`.
//
// `kAtkinsonSuppressionUm` is MEASURED, from a Normal-quality print of
// test_fixtures/calibration.pdf on the HL-2030: the 11 % patch laid 23 % of
// its pixels and came back looking like 5 %, which fixes the gain at 2.38 and
// the length at 58 um. Fitted to that one patch, it then reproduced the rest
// of the sheet -- the crush starting at 80 %, 90 % and 100 % being
// indistinguishable, the 5 % patch invisible, and all six colour ramps --
// with nothing else adjusted.
//
// It is the ONLY measured number here, and every mode's tone curve is derived
// from it geometrically. There is deliberately no ECONOMODE term to go with
// it: the one that used to sit here was never measured either, just the ratio
// of the two hand-tuned per-mode gains this model replaced. Rather than
// measure a compensation for ECONOMODE, the driver does not compensate at all
// -- see "ECONOMODE IS NOT PART OF THIS MODEL" above.
//
// To re-measure: print the sheet, read the highlight wedge. Adjust these
// numbers, not the modes.
constexpr float kAtkinsonSuppressionUm = 58.4f;
// Overall darkness, once the shape is right: >1 darker, <1 lighter. Starts
// neutral, so the page reproduces the coverage it was asked for. This is the
// knob for "too light" / "too dark" -- nothing else.
constexpr float kAtkinsonDensity = 1.0f;
// Atkinson clips its own tone scale hard at both ends (see `screen_response`),
// so its response is worth inverting along with the engine's.
constexpr bool kAtkinsonLinearize = true;
// Ink limit: Atkinson was printing darker than it needed to, so cap how much
// toner it is ever allowed to put down, independent of the darkness model
// above. Draft and Normal cap at 80 %, Fine at 90 % -- every mode still
// reaches a clearly dark black, just short of a flat solid.
//
// Keyed on the print MODE, not on the ECONOMODE flag those modes happen to
// set. The two agree today (draft and normal are the ECONOMODE-on modes), but
// they are different things: this is an intent knob about how much toner a
// quality level deserves, and it must not silently follow if the ECONOMODE
// mapping in the filter ever changes.
constexpr float kAtkinsonMaxTonerDraftNormal = 0.80f;
constexpr float kAtkinsonMaxTonerFine = 0.90f;

// AM45 (clustered dot at 45 degrees): "Newspaper style",
// `print-style=newspaper`.
//
// Calibrated the only way that really counts, by looking at prints: this
// screen was judged right as it is, so it asks for no correction at all and
// its transfer table is the identity. That is a legitimate calibration
// result, not a placeholder -- and it is consistent with the model, since a
// clustered blob has far less boundary per unit area than the same coverage
// scattered as single pixels, and an ordered screen reproduces the coverage
// it was asked for almost exactly.
//
// If AM45 ever does need correcting, measure it with the same sheet and set
// these; nothing about Atkinson is involved.
constexpr float kAm45SuppressionUm = 0.0f;
constexpr float kAm45Density = 1.0f;
constexpr bool kAm45Linearize = false;
constexpr unsigned kAm45Cell = 4;  // also the dot radius passed to the screen
// AM45 was judged right on paper as it prints today -- no ink cap.
constexpr float kAm45MaxTonerDraftNormal = 1.0f;
constexpr float kAm45MaxTonerFine = 1.0f;

// Floyd-Steinberg (dispersed / FM): `print-style=floyd-steinberg`.
//
// NOT measured on paper with this screen. Its dots are single pixels, or
// squares of `dot` pixels, scattered like Atkinson's, and the suppression
// length belongs to the engine rather than to any screen: it is how far the
// developed image retreats from a toner/paper edge. So the length measured
// with Atkinson carries over, and the model's geometry does the rest --
// boundary_density() gives a 2-pixel dot half the edge per unit area of a
// 1-pixel one, and so a gentler correction. It is a constant of its own all
// the same, so that re-measuring Atkinson cannot move this screen; measure
// this one with the same sheet if its prints ever disagree with the model.
//
// Linearized, as Atkinson is, against its own flat-field response, which for
// a dither that passes on all of its error is very nearly the identity. No
// ink cap: how much toner a page deserves is left to the ink levels, which
// the app's calibration page is for.
constexpr float kFloydSteinbergSuppressionUm = 58.4f;
constexpr float kFloydSteinbergDensity = 1.0f;
constexpr bool kFloydSteinbergLinearize = true;
constexpr unsigned kFloydSteinbergDot = 1;  // the classic dither
constexpr float kFloydSteinbergMaxTonerDraftNormal = 1.0f;
constexpr float kFloydSteinbergMaxTonerFine = 1.0f;

// Bayer (ordered, dispersed): `print-style=bayer`.
//
// NOT measured on paper either, for the same reason and with the same
// length: its dots are single pixels, as dispersed as Atkinson's, only placed
// by a matrix instead of by the error. Its flat-field response is the
// matrix's quantization, matrix^2 + 1 even steps, and it is linearized
// against that as well. No ink cap.
constexpr float kBayerSuppressionUm = 58.4f;
constexpr float kBayerDensity = 1.0f;
constexpr bool kBayerLinearize = true;
constexpr unsigned kBayerMatrix = 8;  // 65 levels, an 8-pixel cross-hatch
constexpr float kBayerMaxTonerDraftNormal = 1.0f;
constexpr float kBayerMaxTonerFine = 1.0f;

// Sunflower (clustered dots on a spiral): `print-style=sunflower`.
//
// Judged on paper, by eye, as AM45 was: of the five screens it printed best,
// and it did so as it is. Its dots are round and clustered, as AM45's are,
// and at the calibrated spacing there are as many of them to the inch, so
// they have about as much edge for their area; it started from AM45's
// calibration, which is no correction at all, and that is now a result of
// its own: its transfer table is the identity. The screen is linear by
// construction (see sunflower()), as AM45's is. Its own constants all the
// same, so that neither screen can move the other; measure this one with the
// sheet before changing them.
constexpr float kSunflowerSuppressionUm = 0.0f;
constexpr float kSunflowerDensity = 1.0f;
constexpr bool kSunflowerLinearize = false;
constexpr unsigned kSunflowerSpacing = 6;  // 100 lpi, AM45's dot density
constexpr float kSunflowerMaxTonerDraftNormal = 1.0f;
constexpr float kSunflowerMaxTonerFine = 1.0f;

// A screen's size: the one setting of its own a person can choose, as a
// vendor attribute of the printer application with its own name. Every size
// is in device pixels -- AM45's dot radius, Floyd-Steinberg's dot side,
// Bayer's matrix side, Sunflower's seed spacing -- and only the calibrated one
// was judged at all; the
// others print with the same calibration, which the app's ink calibration
// page, printed at the chosen size, is how a person corrects.
struct SizeSetting {
  const char* attribute;  // its IPP attribute, such as "halftone-cell"
  const char* title;      // what the app's ruler calls it, such as "Cell Size"
  const char* label;      // the web UI's and the job log's, "Halftone cell"
  unsigned values[8];     // the sizes a person can choose, ascending
  unsigned count;         // how many of `values` there are
  unsigned calibrated;    // the default, one of `values`
  // A size in a few words for people, at 600 dpi: "4 (106 lpi)". Writes at
  // most `capacity` bytes of UTF-8, as snprintf does, and returns its length.
  int (*describe)(unsigned size, char* out, size_t capacity);
};

int describe_halftone_cell(unsigned size, char* out, size_t capacity);
int describe_bayer_matrix(unsigned size, char* out, size_t capacity);
int describe_dot(unsigned size, char* out, size_t capacity);
int describe_seed_spacing(unsigned size, char* out, size_t capacity);

// AM45's cell, `halftone-cell`: the dot radius, so at 600 dpi 3 is ~141 lpi
// with 18 levels and 7 is ~61 lpi with 98 (see clustered_dot_45). Below 3
// there are too few levels to hold a grey, above 7 the dots are too coarse
// for text.
inline constexpr SizeSetting kHalftoneCell = {
    "halftone-cell", "Cell Size",  "Halftone cell", {3, 4, 5, 6, 7},
    5,               kAm45Cell,    describe_halftone_cell};
// Floyd-Steinberg's dot, `floyd-steinberg-dot`: 1 is 600 dpi, 2 is 300, 3 is
// 200. Beyond 3 the dots are coarser than Draft's.
inline constexpr SizeSetting kFloydSteinbergDotSetting = {
    "floyd-steinberg-dot", "Dot Size", "Floyd-Steinberg dot", {1, 2, 3},
    3,                     kFloydSteinbergDot,               describe_dot};
// Bayer's matrix, `bayer-matrix`: 2 x 2 has 5 levels, 16 x 16 has 257, all a
// 256-level page can use.
inline constexpr SizeSetting kBayerMatrixSetting = {
    "bayer-matrix", "Matrix Size", "Bayer matrix", {2, 4, 8, 16},
    4,              kBayerMatrix,  describe_bayer_matrix};
// Sunflower's seed spacing, `sunflower-seed`: 4 is 150 lpi, 12 is 50. Below 4
// a dot is too small to develop; at 8 and beyond the spirals show at reading
// distance, which is the point of choosing them.
inline constexpr SizeSetting kSunflowerSeedSetting = {
    "sunflower-seed", "Seed Spacing", "Sunflower seed spacing",
    {4, 5, 6, 8, 10, 12}, 6, kSunflowerSpacing, describe_seed_spacing};

// The size of `setting` nearest to `size`, the smaller of two as near: the
// web UI and `modify` can store any integer, and the nearest is what was
// meant.
unsigned nearest_size(const SizeSetting& setting, unsigned size);

struct ScreenCalibration {
  Algorithm algorithm;
  const SizeSetting* setting;  // its size setting, or nullptr (Atkinson)
  unsigned size;  // the size it dithers at: the calibrated one, or with_size()
  float suppression_um;
  float density;
  bool linearize;
  // Ink limit (fraction of full black), per print mode -- see
  // `DotTransfer::max_toner` and `ink_limit()`.
  float max_toner_draft_normal;
  float max_toner_fine;
  const char* name;   // "Atkinson", "AM45", ... for logs
  const char* style;  // its `print-style` keyword, such as "pencil"
  const char* title;  // what people see it called: the web UI, the app
};

// `inline`, so every file shares one object rather than a copy each:
// screen_for_style() hands back a pointer, and callers compare against these.
inline constexpr ScreenCalibration kAtkinsonScreen = {
    Algorithm::kAtkinson,
    nullptr,
    0,
    kAtkinsonSuppressionUm,
    kAtkinsonDensity,
    kAtkinsonLinearize,
    kAtkinsonMaxTonerDraftNormal,
    kAtkinsonMaxTonerFine,
    "Atkinson",
    "pencil",
    "Atkinson"};
inline constexpr ScreenCalibration kAm45Screen = {
    Algorithm::kAm45,
    &kHalftoneCell,
    kAm45Cell,
    kAm45SuppressionUm,
    kAm45Density,
    kAm45Linearize,
    kAm45MaxTonerDraftNormal,
    kAm45MaxTonerFine,
    "AM45",
    "newspaper",
    "Halftone"};
inline constexpr ScreenCalibration kFloydSteinbergScreen = {
    Algorithm::kFloydSteinberg,
    &kFloydSteinbergDotSetting,
    kFloydSteinbergDot,
    kFloydSteinbergSuppressionUm,
    kFloydSteinbergDensity,
    kFloydSteinbergLinearize,
    kFloydSteinbergMaxTonerDraftNormal,
    kFloydSteinbergMaxTonerFine,
    "Floyd-Steinberg",
    "floyd-steinberg",
    "Floyd-Steinberg"};
inline constexpr ScreenCalibration kBayerScreen = {
    Algorithm::kBayer,
    &kBayerMatrixSetting,
    kBayerMatrix,
    kBayerSuppressionUm,
    kBayerDensity,
    kBayerLinearize,
    kBayerMaxTonerDraftNormal,
    kBayerMaxTonerFine,
    "Bayer",
    "bayer",
    "Bayer"};
inline constexpr ScreenCalibration kSunflowerScreen = {
    Algorithm::kSunflower,
    &kSunflowerSeedSetting,
    kSunflowerSpacing,
    kSunflowerSuppressionUm,
    kSunflowerDensity,
    kSunflowerLinearize,
    kSunflowerMaxTonerDraftNormal,
    kSunflowerMaxTonerFine,
    "Sunflower",
    "sunflower",
    "Sunflower"};

// Every screen a job can print with, in the order the printer application
// advertises them -- and the order the app and the web UI list them in, so a
// new dithering algorithm is one more calibration and one more entry here:
// its keyword, title, size setting, web UI labels and app sample all follow
// from this list. All are always compiled in: the choice is made per job,
// from the `print-style` attribute (the job's own, else the printer's
// default), so one binary -- and one installer -- serves every style.
inline constexpr const ScreenCalibration* kScreens[] = {
    &kAtkinsonScreen, &kAm45Screen, &kFloydSteinbergScreen, &kBayerScreen,
    &kSunflowerScreen};

// Sunflower: the screen that printed best on paper, and so the one a printer
// with no stored preference prints with, and the one the app and the web UI
// mark as recommended (⭑), with its calibrated size. A printer keeps the
// style stored in its state, so this decides only for printers created
// after it, and for an install from before print-style existed that a
// Newspaper-style package did not make (the installers keep that one on
// Halftone).
inline constexpr const ScreenCalibration& kDefaultScreen = kSunflowerScreen;

// `screen` at the size of its setting nearest to `size`. A screen without a
// size setting comes back unchanged.
ScreenCalibration with_size(const ScreenCalibration& screen, unsigned size);

// Dithers `toner` (width*height, 0 paper .. 255 black) in place with
// `screen`'s algorithm, at its size: every caller that dithers -- the printer
// application, the reference filter, the app's samples -- goes through here,
// so a new algorithm is added once.
void dither(const ScreenCalibration& screen, uint8_t* toner, unsigned width,
            unsigned height);

// The screen a `print-style` keyword names, or nullptr for anything else,
// null included. Callers fall back to kDefaultScreen.
const ScreenCalibration* screen_for_style(const char* style);

// This screen's ink limit for the mode that `grid` belongs to. Fine is the
// 1200x600 grid -- the only one with non-square pixels, because it is the only
// mode where the engine resolves more across the scan than down it.
float ink_limit(const ScreenCalibration& screen, const DeviceGrid& grid);

// Fill in a DotTransfer for one screen on one device grid. There is no
// ECONOMODE argument on purpose: the flag does not enter the darkness model
// at all, so the same grid always yields the same tone curve.
DotTransfer engine_transfer(const ScreenCalibration& screen,
                            const DeviceGrid& grid);

}  // namespace sisterhl2030

#endif
