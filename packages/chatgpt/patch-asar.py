#!/usr/bin/env python3
"""Apply byte-length-preserving source patches inside app.asar.

The asar header records file offsets, so every replacement is padded with
spaces to the original's exact byte length instead of re-packing the archive.
Minified identifiers change between releases, so patterns are regexes that
capture the identifiers they need instead of hard-coding them.
"""

import argparse
import re
import sys
from collections.abc import Callable
from pathlib import Path

# detect-libc's process.report probe trips a CFI guard in the bundled
# Owl/Electron runtime on NixOS and kills the process with SIGILL. With the
# guard false, detect-libc falls back to its ELF/filesystem/ldd probes. Both
# the main process and @parcel/watcher's named worker load this copy.
SKIP_PROCESS_REPORT = (
    re.compile(rb"isLinux\(\) && process\.report"),
    lambda _m: b"false /* nix:skip report */",
)

# The app copies bundled plugins to ~/.codex with fs.cp, which preserves the
# store's read-only modes, and then fails to rewrite manifests there. `exec` is
# the promisified execFile helper from the darwin `ditto` branch; dropping
# `void`, GNU `cp -T` and `+w` for `u+w` stay inside the byte budget.
COPY_PLUGINS_WRITABLE = re.compile(
    rb"(?P<head>async function(?: [\w$]+)?\(e,t\)\{"
    rb'if\("darwin"===(?P<plat>[\w$]+\(\)\.platform)\)\{'
    rb'let [\w$]+=\(\)=>(?P<exec>[\w$]+)\("/usr/bin/ditto",\["--noqtn",e,t\]\);'
    rb"try\{.{0,200}?\}return\}"
    rb'if\("win32"!==(?P=plat)\)return )'
    rb"void await [\w$]+\(\)\.cp\(e,t,\{recursive:!0,verbatimSymlinks:!0\}\);"
)


def _copy_writable(m: re.Match[bytes]) -> bytes:
    return (
        m["head"]
        + b"await "
        + m["exec"]
        + b'("cp",["-rT",e,t]),await '
        + m["exec"]
        + b'("chmod",["-R","+w",t]);'
    )


# The Local Work executor copies codex-app-tools to executor-plugins with
# fs.cp and then cannot write .mcp.json into the read-only result. `exec` is
# the promisified execFile from the plugin copy above, in scope here too. The
# command path is under cwd, so a prefix replace stands in for path.relative,
# and `+w` for `u+w`, to stay inside the byte budget. The replace callback
# keeps `$` in the destination literal.
COPY_EXECUTOR_PLUGIN_WRITABLE = re.compile(
    rb"(?P<cp>await [\w$]+\(\)\.cp\((?P<server>[\w$]+)\.cwd,(?P<dst>[\w$]+),\{recursive:!0\}\)),"
    rb'"win32"!==process\.platform&&\((?P=server)\.command=(?P<path>[\w$]+\(\))\.join\('
    rb"(?P=dst),(?P=path)\.relative\((?P=server)\.cwd,(?P=server)\.command\)\)\),"
)


# Both app-server launchers mark a resolved external CLI as "override".
# Drop the desktop's credential rollout from its config array in that case.
# Explicit CLI arguments stay intact. The Windows sandbox flag is always false
# on Linux, so its initializer provides space for the filter.
APP_SERVER = re.compile(
    rb',(?P<flag>[\w$]+)="win32"===process\.platform&&"local"===[\w$]+\.hostConfig\.kind'
    rb'&&"override"!==(?P<cli>[\w$]+)\.source&&null!=(?P<dir>[\w$]+)'
    rb'&&(?P=cli)\.executablePath===\(0,[\w$]+\.join\)\((?P=dir),"codex\.exe"\),'
    rb"(?=.{0,3500}?\.\.\.(?P=cli)\.args,\.\.\.[\w$]+,\.\.\.(?P<config>[\w$]+)\.flatMap\()"
)


def _external_cli_auth(m: re.Match[bytes]) -> bytes:
    return m.expand(
        rb',\g<flag>=!1;if("override"===\g<cli>.source)'
        rb'\g<config>=\g<config>.filter(x=>x!=="features.secret_auth_storage=true");let '
    )


def _find_matches(
    pattern: re.Pattern[bytes], data: bytes, expected: int
) -> list[re.Match[bytes]]:
    matches = list(pattern.finditer(data))
    if len(matches) != expected:
        sys.exit(
            f"expected {expected} matches for {pattern.pattern[:60]!r}, got {len(matches)}"
        )
    return matches


def _copy_executor_plugin_writable(m: re.Match[bytes]) -> bytes:
    exec_ = _find_matches(COPY_PLUGINS_WRITABLE, m.string, 1)[0]["exec"]
    server, dst = m["server"], m["dst"]
    return (
        m["cp"]
        + b",await "
        + exec_
        + b'("chmod",["-R","+w",'
        + dst
        + b"]),"
        + server
        + b".command="
        + server
        + b".command.replace("
        + server
        + b".cwd,_=>"
        + dst
        + b"),"
    )


PATCHES: list[tuple[re.Pattern[bytes], Callable[[re.Match[bytes]], bytes], int]] = [
    (*SKIP_PROCESS_REPORT, 1),
    # Runs before COPY_PLUGINS_WRITABLE rewrites the function it reads exec from.
    (COPY_EXECUTOR_PLUGIN_WRITABLE, _copy_executor_plugin_writable, 1),
    (COPY_PLUGINS_WRITABLE, _copy_writable, 1),
    (APP_SERVER, _external_cli_auth, 2),
]


def main() -> None:
    """Patch the asar archive in place."""
    parser = argparse.ArgumentParser()
    parser.add_argument("asar", type=Path)
    args = parser.parse_args()
    asar: Path = args.asar

    data = asar.read_bytes()
    _find_matches(re.compile(rb'\["features\.secret_auth_storage=true"\]'), data, 1)
    for pattern, build, expected in PATCHES:
        for m in _find_matches(pattern, data, expected):
            original = m.group(0)
            replacement = build(m)
            if len(replacement) > len(original):
                sys.exit(f"replacement longer than original: {replacement[:60]!r}...")
            data = (
                data[: m.start()]
                + replacement.ljust(len(original), b" ")
                + data[m.end() :]
            )
    asar.write_bytes(data)


if __name__ == "__main__":
    main()
