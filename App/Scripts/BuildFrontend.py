#!/usr/bin/env python3
"""Compiles the frontend, from FrontendSource into Sources/Frontend, which Run.py and Distribute.py pack into the
cassette.

It generates the TypeScript of the windows with sd-cli generate, scales the image the app dithers its samples from, writes a
stand-in AppIdentity.swift if there is none, installs the frontend's dependencies if they're missing, empties the
destination, keeping its .gitignore, and builds the pages with Vite.
"""

import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

# The scripts work from the project's root, wherever they're started from.
root = Path(__file__).resolve().parent.parent
os.chdir(root)
source = Path("FrontendSource")
destination = Path("Sources/Frontend")
npm = shutil.which("npm")
if npm is None:
    sys.exit("npm isn't on the PATH: install Node.js, which has it.")


def run(command, cwd="."):
    """Runs a command, and stops the script if it fails."""
    if subprocess.run(command, cwd=cwd).returncode != 0:
        sys.exit(1)


run(["sd-cli", "generate", "Sources/SisterHL2030", "-e", "ts", "-r", "."])

# The dithering samples' image: the repository's test target at 800 x 560 pixels, which the app dithers as each style
# would, with the driver's encoder linked in, one pixel per dot. The page shows them at 400 x 280, which a 2x screen
# draws dot for dot: what 600 dpi makes of 1.33 x 0.93 inches. It goes in the app as a resource.
run(["sips", "-z", "560", "800", "../test_fixtures/test_target.png", "--out",
     "Sources/SisterHL2030/Resources/test_target.png"])

# sd-cli bundle writes the app's identity into SDBundlerMailbox each time it makes the app, and its version has the commit
# in it, so the file changes with every commit and is not committed. The target can't compile empty, so a clone
# gets a stand-in with the profile's identity and no version, which sd-cli bundle replaces.
identity = Path("Sources/SDBundlerMailbox/AppIdentity.swift")
if not identity.exists():
    profile = Path("Distribute.yaml").read_text(encoding="utf-8")
    # Base's keys, as Swift string literals.
    key = {name: '"' + re.search(rf"^  {name}: (.+)$", profile, re.MULTILINE).group(1).strip() + '"'
           for name in ("AppID", "Name", "Copyright")}
    identity.parent.mkdir(parents=True, exist_ok=True)
    identity.write_text(f"""// swiftformat:disable fileHeader

// A stand-in that Scripts/BuildFrontend.py writes when the file is missing, so that SDBundlerMailbox compiles.
// sd-cli bundle replaces it with the real identity whenever it makes the app. It isn't committed.

/// The application's identity, without a version until sd-cli bundle writes one.
public struct AppIdentity: Sendable {{
    /// The application's identifier, in reverse DNS.
    public static let appID = {key['AppID']}
    /// The application's name, as people see it.
    public static let name = {key['Name']}
    /// The whole version.
    public static let version = "0.0.0"
    /// The version's three numbers, `X.Y.Z`.
    public static let numericVersion = "0.0.0"
    /// The build number, or `nil`.
    public static let buildNumber: Int? = nil
    /// The copyright notice, or `nil`.
    public static let copyright: String? = {key['Copyright']}
    /// The profile that made the distributable.
    public static let profile = "none"
}}
""", encoding="utf-8")

if not (source / "node_modules").is_dir():
    run([npm, "ci"], source)

destination.mkdir(parents=True, exist_ok=True)
for item in destination.iterdir():
    if item.name != ".gitignore":
        shutil.rmtree(item) if item.is_dir() else item.unlink()

run([npm, "run", "build"], source)
