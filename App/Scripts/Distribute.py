#!/usr/bin/env python3
"""Compiles the frontend with BuildFrontend.py, packs it into the cassette, and runs sd-cli bundle on this project, as a
profile of Distribute.yaml says. The repository's Scripts/build_distribution_packages.sh runs it with the profile Mac
and puts the app in InstallSisterDrivers.pkg.

    Distribute.py [profile]

Without a profile, it asks which one to use, among those that this machine can build: Swift doesn't cross-compile.
"""

import os
import platform
import re
import subprocess
import sys
from pathlib import Path

# The scripts work from the project's root, wherever they're started from.
root = Path(__file__).resolve().parent.parent
os.chdir(root)
formats = {"MacOSAppBundle": "Darwin", "WindowsExeFolder": "Windows", "LinuxElfFolder": "Linux"}


def read_profiles():
    """Returns the profiles of Distribute.yaml: name -> (parents, formats that its own keys give)."""
    profiles = {}
    current = None
    for line in Path("Distribute.yaml").read_text(encoding="utf-8").splitlines():
        header = re.match(r'^(?:"([^"]+)"|([^\s#"][^:]*)):\s*$', line)
        if header:
            name, _, parents = (header.group(1) or header.group(2)).partition(":")
            current = name.strip()
            profiles[current] = ([p.strip() for p in parents.split(",") if p.strip()], set())
        elif current:
            key = re.match(r"^\s+(\w+):", line)
            if key and key.group(1) in formats:
                profiles[current][1].add(key.group(1))
    return profiles


def platforms_of(name, profiles):
    """Returns the platforms of the formats that a profile has, its own or inherited."""
    parents, own = profiles[name]
    found = {formats[f] for f in own}
    for parent in parents:
        found |= platforms_of(parent, profiles)
    return found


profiles = read_profiles()
buildable = [n for n in profiles if platform.system() in platforms_of(n, profiles)]

if len(sys.argv) > 1:
    profile = sys.argv[1]
elif not buildable:
    sys.exit(f"No profile of Distribute.yaml makes a distributable on {platform.system()}.")
else:
    for number, name in enumerate(buildable, 1):
        print(f"{number}. {name}")
    answer = input("Profile: ").strip()
    profile = buildable[int(answer) - 1] if answer.isdigit() and 0 < int(answer) <= len(buildable) else answer

for command in (
    [sys.executable, "Scripts/BuildFrontend.py"],
    ["sd-cli", "cassette", "pack", "Sources/Frontend", "--output", "Sources/FrontendCassette/Main.cassette", "--c-source", "--name", "Main"],
):
    if subprocess.run(command).returncode != 0:
        sys.exit(1)
sys.exit(subprocess.run(["sd-cli", "bundle", "-p", profile, "-o", "Distributables", "--force"]).returncode)
