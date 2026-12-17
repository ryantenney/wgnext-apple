#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright © 2026 Ryan Tenney.
#
# Checks every Localizable.strings table against its Base.lproj (the English
# source text) and against the Swift code that looks the keys up.
#
# Errors (exit status 1):
#   - .strings syntax errors, duplicate keys, empty values
#   - keys a translation has but Base does not (usually a renamed key)
#   - format specifiers in a value that its key's call site does not supply:
#     added, or of another type. These print garbage or crash.
#   - keys used in code but not defined in Base, tr(format:) calls with the wrong
#     number of arguments, and format strings looked up with plain tr()
#
# Warnings (exit status 0):
#   - keys a translation lacks; the apps show the Base text for those
#   - translations that leave out a specifier (safe, but the value is not shown)
#   - Base keys no code mentions, and lookups whose key is not a literal
#
# Usage: scripts/check-localization.py [--missing LANG] [--verbose]
#   --missing LANG   also list the keys LANG lacks, with their English text

import argparse
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Each target's string table lives next to the code that uses it.
TABLES = ["Sources/WireGuardApp", "Sources/WireGuardNetworkExtension", "Sources/WireGuardWidget"]

STRINGS_TOKEN = re.compile(
    r'\s+|//[^\n]*|/\*.*?\*/'
    r'|(?P<entry>(?:"(?P<quoted>(?:[^"\\]|\\.)*)"|(?P<bare>[\w.-]+))\s*=\s*"(?P<value>(?:[^"\\]|\\.)*)"\s*;)',
    re.S)
SPECIFIER = re.compile(
    r"%(?:(?P<position>\d+)\$)?(?P<flags>[-+ 0#']*)(?:\d+)?(?:\.\d+)?"
    r"(?P<length>hh|h|ll|l|q|z|t|j|L)?(?P<type>[@dDiuUxXoOfFeEgGaAcCsSp%])")
LOOKUP = re.compile(r"(?<![\w.])(?P<func>tr|NSLocalizedString)\(")
LITERAL = re.compile(r'@?"((?:[^"\\]|\\.)*)"')


def rel(path):
    return os.path.relpath(path, REPO)


def line_of(text, offset):
    return text.count("\n", 0, offset) + 1


class Report:
    def __init__(self):
        self.errors = []
        self.warnings = []

    def error(self, path, line, message):
        self.errors.append(f"{rel(path)}:{line}: error: {message}")

    def warning(self, path, line, message):
        self.warnings.append(f"{rel(path)}:{line}: warning: {message}")


def parse_strings(path, report):
    """key -> (value, line)"""
    with open(path, encoding="utf-8") as f:
        text = f.read()
    entries = {}
    offset = 0
    while offset < len(text):
        m = STRINGS_TOKEN.match(text, offset)
        if not m:
            report.error(path, line_of(text, offset), f"syntax error near {text[offset:offset + 40]!r}")
            # Resume at the next line.
            offset = text.find("\n", offset)
            if offset < 0:
                break
            continue
        if m.group("entry"):
            key = m.group("quoted") if m.group("quoted") is not None else m.group("bare")
            line = line_of(text, offset)
            if key in entries:
                report.error(path, line, f"duplicate key \"{key}\" (first on line {entries[key][1]})")
            if not m.group("value").strip():
                report.error(path, line, f"empty value for \"{key}\"")
            entries[key] = (m.group("value"), line)
        offset = m.end()
    return entries


def specifiers(text):
    """argument position -> specifier type. Raises ValueError on a malformed format."""
    result = {}
    implicit = 0
    offset = 0
    styles = set()
    while True:
        offset = text.find("%", offset)
        if offset < 0:
            break
        m = SPECIFIER.match(text, offset)
        if not m:
            raise ValueError(f"stray % at {text[offset:offset + 10]!r}")
        offset = m.end()
        if m.group("type") == "%":
            continue
        styles.add(m.group("position") is not None)
        if m.group("position"):
            position = int(m.group("position"))
        else:
            implicit += 1
            position = implicit
        kind = (m.group("length") or "") + {"i": "d", "D": "d"}.get(m.group("type"), m.group("type"))
        if result.setdefault(position, kind) != kind:
            raise ValueError(f"argument {position} is used as both %{result[position]} and %{kind}")
    if len(styles) > 1:
        raise ValueError("mixes positional (%1$@) and plain (%@) specifiers")
    return result


def describe(specs):
    return ", ".join(f"{p}: %{t}" for p, t in sorted(specs.items())) or "none"


def check_format(path, key, entry, expected, report):
    """Compare a value's specifiers with the ones expected for its key."""
    value, line = entry
    if not expected and not re.search(r"%(\d+\$)?[-+0#']*\d*(\.\d+)?(hh|h|ll|l|q|z|t|j|L)?[@diuxXofFeEgGcsp]", value):
        return  # Plain text: a lone % is just a percent sign.
    try:
        actual = specifiers(value)
    except ValueError as e:
        report.error(path, line, f"bad format for \"{key}\": {e}")
        return
    if any(expected.get(p) != t for p, t in actual.items()):
        report.error(path, line, f"format mismatch for \"{key}\": has {describe(actual)}; expected {describe(expected)}")
    elif len(actual) < len(expected):
        report.warning(path, line, f"\"{key}\" leaves out {describe({p: t for p, t in expected.items() if p not in actual})}")


def blank_comments(text):
    """Replace comments with spaces, keeping offsets and newlines."""
    out = []
    offset = 0
    pattern = re.compile(r'"(?:[^"\\\n]|\\.)*"|//[^\n]*|/\*.*?\*/', re.S)
    for m in pattern.finditer(text):
        if m.group().startswith('"'):
            continue
        out.append(text[offset:m.start()])
        out.append(re.sub(r"[^\n]", " ", m.group()))
        offset = m.end()
    out.append(text[offset:])
    return "".join(out)


def call_arguments(text, offset):
    """Top-level arguments of the call whose "(" ends just before offset."""
    arguments = []
    start = offset
    depth = 0
    while offset < len(text):
        c = text[offset]
        if c == '"':
            offset = skip_string(text, offset)
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            if depth == 0:
                arguments.append(text[start:offset].strip())
                return arguments
            depth -= 1
        elif c == "," and depth == 0:
            arguments.append(text[start:offset].strip())
            start = offset + 1
        offset += 1
    return arguments


def skip_string(text, offset):
    """Offset just past the string literal that starts at offset."""
    offset += 1
    while offset < len(text) and text[offset] != '"':
        if text.startswith("\\(", offset):
            depth = 1
            offset += 2
            while offset < len(text) and depth:
                if text[offset] == '"':
                    offset = skip_string(text, offset)
                    continue
                depth += {"(": 1, ")": -1}.get(text[offset], 0)
                offset += 1
        else:
            offset += 2 if text[offset] == "\\" else 1
    return offset + 1


def literal_keys(argument):
    """The keys an argument can evaluate to, or None if that isn't evident."""
    m = LITERAL.fullmatch(argument)
    if m:
        return None if "\\(" in m.group(1) else [m.group(1)]
    m = re.fullmatch(r'[^"?]*\?\s*(@?"(?:[^"\\]|\\.)*")\s*:\s*(@?"(?:[^"\\]|\\.)*")', argument)
    if m and "\\(" not in argument:
        return [LITERAL.fullmatch(g).group(1) for g in m.groups()]
    return None


def check_source(path, base, report):
    """Check each lookup in a source file; returns every string literal in it."""
    with open(path, encoding="utf-8") as f:
        text = blank_comments(f.read())
    for m in LOOKUP.finditer(text):
        if re.search(r"\bfunc\s+$", text[max(0, m.start() - 10):m.start()]):
            continue
        line = line_of(text, m.start())
        arguments = call_arguments(text, m.end())
        is_format = arguments[0].startswith("format:")
        keys = literal_keys(re.sub(r"^format:\s*", "", arguments[0]))
        if keys is None:
            if os.path.basename(path) != "LocalizationHelper.swift":
                report.warning(path, line, f"key is not a literal, cannot be checked: {arguments[0][:60]}")
            continue
        for key in keys:
            if base is None:
                report.error(path, line, f"\"{key}\" is looked up in code that no string table covers")
            elif key not in base:
                report.error(path, line, f"\"{key}\" is not defined in Base.lproj")
            elif m.group("func") == "tr":
                try:
                    needed = max(specifiers(key), default=0)
                except ValueError:
                    continue  # Reported against the table.
                if is_format and needed != len(arguments) - 1:
                    report.error(path, line, f"\"{key}\" takes {needed} argument(s), called with {len(arguments) - 1}")
                elif not is_format and needed:
                    report.error(path, line, f"format string \"{key}\" is looked up without tr(format:)")
    return set(LITERAL.findall(text))


def main():
    parser = argparse.ArgumentParser(description="Check Localizable.strings against Base and the code.")
    parser.add_argument("--missing", metavar="LANG", help="list the keys LANG lacks, with their English text")
    parser.add_argument("--verbose", action="store_true", help="print warnings too")
    options = parser.parse_args()

    report = Report()
    bases = {}
    for table in TABLES:
        root = os.path.join(REPO, table)
        base_path = os.path.join(root, "Base.lproj", "Localizable.strings")
        base = bases[root] = parse_strings(base_path, report)
        expected = {}
        for key, entry in base.items():
            # Keys spell out the arguments they take, so they define the format.
            try:
                expected[key] = specifiers(key)
            except ValueError as e:
                report.error(base_path, entry[1], f"bad format in key \"{key}\": {e}")
                expected[key] = {}
            check_format(base_path, key, entry, expected[key], report)

        print(f"{table}: {len(base)} keys in Base")
        languages = sorted(d[:-len(".lproj")] for d in os.listdir(root) if d.endswith(".lproj") and d != "Base.lproj")
        if languages:
            print(f"  {'':8} {'present':>8} {'missing':>8} {'same as English':>16} {'translated':>11}")
        for language in languages:
            path = os.path.join(root, f"{language}.lproj", "Localizable.strings")
            if not os.path.exists(path):
                continue
            entries = parse_strings(path, report)
            for key, entry in entries.items():
                if key in base:
                    check_format(path, key, entry, expected[key], report)
                else:
                    report.error(path, entry[1], f"\"{key}\" is not defined in Base.lproj")
            missing = [key for key in base if key not in entries]
            present = len(base) - len(missing)
            same = sum(1 for key in base if key in entries and entries[key][0] == base[key][0])
            print(f"  {language:8} {present:8} {len(missing):8} {same:16} {100 * (present - same) / len(base):10.1f}%")
            if language == options.missing:
                for key in missing:
                    print(f"    \"{key}\" = \"{base[key][0]}\";")

    literals = {root: set() for root in bases}
    for directory, _, files in os.walk(os.path.join(REPO, "Sources")):
        for name in sorted(files):
            if name.endswith((".swift", ".m")):
                path = os.path.join(directory, name)
                root = next((r for r in bases if path.startswith(r + os.sep)), None)
                found = check_source(path, bases.get(root), report)
                if root:
                    literals[root] |= found
    for root, base in bases.items():
        for key, (_, line) in base.items():
            if key not in literals[root]:
                report.warning(os.path.join(root, "Base.lproj", "Localizable.strings"), line, f"\"{key}\" is not used in code")

    if options.verbose:
        print("\n".join(report.warnings))
    print("\n".join(report.errors), file=sys.stderr, end="\n" if report.errors else "")
    print(f"{len(report.errors)} error(s), {len(report.warnings)} warning(s)"
          + ("" if options.verbose or not report.warnings else "; --verbose lists the warnings"))
    return 1 if report.errors else 0


if __name__ == "__main__":
    sys.exit(main())
