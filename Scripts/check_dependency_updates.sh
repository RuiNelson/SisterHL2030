#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Compares the versions pinned for the shipped printer application -- PAPPL in
# CMakeLists.txt and the static OpenSSL, libpng and libusb in
# Scripts/build_static_deps.sh -- with the newest release of the same series
# upstream. Prints a Markdown report; with UPDATES_FILE set, also writes one
# "NAME<TAB>PINNED<TAB>LATEST<TAB>URL" line per outdated dependency. Exit: 0 up
# to date, 1 updates available, 2 an upstream lookup failed.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEPS="$ROOT/Scripts/build_static_deps.sh"

pinned() { grep -oE "$2" "$1" | head -n 1; }

# latest_tag REPO TAG_REGEX -> the highest matching tag, version-sorted.
latest_tag() {
  git ls-remote --tags --refs "https://github.com/$1" |
    sed 's|.*refs/tags/||' | grep -E "$2" | sort -V | tail -n 1
}

status=0
rows=""
[ -z "${UPDATES_FILE:-}" ] || : > "$UPDATES_FILE"

# check NAME PINNED REPO SERIES_REGEX PREFIX
# PREFIX is what the tag carries before the version number ("v", "openssl-").
check() {
  local name="$1" pin="$2" repo="$3" regex="$4" prefix="$5" tag latest
  tag="$(latest_tag "$repo" "$regex")"
  if [ -z "$tag" ]; then
    echo "No tag of $repo matches $regex" >&2
    status=2
    return
  fi
  latest="${tag#"$prefix"}"
  if [ "$latest" = "$pin" ] ||
     [ "$(printf '%s\n%s\n' "$pin" "$latest" | sort -V | tail -n 1)" = "$pin" ]; then
    rows+="| $name | $pin | $latest | up to date |"$'\n'
  else
    rows+="| $name | $pin | **$latest** | update available — https://github.com/$repo/releases/tag/$tag |"$'\n'
    [ "$status" -eq 2 ] || status=1
    [ -z "${UPDATES_FILE:-}" ] ||
      printf '%s\t%s\t%s\thttps://github.com/%s/releases/tag/%s\n' \
        "$name" "$pin" "$latest" "$repo" "$tag" >> "$UPDATES_FILE"
  fi
}

pappl="$(pinned "$ROOT/CMakeLists.txt" 'PAPPL_VERSION [0-9.]+' | cut -d' ' -f2)"
openssl="$(pinned "$DEPS" 'openssl-[0-9.]+\.tar\.gz' | sed -E 's/^openssl-//; s/\.tar\.gz$//')"
libpng="$(pinned "$DEPS" 'libpng-[0-9.]+\.tar\.xz' | sed -E 's/^libpng-//; s/\.tar\.xz$//')"
libusb="$(pinned "$DEPS" 'libusb-[0-9.]+\.tar\.bz2' | sed -E 's/^libusb-//; s/\.tar\.bz2$//')"

# Each dependency follows its own series: OpenSSL stays on the pinned major,
# libpng on 1.6.x (the 1.7 line is betas only). Pre-releases never match.
check PAPPL   "$pappl"   michaelrsweet/pappl '^v[0-9]+\.[0-9]+\.[0-9]+$' v
check OpenSSL "$openssl" openssl/openssl     "^openssl-${openssl%%.*}\\.[0-9]+\\.[0-9]+\$" openssl-
check libpng  "$libpng"  glennrp/libpng      '^v1\.6\.[0-9]+$' v
check libusb  "$libusb"  libusb/libusb       '^v[0-9]+\.[0-9]+\.[0-9]+$' v

echo "| Dependency | Pinned | Newest in series | Status |"
echo "|---|---|---|---|"
printf '%s' "$rows"

# A newer OpenSSL major is a migration, not a bump: mention it, don't fail on it.
newest_ssl="$(latest_tag openssl/openssl '^openssl-[0-9]+\.[0-9]+\.[0-9]+$' || true)"
newest_ssl="${newest_ssl#openssl-}"
if [ -n "$newest_ssl" ] && [ "${newest_ssl%%.*}" != "${openssl%%.*}" ]; then
  echo
  echo "Newest OpenSSL overall is $newest_ssl (pinned series ${openssl%%.*}.x)."
fi
exit "$status"
