#!/usr/bin/env python3
"""Check that this interpreter's installed packages match a requirements file.

    path/to/.venv/bin/python -I scripts/check-venv-pins.py requirements.txt

Run it with the interpreter that will run the tests: it reads that
environment's packages. Every `name==version` line must be installed at
exactly that version. Other requirement lines (ranges) only have to be
installed. Prints one line per difference and exits 1 if there are any.

Standard library only, so it runs in any venv.
"""
import re
import sys
from importlib import metadata

# name, optional [extras], optional ==version, then anything else (a range)
REQUIREMENT = re.compile(
    r"^(?P<name>[A-Za-z0-9][A-Za-z0-9._-]*)\s*(?:\[[^\]]*\])?\s*"
    r"(?:==\s*(?P<pin>[^\s,;*]+)\s*$)?"
)


def differences(requirements_path: str) -> list[str]:
    out: list[str] = []
    seen = 0
    with open(requirements_path, encoding="utf-8") as f:
        for raw in f:
            line = raw.split(" #")[0].strip()
            if not line or line.startswith("#"):
                continue
            # Options (-r, --hash, ...) and environment markers aren't used in
            # our files. Fail on them rather than pass something unchecked.
            match = REQUIREMENT.match(line)
            if line.startswith("-") or ";" in line or not match:
                out.append(f"cannot check this line: {line}")
                continue
            seen += 1
            name, pin = match["name"], match["pin"]
            try:
                installed = metadata.version(name)
            except metadata.PackageNotFoundError:
                out.append(f"{name}: not installed (wanted {pin or line})")
                continue
            if pin and installed != pin:
                out.append(f"{name}: installed {installed}, pinned {pin}")
    if not seen and not out:
        out.append(f"no requirements found in {requirements_path}")
    return out


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        found = differences(sys.argv[1])
    except OSError as e:
        print(f"cannot read {sys.argv[1]}: {e}")
        return 1
    for item in found:
        print(item)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
