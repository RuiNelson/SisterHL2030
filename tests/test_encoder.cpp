// Copyright (C) 2026 Rui Nelson
// SPDX-License-Identifier: GPL-2.0-or-later

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <csignal>
#include <cstdlib>
#include <cstring>
#include <string>
#include <unistd.h>
#include <vector>

#include "encoder/halftone.h"
#include "encoder/job.h"
#include "encoder/line.h"

namespace {

int failures = 0;

// Count a failed assertion. The process still runs the rest of the suite.
void expect(bool cond, const char* msg) {
  if (!cond) {
    std::fprintf(stderr, "FAIL: %s\n", msg);
    ++failures;
  }
}

// Rewind and read the whole FILE* into a byte vector.
std::vector<uint8_t> slurp(FILE* f) {
  std::vector<uint8_t> out;
  std::fseek(f, 0, SEEK_SET);
  int c;
  while ((c = std::fgetc(f)) != EOF) {
    out.push_back(static_cast<uint8_t>(c));
  }
  return out;
}

// True if `needle` occurs as a byte sequence in `hay`.
bool contains(const std::vector<uint8_t>& hay, const char* needle) {
  const size_t n = std::strlen(needle);
  if (n == 0 || n > hay.size()) {
    return false;
  }
  const auto* p = reinterpret_cast<const char*>(hay.data());
  return std::search(p, p + hay.size(), needle, needle + n) != p + hay.size();
}

}  // namespace

// Black pixels in one packed MSB-first row of `width` bits.
int popcount_row(const uint8_t* packed, unsigned width) {
  unsigned n = 0;
  for (unsigned x = 0; x < width; ++x) {
    if (packed[x / 8] & static_cast<uint8_t>(0x80 >> (x % 8))) {
      ++n;
    }
  }
  return static_cast<int>(n);
}

int main() {
  using sisterhl2030::encode_line;
  using sisterhl2030::Job;
  using sisterhl2030::PageParams;
  using sisterhl2030::device_gray_to_toner;
  using sisterhl2030::device_k_to_toner;
  using sisterhl2030::atkinson;
  using sisterhl2030::pack_toner_row;
  using sisterhl2030::rgb_to_toner;

  {
    FILE* f = tmpfile();
    expect(f != nullptr, "tmpfile cancellation");
    if (f) {
      int rows = 0;
      auto next = [&](std::vector<uint8_t>& row) {
        ++rows;
        std::fill(row.begin(), row.end(), 0x55);
        return true;
      };
      Job job(f, "cancel before sending");
      expect(!job.encode_page(PageParams{}, 256, 8, next, [] { return true; }),
             "cancelled page reports cancellation");
      expect(rows == 0 && slurp(f).empty(), "cancelled buffered page writes no bytes");
      expect(job.finish(), "cancelled empty job can finish");
      expect(job.finish(), "finishing an already finished job is harmless");
      std::fclose(f);
    }
  }
  {
    FILE* f = tmpfile();
    expect(f != nullptr, "tmpfile mid-page cancellation");
    if (f) {
      int rows = 0;
      auto next = [&](std::vector<uint8_t>& row) {
        ++rows;
        std::fill(row.begin(), row.end(), 0x55);
        return true;
      };
      {
        Job job(f, "cancel mid-page");
        expect(!job.encode_page(PageParams{}, 512, 8, next, [&] { return rows >= 140; }),
               "cancellation stops the encoder between bands");
        expect(job.finish(), "cancelled partial job can finish");
      }
      const auto bytes = slurp(f);
      expect(rows == 140, "encoder stops pulling rows after cancellation");
      expect(!contains(bytes, "1030M\f"), "cancelled partial page is not ejected");
      std::fclose(f);
    }
  }
  {
    int descriptors[2];
    if (pipe(descriptors) == 0) {
      close(descriptors[0]);
      const auto old_handler = std::signal(SIGPIPE, SIG_IGN);
      FILE* f = fdopen(descriptors[1], "wb");
      expect(f != nullptr, "fdopen failing output");
      if (f) {
        {
          Job job(f, "broken transport");
          expect(!job.encode_page(PageParams{}, 1, 8,
                                  [](std::vector<uint8_t>& row) {
                                    std::fill(row.begin(), row.end(), 0x55);
                                    return true;
                                  }), "final page flush detects a broken output");
          expect(!job.finish(), "final envelope flush propagates the stream error");
        }
        std::fclose(f);
      } else {
        close(descriptors[1]);
      }
      std::signal(SIGPIPE, old_handler);
    } else {
      expect(false, "pipe failing output");
    }
  }

  {
    const unsigned w = 256;
    const unsigned h = 64;
    std::vector<uint8_t> toner(w * h, 128);
    atkinson(toner.data(), w, h);
    std::vector<uint8_t> packed((w + 7) / 8);
    int black = 0;
    for (unsigned y = 0; y < h; ++y) {
      pack_toner_row(toner.data() + y * w, w, packed.data());
      black += popcount_row(packed.data(), w);
    }
    const int total = static_cast<int>(w * h);
    expect(black > total / 5 && black < (total * 4) / 5,
           "mid-gray Atkinson is mixed, not a 50% hard threshold slab");
    std::vector<uint8_t> ramp(w);
    for (unsigned x = 0; x < w; ++x) {
      ramp[x] = rgb_to_toner(static_cast<uint8_t>(x), static_cast<uint8_t>(x),
                             static_cast<uint8_t>(x));
    }
    std::vector<uint8_t> ramp_page = ramp;
    ramp_page.resize(w * 8);
    for (unsigned y = 1; y < 8; ++y) {
      std::memcpy(ramp_page.data() + y * w, ramp.data(), w);
    }
    atkinson(ramp_page.data(), w, 8);
    int dark = 0, light = 0;
    for (unsigned y = 0; y < 8; ++y) {
      for (unsigned x = 0; x < 32; ++x) {
        if (ramp_page[y * w + x] >= 128) {
          ++dark;
        }
        if (ramp_page[y * w + (w - 32 + x)] >= 128) {
          ++light;
        }
      }
    }
    expect(dark > light * 2, "ramp keeps contrast (dark end much blacker)");
    expect(rgb_to_toner(255, 255, 255) == 0, "white RGB is no toner");
    expect(rgb_to_toner(0, 0, 0) == 255, "black RGB is full toner");
    {
      const int mid = rgb_to_toner(128, 128, 128);
      expect(mid > 40 && mid < 120,
             "sRGB mid-grey is a light-mid toner load, not ~75%");
      const int pastel = rgb_to_toner(162, 184, 229);
      expect(pastel > 45 && pastel < 110,
             "pastel blue keeps a visible dither, not ~10% toner");
    }
    expect(device_gray_to_toner(255) == 0, "DeviceGray 255 is white");
    expect(device_k_to_toner(0) == 0, "DeviceK 0 is white");
    expect(device_k_to_toner(255) == 255, "DeviceK 255 is black");
    expect(rgb_to_toner(255, 255, 0) < 100, "yellow is light, not solid black");
    {
      std::vector<uint8_t> t(64 * 48, 128);
      atkinson(t.data(), 64, 48);
      int black = 0;
      for (uint8_t v : t) {
        if (v >= 128) ++black;
      }
      expect(black == 1536, "streaming Atkinson matches full-buffer mid-grey");
    }
    {
      std::vector<uint8_t> t(17 * 9, 90);
      atkinson(t.data(), 17, 9);
      int black = 0;
      for (uint8_t v : t) {
        if (v >= 128) ++black;
      }
      expect(black == 44, "streaming Atkinson matches full-buffer grey-90");
    }
    {
      using sisterhl2030::clustered_dot_45;
      const unsigned w = 240;
      const unsigned h = 240;
      std::vector<uint8_t> white(w * h, 0);
      clustered_dot_45(white.data(), w, h);
      expect(std::all_of(white.begin(), white.end(),
                         [](uint8_t v) { return v == 0; }),
             "white input stays white through the 45° screen");

      std::vector<uint8_t> black(w * h, 255);
      clustered_dot_45(black.data(), w, h);
      expect(std::all_of(black.begin(), black.end(),
                         [](uint8_t v) { return v == 255; }),
             "solid black input stays solid through the 45° screen");

      std::vector<uint8_t> mid(w * h, 128);
      clustered_dot_45(mid.data(), w, h);
      int black_px = 0;
      for (uint8_t v : mid) {
        if (v >= 128) ++black_px;
      }
      const int total = static_cast<int>(w * h);
      expect(black_px > total / 5 && black_px < (total * 4) / 5,
             "mid-grey 45° screen is a mixed dot pattern, not a solid slab");

      // Same coverage fed through two different cell sizes should still
      // land near the same overall tone -- the screen ruling changes the
      // dot pitch, not the reproduced grey level.
      std::vector<uint8_t> mid_coarse(w * h, 128);
      clustered_dot_45(mid_coarse.data(), w, h, 6);
      int coarse_black = 0;
      for (uint8_t v : mid_coarse) {
        if (v >= 128) ++coarse_black;
      }
      expect(std::abs(coarse_black - black_px) < total / 10,
             "cell size changes dot pitch, not the reproduced grey level");
    }
    {
      using sisterhl2030::clustered_dot_45;
      using sisterhl2030::rgb_to_toner;
      const unsigned w = 256;
      const unsigned h = 64;
      std::vector<uint8_t> ramp(w);
      for (unsigned x = 0; x < w; ++x) {
        ramp[x] = rgb_to_toner(static_cast<uint8_t>(x), static_cast<uint8_t>(x),
                               static_cast<uint8_t>(x));
      }
      std::vector<uint8_t> ramp_page(static_cast<size_t>(w) * h);
      for (unsigned y = 0; y < h; ++y) {
        std::memcpy(ramp_page.data() + static_cast<size_t>(y) * w, ramp.data(), w);
      }
      clustered_dot_45(ramp_page.data(), w, h);
      int dark = 0, light = 0;
      for (unsigned y = 0; y < h; ++y) {
        for (unsigned x = 0; x < 32; ++x) {
          if (ramp_page[y * w + x] >= 128) ++dark;
          if (ramp_page[y * w + (w - 32 + x)] >= 128) ++light;
        }
      }
      expect(dark > light * 2,
             "45° screen ramp keeps contrast (dark end much blacker)");
    }
    {
      // Tiling correctness: the screen must repeat with period 2*cell in
      // both x and y, since that is the whole point of the (x+y, x-y)
      // lattice trick -- a bug there shows up as visible seams on paper.
      using sisterhl2030::clustered_dot_45;
      const unsigned cell = 6;
      const unsigned period = 2 * cell;
      const unsigned w = period * 5;
      const unsigned h = period * 5;
      std::vector<uint8_t> a(static_cast<size_t>(w) * h, 96);
      clustered_dot_45(a.data(), w, h, cell);
      bool periodic = true;
      for (unsigned y = 0; y < h - period && periodic; ++y) {
        for (unsigned x = 0; x < w - period; ++x) {
          if (a[y * w + x] != a[(y + period) * w + (x + period)]) {
            periodic = false;
            break;
          }
        }
      }
      expect(periodic, "45° screen tiles losslessly with period 2*cell");
    }
    {
      // Floyd-Steinberg: paper and solid untouched, a flat field keeps its
      // level, and a bigger dot is the same dither on a coarser grid, every
      // dot a solid square.
      using sisterhl2030::floyd_steinberg;
      const unsigned w = 120;
      const unsigned h = 90;
      auto black = [](const std::vector<uint8_t>& t) {
        return static_cast<int>(
            std::count_if(t.begin(), t.end(), [](uint8_t v) { return v >= 128; }));
      };
      std::vector<uint8_t> paper(w * h, 0);
      std::vector<uint8_t> solid(w * h, 255);
      floyd_steinberg(paper.data(), w, h);
      floyd_steinberg(solid.data(), w, h);
      expect(black(paper) == 0 && black(solid) == static_cast<int>(w * h),
             "Floyd-Steinberg leaves paper and solid alone");
      bool levels = true;
      for (int level : {13, 64, 128, 191, 242}) {
        std::vector<uint8_t> field(w * h, static_cast<uint8_t>(level));
        floyd_steinberg(field.data(), w, h);
        const float got = black(field) / static_cast<float>(w * h);
        levels = levels && std::abs(got - level / 255.0f) < 0.01f;
      }
      expect(levels, "Floyd-Steinberg keeps a flat field's level, highlights "
                     "and shadows included");
      std::vector<uint8_t> grey(w * h, 100);
      floyd_steinberg(grey.data(), w, h, 3);
      bool squares = true;
      for (unsigned y = 0; y < h; ++y) {
        for (unsigned x = 0; x < w; ++x) {
          squares = squares && grey[y * w + x] == grey[(y / 3 * 3) * w + x / 3 * 3];
        }
      }
      expect(squares, "a 3-pixel dot is drawn as a solid 3 x 3 square");
      expect(std::abs(black(grey) / static_cast<float>(w * h) - 100 / 255.0f) < 0.02f,
             "and the bigger dots still keep the level");
      std::vector<uint8_t> edge(7 * 5, 200);
      floyd_steinberg(edge.data(), 7, 5, 3);  // partial dots on two sides
      expect(std::all_of(edge.begin(), edge.end(),
                         [](uint8_t v) { return v == 0 || v == 255; }),
             "a page that is not a whole number of dots still dithers cleanly");
    }
    {
      // Bayer: an exact ordered screen. Each matrix tiles with its own
      // period, a flat field blackens its level to the nearest of the
      // matrix's steps, and an unlisted size falls to the one below.
      using sisterhl2030::bayer;
      bool tiles = true;
      bool levels = true;
      for (unsigned n : {2u, 4u, 8u, 16u}) {
        const unsigned w = n * 4;
        const unsigned h = n * 3;
        for (int level : {0, 37, 128, 200, 255}) {
          std::vector<uint8_t> field(static_cast<size_t>(w) * h,
                                     static_cast<uint8_t>(level));
          bayer(field.data(), w, h, n);
          int black = 0;
          for (unsigned y = 0; y < n; ++y) {
            for (unsigned x = 0; x < n; ++x) {
              if (field[y * w + x] >= 128) ++black;
            }
          }
          // The share of the n*n thresholds below the level.
          const float want = level / 255.0f;
          levels = levels && std::abs(black / static_cast<float>(n * n) - want) <=
                                 0.5f / (n * n) + 1e-6f;
          for (unsigned y = 0; y + n < h; ++y) {
            for (unsigned x = 0; x + n < w; ++x) {
              tiles = tiles && field[y * w + x] == field[(y + n) * w + x + n];
            }
          }
        }
      }
      expect(tiles, "Bayer tiles with the matrix's period");
      expect(levels, "Bayer blackens a flat field's level to its nearest step");
      std::vector<uint8_t> five(64 * 64, 90);
      std::vector<uint8_t> four(64 * 64, 90);
      bayer(five.data(), 64, 64, 5);
      bayer(four.data(), 64, 64, 4);
      expect(five == four, "a matrix of 5 is the matrix of 4");
    }
    {
      // Sunflower: round dots on a Vogel spiral. Paper and solid stay as
      // they are, a flat field blackens its level wherever it is on the page,
      // the dots are clustered, and the seeds' different places on the pixel
      // grid give nearly every level its own pixel count.
      using sisterhl2030::sunflower;
      const unsigned w = 600;
      const unsigned h = 420;
      auto black = [](const std::vector<uint8_t>& t) {
        return static_cast<int>(
            std::count_if(t.begin(), t.end(), [](uint8_t v) { return v >= 128; }));
      };
      std::vector<uint8_t> paper(w * h, 0);
      std::vector<uint8_t> solid(w * h, 255);
      sunflower(paper.data(), w, h);
      sunflower(solid.data(), w, h);
      expect(black(paper) == 0 && black(solid) == static_cast<int>(w * h),
             "Sunflower leaves paper and solid alone");
      bool levels = true;
      bool corners = true;
      for (unsigned spacing : {4u, 5u, 6u, 8u, 10u, 12u}) {
        for (int level : {8, 64, 128, 191, 247}) {
          std::vector<uint8_t> field(w * h, static_cast<uint8_t>(level));
          sunflower(field.data(), w, h, spacing);
          levels = levels &&
                   std::abs(black(field) / static_cast<float>(w * h) - level / 255.0f) <
                       0.01f;
          // A corner, far from the spiral's middle, holds its level too.
          int on = 0;
          for (unsigned y = 0; y < 120; ++y) {
            for (unsigned x = 0; x < 120; ++x) {
              on += field[y * w + x] >= 128;
            }
          }
          corners = corners &&
                    std::abs(on / (120.0f * 120.0f) - level / 255.0f) < 0.02f;
        }
      }
      expect(levels, "Sunflower keeps a flat field's level at every spacing");
      expect(corners, "and keeps it in the page's corners as in its middle");

      std::vector<uint8_t> light(w * h, 40);
      sunflower(light.data(), w, h);
      int lonely = 0;
      for (unsigned y = 1; y + 1 < h; ++y) {
        for (unsigned x = 1; x + 1 < w; ++x) {
          if (light[y * w + x] < 128) continue;
          lonely += light[y * w + x - 1] < 128 && light[y * w + x + 1] < 128 &&
                    light[(y - 1) * w + x] < 128 && light[(y + 1) * w + x] < 128;
        }
      }
      expect(lonely < black(light) / 20,
             "its highlight dots are clusters, not lone pixels");

      int distinct = 0;
      int previous = -1;
      bool stacked = true;
      for (int level = 0; level < 256; ++level) {
        std::vector<uint8_t> field(256 * 256, static_cast<uint8_t>(level));
        sunflower(field.data(), 256, 256);
        int on = 0;
        for (unsigned y = 0; y < 128; ++y) {
          for (unsigned x = 0; x < 128; ++x) {
            on += field[y * 256 + x] >= 128;
          }
        }
        stacked = stacked && on >= previous;
        distinct += on != previous;
        previous = on;
      }
      expect(stacked, "a darker level never blackens fewer pixels");
      expect(distinct >= 240,
             "128 pixels square of it tell nearly all 256 levels apart");

      std::vector<uint8_t> grey(w * h, 100);
      std::vector<uint8_t> again(w * h, 100);
      sunflower(grey.data(), w, h, 7);
      sunflower(again.data(), w, h, 7);
      expect(grey == again, "the same page dithers the same every time");
      std::vector<uint8_t> tiny(1 * 1, 200);
      std::vector<uint8_t> narrow(3 * 40, 200);
      sunflower(tiny.data(), 1, 1);
      sunflower(narrow.data(), 3, 40);
      expect(std::all_of(narrow.begin(), narrow.end(),
                         [](uint8_t v) { return v == 0 || v == 255; }) &&
                 (tiny[0] == 0 || tiny[0] == 255),
             "a page a few pixels wide still dithers cleanly");
      std::vector<uint8_t> wide(w * h, 90);
      std::vector<uint8_t> widest(w * h, 90);
      sunflower(wide.data(), w, h, 99);
      sunflower(widest.data(), w, h, 16);
      expect(wide == widest, "a spacing past 16 is 16");
    }
    {
      // Every screen's size setting: its calibrated size is one of its
      // sizes, a size is the nearest it has, and with_size leaves a screen
      // without one alone.
      using sisterhl2030::kScreens;
      using sisterhl2030::nearest_size;
      using sisterhl2030::with_size;
      bool sane = true;
      for (const sisterhl2030::ScreenCalibration* screen : kScreens) {
        const sisterhl2030::SizeSetting* s = screen->setting;
        if (!s) continue;
        sane = sane && s->count > 0 && s->count <= 8 &&
               std::find(s->values, s->values + s->count, s->calibrated) !=
                   s->values + s->count &&
               screen->size == s->calibrated &&
               std::is_sorted(s->values, s->values + s->count);
      }
      expect(sane, "every size setting lists its sizes in order, calibrated "
                   "one included");
      expect(sisterhl2030::kAtkinsonScreen.setting == nullptr &&
                 with_size(sisterhl2030::kAtkinsonScreen, 9).size == 0,
             "Atkinson has no size");
      expect(with_size(sisterhl2030::kAm45Screen, 99).size == 7 &&
                 with_size(sisterhl2030::kAm45Screen, 0).size == 3 &&
                 with_size(sisterhl2030::kAm45Screen, 6).size == 6,
             "a halftone cell is clamped to 3..7");
      expect(nearest_size(sisterhl2030::kBayerMatrixSetting, 5) == 4 &&
                 nearest_size(sisterhl2030::kBayerMatrixSetting, 6) == 4 &&
                 nearest_size(sisterhl2030::kBayerMatrixSetting, 7) == 8 &&
                 nearest_size(sisterhl2030::kBayerMatrixSetting, 99) == 16,
             "a Bayer matrix is the nearest listed, the smaller of two as near");
      expect(nearest_size(sisterhl2030::kSunflowerSeedSetting, 0) == 4 &&
                 nearest_size(sisterhl2030::kSunflowerSeedSetting, 7) == 6 &&
                 nearest_size(sisterhl2030::kSunflowerSeedSetting, 9) == 8 &&
                 nearest_size(sisterhl2030::kSunflowerSeedSetting, 99) == 12,
             "a seed spacing is the nearest listed, the smaller of two as near");
      char text[64];
      sisterhl2030::describe_halftone_cell(4, text, sizeof(text));
      expect(std::strcmp(text, "4 (106 lpi)") == 0, "a cell reads as its ruling");
      sisterhl2030::describe_bayer_matrix(8, text, sizeof(text));
      expect(std::strcmp(text, "8 \u00d7 8 (65 levels)") == 0,
             "a matrix reads as its side and levels");
      sisterhl2030::describe_dot(2, text, sizeof(text));
      expect(std::strcmp(text, "2 (300 dpi)") == 0, "a dot reads as its resolution");
      sisterhl2030::describe_seed_spacing(6, text, sizeof(text));
      expect(std::strcmp(text, "6 (100 lpi)") == 0,
             "a seed spacing reads as its ruling");
    }
    {
      // The device grid the halftone runs on. HQ1200 is the interesting one:
      // 1200 across the scan, still 600 down the page.
      using sisterhl2030::device_grid;
      expect(device_grid(300).dpi_x == 300 && device_grid(300).dpi_y == 300,
             "draft halftones on a 300x300 grid");
      expect(device_grid(600).dpi_x == 600 && device_grid(600).dpi_y == 600,
             "normal halftones on a 600x600 grid");
      expect(device_grid(1200).dpi_x == 1200 && device_grid(1200).dpi_y == 600,
             "HQ1200 halftones on a 1200x600 grid");
    }
    {
      // The page-buffer pair. On macOS release_page_buffer madvises the block
      // MADV_FREE_REUSABLE before freeing it and make_page_buffer madvises the
      // next one MADV_FREE_REUSE before writing to it, so a buffer handed back
      // out of libmalloc's large cache goes through both. Cycle it over the
      // 1 MB threshold that arms the advice and check nothing is lost: a
      // reused block still has to arrive fully zeroed and still has to hold
      // what is written to it.
      using sisterhl2030::make_page_buffer;
      using sisterhl2030::release_page_buffer;
      const size_t n = 4u << 20;
      bool sized = true, zeroed = true, kept = true, emptied = true;
      for (int pass = 0; pass < 3; ++pass) {
        std::vector<uint8_t> page = make_page_buffer(n);
        sized = sized && page.size() == n;
        zeroed = zeroed && std::all_of(page.begin(), page.end(),
                                       [](uint8_t v) { return v == 0; });
        const uint8_t mark = static_cast<uint8_t>(pass + 1);
        std::fill(page.begin(), page.end(), mark);
        kept = kept && page.front() == mark && page[n / 2] == mark &&
               page.back() == mark;
        release_page_buffer(page);
        emptied = emptied && page.empty() && page.capacity() == 0;
      }
      expect(sized, "make_page_buffer returns the requested size");
      expect(zeroed, "a page buffer arrives zeroed, reused block or not");
      expect(kept, "a page buffer holds what is written to it after reuse");
      expect(emptied, "release_page_buffer leaves the vector empty");
    }
    {
      using sisterhl2030::resample_to_grid;
      unsigned w = 8;
      unsigned h = 8;
      std::vector<uint8_t> page(64, 120);
      resample_to_grid(page, w, h, 600, sisterhl2030::device_grid(1200));
      expect(w == 16 && h == 8 && page.size() == 128,
             "600 dpi raster widens to the 1200x600 grid, height untouched");
      expect(page[0] == 120 && page[1] == 120,
             "widening replicates, it does not interpolate");

      w = 8;
      h = 8;
      page.assign(64, 120);
      resample_to_grid(page, w, h, 600, sisterhl2030::device_grid(300));
      expect(w == 4 && h == 4 && page.size() == 16,
             "600 dpi raster box-filters down to the 300 dpi grid");

      w = 8;
      h = 8;
      page.assign(64, 120);
      resample_to_grid(page, w, h, 600, sisterhl2030::device_grid(600));
      expect(w == 8 && h == 8, "a raster already on the grid is left alone");
    }
    {
      // The engine images less than the sheet, and the sheet is what CUPS
      // rasterises (Sister advertises 0.01 mm margins so the print dialog
      // cannot scale-to-fit). Sending the extra bytes overruns the band
      // decoder's line buffer and scanlines come back blank -- so these two
      // sizes are the ones the wire has to carry, and they are Brother's own:
      // its PPD's *ImageableArea is 18 pt left/right and 12 pt top/bottom,
      // and captures/official-hello-letter-600.bin is 6400 lines for Letter.
      using sisterhl2030::crop_to_imageable;
      using sisterhl2030::device_grid;
      const auto grid = device_grid(600);

      unsigned w = 5100;  // US Letter at 600 dpi, whole sheet
      unsigned h = 6600;
      std::vector<uint8_t> page(static_cast<size_t>(w) * h, 0);
      // Mark the centre so the crop can be shown to keep the content put.
      page[static_cast<size_t>(h / 2) * w + w / 2] = 200;
      crop_to_imageable(page, w, h, 21590, 27940, grid);
      expect(w == 4800 && h == 6400,
             "Letter crops to the engine's 4800x6400 imageable area");
      expect((w + 7) / 8 == 600, "Letter goes out at 600 bytes per line");
      expect(page.size() == static_cast<size_t>(w) * h,
             "the cropped buffer is resized to match");
      expect(page[static_cast<size_t>(h / 2) * w + w / 2] == 200,
             "the crop is centred, so the middle of the page does not move");

      w = 4960;  // A4 at 600 dpi, whole sheet
      h = 7015;
      page.assign(static_cast<size_t>(w) * h, 0);
      crop_to_imageable(page, w, h, 21000, 29700, grid);
      expect((w + 7) / 8 == 583,
             "A4 goes out at 583 bytes per line, as captures/sister-a4.bin does");
      expect(h == 6816, "A4 crops to 6816 lines");

      // Already inside the box, and no media size at all: both are no-ops,
      // so a correctly sized raster is never cropped twice.
      w = 4800;
      h = 6400;
      page.assign(static_cast<size_t>(w) * h, 0);
      crop_to_imageable(page, w, h, 21590, 27940, grid);
      expect(w == 4800 && h == 6400,
             "a page already at the imageable size is left alone");
      crop_to_imageable(page, w, h, 0, 0, grid);
      expect(w == 4800 && h == 6400,
             "no media size means no crop, not a crop to nothing");
    }
    {
      // The darkness model. What matters is not the exact numbers -- those
      // move with kAtkinsonSuppressionUm -- but that the shape is right:
      // white, mid and solid are fixed points, the minority phase is pushed
      // toward the majority one in BOTH directions, a finer grid suffers
      // more than a coarse one, and a clustered screen with its far shorter
      // boundary suffers least.
      using sisterhl2030::DotTransfer;
      using sisterhl2030::dot_transfer_lut;
      using sisterhl2030::pixel_um;
      using sisterhl2030::contrast_gain;
      using sisterhl2030::printed_coverage;

      using sisterhl2030::Algorithm;
      auto grid_transfer = [](int dpi_x, int dpi_y, Algorithm algorithm,
                              unsigned size = 1) {
        DotTransfer dt;
        dt.pixel_w_um = pixel_um(dpi_x);
        dt.pixel_h_um = pixel_um(dpi_y);
        dt.suppression_um = sisterhl2030::kAtkinsonSuppressionUm;
        dt.algorithm = algorithm;
        dt.size = size;
        return dt;
      };
      const DotTransfer at300 = grid_transfer(300, 300, Algorithm::kAtkinson);
      const DotTransfer at600 = grid_transfer(600, 600, Algorithm::kAtkinson);
      const DotTransfer am600 = grid_transfer(600, 600, Algorithm::kAm45, 4);
      // Floyd-Steinberg's 2-pixel dots at 600 dpi have exactly the edge of a
      // 1-pixel pattern at 300; Bayer's single pixels, Atkinson's.
      const DotTransfer fs600 =
          grid_transfer(600, 600, Algorithm::kFloydSteinberg, 1);
      const DotTransfer fs600_dot2 =
          grid_transfer(600, 600, Algorithm::kFloydSteinberg, 2);
      const DotTransfer bayer600 = grid_transfer(600, 600, Algorithm::kBayer, 8);
      // Sunflower's seeds 6 apart have the area of AM45's cell of 4 to within
      // a few per cent, so as much edge; a closer spacing has more.
      const DotTransfer sun600 = grid_transfer(600, 600, Algorithm::kSunflower, 6);
      const DotTransfer sun600_4 =
          grid_transfer(600, 600, Algorithm::kSunflower, 4);
      expect(std::abs(contrast_gain(sun600) / contrast_gain(am600) - 1.0f) < 0.02f,
             "Sunflower's calibrated dots have as much edge as AM45's");
      expect(contrast_gain(sun600_4) > contrast_gain(sun600) &&
                 contrast_gain(sun600) < contrast_gain(at600),
             "closer seeds have more edge, and clustered dots less than pixels");
      expect(std::abs(contrast_gain(fs600) - contrast_gain(at600)) < 1e-6f &&
                 std::abs(contrast_gain(bayer600) - contrast_gain(at600)) < 1e-6f,
             "single-pixel dots suffer alike, whichever dither placed them");
      expect(std::abs(contrast_gain(fs600_dot2) - contrast_gain(at300)) < 1e-6f,
             "a 2-pixel dot at 600 dpi has the edge of a pixel at 300");

      expect(printed_coverage(at600, 0.0f) == 0.0f,
             "paper prints as paper however hard the engine suppresses");
      expect(printed_coverage(at600, 1.0f) == 1.0f,
             "and a solid has no minority phase to suppress");
      expect(std::abs(printed_coverage(at600, 0.5f) - 0.5f) < 0.01f,
             "mid-tone is the fixed point the suppression turns around");
      expect(printed_coverage(at600, 0.25f) < 0.25f,
             "isolated black dots do not develop, so highlights lose ink");
      expect(printed_coverage(at600, 0.75f) > 0.75f,
             "isolated white holes fill in, so shadows gain it");
      expect(printed_coverage(at600, 0.25f) < printed_coverage(at300, 0.25f),
             "a finer grid is more boundary, so it suffers more");
      expect(printed_coverage(am600, 0.25f) > printed_coverage(at600, 0.25f),
             "one clustered blob suffers less than the same area scattered");
      expect(contrast_gain(at600) > contrast_gain(at300),
             "and that shows up directly as a higher contrast gain");

      const std::vector<uint8_t> lut600 = dot_transfer_lut(at600);
      const std::vector<uint8_t> lut300 = dot_transfer_lut(at300);
      expect(lut600.size() == 256, "the transfer table covers every level");
      expect(lut600[0] == 0 && lut600[255] == 255,
             "white and solid are asked for unchanged");
      expect(dot_transfer_lut(am600)[255] == 255 && dot_transfer_lut(am600)[0] == 0,
             "and the same holds for the clustered screen");
      // Mid-tone is the fixed point, so the interesting asymmetry is at the
      // ends: ask for more in the highlights, less in the shadows.
      expect(lut600[64] > 64, "reaching 25 %% on paper asks for more than 25 %%");
      expect(lut600[191] < 191, "and reaching 75 %% asks for less than 75 %%");
      expect(lut600[64] > lut300[64],
             "the finer grid has to ask for more to land in the same place");
      bool monotone = true;
      for (int i = 1; i < 256; ++i) {
        if (lut600[static_cast<size_t>(i)] < lut600[static_cast<size_t>(i - 1)]) {
          monotone = false;
        }
      }
      expect(monotone, "the transfer table never doubles back");

      // The screen's own flat-field response, which the table also inverts.
      using sisterhl2030::screen_response;
      const std::vector<uint8_t>& fm = screen_response(Algorithm::kAtkinson, 4);
      const std::vector<uint8_t>& am = screen_response(Algorithm::kAm45, 4);
      expect(fm.size() == 256 && am.size() == 256, "the screen response covers every level");
      expect(fm[0] == 0 && fm[255] == 255 && am[0] == 0 && am[255] == 255,
             "both screens leave paper and solid alone");
      int am_worst = 0;
      for (int i = 0; i < 256; ++i) {
        am_worst = std::max(am_worst,
                            std::abs(static_cast<int>(am[static_cast<size_t>(i)]) - i));
      }
      // cell=4 gives 32 gray levels, so ~8/255 of quantisation is the floor.
      expect(am_worst <= 10, "an ordered screen blackens what it was asked for");
      expect(&screen_response(Algorithm::kAtkinson, 1) == &fm,
             "Atkinson has no size, so every size shares one table");
      expect(fm[26] == 0, "Atkinson drops a flat 10 %% field entirely");
      // Floyd-Steinberg passes all its error on and Bayer is ordered, so
      // both blacken very nearly what they are asked for; Bayer 8 x 8 has
      // 65 levels, so ~2/255 of quantisation is its floor.
      for (unsigned dot : {1u, 2u, 3u}) {
        const std::vector<uint8_t>& fs =
            screen_response(Algorithm::kFloydSteinberg, dot);
        int fs_worst = 0;
        for (int i = 0; i < 256; ++i) {
          fs_worst = std::max(
              fs_worst, std::abs(static_cast<int>(fs[static_cast<size_t>(i)]) - i));
        }
        expect(fs_worst <= 6, "Floyd-Steinberg keeps a flat field's level, at any dot");
      }
      for (unsigned spacing : {4u, 6u, 12u}) {
        const std::vector<uint8_t>& sun =
            screen_response(Algorithm::kSunflower, spacing);
        int sun_worst = 0;
        for (int i = 0; i < 256; ++i) {
          sun_worst = std::max(
              sun_worst, std::abs(static_cast<int>(sun[static_cast<size_t>(i)]) - i));
        }
        expect(sun_worst <= 4,
               "Sunflower blackens what it was asked for, even at its middle");
      }
      const std::vector<uint8_t>& by = screen_response(Algorithm::kBayer, 8);
      int by_worst = 0;
      for (int i = 0; i < 256; ++i) {
        by_worst = std::max(
            by_worst, std::abs(static_cast<int>(by[static_cast<size_t>(i)]) - i));
      }
      expect(by_worst <= 3, "Bayer blackens what it was asked for, to its levels");
      expect(fm[230] == 255, "Atkinson takes a flat 90 %% field to solid");
      expect(fm[160] > 160, "Atkinson gains contrast above mid-grey");

      // Round trip over the range the screen can actually reproduce -- the
      // clipped ends are a property of Atkinson, not something to invert away.
      int worst = 0;
      for (int target = 30; target <= 200; target += 5) {
        const float got = sisterhl2030::paper_coverage(
            at600, lut600[static_cast<size_t>(target)] / 255.0f);
        const int err = std::abs(static_cast<int>(std::lround(got * 255.0f)) -
                                 target);
        worst = std::max(worst, err);
      }
      expect(worst <= 4, "inverting the model reproduces the requested tone");

      // The two screens are calibrated independently: AM45 was judged right
      // on paper as it is, so its table must be an exact identity on every
      // grid and in both ECONOMODE states. Nothing anyone does to the
      // Atkinson constants can move a single AM45 pixel, and this is the
      // assertion that keeps it that way.
      using sisterhl2030::engine_transfer;
      bool am45_identity = true;
      for (int res : {300, 600, 1200}) {
        const std::vector<uint8_t> table = dot_transfer_lut(engine_transfer(
            sisterhl2030::kAm45Screen, sisterhl2030::device_grid(res)));
        for (int i = 0; i < 256; ++i) {
          if (table[static_cast<size_t>(i)] != i) {
            am45_identity = false;
          }
        }
      }
      expect(am45_identity, "AM45 asks for exactly what it was given");
      bool sunflower_identity = true;
      for (int res : {300, 600, 1200}) {
        for (unsigned spacing : {4u, 6u, 12u}) {
          const std::vector<uint8_t> table = dot_transfer_lut(engine_transfer(
              sisterhl2030::with_size(sisterhl2030::kSunflowerScreen, spacing),
              sisterhl2030::device_grid(res)));
          for (int i = 0; i < 256; ++i) {
            sunflower_identity = sunflower_identity && table[static_cast<size_t>(i)] == i;
          }
        }
      }
      expect(sunflower_identity,
             "Sunflower starts from AM45's calibration: no correction at all");
      expect(dot_transfer_lut(engine_transfer(
                 sisterhl2030::kAtkinsonScreen,
                 sisterhl2030::device_grid(600)))[128] != 128,
             "and Atkinson does not, so the two really are separate");
      // print-style is chosen per job, so every keyword the printer
      // application advertises must find its own screen, and nothing else
      // may find one -- an unknown or missing value falls back to the default.
      expect(sisterhl2030::screen_for_style("pencil") ==
                 &sisterhl2030::kAtkinsonScreen,
             "print-style=pencil prints with Atkinson");
      expect(sisterhl2030::screen_for_style("newspaper") ==
                 &sisterhl2030::kAm45Screen,
             "print-style=newspaper prints with AM45");
      expect(sisterhl2030::screen_for_style("floyd-steinberg") ==
                     &sisterhl2030::kFloydSteinbergScreen &&
                 sisterhl2030::screen_for_style("bayer") ==
                     &sisterhl2030::kBayerScreen,
             "floyd-steinberg and bayer print with their own screens");
      expect(sisterhl2030::screen_for_style("sunflower") ==
                 &sisterhl2030::kSunflowerScreen,
             "print-style=sunflower prints with Sunflower");
      expect(sisterhl2030::screen_for_style("Pencil") == nullptr &&
                 sisterhl2030::screen_for_style("") == nullptr &&
                 sisterhl2030::screen_for_style(nullptr) == nullptr,
             "anything else names no screen");
      expect(&sisterhl2030::kDefaultScreen == &sisterhl2030::kSunflowerScreen,
             "a printer with no stored style prints with Sunflower");

      // The user's ink curve: identity untouched, and every legal setting
      // keeps zero at zero, hits its two points and never inverts a ramp.
      using sisterhl2030::InkCurve;
      using sisterhl2030::ink_curve_lut;
      const std::vector<uint8_t> untouched = ink_curve_lut(InkCurve{});
      bool identity = true;
      for (int i = 0; i < 256; ++i) {
        identity = identity && untouched[static_cast<size_t>(i)] == i;
      }
      expect(identity, "the default ink curve changes nothing");
      bool shaped = true;
      for (int saturation : {200, 605, 1000}) {
        for (int mid = 5; mid < saturation; mid += 35) {
          const std::vector<uint8_t> t = ink_curve_lut(InkCurve{mid, saturation});
          shaped = shaped && t[0] == 0 &&
                   std::abs(t[255] - std::lround(saturation * 0.255)) <= 1 &&
                   std::abs(t[128] - std::lround(mid * 0.255)) <= 2;
          for (size_t i = 1; i < 256; ++i) {
            shaped = shaped && t[i] >= t[i - 1];
          }
        }
      }
      expect(shaped, "every ink curve starts at 0, passes its mid point, ends "
                     "at its saturation point and only rises");
      expect(ink_curve_lut(InkCurve{505, 1000})[128] > untouched[128],
             "half a percent more mid point asks for more ink at mid-grey");
      expect(!sisterhl2030::ink_curve_valid(InkCurve{600, 600}) &&
                 !sisterhl2030::ink_curve_valid(InkCurve{0, 1000}) &&
                 !sisterhl2030::ink_curve_valid(InkCurve{500, 1001}) &&
                 ink_curve_lut(InkCurve{700, 400}) == untouched,
             "a mid point not below the saturation point is refused, as the "
             "identity");
      const InkCurve line = sisterhl2030::drawable_ink_curve(InkCurve{700, 400});
      expect(line.saturation_point == 400 && line.mid_point == 200 &&
                 sisterhl2030::drawable_ink_curve(InkCurve{300, 800}).mid_point ==
                     300 &&
                 sisterhl2030::drawable_ink_curve(InkCurve{5, 1})
                         .saturation_point ==
                     sisterhl2030::kInkSaturationPointDefault,
             "an undrawable curve becomes a straight line to its saturation "
             "point");
      const std::vector<uint8_t> darker = ink_curve_lut(InkCurve{300, 800});
      const std::vector<uint8_t> transfer = dot_transfer_lut(engine_transfer(
          sisterhl2030::kAtkinsonScreen, sisterhl2030::device_grid(600)));
      const std::vector<uint8_t> both =
          sisterhl2030::compose_luts(darker, transfer);
      expect(both[200] == transfer[darker[200]] &&
                 sisterhl2030::compose_luts(untouched, transfer) == transfer,
             "the ink curve runs before the calibrated transfer");

      // ECONOMODE is the printer's business, not the halftone's: it must not
      // reach the darkness model at all. DotTransfer no longer has a term for
      // it, so the check that keeps it out is that one grid gives one curve --
      // draft and normal share the ECONOMODE flag but differ here purely by
      // geometry, and nothing in the model can tell whether the flag is set.
      using sisterhl2030::ink_limit;
      const std::vector<uint8_t> draft_lut =
          dot_transfer_lut(engine_transfer(sisterhl2030::kAtkinsonScreen,
                                           sisterhl2030::device_grid(300)));
      const std::vector<uint8_t> normal_lut =
          dot_transfer_lut(engine_transfer(sisterhl2030::kAtkinsonScreen,
                                           sisterhl2030::device_grid(600)));
      const std::vector<uint8_t> fine_lut =
          dot_transfer_lut(engine_transfer(sisterhl2030::kAtkinsonScreen,
                                           sisterhl2030::device_grid(1200)));
      expect(draft_lut != normal_lut,
             "the grid alone separates the modes, with no ECONOMODE term");

      // The ink limit: draft and normal cap at 80 % of black, fine at 90 %,
      // and the cap binds the top of the table rather than scaling it.
      auto peak = [](const std::vector<uint8_t>& t) {
        return *std::max_element(t.begin(), t.end());
      };
      expect(peak(draft_lut) == 204 && peak(normal_lut) == 204,
             "draft and normal never ask for more than 80 %% of black");
      expect(peak(fine_lut) == 230, "and fine stops at 90 %%");
      expect(ink_limit(sisterhl2030::kAm45Screen,
                       sisterhl2030::device_grid(600)) == 1.0f &&
                 ink_limit(sisterhl2030::kAm45Screen,
                           sisterhl2030::device_grid(1200)) == 1.0f,
             "while AM45 is uncapped, as it was judged on paper");
    }
  }

  // White line compresses to a single 0xFF.
  const std::vector<uint8_t> white(16, 0);
  const auto blank = encode_line(white);
  expect(blank.size() == 1 && blank[0] == 0xFF, "white line is 0xFF");

  // Absolute encoding of a non-white line starts with edit count 1.
  std::vector<uint8_t> black(16, 0xFF);
  const auto abs = encode_line(black);
  expect(!abs.empty() && abs[0] == 1, "absolute line edit count is 1");

  // Identical delta should produce zero edits (empty payload after count).
  const auto delta_same = encode_line(black, black);
  expect(delta_same.size() == 1 && delta_same[0] == 0,
         "unchanged line has zero edits");

  // A full white page must still carry PJL + mode 1030 + form feed.
  char tmpl[] = "/tmp/sisterhl2030-test-XXXXXX";
  const int fd = mkstemp(tmpl);
  expect(fd >= 0, "mkstemp");
  FILE* f = fd >= 0 ? fdopen(fd, "w+b") : nullptr;
  expect(f != nullptr, "fdopen");
  if (f) {
    const int width_bytes = 8;
    const int height = 4;
    int row = 0;
    auto next = [&](std::vector<uint8_t>& buf) {
      if (row >= height) {
        return false;
      }
      std::fill(buf.begin(), buf.end(), 0);
      ++row;
      return true;
    };
    {
      Job job(f, "test page");
      PageParams p;
      job.encode_page(p, height, width_bytes, next);
      expect(job.pages() == 1, "one page encoded");
    }
    const auto bytes = slurp(f);
    std::fclose(f);
    std::remove(tmpl);

    expect(!bytes.empty() && bytes[0] == 0x1b, "starts with UEL ESC");
    expect(contains(bytes, "\033%-12345X@PJL\n"), "UEL + PJL");
    expect(contains(bytes, "@PJL SET RAS1200MODE = OFF\n"), "ras1200 off");
    expect(contains(bytes, "@PJL SET RESOLUTION = 600\n"), "resolution");
    expect(contains(bytes, "@PJL SET ECONOMODE = OFF\n"), "economode off by default");
    expect(contains(bytes, "@PJL SET MEDIATYPE = REGULAR\n"), "media");
    expect(contains(bytes, "@PJL ENTER LANGUAGE = PCL\n"), "enter PCL");
    expect(contains(bytes, "\033&l1h1001H"), "tray 1 command");
    expect(contains(bytes, "\033*b1030m"), "mode 1030");
    expect(contains(bytes, "1030M"), "leave mode 1030");
    expect(!contains(bytes, "@PJL JOB NAME="), "no JOB NAME");
    expect(!contains(bytes, "@PJL EOJ"), "no EOJ");
    expect(std::find(bytes.begin(), bytes.end(), static_cast<uint8_t>('\f')) !=
               bytes.end(),
           "form feed");
    expect(std::find(bytes.begin(), bytes.end(), static_cast<uint8_t>(0xFF)) !=
               bytes.end(),
           "white-line 0xFF in stream");
  }

  {
    char econo_tmpl[] = "/tmp/sisterhl2030-econo-XXXXXX";
    const int efd = mkstemp(econo_tmpl);
    expect(efd >= 0, "mkstemp economode");
    FILE* ef = efd >= 0 ? fdopen(efd, "w+b") : nullptr;
    expect(ef != nullptr, "fdopen economode");
    if (ef) {
      int row = 0;
      auto next = [&](std::vector<uint8_t>& buf) {
        if (row >= 2) {
          return false;
        }
        std::fill(buf.begin(), buf.end(), 0);
        ++row;
        return true;
      };
      {
        Job job(ef, "econo");
        PageParams p;
        p.economode = true;
        job.encode_page(p, 2, 8, next);
      }
      const auto bytes = slurp(ef);
      std::fclose(ef);
      std::remove(econo_tmpl);
      expect(contains(bytes, "@PJL SET ECONOMODE = ON\n"),
             "economode on sets PJL ECONOMODE");
      expect(!contains(bytes, "@PJL SET ECONOMODE = OFF\n"),
             "economode on does not also emit OFF");
    }
  }

  {
    char hq_tmpl[] = "/tmp/sisterhl2030-hq-XXXXXX";
    const int hfd = mkstemp(hq_tmpl);
    expect(hfd >= 0, "mkstemp hq1200");
    FILE* hf = hfd >= 0 ? fdopen(hfd, "w+b") : nullptr;
    expect(hf != nullptr, "fdopen hq1200");
    if (hf) {
      int row = 0;
      auto next = [&](std::vector<uint8_t>& buf) {
        if (row >= 2) {
          return false;
        }
        std::fill(buf.begin(), buf.end(), 0);
        ++row;
        return true;
      };
      {
        Job job(hf, "hq");
        PageParams p;
        p.resolution = 1200;
        job.encode_page(p, 2, 8, next);
      }
      const auto bytes = slurp(hf);
      std::fclose(hf);
      std::remove(hq_tmpl);
      expect(contains(bytes, "@PJL SET RAS1200MODE = TRUE\n"),
             "HQ1200 sets RAS1200MODE TRUE");
      expect(contains(bytes, "@PJL SET RESOLUTION = 600\n"),
             "HQ1200 still sets RESOLUTION 600");
    }
  }

  auto encode_params = [](const PageParams& p, const char* tmpl_base,
                          std::vector<uint8_t>* out) {
    char tmpl[64];
    std::snprintf(tmpl, sizeof(tmpl), "%s", tmpl_base);
    const int fd = mkstemp(tmpl);
    expect(fd >= 0, "mkstemp tray");
    FILE* f = fd >= 0 ? fdopen(fd, "w+b") : nullptr;
    expect(f != nullptr, "fdopen tray");
    if (!f) {
      return;
    }
    int row = 0;
    auto next = [&](std::vector<uint8_t>& buf) {
      if (row >= 2) {
        return false;
      }
      std::fill(buf.begin(), buf.end(), 0);
      ++row;
      return true;
    };
    {
      Job job(f, "tray");
      job.encode_page(p, 2, 8, next);
    }
    *out = slurp(f);
    std::fclose(f);
    std::remove(tmpl);
  };

  {
    PageParams p;
    p.sourcetray = "MANUAL";
    std::vector<uint8_t> bytes;
    encode_params(p, "/tmp/sisterhl2030-manual-XXXXXX", &bytes);
    expect(contains(bytes, "\033&l2H"), "manual feed is ESC &l2H");
    expect(!contains(bytes, "\033&l1h1001H"), "manual feed is not tray 1");
  }

  {
    PageParams p;
    p.mediatype = "ENVELOPES";
    std::vector<uint8_t> bytes;
    encode_params(p, "/tmp/sisterhl2030-env-XXXXXX", &bytes);
    expect(contains(bytes, "\033&l3H"),
           "envelope auto-selects manual envelope feed");
    expect(!contains(bytes, "\033&l1h1001H"), "envelope is not tray 1");
  }

  {
    PageParams p;
    p.mediatype = "THICK";
    std::vector<uint8_t> bytes;
    encode_params(p, "/tmp/sisterhl2030-thick-XXXXXX", &bytes);
    expect(contains(bytes, "\033&l2H"), "thick stock auto-selects manual feed");
  }

  {
    char d_tmpl[] = "/tmp/sisterhl2030-draft-XXXXXX";
    const int dfd = mkstemp(d_tmpl);
    expect(dfd >= 0, "mkstemp draft");
    FILE* df = dfd >= 0 ? fdopen(dfd, "w+b") : nullptr;
    expect(df != nullptr, "fdopen draft");
    if (df) {
      int row = 0;
      auto next = [&](std::vector<uint8_t>& buf) {
        if (row >= 2) {
          return false;
        }
        std::fill(buf.begin(), buf.end(), 0);
        ++row;
        return true;
      };
      {
        Job job(df, "draft");
        PageParams p;
        p.resolution = 300;
        job.encode_page(p, 2, 8, next);
      }
      const auto bytes = slurp(df);
      std::fclose(df);
      std::remove(d_tmpl);
      expect(contains(bytes, "@PJL SET RAS1200MODE = OFF\n"),
             "300 dpi leaves RAS1200 off");
      expect(contains(bytes, "@PJL SET RESOLUTION = 300\n"),
             "draft sets RESOLUTION 300");
    }
  }

  // Greys must survive the colour path untouched: the laser curve was tuned
  // against the grey rasters macOS produces, and device_gray_to_toner routes
  // through rgb_to_toner.
  for (int v = 0; v <= 255; v += 17) {
    const uint8_t g = static_cast<uint8_t>(v);
    expect(sisterhl2030::rgb_to_toner(g, g, g) ==
               sisterhl2030::device_gray_to_toner(g),
           "neutral grey is unchanged by the colour path");
  }
  // Saturated colour must not slam to near-solid coverage.
  expect(sisterhl2030::rgb_to_toner(255, 0, 0) < 128,
         "pure red stays below half coverage");
  // ... but it must not vanish into the paper either. Luminance alone puts
  // yellow at 3 % coverage, which prints as nothing; the chroma floor is what
  // keeps a saturated colour distinguishable from bare paper.
  const int floor8 =
      static_cast<int>(std::lround(sisterhl2030::kChromaFloor * 255.0f));
  for (auto c : {std::array<uint8_t, 3>{255, 255, 0},
                 std::array<uint8_t, 3>{0, 255, 255},
                 std::array<uint8_t, 3>{0, 255, 0}}) {
    expect(sisterhl2030::rgb_to_toner(c[0], c[1], c[2]) >= floor8 - 1,
           "a fully saturated colour reaches the chroma floor");
  }
  expect(sisterhl2030::rgb_to_toner(255, 255, 0) < 100,
         "yellow is lifted off the paper, not turned into a dark grey");
  // The knee is calibrated, not chosen: on the white-to-green ramp the density
  // that used to need full strength was wanted by 8.5 % of the way along, and
  // 8.5 % saturation is (233,255,233). Pin it -- this number came off paper.
  {
    const uint8_t pale_green = sisterhl2030::rgb_to_toner(233, 255, 233);
    expect(pale_green >= 30 && pale_green <= 40,
           "8.5 %% saturation carries the coverage the print asked for");
  }
  // And pin what that costs, so it cannot surprise anyone later: saturation is
  // all the floor knows, so a warm near-white gets lifted just as far as a
  // pale green does. Raise kChromaKnee toward 1 to give that back.
  expect(sisterhl2030::rgb_to_toner(255, 250, 240) > 20,
         "the knee cannot tell a pale tint from a pale colour");
  expect(sisterhl2030::rgb_to_toner(0, 0, 0) == 255, "black is full toner");
  expect(sisterhl2030::rgb_to_toner(255, 255, 255) == 0, "white is no toner");

  // A flat mid-grey must come out as a dot pattern, never a solid block.
  // Regression guard: when the PAPPL app was handed the red channel instead
  // of luma, saturated colour collapsed to pure black/white, and this is what
  // that failure looks like by the time it reaches the packing stage.
  {
    const unsigned w = 64, h = 64;
    const uint8_t mid = sisterhl2030::rgb_to_toner(128, 128, 128);
    expect(mid != 0 && mid != 255, "mid-grey maps to a mid toner value");

    std::vector<uint8_t> toner(static_cast<size_t>(w) * h, mid);
    sisterhl2030::atkinson(toner.data(), w, h);

    std::vector<uint8_t> packed((w + 7) / 8);
    unsigned mixed = 0;
    for (unsigned y = 0; y < h; ++y) {
      sisterhl2030::pack_toner_row(toner.data() + static_cast<size_t>(y) * w, w,
                                   packed.data());
      for (uint8_t b : packed) {
        if (b != 0x00 && b != 0xFF) ++mixed;
      }
    }
    expect(mixed > 0, "mid-grey dithers instead of going solid");
  }

  if (failures != 0) {
    std::fprintf(stderr, "%d failure(s)\n", failures);
    return 1;
  }
  std::puts("ok");
  return 0;
}
