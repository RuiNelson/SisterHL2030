// Copyright (C) 2026 Rui Nelson
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Atkinson (1980s, Bill Atkinson at Apple), serpentine:
//
//        *  1  1
//     1  1  1
//        1        / 8
//
// Only six eighths of the error is passed on; the remaining quarter is
// dropped. That is what gives Atkinson its crisper, higher-contrast look
// compared with Floyd–Steinberg, at the cost of flattening detail in the
// deepest shadows and brightest highlights.
//
// Floyd–Steinberg (1976), serpentine, passes on all of it:
//
//        *  7
//     3  5  1     / 16
//
// Bayer (1973) is an ordered dither: a recursive threshold matrix,
// M(2n) = [4M, 4M+2; 4M+3, 4M+1] from M(1) = [0].
//
// Sunflower is this driver's own: round clustered dots grown from the seeds of
// Vogel's (1979) sunflower head, seed n at radius c * sqrt(n + 1/2) and angle
// n * 137.5°, each pixel's threshold its distance to the nearest seed.

#include "encoder/halftone.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <memory>
#include <utility>
#include <vector>

#ifdef __APPLE__
#include <sys/mman.h>
#include <unistd.h>
#endif

namespace sisterhl2030 {
namespace {

// Perceptual luma (gamma-encoded sRGB), then a variable laser curve:
// shadows/midtones use gamma 1.8 (dot gain + toner save — mid-grey was
// ~75% in linear light), but highlights stay near gamma 1.0 so pastel
// blues keep a visible dither instead of washing out to paper.
constexpr float kHighlightGamma = 1.0f;
constexpr float kShadowGamma = 1.8f;
constexpr float kGammaBlendStart = 0.12f;
constexpr float kGammaBlendSpan = 0.55f;

// IEC 61966-2-1 sRGB electro-optical transfer, 8-bit channel → linear light.
float srgb_to_linear(uint8_t c) {
  const float v = c / 255.0f;
  return v <= 0.04045f ? v / 12.92f
                       : std::pow((v + 0.055f) / 1.055f, 2.4f);
}

// Inverse of srgb_to_linear, linear luminance → gamma-encoded 0..1.
float linear_to_srgb(float y) {
  y = std::clamp(y, 0.0f, 1.0f);
  return y <= 0.0031308f ? y * 12.92f
                         : 1.055f * std::pow(y, 1.0f / 2.4f) - 0.055f;
}

// Laser curve: `blackness` 0..1 (paper → solid) → toner 0..255. Highlights
// stay near gamma 1.0; shadows/midtones blend to gamma 1.8.
uint8_t coverage_from_blackness(float blackness) {
  blackness = std::clamp(blackness, 0.0f, 1.0f);
  float t = (blackness - kGammaBlendStart) / kGammaBlendSpan;
  t = std::clamp(t, 0.0f, 1.0f);
  t = t * t * (3.0f - 2.0f * t);
  const float gamma = kHighlightGamma + (kShadowGamma - kHighlightGamma) * t;
  const float coverage = std::pow(blackness, gamma);
  const int v = static_cast<int>(std::lround(coverage * 255.0f));
  return static_cast<uint8_t>(std::clamp(v, 0, 255));
}

}  // namespace

uint8_t rgb_to_toner(uint8_t r, uint8_t g, uint8_t b) {
  // Weigh the channels in LINEAR light, then re-encode, which is what
  // ColorSync does when macOS hands the old CUPS path a grey raster. Doing
  // the sum on gamma-encoded values instead makes saturated colour far too
  // dark -- pure red came out at 65% coverage, near solid on paper -- and
  // the laser curve below is tuned for ColorSync-style greys, not for that.
  //
  // For a neutral input (r == g == b) the weights sum to 1 and the transfer
  // functions cancel, so greys pass through unchanged and device_gray_to_toner
  // keeps the exact behaviour the halftone was tuned against.
  const float y = linear_to_srgb(0.2126f * srgb_to_linear(r) +
                                 0.7152f * srgb_to_linear(g) +
                                 0.0722f * srgb_to_linear(b));
  const uint8_t luminance = coverage_from_blackness(1.0f - y);

  // How saturated is it? Zero for any neutral, so this whole stage is a no-op
  // on greys and the calibrated grey scale cannot be disturbed by it.
  const int hi = std::max(r, std::max(g, b));
  const int lo = std::min(r, std::min(g, b));
  if (hi == 0 || hi == lo) {
    return luminance;
  }
  const float saturation = static_cast<float>(hi - lo) / static_cast<float>(hi);
  const int floor_coverage = static_cast<int>(std::lround(
      kChromaFloor * std::pow(saturation, kChromaKnee) * 255.0f));
  return static_cast<uint8_t>(
      std::max(static_cast<int>(luminance), std::min(floor_coverage, 255)));
}

uint8_t device_gray_to_toner(uint8_t gray) {
  return rgb_to_toner(gray, gray, gray);
}

uint8_t device_k_to_toner(uint8_t k) {
  return coverage_from_blackness(static_cast<float>(k) / 255.0f);
}

void pack_toner_row(const uint8_t* toner_row, unsigned width, uint8_t* packed) {
  const unsigned bpl = (width + 7) / 8;
  std::fill(packed, packed + bpl, 0);
  for (unsigned x = 0; x < width; ++x) {
    if (toner_row[x] >= 128) {
      packed[x / 8] |= static_cast<uint8_t>(0x80 >> (x % 8));
    }
  }
}

namespace {

#ifdef __APPLE__
// Below this a buffer is not worth a syscall. Only whole pages are advised:
// a partial page at either end can be shared with another allocation.
constexpr size_t kAdviseMinBytes = 1u << 20;

// Best effort -- a range libmalloc did not hand out from its large allocator
// just fails, and the buffer stays an ordinary allocation.
void advise_pages(void* base, size_t bytes, int how) {
  if (base == nullptr || bytes < kAdviseMinBytes) {
    return;
  }
  const auto page = static_cast<uintptr_t>(getpagesize());
  const auto begin = reinterpret_cast<uintptr_t>(base);
  const uintptr_t first = (begin + page - 1) & ~(page - 1);
  const uintptr_t last = (begin + bytes) & ~(page - 1);
  if (last > first) {
    madvise(reinterpret_cast<void*>(first), static_cast<size_t>(last - first),
            how);
  }
}
#endif

}  // namespace

std::vector<uint8_t> make_page_buffer(size_t n) {
  std::vector<uint8_t> buf;
  buf.reserve(n);
#ifdef __APPLE__
  // Before the fill, not after: libmalloc may hand this block back from the
  // large cache still marked reusable, and the zeroing is already a write.
  advise_pages(buf.data(), n, MADV_FREE_REUSE);
#endif
  buf.assign(n, 0);
  return buf;
}

void release_page_buffer(std::vector<uint8_t>& buf) {
#ifdef __APPLE__
  advise_pages(buf.data(), buf.size(), MADV_FREE_REUSABLE);
#endif
  std::vector<uint8_t>().swap(buf);
}

void nn_upsample_2x_x(std::vector<uint8_t>& toner, unsigned& width,
                      unsigned height) {
  if (width == 0 || height == 0) {
    return;
  }
  const unsigned nw = width * 2;
  std::vector<uint8_t> out = make_page_buffer(static_cast<size_t>(nw) * height);
  for (unsigned y = 0; y < height; ++y) {
    const uint8_t* src = toner.data() + static_cast<size_t>(y) * width;
    uint8_t* dst = out.data() + static_cast<size_t>(y) * nw;
    for (unsigned x = 0; x < width; ++x) {
      dst[2 * x] = dst[2 * x + 1] = src[x];
    }
  }
  toner.swap(out);
  release_page_buffer(out);  // after the swap this is the old page
  width = nw;
}

namespace {

// Box-average every pair of rows. Used when the source dpi is twice grid.dpi_y.
void halve_y(std::vector<uint8_t>& toner, unsigned width, unsigned& height) {
  if (width == 0 || height < 2) {
    return;
  }
  const unsigned nh = height / 2;
  std::vector<uint8_t> out = make_page_buffer(static_cast<size_t>(width) * nh);
  for (unsigned y = 0; y < nh; ++y) {
    const uint8_t* a = toner.data() + static_cast<size_t>(2 * y) * width;
    const uint8_t* b = a + width;
    uint8_t* dst = out.data() + static_cast<size_t>(y) * width;
    for (unsigned x = 0; x < width; ++x) {
      dst[x] = static_cast<uint8_t>((static_cast<unsigned>(a[x]) + b[x] + 1) / 2);
    }
  }
  toner.swap(out);
  release_page_buffer(out);  // after the swap this is the old page
  height = nh;
}

// Box-average every pair of columns. Used when the source dpi is twice grid.dpi_x.
void halve_x(std::vector<uint8_t>& toner, unsigned& width, unsigned height) {
  if (width < 2 || height == 0) {
    return;
  }
  const unsigned nw = width / 2;
  std::vector<uint8_t> out = make_page_buffer(static_cast<size_t>(nw) * height);
  for (unsigned y = 0; y < height; ++y) {
    const uint8_t* src = toner.data() + static_cast<size_t>(y) * width;
    uint8_t* dst = out.data() + static_cast<size_t>(y) * nw;
    for (unsigned x = 0; x < nw; ++x) {
      dst[x] = static_cast<uint8_t>(
          (static_cast<unsigned>(src[2 * x]) + src[2 * x + 1] + 1) / 2);
    }
  }
  toner.swap(out);
  release_page_buffer(out);  // after the swap this is the old page
  width = nw;
}

// Pixel-replicate each row. Used when the grid is twice the source in Y.
void double_y(std::vector<uint8_t>& toner, unsigned width, unsigned& height) {
  if (width == 0 || height == 0) {
    return;
  }
  const unsigned nh = height * 2;
  std::vector<uint8_t> out = make_page_buffer(static_cast<size_t>(width) * nh);
  for (unsigned y = 0; y < height; ++y) {
    const uint8_t* src = toner.data() + static_cast<size_t>(y) * width;
    uint8_t* dst = out.data() + static_cast<size_t>(2 * y) * width;
    std::copy(src, src + width, dst);
    std::copy(src, src + width, dst + width);
  }
  toner.swap(out);
  release_page_buffer(out);  // after the swap this is the old page
  height = nh;
}

}  // namespace

DeviceGrid device_grid(int pjl_resolution) {
  if (pjl_resolution <= 300) {
    return {300, 300};
  }
  if (pjl_resolution >= 1200) {
    return {1200, 600};  // RAS1200MODE is "1200x600dpi", see halftone.h.
  }
  return {600, 600};
}

void resample_to_grid(std::vector<uint8_t>& toner, unsigned& width,
                      unsigned& height, int src_dpi, const DeviceGrid& grid) {
  if (src_dpi <= 0 || width == 0 || height == 0) {
    return;
  }
  // Each axis independently, in powers of two -- the only ratios that occur
  // are 1, 2 and 1/2, and a box filter down / pixel replication up keeps this
  // exact. Down is a box average because throwing samples away would alias the
  // very gradients the halftone is about to render; up is replication because
  // there is nothing between the source samples to interpolate towards.
  for (int dpi = src_dpi; dpi >= grid.dpi_x * 2 && width >= 2; dpi /= 2) {
    halve_x(toner, width, height);
  }
  for (int dpi = src_dpi; dpi * 2 <= grid.dpi_x; dpi *= 2) {
    nn_upsample_2x_x(toner, width, height);
  }
  for (int dpi = src_dpi; dpi >= grid.dpi_y * 2 && height >= 2; dpi /= 2) {
    halve_y(toner, width, height);
  }
  for (int dpi = src_dpi; dpi * 2 <= grid.dpi_y; dpi *= 2) {
    double_y(toner, width, height);
  }
}

namespace {

// Hundredths of a millimetre to device pixels, rounded to nearest.
unsigned px_from_100mm(int value, int dpi) {
  if (value <= 0 || dpi <= 0) {
    return 0;
  }
  return static_cast<unsigned>(
      std::lround(static_cast<double>(value) * dpi / 2540.0));
}

}  // namespace

void crop_to_imageable(std::vector<uint8_t>& toner, unsigned& width,
                       unsigned& height, int sheet_w, int sheet_h,
                       const DeviceGrid& grid) {
  if (width == 0 || height == 0) {
    return;
  }
  const unsigned max_w =
      px_from_100mm(sheet_w - 2 * kEngineMarginLeftRight, grid.dpi_x);
  const unsigned max_h =
      px_from_100mm(sheet_h - 2 * kEngineMarginTopBottom, grid.dpi_y);
  // A zero limit means the caller had no media size to work from; leave the
  // page alone rather than crop it to nothing.
  const unsigned new_w = (max_w > 0 && width > max_w) ? max_w : width;
  const unsigned new_h = (max_h > 0 && height > max_h) ? max_h : height;
  if (new_w == width && new_h == height) {
    return;
  }
  // Centred: Brother's imageable box is symmetric on both axes, so the
  // margin to discard is the same at each edge and the content stays put.
  const unsigned x0 = (width - new_w) / 2;
  const unsigned y0 = (height - new_h) / 2;
  std::vector<uint8_t> out =
      make_page_buffer(static_cast<size_t>(new_w) * new_h);
  for (unsigned y = 0; y < new_h; ++y) {
    const uint8_t* src =
        toner.data() + static_cast<size_t>(y0 + y) * width + x0;
    std::copy(src, src + new_w, out.data() + static_cast<size_t>(y) * new_w);
  }
  toner.swap(out);
  release_page_buffer(out);  // after the swap this is the old page
  width = new_w;
  height = new_h;
}

namespace {

// One algorithm at one size, as dither() and screen_response() run it.
void dither_algorithm(Algorithm algorithm, unsigned size, uint8_t* toner,
                      unsigned width, unsigned height) {
  switch (algorithm) {
    case Algorithm::kAm45:
      clustered_dot_45(toner, width, height, size);
      return;
    case Algorithm::kFloydSteinberg:
      floyd_steinberg(toner, width, height, size);
      return;
    case Algorithm::kBayer:
      bayer(toner, width, height, size);
      return;
    case Algorithm::kSunflower:
      sunflower(toner, width, height, size);
      return;
    case Algorithm::kAtkinson:
      break;
  }
  atkinson(toner, width, height);
}

}  // namespace

float boundary_density(const DotTransfer& dt, float c) {
  c = std::clamp(c, 0.0f, 1.0f);
  const float w = std::max(dt.pixel_w_um, 1e-6f);
  const float h = std::max(dt.pixel_h_um, 1e-6f);
  if (dt.algorithm == Algorithm::kAm45 ||
      dt.algorithm == Algorithm::kSunflower) {
    // One round dot per screen cell of `a` pixels: AM45's cell of radius k
    // holds 2*k*k (ClusteredDotScreen), and Sunflower's seeds each have the
    // area of a hexagonal cell at their spacing s, sqrt(3)/2 * s*s. At
    // coverage c the dot covers a*c pixels; as a disc that is a perimeter of
    // 2*sqrt(pi*a*c) pixels, and there is one such dot per a pixels of paper.
    // Beyond half coverage the dots have merged and it is the white holes
    // that shrink, so the density is symmetric about c = 0.5.
    const float k = static_cast<float>(std::max(1u, dt.size));
    const float a = dt.algorithm == Algorithm::kAm45
                        ? 2.0f * k * k
                        : 0.5f * std::sqrt(3.0f) * k * k;
    const float p = std::sqrt(w * h);
    const float cc = std::min(c, 1.0f - c);
    return 2.0f * std::sqrt(3.14159265f * cc / a) / p;
  }
  // Dispersed screen: single-pixel dots at density c/(w*h), each with two
  // edges of length h and two of length w, and a given edge is a real
  // toner/paper boundary only when its neighbour is the other colour --
  // probability (1-c). Hence the c(1-c) shape, which correctly vanishes at
  // both ends: solid black and bare paper have no interior boundary to lose.
  // Floyd-Steinberg's dots are `size` pixels a side, which is the same
  // pattern on a grid that many times coarser.
  const float d = dt.algorithm == Algorithm::kFloydSteinberg
                      ? static_cast<float>(std::max(1u, dt.size))
                      : 1.0f;
  return 2.0f * c * (1.0f - c) * (1.0f / (d * w) + 1.0f / (d * h));
}

float contrast_gain(const DotTransfer& dt) {
  // How much of the pattern lies inside the suppression band, evaluated at
  // mid-tone where the pattern has the most boundary. A dispersed 600 dpi
  // screen comes out above 1 -- there is no part of it further than the band
  // from an edge, which is exactly why it suffers most.
  return 1.0f + dt.suppression_um * boundary_density(dt, 0.5f);
}

float printed_coverage(const DotTransfer& dt, float pattern_coverage) {
  const float c = std::clamp(pattern_coverage, 0.0f, 1.0f);
  if (c <= 0.0f || c >= 1.0f) {
    return c;
  }
  // A gain on the log-odds: the minority phase is pushed toward the majority
  // one, hard where the gain is high. Monotone for any gain, and pinned at 0,
  // 0.5 and 1, so solid stays solid and paper stays paper however this is
  // calibrated.
  const float g = contrast_gain(dt);
  const float black = std::pow(c, g);
  const float white = std::pow(1.0f - c, g);
  return black / (black + white);
}

const std::vector<uint8_t>& screen_response(Algorithm algorithm, unsigned size) {
  // A patch big enough that error diffusion reaches its steady state, and
  // only its middle is counted so the transient along the top and left edge
  // is not part of the answer.
  constexpr unsigned kSide = 128;
  // Keyed, not single-slot: the caller holds the returned reference, so
  // asking for the other screen must not invalidate it.
  static thread_local std::map<std::pair<Algorithm, unsigned>,
                                std::vector<uint8_t>>
      cache;
  // `size` is part of the key only for a screen that has one. Atkinson has no
  // size and `atkinson()` never sees the argument, so every `size` would
  // otherwise buy its own bit-identical copy of the table -- and each copy
  // costs 256 dithered 128x128 patches to build. Callers do differ:
  // `engine_transfer()` clamps kAtkinsonScreen's 0 up to 1, the tests pass 4.
  const auto key = std::make_pair(
      algorithm, algorithm == Algorithm::kAtkinson ? 0u : size);
  const auto it = cache.find(key);
  if (it != cache.end()) {
    return it->second;
  }
  std::vector<uint8_t> table(256, 0);
  std::vector<uint8_t> patch(static_cast<size_t>(kSide) * kSide);
  for (int level = 0; level < 256; ++level) {
    std::fill(patch.begin(), patch.end(), static_cast<uint8_t>(level));
    dither_algorithm(algorithm, size, patch.data(), kSide, kSide);
    long on = 0;
    long n = 0;
    for (unsigned y = kSide / 4; y < kSide * 3 / 4; ++y) {
      for (unsigned x = kSide / 4; x < kSide * 3 / 4; ++x) {
        ++n;
        if (patch[static_cast<size_t>(y) * kSide + x] >= 128) {
          ++on;
        }
      }
    }
    table[static_cast<size_t>(level)] =
        static_cast<uint8_t>(std::lround(255.0 * static_cast<double>(on) / n));
  }
  table[0] = 0;
  table[255] = 255;
  return cache.emplace(key, std::move(table)).first->second;
}

float paper_coverage(const DotTransfer& dt, float nominal) {
  const float c = std::clamp(nominal, 0.0f, 1.0f);
  if (!dt.linearize) {
    return printed_coverage(dt, c);
  }
  const std::vector<uint8_t>& screen = screen_response(dt.algorithm, dt.size);
  const int level = static_cast<int>(std::lround(c * 255.0f));
  return printed_coverage(dt, screen[static_cast<size_t>(level)] / 255.0f);
}

const ScreenCalibration* screen_for_style(const char* style) {
  if (!style) return nullptr;
  for (const ScreenCalibration* screen : kScreens) {
    if (std::strcmp(style, screen->style) == 0) return screen;
  }
  return nullptr;
}

float ink_limit(const ScreenCalibration& screen, const DeviceGrid& grid) {
  // Fine is the only mode whose pixels are not square (1200x600), so the grid
  // identifies it without the caller having to pass the quality along.
  const bool fine = grid.dpi_x > grid.dpi_y;
  return fine ? screen.max_toner_fine : screen.max_toner_draft_normal;
}

DotTransfer engine_transfer(const ScreenCalibration& screen,
                            const DeviceGrid& grid) {
  DotTransfer dt;
  dt.pixel_w_um = pixel_um(grid.dpi_x);
  dt.pixel_h_um = pixel_um(grid.dpi_y);
  dt.suppression_um = screen.suppression_um;
  dt.density = screen.density;
  dt.max_toner = ink_limit(screen, grid);
  dt.algorithm = screen.algorithm;
  dt.size = screen.size > 0 ? screen.size : 1;
  dt.linearize = screen.linearize;
  return dt;
}

std::vector<uint8_t> dot_transfer_lut(const DotTransfer& dt) {
  // Ink limit: the table is never allowed to ask for more than this,
  // whatever the darkness model above computes. 255 (the default) is a
  // no-op -- `std::min` against it leaves every other calibration
  // byte-for-byte unchanged.
  const uint8_t ink_cap = static_cast<uint8_t>(
      std::lround(std::clamp(dt.max_toner, 0.0f, 1.0f) * 255.0f));
  auto cap_ink = [ink_cap](std::vector<uint8_t>& table) {
    for (uint8_t& v : table) {
      v = std::min(v, ink_cap);
    }
  };

  std::vector<uint8_t> lut(256, 0);
  if (dt.suppression_um == 0.0f && dt.density == 1.0f && !dt.linearize) {
    // A screen calibrated as needing no correction. Short-circuit to an exact
    // identity rather than inverting a curve that is already the identity:
    // it is not just faster, it guarantees byte-for-byte that this screen's
    // output cannot drift when the other screen's numbers are re-measured.
    for (int i = 0; i < 256; ++i) {
      lut[static_cast<size_t>(i)] = static_cast<uint8_t>(i);
    }
    cap_ink(lut);
    return lut;
  }

  // Sample the forward chain once, under a running maximum so the inversion
  // below always has a monotone curve to walk.
  constexpr int kSteps = 4096;
  std::vector<float> forward(kSteps + 1);
  float best = 0.0f;
  for (int i = 0; i <= kSteps; ++i) {
    best = std::max(best, paper_coverage(dt, static_cast<float>(i) / kSteps));
    forward[static_cast<size_t>(i)] = best;
  }

  const float inv_density = dt.density > 0.0f ? 1.0f / dt.density : 1.0f;
  int step = 0;
  for (int i = 0; i < 256; ++i) {
    // What this level should actually put on paper. `density` bends the
    // request before the engine is inverted, so it changes how dark the page
    // is without touching the shape the model corrects for.
    const float want =
        dt.density == 1.0f ? i / 255.0f : std::pow(i / 255.0f, inv_density);
    while (step < kSteps && forward[static_cast<size_t>(step)] < want) {
      ++step;
    }
    lut[static_cast<size_t>(i)] = static_cast<uint8_t>(
        std::lround(static_cast<float>(step) * 255.0f / kSteps));
  }

  // Both ends are anchored rather than inverted. Solid black must come out
  // as solid black: a dispersed screen saturates well before 255, so the
  // "smallest input that reaches this coverage" rule would map full black to
  // something like 218 -- identical on a flat field, but on text and edges
  // it hands error diffusion a value it can dither instead of a solid. Ramp
  // whatever the model left on the saturated plateau back up to 255 so the
  // table stays monotone and reaches the corner.
  size_t plateau = 255;
  while (plateau > 0 && lut[plateau - 1] >= lut[255]) {
    --plateau;
  }
  if (plateau < 255) {
    const float lo = lut[plateau];
    for (size_t i = plateau; i <= 255; ++i) {
      const float t = static_cast<float>(i - plateau) / (255 - plateau);
      lut[i] = static_cast<uint8_t>(std::lround(lo + t * (255.0f - lo)));
    }
  }
  lut[0] = 0;      // paper stays paper
  lut[255] = 255;  // and solid stays solid, unless an ink cap pulls it back
  cap_ink(lut);
  return lut;
}

void apply_transfer(uint8_t* toner, size_t n, const std::vector<uint8_t>& lut) {
  if (!toner || lut.size() < 256) {
    return;
  }
  for (size_t i = 0; i < n; ++i) {
    toner[i] = lut[toner[i]];
  }
}

int describe_halftone_cell(unsigned size, char* out, size_t capacity) {
  // The dots are the cell's radius times sqrt(2) apart (clustered_dot_45).
  const long lpi = std::lround(600.0 / (std::max(1u, size) * std::sqrt(2.0)));
  return std::snprintf(out, capacity, "%u (%ld lpi)", size, lpi);
}

int describe_bayer_matrix(unsigned size, char* out, size_t capacity) {
  return std::snprintf(out, capacity, "%u \u00d7 %u (%u levels)", size, size,
                       size * size + 1);
}

int describe_dot(unsigned size, char* out, size_t capacity) {
  return std::snprintf(out, capacity, "%u (%u dpi)", size,
                       600 / std::max(1u, size));
}

int describe_seed_spacing(unsigned size, char* out, size_t capacity) {
  // Neighbouring dots are `size` pixels apart, which is how AM45's ruling
  // counts too: its dots are the cell's diagonal apart.
  const long lpi = std::lround(600.0 / std::max(1u, size));
  return std::snprintf(out, capacity, "%u (%ld lpi)", size, lpi);
}

unsigned nearest_size(const SizeSetting& setting, unsigned size) {
  unsigned best = setting.values[0];
  for (unsigned i = 1; i < setting.count; ++i) {
    const unsigned value = setting.values[i];
    const unsigned distance = value > size ? value - size : size - value;
    const unsigned best_distance = best > size ? best - size : size - best;
    if (distance < best_distance) best = value;
  }
  return best;
}

ScreenCalibration with_size(const ScreenCalibration& screen, unsigned size) {
  ScreenCalibration chosen = screen;
  if (chosen.setting) {
    chosen.size = nearest_size(*chosen.setting, size);
  }
  return chosen;
}

void dither(const ScreenCalibration& screen, uint8_t* toner, unsigned width,
            unsigned height) {
  dither_algorithm(screen.algorithm, screen.size, toner, width, height);
}

bool ink_curve_valid(const InkCurve& curve) {
  return curve.saturation_point >= 1 && curve.saturation_point <= kInkScale &&
         curve.mid_point > 0 && curve.mid_point < curve.saturation_point;
}

InkCurve drawable_ink_curve(const InkCurve& curve) {
  if (ink_curve_valid(curve)) return curve;
  InkCurve line;
  line.saturation_point = std::clamp(curve.saturation_point, 1, kInkScale);
  line.mid_point = std::max(1, line.saturation_point / 2);
  // Only a saturation point of 0.1 % has no whole mid point below it.
  return ink_curve_valid(line) ? line : InkCurve{};
}

std::vector<uint8_t> ink_curve_lut(const InkCurve& curve) {
  std::vector<uint8_t> lut(256);
  for (int i = 0; i < 256; ++i) {
    lut[static_cast<size_t>(i)] = static_cast<uint8_t>(i);
  }
  // The defaults short-circuit rather than trusting pow() to come back with
  // exactly x: an untouched printer must be byte-identical to the calibration.
  if (!ink_curve_valid(curve) ||
      (curve.mid_point == kInkMidPointDefault &&
       curve.saturation_point == kInkSaturationPointDefault)) {
    return lut;
  }
  const double saturation =
      curve.saturation_point / static_cast<double>(kInkScale);
  // saturation * 0.5^g == mid point  =>  g = log2(saturation / mid point).
  const double gamma = std::log2(curve.saturation_point /
                                 static_cast<double>(curve.mid_point));
  for (int i = 1; i < 256; ++i) {
    const double x = i / 255.0;
    lut[static_cast<size_t>(i)] = static_cast<uint8_t>(std::lround(
        std::clamp(saturation * std::pow(x, gamma), 0.0, 1.0) * 255.0));
  }
  return lut;
}

std::vector<uint8_t> compose_luts(const std::vector<uint8_t>& first,
                                  const std::vector<uint8_t>& then) {
  std::vector<uint8_t> out(256);
  for (size_t i = 0; i < 256; ++i) {
    const uint8_t mid = i < first.size() ? first[i] : static_cast<uint8_t>(i);
    out[i] = mid < then.size() ? then[mid] : mid;
  }
  return out;
}

void atkinson(uint8_t* toner, unsigned width, unsigned height) {
  if (width == 0 || height == 0) {
    return;
  }
  // Same kernel as a full-page int buffer, but only three rows of error:
  // current, y+1, y+2. Atkinson never looks further ahead.
  std::vector<int> rows(static_cast<size_t>(width) * 3, 0);
  int* r[3] = {rows.data(), rows.data() + width, rows.data() + 2 * width};

  auto load = [&](int* dest, unsigned y) {
    if (y >= height) {
      std::fill(dest, dest + width, 0);
      return;
    }
    const uint8_t* src = toner + static_cast<size_t>(y) * width;
    for (unsigned x = 0; x < width; ++x) {
      dest[x] = src[x];
    }
  };
  load(r[0], 0);
  load(r[1], 1);
  load(r[2], 2);

  const int w = static_cast<int>(width);
  for (unsigned y = 0; y < height; ++y) {
    const int dir = (y % 2 == 0) ? 1 : -1;
    const int x0 = (dir > 0) ? 0 : w - 1;
    const int x1 = (dir > 0) ? w : -1;
    for (int x = x0; x != x1; x += dir) {
      const int old = r[0][x];
      const int neu = old >= 128 ? 255 : 0;
      r[0][x] = neu;
      const int err = (old - neu) / 8;
      auto add = [&](int xx, int* dest) {
        if (xx >= 0 && xx < w) {
          dest[xx] += err;
        }
      };
      add(x + dir, r[0]);
      add(x + 2 * dir, r[0]);
      if (y + 1 < height) {
        add(x - dir, r[1]);
        add(x, r[1]);
        add(x + dir, r[1]);
      }
      if (y + 2 < height) {
        add(x, r[2]);
      }
    }
    uint8_t* out = toner + static_cast<size_t>(y) * width;
    for (unsigned x = 0; x < width; ++x) {
      out[x] = r[0][x] >= 128 ? 255 : 0;
    }
    int* done = r[0];
    r[0] = r[1];
    r[1] = r[2];
    r[2] = done;
    load(r[2], y + 3);
  }
}

void floyd_steinberg(uint8_t* toner, unsigned width, unsigned height,
                     unsigned dot) {
  if (width == 0 || height == 0) {
    return;
  }
  dot = std::max(1u, dot);
  // The coarser grid the dots are dithered on: a dot at the right or bottom
  // edge may cover fewer pixels than dot x dot, and averages only those.
  const unsigned gw = (width + dot - 1) / dot;
  const unsigned gh = (height + dot - 1) / dot;
  // This row's levels plus the error that reached them, and the error that
  // goes on to the next row. Two cells of slack at each end, so the kernel
  // never needs a bounds check; what lands there is dropped.
  std::vector<int> here(gw + 2, 0);
  std::vector<int> below(gw + 2, 0);

  for (unsigned gy = 0; gy < gh; ++gy) {
    const unsigned y0 = gy * dot;
    const unsigned y1 = std::min(height, y0 + dot);
    for (unsigned gx = 0; gx < gw; ++gx) {
      const unsigned x0 = gx * dot;
      const unsigned x1 = std::min(width, x0 + dot);
      unsigned sum = 0;
      for (unsigned y = y0; y < y1; ++y) {
        const uint8_t* row = toner + static_cast<size_t>(y) * width;
        for (unsigned x = x0; x < x1; ++x) {
          sum += row[x];
        }
      }
      const unsigned n = (y1 - y0) * (x1 - x0);
      here[gx + 1] = static_cast<int>((sum + n / 2) / n) + below[gx + 1];
      below[gx + 1] = 0;
    }
    below[0] = below[gw + 1] = 0;

    const int dir = (gy % 2 == 0) ? 1 : -1;
    const int first = (dir > 0) ? 1 : static_cast<int>(gw);
    const int end = (dir > 0) ? static_cast<int>(gw) + 1 : 0;
    for (int i = first; i != end; i += dir) {
      const int old = here[static_cast<size_t>(i)];
      const int neu = old >= 128 ? 255 : 0;
      const int err = old - neu;
      // All of it goes on: the last share takes what the divisions round
      // away, so a flat field keeps its level exactly.
      const int ahead = err * 7 / 16;
      const int behind = err * 3 / 16;
      const int under = err * 5 / 16;
      here[static_cast<size_t>(i + dir)] += ahead;
      below[static_cast<size_t>(i - dir)] += behind;
      below[static_cast<size_t>(i)] += under;
      below[static_cast<size_t>(i + dir)] += err - ahead - behind - under;

      const uint8_t value = static_cast<uint8_t>(neu);
      const unsigned x0 = static_cast<unsigned>(i - 1) * dot;
      const unsigned x1 = std::min(width, x0 + dot);
      for (unsigned y = y0; y < y1; ++y) {
        std::fill(toner + static_cast<size_t>(y) * width + x0,
                  toner + static_cast<size_t>(y) * width + x1, value);
      }
    }
  }
}

namespace {

// Seed positions are kept in sixteenths of a pixel, a seed's height in its
// bucket row in a byte, which holds rows of up to 16 pixels.
constexpr unsigned kSeedSubpixel = 16;
constexpr unsigned kSunflowerSpacingMin = 2;
constexpr unsigned kSunflowerSpacingMax = 256 / kSeedSubpixel;

// The turn from one seed of a sunflower head to the next, pi * (3 - sqrt(5)).
constexpr double kGoldenAngle = 2.39996322972865332;

// One 32-bit value in a byte buffer from make_page_buffer: the seeds below
// are page-sized, and only a page buffer gives its memory back.
uint32_t load_u32(const std::vector<uint8_t>& buf, size_t i) {
  uint32_t v;
  std::memcpy(&v, buf.data() + i * 4, 4);
  return v;
}

void store_u32(std::vector<uint8_t>& buf, size_t i, uint32_t v) {
  std::memcpy(buf.data() + i * 4, &v, 4);
}

// a / kSeedSubpixel rounded down, and up, for a of either sign.
constexpr int floor_subpixel(int a) {
  constexpr int s = static_cast<int>(kSeedSubpixel);
  return a >= 0 ? a / s : -((s - 1 - a) / s);
}

constexpr int ceil_subpixel(int a) {
  return floor_subpixel(a + static_cast<int>(kSeedSubpixel) - 1);
}

// How far a seed stamps its distance, in sixteenths of a spacing: 3/4 of one,
// past the furthest any pixel has been from its nearest seed (0.71).
constexpr unsigned kSeedStamp = kSeedSubpixel * 3 / 4;
// Stamped distances are kept in 16 bits, with room for "none" above them.
static_assert(kSeedStamp * kSunflowerSpacingMax * kSeedStamp *
                      kSunflowerSpacingMax + 1 < 0xFFFF,
              "a stamped distance must fit 16 bits");

// Eight 16-bit lanes, which GCC and Clang keep in one vector register.
typedef uint16_t Lanes __attribute__((vector_size(16)));
constexpr int kLanes = 8;

Lanes splat(uint16_t v) { return Lanes{v, v, v, v, v, v, v, v}; }

// Whether any of the n distances from `d` is above `limit`.
bool any_above(const uint16_t* d, unsigned n, uint16_t limit) {
  const Lanes top = splat(limit);
  Lanes above = {};
  unsigned i = 0;
  for (; i + kLanes <= n; i += kLanes) {
    Lanes v;
    std::memcpy(&v, d + i, sizeof v);
    above |= __builtin_convertvector(v > top, Lanes);
  }
  bool any = false;
  for (int k = 0; k < kLanes; ++k) any |= above[k] != 0;
  for (; i < n; ++i) any |= d[i] > limit;
  return any;
}

// Calls visit(x, y, d2) for each pixel of a width x height page that span()
// asks for, with d2 the squared distance from the pixel's centre to the
// nearest seed of a Vogel spiral centred on the page with `spacing` pixels
// between neighbours, in 1/256ths of a square pixel. span(y0, y1, &x0, &x1)
// is asked about each band of page rows y0..y1-1 in turn, before any visit,
// with x0..x1 set to the whole width, and may narrow it to the columns that
// need a distance; a band left with x0 >= x1 needs none.
//
// The seeds are sorted into rows of square buckets `spacing` pixels on a
// side, over the page and one bucket beyond each edge. No point is further
// than about 0.71 spacing from a seed, so a pixel's nearest seed is in its
// own bucket or one of the eight around it. Rather than measure all of
// those, about ten, from each pixel, each seed stamps its distance once on
// the pixels within kSeedStamp of it, bucket row by bucket row down the
// page, which is about three distances a pixel. A pixel that no seed reached
// (none has yet) is measured against the nine buckets around it instead, so
// the distance is the nearest seed's either way.
//
// Two passes over the spiral, one to count each bucket row's seeds and one
// to place them, so nothing but the seeds themselves is ever held, five
// bytes a seed, a sixth of a byte per pixel at the calibrated spacing, and a
// few bucket rows of distances. Only the rows next to a band that wants a
// distance keep their seeds, and a page that wants none is not seeded.
template <typename Span, typename Visit>
void for_each_seed_distance(unsigned width, unsigned height, unsigned spacing,
                            Span&& span, Visit&& visit) {
  const unsigned b = spacing;
  const unsigned q = kSeedSubpixel * b;  // a bucket's side, in 1/16 pixel
  const unsigned cols = (width + 2 * b + b - 1) / b;
  const unsigned rows = (height + 2 * b + b - 1) / b;

  // The page columns each bucket row wants, x0 and x1, and whether the
  // seeds of each reach a row that wants any; none of the two rows beyond
  // the page want one.
  std::vector<unsigned> want(2 * static_cast<size_t>(rows), 0);
  auto wants = [&](unsigned r) { return want[2 * r] < want[2 * r + 1]; };
  bool any = false;
  for (unsigned r = 1; r + 1 < rows; ++r) {
    const unsigned y0 = (r - 1) * b;  // the page rows in this bucket row
    unsigned x0 = 0;
    unsigned x1 = width;
    span(y0, std::min(height, y0 + b), &x0, &x1);
    if (x0 < x1) {
      want[2 * r] = x0;
      want[2 * r + 1] = x1;
      any = true;
    }
  }
  if (!any) return;
  std::vector<uint8_t> needed(rows, 0);
  for (unsigned r = 0; r < rows; ++r) {
    needed[r] = (r > 0 && wants(r - 1)) || wants(r) || (r + 1 < rows && wants(r + 1));
  }

  // Every seed gets the area of a hexagonal cell at this spacing,
  // sqrt(3)/2 * spacing^2, and Vogel's model gives each pi * c^2.
  const double c = spacing * std::sqrt(std::sqrt(3.0) / (2.0 * 3.14159265358979));
  const double cx = width / 2.0 + b;  // the centre, from the grid's corner
  const double cy = height / 2.0 + b;
  const double reach = std::hypot(cx, cy);  // to the grid's furthest corner
  const size_t seeds = static_cast<size_t>(std::ceil(reach * reach / (c * c)));

  // Seed n's place, in 1/16 pixel from the grid's corner, from cos and sin.
  auto exact = [&](size_t n, double* x, double* y) {
    const double r = c * std::sqrt(static_cast<double>(n) + 0.5);
    const double angle = static_cast<double>(n) * kGoldenAngle;
    *x = (cx + r * std::cos(angle)) * kSeedSubpixel;
    *y = (cy + r * std::sin(angle)) * kSeedSubpixel;
  };

  // The same places walked, at a fraction of the cost: the turn from seed to
  // seed is applied as a rotation, set right from cos and sin every 256
  // seeds. A walked place is never `slack` from the exact one, so when it is
  // further than that from a whole sixteenth of a pixel it rounds down to
  // the same sixteenth, and decides the bucket and the grid's edge alike;
  // the rest, one in a hundred or so, are placed exactly. The angle exact()
  // takes is n * turn rounded to a double, off by up to n * turn * 2^-53, as
  // is each anchor's, and 256 rotations add less than 2^-42 more; `slack` is
  // four times that at the grid's furthest corner, and 1/256 for the
  // arithmetic around it.
  const double slack =
      4.0 * kSeedSubpixel * reach *
          (static_cast<double>(seeds) * kGoldenAngle * 0x1p-52 + 0x1p-40) +
      0x1p-8;
  const double turn_cos = std::cos(kGoldenAngle);
  const double turn_sin = std::sin(kGoldenAngle);
  auto doubtful = [&](double v) {
    const double frac = v - std::floor(v);
    return frac < slack || frac > 1.0 - slack;
  };
  const size_t grid_w = static_cast<size_t>(cols) * q;
  const size_t grid_h = static_cast<size_t>(rows) * q;
  // Calls each(keep, row, x, y) for every seed, with its bucket row, its x
  // from the grid's corner and its y from its row's top, in 1/16 pixel, and
  // keep 1 if it is on the grid in a row whose seeds are needed, else 0. The
  // spiral visits the rows in no order a branch could predict, so a seed
  // to drop is passed on as well, for each() to drop without one.
  auto walk = [&](auto&& each) {
    double co = 1.0;
    double si = 0.0;
    for (size_t n = 0; n < seeds; ++n) {
      if (n % 256 == 0) {
        const double angle = static_cast<double>(n) * kGoldenAngle;
        co = std::cos(angle);
        si = std::sin(angle);
      } else {
        const double turned = co * turn_cos - si * turn_sin;
        si = si * turn_cos + co * turn_sin;
        co = turned;
      }
      const double r = c * std::sqrt(static_cast<double>(n) + 0.5);
      double x = (cx + r * co) * kSeedSubpixel;
      double y = (cy + r * si) * kSeedSubpixel;
      if (doubtful(x) || doubtful(y)) exact(n, &x, &y);
      const auto qx = static_cast<size_t>(std::max(x, 0.0));
      const auto qy = static_cast<size_t>(std::max(y, 0.0));
      const size_t row = std::min<size_t>(qy / q, rows - 1);
      const bool on = (x >= 0.0) & (y >= 0.0) & (qx < grid_w) & (qy < grid_h);
      each(static_cast<uint32_t>(on & (needed[row] != 0)), row,
           static_cast<uint32_t>(qx), static_cast<uint8_t>(qy - row * q));
    }
  };

  // Count, then turn the counts into each row's end, then place every seed
  // just below its row's end, which leaves each end at its row's start. A
  // seed to drop is placed in the spare slot after the last.
  std::vector<uint32_t> index(static_cast<size_t>(rows) + 1, 0);
  walk([&](uint32_t keep, size_t row, uint32_t, uint8_t) { index[row] += keep; });
  uint32_t total = 0;
  for (size_t i = 0; i < rows; ++i) {
    total += index[i];
    index[i] = total;
  }
  index[rows] = total;
  std::vector<uint8_t> seed_x = make_page_buffer((static_cast<size_t>(total) + 1) * 4);
  std::vector<uint8_t> seed_y = make_page_buffer(static_cast<size_t>(total) + 1);
  walk([&](uint32_t keep, size_t row, uint32_t gx, uint8_t ry) {
    const uint32_t at = index[row] - keep;
    index[row] = at;
    const uint32_t slot = keep ? at : total;
    store_u32(seed_x, slot, gx);
    seed_y[slot] = ry;
  });

  // Pixel centres in the seeds' units, from the grid's corner.
  const int bi = static_cast<int>(b);
  const int sub = static_cast<int>(kSeedSubpixel);
  auto centre = [&](int p) { return (p + bi) * sub + sub / 2; };

  // The nearest seed in the nine buckets around a pixel of bucket row `r0`.
  auto nearest = [&](unsigned x, unsigned y, unsigned r0) {
    const int px = centre(static_cast<int>(x));
    const int py = centre(static_cast<int>(y));
    const unsigned col = (x + b) / b;
    uint32_t best = UINT32_MAX;
    for (unsigned r = r0 - 1; r <= r0 + 1; ++r) {
      for (uint32_t i = index[r]; i < index[r + 1]; ++i) {
        const uint32_t sx = load_u32(seed_x, i);
        if (sx / q + 1 < col || sx / q > col + 1) continue;
        const int dx = static_cast<int>(sx) - px;
        const int dy = static_cast<int>(r * q + seed_y[i]) - py;
        best = std::min(best, static_cast<uint32_t>(dx * dx + dy * dy));
      }
    }
    return best;
  };

  // A seed's stamp is the square of `box` pixels on a side from the first
  // whose centre is within `stamp` of it along each axis: it holds every
  // pixel within `stamp` of the seed and reaches no further than the bucket
  // rows next to its own. Along either axis, the squared distances from the
  // seed to the centres it covers depend only on where in its pixel the seed
  // sits, so they are tabulated for each of the sixteen places, and any sum
  // beyond stamp^2 is stamped as `beyond`, which keeps every distance in 16
  // bits: only whether a pixel has a seed within `stamp` is ever asked of it.
  const int stamp = static_cast<int>(kSeedStamp * b);
  const uint32_t stamp2 = static_cast<uint32_t>(stamp * stamp);
  const auto beyond = static_cast<uint16_t>(stamp2 + 1);
  const int box = 2 * stamp / sub + 1;
  const int lanes = (box + kLanes - 1) / kLanes * kLanes;  // a stamp row, written
  std::vector<uint16_t> squares(static_cast<size_t>(sub) * lanes);
  for (int at = 0; at < sub; ++at) {
    for (int k = 0; k < lanes; ++k) {
      const int d = at - stamp + k * sub;
      squares[static_cast<size_t>(at * lanes + k)] = static_cast<uint16_t>(
          std::min(static_cast<uint32_t>(d * d), static_cast<uint32_t>(beyond)));
    }
  }

  // The distances of the bucket rows being stamped, in a ring of at least
  // three bucket rows of the grid, a bucket wider than the grid either side
  // and a stamp row's spare lanes to the right: the seeds of bucket row r
  // reach rows r-1 to r+1 only, so row r-1 is done once row r's seeds are in,
  // and its place in the ring is free for row r+2.
  unsigned ring = 1;
  while (ring < 3 * b) ring *= 2;
  const size_t stride = (static_cast<size_t>(cols) + 2) * b + kLanes;
  std::vector<uint16_t> dist(ring * stride);
  // Grid row gy, from grid column 0.
  auto line = [&](int gy) {
    return dist.data() + (static_cast<unsigned>(gy) & (ring - 1)) * stride + b;
  };

  // A bucket row's distances start out as none, 0xFFFF, beyond any stamp.
  auto open = [&](unsigned r) {
    if (!wants(r)) return;
    const unsigned y0 = (r - 1) * b;
    const unsigned y1 = std::min(height, y0 + b);
    for (unsigned y = y0; y < y1; ++y) {
      uint16_t* l = line(static_cast<int>(y + b)) + b;
      std::memset(l + want[2 * r], 0xFF, (want[2 * r + 1] - want[2 * r]) * sizeof *l);
    }
  };

  open(0);
  open(1);
  for (unsigned r = 0; r < rows; ++r) {
    if (r + 1 < rows) open(r + 1);
    // The page columns any of the rows this one's seeds reach wants.
    int lo = static_cast<int>(width);
    int hi = 0;
    for (unsigned n = r == 0 ? r : r - 1; n <= r + 1 && n < rows; ++n) {
      if (wants(n)) {
        lo = std::min(lo, static_cast<int>(want[2 * n]));
        hi = std::max(hi, static_cast<int>(want[2 * n + 1]));
      }
    }
    for (uint32_t i = index[r]; lo < hi && i < index[r + 1]; ++i) {
      const int sx = static_cast<int>(load_u32(seed_x, i));
      const int sy = static_cast<int>(r * q + seed_y[i]);
      const int gx = ceil_subpixel(sx - stamp - sub / 2);  // its grid columns
      if (gx - bi + box <= lo || gx - bi >= hi) continue;
      const int gy = ceil_subpixel(sy - stamp - sub / 2);  // and rows
      const int first = std::max(gy, 0);
      const int last = std::min(gy + box, static_cast<int>(rows * b));
      const uint16_t* across = squares.data() + (gx * sub + sub / 2 - sx + stamp) * lanes;
      const uint16_t* down = squares.data() + (gy * sub + sub / 2 - sy + stamp) * lanes;
      for (int g = first; g < last; ++g) {
        const uint16_t dy2 = down[g - gy];
        const Lanes add = splat(dy2);
        const Lanes limit = splat(static_cast<uint16_t>(beyond - dy2));
        const Lanes far = splat(beyond);
        uint16_t* l = line(g) + gx;
        for (int k = 0; k < lanes; k += kLanes) {
          Lanes dx2;
          Lanes d;
          std::memcpy(&dx2, across + k, sizeof dx2);
          std::memcpy(&d, l + k, sizeof d);
          const Lanes stamped = dx2 < limit ? dx2 + add : far;
          d = stamped < d ? stamped : d;
          std::memcpy(l + k, &d, sizeof d);
        }
      }
    }
    // No seed still to come reaches bucket row r-1: hand out its distances.
    const unsigned done = r - 1;
    if (r >= 2 && wants(done)) {
      const unsigned x0 = want[2 * done];
      const unsigned x1 = want[2 * done + 1];
      const unsigned y0 = (done - 1) * b;
      const unsigned y1 = std::min(height, y0 + b);
      for (unsigned y = y0; y < y1; ++y) {
        const uint16_t* l = line(static_cast<int>(y + b)) + b;
        // A row with a pixel no stamp reached is the rare one: the others go
        // without the branch to nearest(), which would cost them half again.
        if (!any_above(l + x0, x1 - x0, static_cast<uint16_t>(stamp2))) {
          for (unsigned x = x0; x < x1; ++x) visit(x, y, l[x]);
          continue;
        }
        for (unsigned x = x0; x < x1; ++x) {
          const uint32_t d = l[x];
          visit(x, y, d <= stamp2 ? d : nearest(x, y, done));
        }
      }
    }
  }
  release_page_buffer(seed_y);
  release_page_buffer(seed_x);
}

// Whether `v` is a grey, neither paper (0) nor solid (255): the two levels
// whose eight bits are all alike.
bool grey(uint8_t v) { return static_cast<uint8_t>(v + 1) > 1; }

// Whether any of the eight levels from `p` is a grey: each bit against the
// one above it, within each byte.
bool any_grey(const uint8_t* p) {
  uint64_t w;
  std::memcpy(&w, p, sizeof w);
  return ((w ^ (w >> 1)) & 0x7F7F7F7F7F7F7F7Full) != 0;
}

// The first grey of line[x, end), or `end` if there is none.
unsigned first_grey(const uint8_t* line, unsigned x, unsigned end) {
  while (x + 8 <= end && !any_grey(line + x)) x += 8;
  while (x < end && !grey(line[x])) ++x;
  return x;
}

// Just past the last grey of line[begin, end), or `begin` if there is none.
unsigned past_last_grey(const uint8_t* line, unsigned begin, unsigned end) {
  while (end >= begin + 8 && !any_grey(line + end - 8)) end -= 8;
  while (end > begin && !grey(line[end - 1])) --end;
  return end;
}

// The threshold for each squared seed distance at `spacing`: the share of a
// spiral's pixels nearer their seed than that, so a flat field of level v
// blackens v/255 of them. Measured on a spiral of 48 x 48 spacings, leaving
// out its first few rings, whose seeds are too few to sit like the rest; past
// the furthest any pixel there was, the threshold stays at 254, so a solid
// still blackens everything.
const std::vector<uint8_t>& sunflower_thresholds(unsigned spacing) {
  static thread_local std::map<unsigned, std::vector<uint8_t>> cache;
  const auto it = cache.find(spacing);
  if (it != cache.end()) return it->second;

  const size_t span = static_cast<size_t>(kSeedSubpixel) * kSeedSubpixel *
                          spacing * spacing + 1;  // up to a spacing away
  std::vector<uint32_t> count(span, 0);
  const unsigned side = 48 * spacing;
  const double middle = side / 2.0;
  const double inner = 4.0 * spacing;
  uint64_t total = 0;
  for_each_seed_distance(side, side, spacing,
                         [](unsigned, unsigned, unsigned*, unsigned*) {},
                         [&](unsigned x, unsigned y, uint32_t d2) {
                           const double dx = x + 0.5 - middle;
                           const double dy = y + 0.5 - middle;
                           if (dx * dx + dy * dy < inner * inner) return;
                           ++count[std::min<size_t>(d2, span - 1)];
                           ++total;
                         });
  std::vector<uint8_t> threshold(span);
  uint64_t nearer = 0;
  for (size_t i = 0; i < span; ++i) {
    threshold[i] = static_cast<uint8_t>(std::min<uint64_t>(254, 255 * nearer / total));
    nearer += count[i];
  }
  return cache.emplace(spacing, std::move(threshold)).first->second;
}

}  // namespace

void sunflower(uint8_t* toner, unsigned width, unsigned height,
               unsigned spacing) {
  if (width == 0 || height == 0) {
    return;
  }
  spacing = std::clamp(spacing, kSunflowerSpacingMin, kSunflowerSpacingMax);
  const std::vector<uint8_t>& thresholds = sunflower_thresholds(spacing);
  const uint8_t* const threshold = thresholds.data();
  const size_t last = thresholds.size() - 1;
  // Paper stays paper and solid stays solid at any distance (no threshold is
  // below 0 or above 254), so only the columns from a band's first grey to
  // its last need one: a page of text is mostly bands of bare paper.
  auto greys = [&](unsigned y0, unsigned y1, unsigned* x0, unsigned* x1) {
    unsigned lo = width;
    unsigned hi = 0;
    for (unsigned y = y0; y < y1; ++y) {
      const uint8_t* line = toner + static_cast<size_t>(y) * width;
      lo = first_grey(line, 0, lo);
      if (lo == width) continue;  // no grey in this row or any above it
      hi = past_last_grey(line, std::max(hi, lo), width);
    }
    *x0 = lo;
    *x1 = hi;
  };
  // By value: every pixel written through `toner` could otherwise be the
  // table's pointer, which would then be read again for the next one.
  for_each_seed_distance(width, height, spacing, greys,
                         [toner, width, threshold, last](unsigned x, unsigned y,
                                                         uint32_t d2) {
                           uint8_t& v = toner[static_cast<size_t>(y) * width + x];
                           v = v > threshold[std::min<size_t>(d2, last)] ? 255 : 0;
                         });
}

void bayer(uint8_t* toner, unsigned width, unsigned height, unsigned matrix) {
  if (width == 0 || height == 0) {
    return;
  }
  // The largest of 2, 4, 8 and 16 not above `matrix`, and its thresholds,
  // grown from [0] by M(2n) = [4M, 4M+2; 4M+3, 4M+1].
  unsigned n = 2;
  while (n < 16 && n * 2 <= matrix) {
    n *= 2;
  }
  std::vector<unsigned> m(1, 0);
  for (unsigned side = 1; side < n; side *= 2) {
    std::vector<unsigned> grown(static_cast<size_t>(side) * side * 4);
    for (unsigned y = 0; y < side * 2; ++y) {
      for (unsigned x = 0; x < side * 2; ++x) {
        static constexpr unsigned kQuadrant[2][2] = {{0, 2}, {3, 1}};
        grown[static_cast<size_t>(y) * side * 2 + x] =
            4 * m[static_cast<size_t>(y % side) * side + x % side] +
            kQuadrant[y / side][x / side];
      }
    }
    m.swap(grown);
  }
  // A pixel is black when its level is above its threshold's place among
  // the n*n: level * n^2 > (threshold + 1/2) * 255, in integers. 0 never
  // is, 255 always is, and a flat field of level v blackens v/255 of them
  // to the nearest of the n^2 + 1 steps.
  const unsigned levels = n * n;
  for (unsigned y = 0; y < height; ++y) {
    uint8_t* row = toner + static_cast<size_t>(y) * width;
    const unsigned* thresholds = m.data() + static_cast<size_t>(y % n) * n;
    for (unsigned x = 0; x < width; ++x) {
      row[x] = 2u * row[x] * levels > (2u * thresholds[x % n] + 1u) * 255u
                   ? 255
                   : 0;
    }
  }
}

namespace {

// A 45° clustered-dot screen tiles the raster exactly if the cell is the
// square spanned by the two device-pixel vectors (cell,cell) and
// (cell,-cell) -- both length cell*sqrt(2), perpendicular, so the tile is a
// square rotated 45° with no gaps or overlap. Substituting s = x+y, d = x-y
// turns that rotated square into an axis-aligned box: the vector (cell,cell)
// is s += 2*cell, and (cell,-cell) is d += 2*cell, so a pixel's position
// inside its cell is just (s mod 2*cell, d mod 2*cell). x+y and x-y always
// share parity, so only half of that (2*cell)^2 box is ever hit -- exactly
// the 2*cell*cell pixels the rotated cell actually contains.
//
// Ranking those pixels by distance from the cell centre and normalizing the
// rank into a 0..255 threshold gives an ordered-dither matrix: thresholding
// coverage against it grows a round dot outward from the centre as coverage
// rises, which is what "AM halftoning" means, while the rank-based (rather
// than raw-distance) threshold keeps exactly the right pixel count black at
// every coverage level.
class ClusteredDotScreen {
 public:
  // Build the 2k × 2k threshold LUT for a cell of radius `k` device pixels.
  explicit ClusteredDotScreen(unsigned k)
      : period_(2 * k), lut_(static_cast<size_t>(period_) * period_, 0) {
    struct Entry {
      unsigned s;     // x+y, modulo 2*cell
      unsigned d;     // x-y, modulo 2*cell
      long distsq;    // distance² from the cell centre
    };
    std::vector<Entry> entries;
    entries.reserve(static_cast<size_t>(period_) * k);
    const int c = static_cast<int>(k);
    for (unsigned s = 0; s < period_; ++s) {
      for (unsigned d = 0; d < period_; ++d) {
        if ((s ^ d) & 1u) {
          continue;  // x=(s+d)/2 needs s,d same parity.
        }
        const int ds = static_cast<int>(s) - c;
        const int dd = static_cast<int>(d) - c;
        entries.push_back(
            {s, d, static_cast<long>(ds) * ds + static_cast<long>(dd) * dd});
      }
    }
    std::sort(entries.begin(), entries.end(), [](const Entry& a, const Entry& b) {
      if (a.distsq != b.distsq) {
        return a.distsq < b.distsq;
      }
      if (a.s != b.s) {
        return a.s < b.s;
      }
      return a.d < b.d;
    });
    const size_t n = entries.size();
    for (size_t i = 0; i < n; ++i) {
      const Entry& e = entries[i];
      lut_[static_cast<size_t>(e.s) * period_ + e.d] =
          static_cast<uint8_t>((i * 256) / n);
    }
  }

  // Ordered-dither threshold at device pixel (x, y), 0..255.
  uint8_t threshold(int x, int y) const {
    const int p = static_cast<int>(period_);
    int s = (x + y) % p;
    if (s < 0) {
      s += p;
    }
    int d = (x - y) % p;
    if (d < 0) {
      d += p;
    }
    return lut_[static_cast<size_t>(s) * period_ + d];
  }

 private:
  unsigned period_;          // 2 * cell; s and d are taken modulo this
  std::vector<uint8_t> lut_;  // threshold at (s, d), row-major period_²
};

}  // namespace

void clustered_dot_45(uint8_t* toner, unsigned width, unsigned height,
                      unsigned cell) {
  if (width == 0 || height == 0) {
    return;
  }
  if (cell == 0) {
    cell = 1;
  }
  static thread_local std::unique_ptr<ClusteredDotScreen> screen;
  static thread_local unsigned screen_cell = 0;
  if (!screen || screen_cell != cell) {
    screen = std::make_unique<ClusteredDotScreen>(cell);
    screen_cell = cell;
  }
  for (unsigned y = 0; y < height; ++y) {
    uint8_t* row = toner + static_cast<size_t>(y) * width;
    for (unsigned x = 0; x < width; ++x) {
      const uint8_t th = screen->threshold(static_cast<int>(x), static_cast<int>(y));
      row[x] = (row[x] > th) ? 255 : 0;
    }
  }
}

}  // namespace sisterhl2030
