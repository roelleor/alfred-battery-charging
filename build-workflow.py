#!/usr/bin/env python3
"""Build the Apple silicon helper and package the workflow for Alfred."""

from pathlib import Path
import shutil
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile


def main():
    """Write an Alfred import archive whose workflow files are at the archive root."""
    repo = Path(__file__).resolve().parent
    output = repo / "Battery Charging.alfredworkflow"

    with tempfile.TemporaryDirectory(prefix="alfred-battery-", dir=repo) as temporary:
        temporary = Path(temporary)
        workflow = temporary / "workflow"
        shutil.copytree(repo / "workflow", workflow, ignore=shutil.ignore_patterns(".DS_Store"))
        subprocess.run(["/usr/bin/plutil", "-lint", workflow / "info.plist"], check=True)

        helper = workflow / "battery-charge"
        subprocess.run(
            [
                "/usr/bin/clang",
                "-arch", "arm64",
                "-fobjc-arc",
                "-Wall",
                "-Wextra",
                "-framework", "Foundation",
                workflow / "battery-charge.m",
                "-o", helper,
            ],
            check=True,
        )
        subprocess.run(["/usr/bin/codesign", "--verify", helper], check=True)

        package = temporary / output.name
        with ZipFile(package, "w", compression=ZIP_DEFLATED) as archive:
            for path in sorted(workflow.iterdir()):
                archive.write(path, path.name)
        package.replace(output)

    print(output)


if __name__ == "__main__":
    main()
