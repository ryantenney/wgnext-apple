#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright © 2026 Ryan Tenney.
#
# Generates Sources/WireGuardApp/Resources/Acknowledgements/Acknowledgements.json,
# the legal notices shown in the apps (Settings > Acknowledgements on iOS,
# WGnext > Acknowledgements… on macOS). It covers WGnext's own GPL notice, the
# GPL text, the upstream MIT licence, and every third-party component linked
# into the binaries. Licence texts are read from their sources, not retyped:
# the repository's LICENSE files, the Go module cache for the Go bridge's
# dependencies, the Go toolchain's LICENSE, and the minizip header.
#
#   scripts/generate-acknowledgements.py          regenerate (needs Go)
#   scripts/generate-acknowledgements.py --check  verify the file lists the Go
#                                                 module versions in go.mod (no Go needed)
#
# Rerun after changing Sources/WireGuardKitGo/go.mod or adding third-party code.

import json
import os
import re
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(REPO, "Sources", "WireGuardApp", "Resources", "Acknowledgements", "Acknowledgements.json")
GO_DIR = os.path.join(REPO, "Sources", "WireGuardKitGo")
SOURCE_URL = "https://github.com/ryantenney/wgnext-apple"

WGNEXT_NOTICE = f"""Copyright © 2026 Ryan Tenney.
Portions Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

This program is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.

This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License, which follows, for more details.

The source code is available at {SOURCE_URL}.

WGnext is based on WireGuard for iOS and macOS by WireGuard LLC. The parts that come from it remain available under the MIT License, reproduced below. WGnext is not affiliated with or endorsed by the WireGuard project. "WireGuard" is a registered trademark of Jason A. Donenfeld."""

# Linked Go modules: (module path, display title). Versions come from go.mod.
GO_MODULES = [
    ("golang.zx2c4.com/wireguard", "wireguard-go"),
    ("golang.org/x/crypto", "Go Cryptography (golang.org/x/crypto)"),
    ("golang.org/x/net", "Go Networking (golang.org/x/net)"),
    ("golang.org/x/sys", "Go System Calls (golang.org/x/sys)"),
]

BULLET = re.compile(r"^(\*|-|\d+\.|[a-z]\)|\([a-z0-9]+\))\s")
COPYRIGHT_LINE = re.compile(r"^(Portions )?Copyright ")


def unwrap(text):
    """Join hard-wrapped lines into paragraphs so the text reflows on any screen.
    Blank lines separate paragraphs; list items start a new line."""
    out = []
    for para in re.split(r"\n\s*\n", text.strip()):
        lines = []
        for raw in para.split("\n"):
            line = raw.strip()
            if not line:
                continue
            if lines and not BULLET.match(line) and not COPYRIGHT_LINE.match(line) and not COPYRIGHT_LINE.match(lines[-1]):
                lines[-1] += " " + line
            else:
                lines.append(line)
        out.append("\n".join(lines))
    return "\n\n".join(out)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def go_mod_versions():
    versions = {}
    for line in read(os.path.join(GO_DIR, "go.mod")).splitlines():
        m = re.match(r"\s*(?:require\s+)?([a-z0-9.\-/]+\.[a-z]+/\S*)\s+(v\S+)", line)
        if m:
            versions[m.group(1)] = m.group(2)
    return versions


def source_copyrights(directory):
    """Distinct copyright lines from the headers of a module's Go files, for
    modules whose LICENSE file carries no copyright line of its own."""
    found = []
    for root, _, files in os.walk(directory):
        for name in sorted(files):
            if name.endswith(".go"):
                with open(os.path.join(root, name), encoding="utf-8", errors="replace") as f:
                    for line in f.readlines()[:8]:
                        m = re.search(r"(Copyright \(C\) .*?)\s*(\*/)?$", line)
                        if m and m.group(1) not in found:
                            found.append(m.group(1))
    return found


def licence_name(text):
    if "Permission is hereby granted, free of charge" in text:
        return "MIT License"
    if "Redistribution and use in source and binary forms" in text and "Neither the name" in text:
        return "BSD 3-Clause License"
    raise SystemExit("Unrecognised licence text; add it to licence_name().")


def minizip_licence():
    header = read(os.path.join(REPO, "Sources", "WireGuardApp", "ZipArchive", "3rdparty", "minizip", "unzip.h"))
    start = header.index("Copyright (C) 1998-2010 Gilles Vollant")
    end = header.index("*/", start)
    end = min(end, header.find("Changes", start) if header.find("Changes", start) > 0 else end)
    body = re.sub(r"(?m)^ {0,8}", "", header[start:end])
    body = re.sub(r"(?m)^For more info read .*$", "", body)
    body = re.sub(r"-{5,}", "", body)
    return unwrap(body)


def generate():
    versions = go_mod_versions()
    entries = [
        {"title": "WGnext", "license": "GNU General Public License v3.0 or later", "text": unwrap(WGNEXT_NOTICE)},
        {"title": "GNU General Public License", "license": "Version 3, 29 June 2007", "text": unwrap(read(os.path.join(REPO, "LICENSE")))},
        {"title": "WireGuard for iOS and macOS", "license": "MIT License", "text": unwrap(read(os.path.join(REPO, "LICENSE.MIT")))},
    ]
    for module, title in GO_MODULES:
        version = versions[module]
        info = json.loads(subprocess.run(["go", "mod", "download", "-json", f"{module}@{version}"],
                                         cwd=GO_DIR, capture_output=True, text=True, check=True).stdout)
        text = read(os.path.join(info["Dir"], "LICENSE"))
        if "Copyright" not in text:
            text = "\n".join(source_copyrights(info["Dir"])) + "\n\n" + text
        entries.append({"title": title, "license": licence_name(text), "module": module, "version": version, "text": unwrap(text)})
    goroot = subprocess.run(["go", "env", "GOROOT"], capture_output=True, text=True, check=True).stdout.strip()
    go_licence = read(os.path.join(goroot, "LICENSE"))
    entries.insert(4, {"title": "The Go Programming Language", "license": licence_name(go_licence), "text": unwrap(go_licence)})
    entries += [
        {"title": "MiniZip", "license": "zlib License", "text": minizip_licence()},
        {"title": "Natural Earth", "license": "Public domain",
         "text": "World outlines and city data in the map view are made with Natural Earth, free vector and raster map data at naturalearthdata.com."},
        {"title": "Time Zone Database", "license": "Public domain",
         "text": "Time zone locations in the map view come from the IANA Time Zone Database (tz), https://www.iana.org/time-zones."},
    ]
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(entries, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print(f"Wrote {len(entries)} entries to {os.path.relpath(OUT, REPO)}")


def check():
    versions = go_mod_versions()
    listed = {e["module"]: e["version"] for e in json.load(open(OUT, encoding="utf-8")) if "module" in e}
    problems = [f"{m}: go.mod has {versions.get(m)}, acknowledgements list {v}"
                for m, v in listed.items() if versions.get(m) != v]
    problems += [f"{m}: in GO_MODULES but missing from the acknowledgements" for m, _ in GO_MODULES if m not in listed]
    if problems:
        print("Acknowledgements are out of date; run scripts/generate-acknowledgements.py:", file=sys.stderr)
        for p in problems:
            print(f"  {p}", file=sys.stderr)
        sys.exit(1)
    print("Acknowledgements match go.mod.")


if __name__ == "__main__":
    check() if "--check" in sys.argv else generate()
