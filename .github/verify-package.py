"""Verify the checked-in Mac build before publishing it as a GitHub release."""

from pathlib import Path
import plistlib
import re
import sys
from zipfile import ZipFile

tag = sys.argv[1]
with ZipFile("Battery Charging.alfredworkflow") as archive:
    version = plistlib.loads(archive.read("info.plist"))["version"]
    if not re.fullmatch(r"v[0-9]+\.[0-9]+(?:\.[0-9]+)?", tag) or tag != f"v{version}":
        sys.exit(f"Release tag {tag} does not match workflow version {version}")
    files = [p for p in Path("workflow").iterdir() if p.name != ".DS_Store"]
    expected = sorted(["battery-charge"] + [p.name for p in files])
    if sorted(archive.namelist()) != expected or archive.testzip() is not None:
        sys.exit("Unexpected or corrupt archive contents")
    if not (archive.getinfo("battery-charge").external_attr >> 16) & 0o111:
        sys.exit("The packaged helper is missing its executable flag")
    for path in files:
        if path.read_bytes() != archive.read(path.name):
            sys.exit(f"Rebuild the workflow to include changes to {path}")
print(f"Verified Battery Charging {tag}")
