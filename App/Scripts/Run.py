#!/usr/bin/env python3
"""Compiles the frontend with BuildFrontend.py, packs it into the cassette, and runs the debug build, which has no
bundle.
"""

import os
import subprocess
import sys
from pathlib import Path

# The scripts work from the project's root, wherever they're started from.
root = Path(__file__).resolve().parent.parent
os.chdir(root)

commands = [
    [sys.executable, "Scripts/BuildFrontend.py"],
    ["sd-cli", "cassette", "pack", "Sources/Frontend", "--output", "Sources/FrontendCassette/Main.cassette", "--c-source", "--name", "Main"],
    ["swift", "run", "SisterHL2030"],
]
for command in commands:
    if subprocess.run(command).returncode != 0:
        sys.exit(1)
