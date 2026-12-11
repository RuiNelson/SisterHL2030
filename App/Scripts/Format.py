#!/usr/bin/env python3
"""Formats the Swift sources with swiftformat, as .swiftformat says."""

import os
import subprocess
import sys
from pathlib import Path

# The scripts work from the project's root, wherever they're started from.
root = Path(__file__).resolve().parent.parent
os.chdir(root)

sys.exit(subprocess.run(["swiftformat", "Package.swift", "Sources", "Tests"]).returncode)
