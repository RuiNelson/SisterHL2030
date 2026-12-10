// SPDX-License-Identifier: GPL-2.0-or-later
//
// The encoder's C interface, for code that can't take its C++ headers: the
// Sister HL2030 app, in Swift, links this library to draw what each print
// style does with the driver's own code rather than a copy of it. Everything
// here follows from the encoder's list of screens, kScreens, so a new
// dithering algorithm needs nothing added on this side.

#ifndef SISTERHL2030_ENCODER_SISTER_ENCODER_H_
#define SISTERHL2030_ENCODER_SISTER_ENCODER_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// A print style, as the encoder lists it.
typedef struct {
  /// Its `print-style` keyword, such as "pencil".
  const char *style;
  /// What people see it called, such as "Atkinson".
  const char *title;
  /// Whether it takes a halftone cell, the `halftone-cell` setting.
  bool has_cell;
  /// Its calibrated cell, the default; 0 if it takes none.
  unsigned cell;
} sister_style;

/// The number of print styles.
size_t sister_style_count(void);

/// The print style at `index`, below sister_style_count(), in the order the
/// driver advertises them.
sister_style sister_style_at(size_t index);

/// The smallest and largest halftone cell a person can choose.
unsigned sister_halftone_cell_min(void);
unsigned sister_halftone_cell_max(void);

/// The toner, 0 to 255, that the driver makes of a grey, 0 black to 255
/// white, before any ink levels or transfer.
uint8_t sister_gray_to_toner(uint8_t gray);

/// Converts 8-bit RGB pixels to toner as the driver does and dithers them with
/// a print style at `cell` (ignored by a style without one, clamped
/// otherwise), without the transfer curve: what the algorithm alone does, one
/// pixel per dot. `pixels` is `height` rows of `bytes_per_row` bytes, each
/// pixel `bytes_per_pixel` bytes (3 or 4), red first. `toner` gets
/// width * height samples, 0 for paper and 255 for toner. Returns false, and
/// writes nothing, for an unknown style or a size that doesn't fit.
bool sister_dither_rgb(const uint8_t *pixels, size_t width, size_t height,
                       size_t bytes_per_row, size_t bytes_per_pixel,
                       const char *style, unsigned cell, uint8_t *toner);

#ifdef __cplusplus
}  // extern "C"
#endif

#endif  // SISTERHL2030_ENCODER_SISTER_ENCODER_H_
