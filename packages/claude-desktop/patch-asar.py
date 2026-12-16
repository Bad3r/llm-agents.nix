#!/usr/bin/env python3
"""Stop Claude Desktop from replacing PATH with a fixed system allowlist.

At startup, and again under a remote flag, the main process sets PATH to
/usr/bin:/bin:...:/run/current-system/sw/bin. Children such as xdg-open then
miss user profiles (Home Manager, ~/.local/bin), and links open in whichever
browser the allowlist happens to reach. Every bundle that declares the
narrowing carries its own copy of the function; each one becomes a no-op.
With CLAUDE_DESKTOP_STARTED_PATH unset, the restore helpers return PATH as is.

The asar header records file offsets, so each replacement is padded with
spaces to the original's byte length instead of re-packing the archive.
Minified identifiers change between releases, so the pattern captures them.
"""

import argparse
import re
import sys
from pathlib import Path

DECLARATION = b'="CLAUDE_DESKTOP_NARROWED_PATH"'

NARROW_PATH = re.compile(
    rb"(?P<head>function [\w$]+\([\w$]+\)\{)"
    rb"let (?P<path>[\w$]+)=[^;{}]*;"
    rb"process\.env\[[\w$]+\]=[^,;{}]*,"
    rb"process\.env\[[\w$]+\]=(?P=path),"
    rb"process\.env\.PATH=(?P=path)\}"
)


def main() -> None:
    """Patch the asar archive in place."""
    parser = argparse.ArgumentParser()
    parser.add_argument("asar", type=Path)
    args = parser.parse_args()
    asar: Path = args.asar

    data = asar.read_bytes()
    declarations = data.count(DECLARATION)
    matches = list(NARROW_PATH.finditer(data))
    if declarations == 0 or len(matches) != declarations:
        sys.exit(
            f"expected one PATH narrowing function per declaration ({declarations}), "
            f"got {len(matches)}"
        )
    for m in reversed(matches):
        replacement = (m["head"] + b"}").ljust(len(m[0]), b" ")
        data = data[: m.start()] + replacement + data[m.end() :]
    asar.write_bytes(data)


if __name__ == "__main__":
    main()
