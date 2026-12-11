#!/bin/bash
# Build the three .pkg installers in distrib/:
#   InstallSisterDrivers.pkg    - native universal (arm64 + x86_64) driver,
#                                 and the Sister HL2030 app in /Applications
#   UninstallSisterDrivers.pkg  - removes it
#   UninstallBrotherDrivers.pkg - removes the official Intel Brother package
#
# There is one install package, not one per halftone style: every style is
# in every build, and the printer application picks one per job from its
# print-style attribute (Sunflower by default; any other from the app or the
# web UI's Printing Defaults page). Its preinstall carries an earlier
# install's style over as that default: Newspaper as Halftone, Pencil as
# Atkinson.
#
# Every binary is built once per architecture in its own tree under
# distrib/build-<arch> and the thin results are joined with lipo, so one .pkg
# installs natively on Apple Silicon and on Intel Macs. The static OpenSSL,
# libpng and libusb archives PAPPL links are single-architecture, which is
# why the two builds cannot be one fat compile. SISTER_ARCHS (space-separated,
# arm64 and/or x86_64) picks what to build; the default is both on an Apple
# Silicon Mac and x86_64 alone on an Intel one. On Apple Silicon the x86_64
# half is cross-compiled with the native toolchain against static x86_64
# OpenSSL, libpng and libusb that Scripts/build_x86_64_deps.sh builds from
# source (Homebrew is arm64-only on current macOS). No Rosetta is needed to
# build; it is only needed to run the x86_64 result, e.g. ctest.
#
# Signed with a Developer ID when signing identities are configured (see
# docs/signing.md); unsigned with a warning otherwise. The unsigned packages
# install and run on the build Mac via a Gatekeeper bypass, but only the
# signed + notarized ones can be handed out to other people.
#
# The install package gets a distribution wrapper with a localized welcome
# pane (resources-install/*.lproj), so Installer.app shows it first in the
# user's language. It holds two components: the driver, and the Sister
# HL2030 app (App/), which changes the driver's settings with no
# administrator. The app needs macOS 12.3, whose WebKit is the first of
# macOS 12 that its page runs in, so the distribution installs it only
# there; the driver still runs from macOS 11.
# Building the app needs SwiftDuet's tools (sdgen, sdcassette, sdbundler) and
# Node.js on the PATH: see App/README.md.
#
# Not a novice-facing script: run it by hand from a Terminal to produce
# the packages that get handed out. Signing identities and the notarization
# profile come from Scripts/signing.local.sh (gitignored; copy it from
# signing.local.sh.example) or from the SISTER_* environment variables,
# which take precedence over that file. Without them the script still builds
# everything, but unsigned (see docs/signing.md). Requires a
# "Developer ID Installer" identity in the keychain for a signed build (a
# different cert type than "Developer ID Application", which only signs
# binaries, not installer packages).
set -euo pipefail

c_red=$'\033[31m'
c_bold=$'\033[1m'
c_reset=$'\033[0m'
if [[ ! -t 1 ]]; then
  c_red=""; c_bold=""; c_reset=""
fi

warn_unsigned() {
  echo "${c_red}${c_bold}WARNING: building UNSIGNED packages.${c_reset}" >&2
  echo "${c_red}$*${c_reset}" >&2
  echo "${c_red}Gatekeeper will refuse a double-click install. Right-click the${c_reset}" >&2
  echo "${c_red}.pkg in Finder, choose Open, then Open again; if that is refused,${c_reset}" >&2
  echo "${c_red}open it once more via System Settings > Privacy & Security > Open Anyway.${c_reset}" >&2
  echo "${c_red}To build signed packages instead, see docs/signing.md.${c_reset}" >&2
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
DISTRIB="$ROOT/distrib"
VERSION="$(sed -n 's/^project(sisterhl2030 VERSION \([0-9.]*\).*/\1/p' "$ROOT/CMakeLists.txt")"

SIGNING_LOCAL="$SCRIPT_DIR/signing.local.sh"
if [ -f "$SIGNING_LOCAL" ]; then
  # shellcheck source=signing.local.sh
  . "$SIGNING_LOCAL"
fi

# Pinned to the SHA-1 fingerprint, not the display name: the certificate
# ended up in both the login and System keychains (Keychain Access's default
# import target differs from where `security import` put the matching
# private key), so a name lookup matches twice and pkgbuild's --sign
# resolution becomes ambiguous. The fingerprint is unambiguous either way.
#
# Any identity left unset means an unsigned build, not an error: the script
# warns (in red) and builds everything unsigned instead. An identity that IS
# set but is not found in the keychain is still a hard error, since that
# means a misconfigured signing.local.sh rather than a deliberate choice.
SIGN_ID="${SISTER_INSTALLER_IDENTITY:-}"
if [ -n "$SIGN_ID" ] && ! security find-identity -v 2>/dev/null | grep -q "$SIGN_ID"; then
  echo "No \"$SIGN_ID\" identity in the keychain. Import your Developer ID" >&2
  echo "Installer certificate first (see distrib/DeveloperIDInstaller.csr)." >&2
  exit 1
fi

# "Developer ID Application" (not "Installer") signs the binaries *inside*
# the payload. Notarization rejects binaries that are only ad-hoc signed
# (which is all _privileged-update-filter.sh does post-install, to survive
# Tahoe's OS_REASON_CODESIGNING kill) — it wants a Developer ID signature
# with the hardened runtime and a secure timestamp.
APP_SIGN_ID="${SISTER_APP_IDENTITY:-}"
if [ -n "$APP_SIGN_ID" ] && ! security find-identity -v -p codesigning 2>/dev/null | grep -q "$APP_SIGN_ID"; then
  echo "No \"$APP_SIGN_ID\" identity in the keychain. Import your Developer ID" >&2
  echo "Application certificate first." >&2
  exit 1
fi

# Notarization credential profile, created once with:
#   xcrun notarytool store-credentials <profile> \
#       --apple-id "you@example.com" --team-id TEAMID --password app-specific-pw
NOTARY_PROFILE="${SISTER_NOTARY_PROFILE:-}"

SIGNED=0
if [ -n "$SIGN_ID" ] && [ -n "$APP_SIGN_ID" ]; then
  SIGNED=1
fi

NOTARIZE=0
if [ "$SIGNED" = 1 ]; then
  if [ -z "$NOTARY_PROFILE" ]; then
    echo "SISTER_NOTARY_PROFILE is not set: packages will be signed but NOT notarized." >&2
    echo "Gatekeeper on other Macs will still ask for a Right-click > Open on first install." >&2
    echo "Run 'xcrun notarytool store-credentials <profile>' and set it in" >&2
    echo "Scripts/signing.local.sh to notarize (see docs/signing.md)." >&2
  elif ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    echo "No \"$NOTARY_PROFILE\" notarytool credential profile in the keychain." >&2
    echo "Run 'xcrun notarytool store-credentials $NOTARY_PROFILE' first." >&2
    exit 1
  else
    NOTARIZE=1
  fi
fi

if [ "$SIGNED" = 0 ]; then
  missing=""
  [ -z "$SIGN_ID" ] && missing="${missing} SISTER_INSTALLER_IDENTITY"
  [ -z "$APP_SIGN_ID" ] && missing="${missing} SISTER_APP_IDENTITY"
  warn_unsigned "Missing:${missing}."
  if [ -n "$NOTARY_PROFILE" ]; then
    echo "Skipping notarization: only signed packages can be notarized." >&2
  fi
fi

# Wrapper commands that add --sign only in a signed build. (Plain functions
# rather than an arg array: macOS ships bash 3.2, where expanding an empty
# array under `set -u` aborts the script.)
pkgbuild_signed() {
  if [ "$SIGNED" = 1 ]; then
    pkgbuild --sign "$SIGN_ID" "$@"
  else
    pkgbuild "$@"
  fi
}

productbuild_signed() {
  if [ "$SIGNED" = 1 ]; then
    productbuild --sign "$SIGN_ID" "$@"
  else
    productbuild "$@"
  fi
}

sign_binary() {
  local bin="$1"
  if [ "$SIGNED" = 1 ]; then
    codesign --force --options runtime --timestamp \
      --sign "$APP_SIGN_ID" "$bin"
  else
    # Same ad-hoc signature the privileged install scripts apply, so the
    # unsigned payload at least runs on the build Mac (Tahoe kills a wholly
    # unsigned binary under /Library/Printers). It carries no identity and
    # Gatekeeper still treats the package as unsigned.
    codesign --force --sign - "$bin"
  fi
}

notarize_and_staple() {
  local pkg="$1"
  if [ "$NOTARIZE" = 0 ]; then
    return 0
  fi
  echo "Submitting $(basename "$pkg") for notarization (this can take a few minutes)…"
  xcrun notarytool submit "$pkg" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "Stapling notarization ticket to $(basename "$pkg")…"
  xcrun stapler staple "$pkg"
}

# Nothing in the payload may load a library from outside the OS. PAPPL needs
# OpenSSL, libpng and libusb, and its pkg-config line points at whatever
# package manager built them: linked as dylibs they become absolute
# LC_LOAD_DYLIB paths into a Homebrew tree the user does not have, with no
# rpath and no fallback, and the daemon then cannot start at all. CMakeLists.txt
# links the static archives instead -- this is the check that it really did.
assert_system_only() {
  local bin="$1" strays
  strays="$(otool -L "$bin" | tail -n +2 |
            grep -vE '^[[:space:]]+(/usr/lib/|/System/Library/)' || true)"
  if [ -n "$strays" ]; then
    echo "$(basename "$bin") links libraries the user's Mac will not have:" >&2
    echo "$strays" >&2
    echo "The package would install a daemon that cannot launch. Aborting." >&2
    exit 1
  fi
}

if ! command -v cmake >/dev/null 2>&1; then
  echo "cmake not found. Install Xcode Command Line Tools and cmake first." >&2
  exit 1
fi

HOST_ARCH="$(uname -m)"
MIN="${SISTER_MACOS_MIN:-11.0}"
if [ -n "${SISTER_ARCHS:-}" ]; then
  ARCHS="$SISTER_ARCHS"
elif [ "$HOST_ARCH" = arm64 ]; then
  ARCHS="arm64 x86_64"
else
  ARCHS="x86_64"
fi

# Build dependencies for both slices from source: Homebrew archives can use
# APIs newer than the macOS version we promise to users.
arch_run() {
  local a="$1"; shift
  MACOSX_DEPLOYMENT_TARGET="$MIN" \
    PKG_CONFIG_PATH="$DISTRIB/deps-$a/lib/pkgconfig" "$@"
}

for a in $ARCHS; do
  case "$a" in
    arm64|x86_64) ;;
    *) echo "Unsupported architecture \"$a\" in SISTER_ARCHS (arm64 or x86_64)." >&2; exit 1 ;;
  esac
  if [ "$a" = arm64 ] && [ "$HOST_ARCH" != arm64 ]; then
    echo "Cannot build arm64 on a $HOST_ARCH Mac." >&2
    exit 1
  fi
  SISTER_MACOS_MIN="$MIN" /bin/bash "$SCRIPT_DIR/build_static_deps.sh" "$a" >/dev/null
done

# Configure + build one target for one architecture in its own tree.
# $1 arch, $2 target, then any extra -D flags. --clean-first on every build:
# the trees are reused across runs, and a release must not ship an object
# file left over from some earlier configuration.
build_arch() {
  local a="$1" target="$2"; shift 2
  arch_run "$a" cmake -S "$ROOT" -B "$DISTRIB/build-$a" \
    -DCMAKE_BUILD_TYPE=Release -DSISTER_WITH_PAPPL=ON \
    -DCMAKE_OSX_ARCHITECTURES="$a" -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN" "$@"
  arch_run "$a" cmake --build "$DISTRIB/build-$a" --target "$target" \
    --clean-first -j
}

# Joins the per-architecture builds of one binary into a single universal
# file at $2. $1 is the binary's name in each tree. Each thin binary is
# checked first: otool -L on a fat file prints a header line per slice that
# assert_system_only would mistake for a stray library.
lipo_arches() {
  local name="$1" out="$2" a inputs=()
  for a in $ARCHS; do
    assert_system_only "$DISTRIB/build-$a/$name"
    local minos
    minos="$(xcrun vtool -show-build "$DISTRIB/build-$a/$name" | awk '/minos/{print $2}')"
    if [ "$minos" != "$MIN" ]; then
      echo "$name ($a) requires macOS $minos, expected $MIN. Aborting." >&2
      exit 1
    fi
    inputs+=("$DISTRIB/build-$a/$name")
  done
  lipo -create "${inputs[@]}" -output "$out"
  echo "$name: $(lipo -archs "$out")"
}

# One target per build_arch call, and each one's output is lipo'd before the
# next call: --clean-first wipes the whole tree, so the second build would
# delete the first one's binary.
echo "Building sister-status ($VERSION; $ARCHS)…"
cd "$ROOT"
for a in $ARCHS; do
  build_arch "$a" sister-status
done

echo "Rebuilding the install payload from distrib/build-<arch>/, launchd/ and docs/…"
PAYLOAD="$DISTRIB/root-install/Library/Printers/SisterHL2030"
LAUNCHD_DEST="$DISTRIB/root-install/Library/LaunchDaemons"
mkdir -p "$PAYLOAD" "$LAUNCHD_DEST"

lipo_arches sister-status "$PAYLOAD/sister-status"
cp "$ROOT/Scripts/_privileged-create-queue.sh" "$PAYLOAD/.create-queue.sh"
chmod 755 "$PAYLOAD/sister-status" "$PAYLOAD/.create-queue.sh"

if [ "$SIGNED" = 1 ]; then
  echo "Signing sister-status for notarization…"
else
  echo "Ad-hoc signing sister-status (unsigned build)…"
fi
sign_binary "$PAYLOAD/sister-status"

cp "$ROOT/launchd/com.ruinelson.sisterhl2030.printer.plist" \
   "$LAUNCHD_DEST/com.ruinelson.sisterhl2030.printer.plist"
chmod 644 "$LAUNCHD_DEST/com.ruinelson.sisterhl2030.printer.plist"

# icon.png (IPP) and .sister.icns (CUPS, linked into a PPD by postinstall)
# regenerated the same way Scripts/_privileged-icon.sh does, from the one
# tracked source image.
sips -z 512 512 -s format png "$ROOT/docs/sister.png" --out "$PAYLOAD/icon.png" >/dev/null
icon_tmp="$(mktemp -d)"
trap 'rm -rf "$icon_tmp"' EXIT
iconset="$icon_tmp/sister.iconset"
mkdir -p "$iconset"
sips -z 16 16 "$ROOT/docs/sister.png" --out "$iconset/icon_16x16.png" >/dev/null
sips -z 32 32 "$ROOT/docs/sister.png" --out "$iconset/icon_16x16@2x.png" >/dev/null
sips -z 32 32 "$ROOT/docs/sister.png" --out "$iconset/icon_32x32.png" >/dev/null
sips -z 64 64 "$ROOT/docs/sister.png" --out "$iconset/icon_32x32@2x.png" >/dev/null
sips -z 128 128 "$ROOT/docs/sister.png" --out "$iconset/icon_128x128.png" >/dev/null
sips -z 256 256 "$ROOT/docs/sister.png" --out "$iconset/icon_128x128@2x.png" >/dev/null
sips -z 256 256 "$ROOT/docs/sister.png" --out "$iconset/icon_256x256.png" >/dev/null
sips -z 512 512 "$ROOT/docs/sister.png" --out "$iconset/icon_256x256@2x.png" >/dev/null
sips -z 512 512 "$ROOT/docs/sister.png" --out "$iconset/icon_512x512.png" >/dev/null
sips -z 1024 1024 "$ROOT/docs/sister.png" --out "$iconset/icon_512x512@2x.png" >/dev/null
iconutil -c icns -o "$icon_tmp/sister.icns" "$iconset"
cp "$icon_tmp/sister.icns" "$PAYLOAD/.sister.icns"
chmod 644 "$PAYLOAD/icon.png" "$PAYLOAD/.sister.icns"
rm -rf "$icon_tmp"
trap - EXIT

echo "Building sister-printer-app ($VERSION; $ARCHS)…"
for a in $ARCHS; do
  build_arch "$a" sister-printer-app
done

lipo_arches sister-printer-app "$PAYLOAD/sister-printer-app"
chmod 755 "$PAYLOAD/sister-printer-app"
if [ "$SIGNED" = 1 ]; then
  echo "Signing sister-printer-app for notarization…"
else
  echo "Ad-hoc signing sister-printer-app (unsigned build)…"
fi
sign_binary "$PAYLOAD/sister-printer-app"

echo "Building the install component ($VERSION)…"
pkgbuild_signed \
  --root "$DISTRIB/root-install" \
  --identifier com.ruinelson.sisterhl2030.pkg.install \
  --version "$VERSION" \
  --install-location / \
  --scripts "$DISTRIB/scripts-install" \
  "$DISTRIB/component-install.pkg"

# The app, built universal by sdbundler with the driver's version, then
# signed like the binaries above. It runs as the user who opens it and talks
# to the daemon over IPP on 127.0.0.1, so nothing in it needs root.
for tool in sdgen sdcassette sdbundler npm; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "$tool is not on the PATH. The Sister HL2030 app needs SwiftDuet's" >&2
    echo "tools and Node.js to build: see App/README.md." >&2
    exit 1
  fi
done
echo "Building the Sister HL2030 app ($VERSION)…"
APP_SRC="$ROOT/App"
python3 "$APP_SRC/Scripts/BuildFrontend.py"
sdcassette pack "$APP_SRC/Sources/Frontend" \
  --output "$APP_SRC/Sources/FrontendCassette/Main.cassette" \
  --c-source --name Main --force
# The app's version is the driver's, not the last git tag that #GitTag would
# read: a release builds its packages before it is tagged. The profile goes
# beside the real one, since its paths are the package's.
app_profile="$APP_SRC/.ReleaseDistribute.yaml"
sed "s/^  Version: .*/  Version: \"$VERSION\"/" "$APP_SRC/Distribute.yaml" > "$app_profile"
# A release builds the app from nothing. SwiftPM never deletes a resource
# bundle once a target stops declaring resources, so a stale one in
# .bundlerBuild once shipped inside the app, with the driver payload and the
# root install script the app carried before it stopped installing.
# sdbundler removes them itself from SwiftDuet 0.4.0; the release still
# starts clean, and the check below still looks.
rm -rf "$APP_SRC/.bundlerBuild"
( cd "$APP_SRC" && sdbundler Package.swift .ReleaseDistribute.yaml -p Mac -o Distributables --force )
rm -f "$app_profile"
APP_ROOT="$DISTRIB/root-app"
APP_PATH="$APP_ROOT/Applications/Sister HL2030.app"
rm -rf "$APP_ROOT"
mkdir -p "$APP_ROOT/Applications"
ditto "$APP_SRC/Distributables/Sister HL2030.app" "$APP_PATH"
# The app declares one resource, the image its dithering samples are made of,
# so it carries exactly one resource bundle with exactly that in it.
app_bundle="$APP_PATH/Contents/Resources/SisterHL2030_SisterHL2030.bundle"
stray_bundles=$(find "$APP_PATH/Contents/Resources" -maxdepth 1 \( -name '*.bundle' -o -name '*.resources' \) \
  ! -path "$app_bundle")
stray_files=$(find "$app_bundle/Contents/Resources" -type f ! -name test_target.png 2>/dev/null)
if [ -n "$stray_bundles" ] || [ -n "$stray_files" ] || [ ! -f "$app_bundle/Contents/Resources/test_target.png" ]; then
  echo "The app's resources are not the one it declares, test_target.png:" >&2
  echo "$stray_bundles$stray_files" >&2
  exit 1
fi
if [ "$SIGNED" = 1 ]; then
  echo "Signing the app for notarization…"
else
  echo "Ad-hoc signing the app (unsigned build)…"
fi
sign_binary "$APP_PATH"
codesign --verify --strict "$APP_PATH"

# The app is notarized on its own too, and its ticket stapled to it before it
# goes into the package. The package's ticket covers it as well, but a ticket
# stapled to a .pkg stays with the .pkg: the copy Installer.app puts in
# /Applications would otherwise carry none, and Gatekeeper would have to look
# it up online the first time it opens.
if [ "$NOTARIZE" = 1 ]; then
  app_zip="$DISTRIB/SisterHL2030-app-notarize.zip"
  rm -f "$app_zip"
  ditto -c -k --keepParent "$APP_PATH" "$app_zip"
  echo "Submitting the app for notarization (this can take a few minutes)…"
  xcrun notarytool submit "$app_zip" --keychain-profile "$NOTARY_PROFILE" --wait
  rm -f "$app_zip"
  echo "Stapling notarization ticket to the app…"
  xcrun stapler staple "$APP_PATH"
  spctl --assess --type execute -vv "$APP_PATH"
fi

# Not relocatable: by default Installer.app looks for another copy of a
# bundle with the same identifier anywhere on the disk and "upgrades" that
# one instead, which would leave /Applications without the app.
pkgbuild --analyze --root "$APP_ROOT" "$DISTRIB/component-app.plist" >/dev/null
plutil -replace 0.BundleIsRelocatable -bool NO "$DISTRIB/component-app.plist"
echo "Building the app component ($VERSION)…"
pkgbuild_signed \
  --root "$APP_ROOT" \
  --component-plist "$DISTRIB/component-app.plist" \
  --identifier com.ruinelson.sisterhl2030.pkg.app \
  --version "$VERSION" \
  --install-location / \
  "$DISTRIB/component-app.pkg"

# Wraps the components in a distribution package so Installer.app shows a
# welcome pane first (connect the printer, uninstall Brother's drivers, the
# two print styles), and installs the app only on macOS 12.3 or later. The
# pane text is localized via .lproj folders, picked automatically to match
# the user's language.
echo "Building InstallSisterDrivers.pkg ($VERSION)…"
dist_xml="$(cat "$ROOT/distrib/distribution-install.xml.in")"
dist_xml="${dist_xml//@VERSION@/$VERSION}"
dist_xml="${dist_xml//@TITLE@/Sister HL-2030}"
printf '%s\n' "$dist_xml" > "$DISTRIB/distribution-install.xml"
productbuild_signed \
  --distribution "$DISTRIB/distribution-install.xml" \
  --package-path "$DISTRIB" \
  --resources "$ROOT/distrib/resources-install" \
  "$DISTRIB/InstallSisterDrivers.pkg"
notarize_and_staple "$DISTRIB/InstallSisterDrivers.pkg"

# Retired with print-style: earlier releases built one installer per style.
# Leaving them in distrib/ would let a stale one ride along to a release.
rm -f "$DISTRIB/InstallSisterDrivers.NewspaperStyle.pkg" \
      "$DISTRIB/InstallSisterDrivers.PencilStyle.pkg"

echo "Building UninstallSisterDrivers.pkg ($VERSION)…"
pkgbuild_signed \
  --nopayload \
  --identifier com.ruinelson.sisterhl2030.pkg.uninstall-sister \
  --version "$VERSION" \
  --scripts "$DISTRIB/scripts-uninstall-sister" \
  "$DISTRIB/UninstallSisterDrivers.pkg"
notarize_and_staple "$DISTRIB/UninstallSisterDrivers.pkg"

echo "Building UninstallBrotherDrivers.pkg ($VERSION)…"
pkgbuild_signed \
  --nopayload \
  --identifier com.ruinelson.sisterhl2030.pkg.uninstall-brother \
  --version "$VERSION" \
  --scripts "$DISTRIB/scripts-uninstall-brother" \
  "$DISTRIB/UninstallBrotherDrivers.pkg"
notarize_and_staple "$DISTRIB/UninstallBrotherDrivers.pkg"

echo
if [ "$SIGNED" = 1 ] && [ "$NOTARIZE" = 1 ]; then
  echo "Verifying signatures and notarization…"
  for pkg in InstallSisterDrivers UninstallSisterDrivers UninstallBrotherDrivers; do
    echo "--- $pkg.pkg ---"
    pkgutil --check-signature "$DISTRIB/$pkg.pkg"
    spctl --assess --type install -vv "$DISTRIB/$pkg.pkg"
  done
elif [ "$SIGNED" = 1 ]; then
  echo "Verifying signatures (signed but NOT notarized: spctl assessment is skipped,"
  echo "it only passes with a stapled notarization ticket)…"
  for pkg in InstallSisterDrivers UninstallSisterDrivers UninstallBrotherDrivers; do
    echo "--- $pkg.pkg ---"
    pkgutil --check-signature "$DISTRIB/$pkg.pkg"
  done
else
  echo "Verifying package structure (unsigned build: no signature to assess)…"
  for pkg in InstallSisterDrivers UninstallSisterDrivers UninstallBrotherDrivers; do
    echo "--- $pkg.pkg ---"
    pkgutil --check-signature "$DISTRIB/$pkg.pkg" || true
  done
  echo
  warn_unsigned "The packages above install, but only via the Gatekeeper bypass."
fi
