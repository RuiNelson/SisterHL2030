#!/usr/bin/env python3
"""Compiles the frontend, from FrontendSource into Sources/Frontend, which Run.py and Distribute.py pack into the
cassette.

It generates the TypeScript of the windows with sdgen, scales the image the app dithers its samples from, installs
the frontend's dependencies if they're missing, empties the destination, keeping its .gitignore, and builds the pages
with Vite.
"""

import os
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


run(["sdgen", "Sources/SisterHL2030", "-e", "ts", "-r", "."])

# The dithering samples' image: the repository's test target at 800 x 560 pixels, which the app dithers as each style
# would, with the driver's encoder linked in, one pixel per dot. The page shows them at 400 x 280, which a 2x screen
# draws dot for dot: what 600 dpi makes of 1.33 x 0.93 inches. It goes in the app as a resource.
run(["sips", "-z", "560", "800", "../test_fixtures/test_target.png", "--out",
     "Sources/SisterHL2030/Resources/test_target.png"])
if not (source / "node_modules").is_dir():
    run([npm, "ci"], source)

destination.mkdir(parents=True, exist_ok=True)
for item in destination.iterdir():
    if item.name != ".gitignore":
        shutil.rmtree(item) if item.is_dir() else item.unlink()

run([npm, "run", "build"], source)
