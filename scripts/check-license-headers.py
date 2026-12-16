#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright © 2026 Ryan Tenney.
#
# Checks every source file's licence header against the rules in SUBLICENSING,
# by comparing the tree with the last upstream wireguard-apple commit:
#
#   - Upstream files keep every original copyright line, verbatim.
#   - Upstream files with only trivial changes (fewer than MIN_ADDED new lines
#     once the WGnext rebrand is undone) keep their upstream header exactly.
#   - Upstream files with substantive changes say "MIT AND GPL-3.0-or-later"
#     and carry a "Portions Copyright" line.
#   - New files say "GPL-3.0-or-later" and have a copyright line. A new file
#     holding a run of MIN_RUN or more lines copied from an upstream file is
#     treated as a modified file: "MIT AND GPL-3.0-or-later", that upstream
#     file's copyright line, and a "Portions Copyright" line.
#
# Needs the full git history (actions/checkout with fetch-depth: 0).
# Usage: scripts/check-license-headers.py [--verbose]

import difflib
import os
import re
import subprocess
import sys

BASELINE = "2fec12a6e1f6e3460b6ee483aa00ad29cddadab1"  # wireguard-apple master, 2023-02-15
MIN_ADDED = 5
MIN_RUN = 6
SPDX_NEW = "GPL-3.0-or-later"
SPDX_MIXED = "MIT AND GPL-3.0-or-later"

# Files that must carry a header when new.
HEADER_REQUIRED = re.compile(r"\.(swift|c|h|m|go|sh|py|strings)$|(^|/)Makefile$")
# Files compared against upstream code for copied runs.
CODE = re.compile(r"\.(swift|c|h|m|go)$|(^|/)Makefile$")
# Third-party or generated paths that follow their own notices.
SKIP = re.compile(r"^(website/|Sources/WireGuardApp/ZipArchive/3rdparty/)")

# path -> reason, for new files whose copied-run match is a false positive.
COPY_EXCEPTIONS = {}

REPO = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True, check=True).stdout.strip()


def git(*args):
    r = subprocess.run(["git", "-C", REPO, *args], capture_output=True)
    if r.returncode != 0:
        sys.exit(f"git {' '.join(args)} failed: {r.stderr.decode().strip()}")
    return r.stdout.decode("utf-8", "replace")


def header_region(lines):
    """[start, end) of the licence header: the SPDX line through the last copyright
    line below it (blank comment lines may sit between), plus a closing */."""
    for i, line in enumerate(lines[:12]):
        if "SPDX-License-Identifier" in line:
            end = i + 1
            for j in range(i + 1, min(i + 8, len(lines))):
                if "Copyright" in lines[j]:
                    end = j + 1
                elif not re.fullmatch(r"\s*(//|#|\*|/\*)?\s*", lines[j]):
                    break
            if end < len(lines) and lines[end].strip() == "*/":
                end += 1
            return i, end
    return None


def spdx_of(lines):
    for line in lines[:12]:
        m = re.search(r"SPDX-License-Identifier:\s*(.*?)\s*(\*/)?\s*$", line)
        if m:
            return m.group(1)
    return None


def copyright_lines(lines):
    r = header_region(lines)
    if not r:
        return []
    out = []
    for line in lines[r[0]:r[1]]:
        m = re.search(r"((?:Portions )?Copyright.*?)\s*(\*/)?\s*$", line)
        if m:
            out.append(m.group(1))
    return out


def upstream_holders(lines):
    return [c for c in copyright_lines(lines) if not c.startswith("Portions ")]


def unbrand(s):
    return s.replace("app.wgnext", "com.wireguard").replace("WGnext", "WireGuard").replace("WGNEXT", "WIREGUARD")


def added_line_count(old_lines, new_lines):
    """Non-blank, non-header lines in new that are not in old, rebrand undone."""
    pool = {}
    for line in old_lines:
        pool[line.strip()] = pool.get(line.strip(), 0) + 1
    added = 0
    for line in new_lines:
        if not line.strip() or re.search(r"SPDX-License-Identifier|Copyright", line):
            continue
        for key in (unbrand(line).strip(), line.strip()):
            if pool.get(key, 0) > 0:
                pool[key] -= 1
                break
        else:
            added += 1
    return added


def code_body(lines):
    """Normalized lines for copy detection: header, blanks, braces and imports dropped."""
    r = header_region(lines)
    body = lines[r[1]:] if r else lines
    out = []
    for line in body:
        s = re.sub(r"\s+", " ", line).strip()
        if not s or s in ("}", "{", ")", "})", "]") or s.startswith(("import ", "#include ")):
            continue
        out.append(s)
    return out


def main():
    verbose = "--verbose" in sys.argv
    if subprocess.run(["git", "-C", REPO, "cat-file", "-e", f"{BASELINE}^{{commit}}"], capture_output=True).returncode:
        sys.exit(f"Upstream baseline {BASELINE[:7]} is not in this clone; fetch full history (fetch-depth: 0).")

    base_files = set(git("ls-tree", "-r", "--name-only", BASELINE).splitlines())
    upstream = {}
    for p in base_files:
        if CODE.search(p):
            lines = git("show", f"{BASELINE}:{p}").split("\n")
            upstream[p] = (code_body(lines), upstream_holders(lines))
    upstream_sets = {p: set(body) for p, (body, _) in upstream.items()}

    problems = []
    counts = {}

    def bad(path, msg):
        problems.append(f"{path}: {msg}")

    for path in git("ls-files").splitlines():
        if SKIP.search(path) or not os.path.isfile(os.path.join(REPO, path)):
            continue
        try:
            with open(os.path.join(REPO, path), encoding="utf-8") as f:
                cur = f.read().split("\n")
        except UnicodeDecodeError:
            continue
        spdx = spdx_of(cur)
        holders = copyright_lines(cur)

        if path in base_files:
            old = git("show", f"{BASELINE}:{path}").split("\n")
            old_region = header_region(old)
            for h in upstream_holders(old):
                if h not in holders:
                    bad(path, f"upstream copyright line missing or altered: {h!r}")
            if old == cur or not old_region:
                counts["upstream, unchanged or headerless"] = counts.get("upstream, unchanged or headerless", 0) + 1
                continue
            n = added_line_count(old, cur)
            if n < MIN_ADDED:
                counts["upstream, trivially modified"] = counts.get("upstream, trivially modified", 0) + 1
                r = header_region(cur)
                if not r or cur[r[0]:r[1]] != old[old_region[0]:old_region[1]]:
                    bad(path, f"only {n} new line(s) since upstream, so the header must stay exactly as upstream wrote it")
            else:
                counts["upstream, modified"] = counts.get("upstream, modified", 0) + 1
                if spdx != SPDX_MIXED:
                    bad(path, f"modified upstream file ({n} new lines) must say SPDX {SPDX_MIXED!r}, found {spdx!r}")
                if not any(h.startswith("Portions Copyright") for h in holders):
                    bad(path, "modified upstream file needs a 'Portions Copyright' line after the upstream one")
            continue

        if not HEADER_REQUIRED.search(path):
            continue
        counts["new"] = counts.get("new", 0) + 1
        if spdx is None:
            bad(path, f"new file has no SPDX-License-Identifier (expected {SPDX_NEW!r})")
            continue
        if not holders:
            bad(path, "new file has no copyright line")

        copied_from = None
        if CODE.search(path) and path not in COPY_EXCEPTIONS:
            body = code_body(cur)
            body_set = set(body)
            best = 0
            for src, src_set in upstream_sets.items():
                if len(body_set & src_set) < MIN_RUN:
                    continue
                sm = difflib.SequenceMatcher(None, body, upstream[src][0], autojunk=False)
                run = max((b.size for b in sm.get_matching_blocks()), default=0)
                if run >= MIN_RUN and run > best:
                    best, copied_from = run, src
            if copied_from and verbose:
                print(f"  {path}: {best}-line run copied from {copied_from}")

        has_upstream_holder = any(not h.startswith("Portions ") and re.search(r"WireGuard LLC|Donenfeld", h) for h in holders)
        if copied_from:
            want = upstream[copied_from][1]
            if spdx != SPDX_MIXED:
                bad(path, f"contains code copied from {copied_from}, so SPDX must be {SPDX_MIXED!r}, found {spdx!r}")
            for h in want:
                if h not in holders:
                    bad(path, f"contains code copied from {copied_from}; add its copyright line {h!r}")
            if not any(h.startswith("Portions Copyright") for h in holders):
                bad(path, "contains copied upstream code; add a 'Portions Copyright' line")
        elif has_upstream_holder:
            if spdx != SPDX_MIXED:
                bad(path, f"carries an upstream copyright line, so SPDX must be {SPDX_MIXED!r}, found {spdx!r}")
        elif spdx != SPDX_NEW:
            bad(path, f"new file must say SPDX {SPDX_NEW!r}, found {spdx!r}")

    for k, v in sorted(counts.items()):
        print(f"{v:4d} {k}")
    if problems:
        print(f"\n{len(problems)} licence header problem(s). See SUBLICENSING for the rules.\n", file=sys.stderr)
        for p in problems:
            print(f"::error::{p}" if os.environ.get("GITHUB_ACTIONS") else p, file=sys.stderr)
        sys.exit(1)
    print("Licence headers OK.")


if __name__ == "__main__":
    main()
