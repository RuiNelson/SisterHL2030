#!/usr/bin/env python3
"""Compiles the frontend, from FrontendSource into Sources/Frontend, which Run.py and Distribute.py pack into the
cassette.

It generates the TypeScript of the windows with sdgen, renders the print style samples with the driver's
sister-preview, installs the frontend's dependencies if they're missing,
empties the destination, keeping its .gitignore, and builds the pages with Vite.
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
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

# The print style samples: the repository's test target, at 800 x 560 pixels, dithered by the driver's own code for
# each style, one pixel per dot. The page shows them at 400 x 280, which a 2x screen draws dot for dot: what 600 dpi
# makes of 1.33 x 0.93 inches. sister-preview needs no PAPPL, so it has a small build tree of its own here.
preview_build = Path(".build/SisterPreview")
run(["cmake", "-S", "..", "-B", str(preview_build), "-DCMAKE_BUILD_TYPE=Release"])
run(["cmake", "--build", str(preview_build), "--target", "sister-preview"])
samples = source / "src/assets/samples"
for item in samples.iterdir():
    if item.name != ".gitignore":
        item.unlink()
# Every style the encoder has, in its order, with the title people see: the page lists them from styles.json.
listing = subprocess.run([str(preview_build / "sister-preview"), "--list-styles"], capture_output=True, text=True,
                         check=True).stdout
styles = [dict(zip(("style", "title"), line.split("\t"))) for line in listing.splitlines() if line]
with tempfile.TemporaryDirectory() as work:
    target = Path(work) / "target.png"
    run(["sips", "-z", "560", "800", "../test_fixtures/test_target.png", "--out", str(target)])
    for entry in styles:
        bitmap = Path(work) / f"{entry['style']}.bmp"
        run([str(preview_build / "sister-preview"), "--style", entry["style"], "-o", str(bitmap), str(target)])
        run(["sips", "-s", "format", "png", str(bitmap), "--out", str(samples / f"{entry['style']}.png")])
(samples / "styles.json").write_text(json.dumps(styles, indent=2) + "\n", encoding="utf-8")
if not (source / "node_modules").is_dir():
    run([npm, "ci"], source)

destination.mkdir(parents=True, exist_ok=True)
for item in destination.iterdir():
    if item.name != ".gitignore":
        shutil.rmtree(item) if item.is_dir() else item.unlink()

run([npm, "run", "build"], source)
