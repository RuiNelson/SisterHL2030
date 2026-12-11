// SPDX-License-Identifier: GPL-2.0-or-later

#include "encoder/include/sister_encoder.h"

#include <iterator>
#include <limits>

#include "encoder/halftone.h"

namespace sisterhl2030 {
namespace {

constexpr size_t kStyleCount = std::size(kScreens);

}  // namespace
}  // namespace sisterhl2030

extern "C" {

size_t sister_style_count(void) { return sisterhl2030::kStyleCount; }

sister_style sister_style_at(size_t index) {
  if (index >= sisterhl2030::kStyleCount) {
    return sister_style{nullptr, nullptr, nullptr, nullptr,
                        nullptr, 0,       0,       false};
  }
  const sisterhl2030::ScreenCalibration& screen = *sisterhl2030::kScreens[index];
  const sisterhl2030::SizeSetting* setting = screen.setting;
  const bool recommended = &screen == &sisterhl2030::kDefaultScreen;
  if (!setting) {
    return sister_style{screen.style, screen.title, nullptr, nullptr,
                        nullptr,      0,            0,       recommended};
  }
  return sister_style{screen.style,        screen.title,   setting->attribute,
                      setting->title,      setting->values, setting->count,
                      setting->calibrated, recommended};
}

int sister_describe_size(const char* style, unsigned size, char* out,
                         size_t capacity) {
  const sisterhl2030::ScreenCalibration* screen =
      sisterhl2030::screen_for_style(style);
  if (!screen || !screen->setting) {
    return -1;
  }
  return screen->setting->describe(size, out, capacity);
}

uint8_t sister_gray_to_toner(uint8_t gray) {
  return sisterhl2030::device_gray_to_toner(gray);
}

bool sister_dither_rgb(const uint8_t* pixels, size_t width, size_t height,
                       size_t bytes_per_row, size_t bytes_per_pixel,
                       const char* style, unsigned size, uint8_t* toner) {
  const sisterhl2030::ScreenCalibration* screen =
      sisterhl2030::screen_for_style(style);
  if (!screen || !pixels || !toner || width == 0 || height == 0 ||
      (bytes_per_pixel != 3 && bytes_per_pixel != 4) ||
      bytes_per_row < width * bytes_per_pixel ||
      width > std::numeric_limits<unsigned>::max() ||
      height > std::numeric_limits<unsigned>::max()) {
    return false;
  }
  for (size_t y = 0; y < height; ++y) {
    const uint8_t* row = pixels + y * bytes_per_row;
    for (size_t x = 0; x < width; ++x) {
      const uint8_t* px = row + x * bytes_per_pixel;
      toner[y * width + x] = sisterhl2030::rgb_to_toner(px[0], px[1], px[2]);
    }
  }
  sisterhl2030::dither(sisterhl2030::with_size(*screen, size), toner,
                       static_cast<unsigned>(width),
                       static_cast<unsigned>(height));
  return true;
}

}  // extern "C"
