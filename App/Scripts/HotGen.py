#!/usr/bin/env python3
"""Runs sd-cli generate with its watch option, which generates the TypeScript of the windows again whenever their Swift
declarations change.
"""

import os
import subprocess
import sys
from pathlib import Path

# The scripts work from the project's root, wherever they're started from.
root = Path(__file__).resolve().parent.parent
os.chdir(root)

try:
    sys.exit(subprocess.run(["sd-cli", "generate", "Sources/SisterHL2030", "-e", "ts", "-r", ".", "-w"]).returncode)
except KeyboardInterrupt:
    pass
