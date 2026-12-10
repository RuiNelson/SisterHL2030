#!/usr/bin/env python3
"""Compiles the frontend, from FrontendSource into Sources/Frontend, which Run.py and Distribute.py pack into the
cassette.

It generates the TypeScript of the windows with sdgen, installs the frontend's dependencies if they're missing,
empties the destination, keeping its .gitignore, and builds the pages with Vite.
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
if not (source / "node_modules").is_dir():
    run([npm, "ci"], source)

destination.mkdir(parents=True, exist_ok=True)
for item in destination.iterdir():
    if item.name != ".gitignore":
        shutil.rmtree(item) if item.is_dir() else item.unlink()

run([npm, "run", "build"], source)
