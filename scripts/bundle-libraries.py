#!/usr/bin/env python3
"""Copy the Mach-O dependency closure into a local application bundle."""
import pathlib
import shutil
import subprocess
import sys

contents = pathlib.Path(sys.argv[1]).resolve()
search_paths = [pathlib.Path(path) for path in sys.argv[2:]]
main = contents / "MacOS" / "Foxium"
frameworks = contents / "Frameworks"
frameworks.mkdir(exist_ok=True)
pending = [main]
copied = {}
while pending:
    binary = pending.pop()
    changes = []
    listing = subprocess.check_output(["otool", "-L", binary], text=True)
    for line in listing.splitlines()[1:]:
        dependency = line.strip().split(" (compatibility", 1)[0]
        if dependency.startswith(("/usr/lib/", "/System/Library/")):
            continue
        source = pathlib.Path(dependency)
        if source.name == binary.name:
            continue
        if dependency.startswith("@rpath/"):
            source = next((folder / source.name for folder in search_paths if (folder / source.name).is_file()),
                          source)
        elif dependency.startswith("@loader_path/"):
            original = copied.get(binary, binary)
            source = original.parent / dependency.removeprefix("@loader_path/")
        if not source.is_absolute() or not source.is_file():
            raise SystemExit(f"Unresolved dependency: {dependency}")
        target = frameworks / source.name
        if target in copied and copied[target] != source.resolve():
            raise SystemExit(f"Conflicting dependencies: {source}")
        if target not in copied:
            copied[target] = source.resolve()
            shutil.copyfile(source, target)
            pending.append(target)
        changes.extend(["-change", dependency, "@executable_path/../Frameworks/" + target.name])
    if binary != main:
        changes.extend(["-id", "@rpath/" + binary.name])
    if changes:
        subprocess.run(["install_name_tool", *changes, binary], check=True, capture_output=True)

for item in (contents.parent, *contents.rglob("*")):
    for attribute in ("com.apple.FinderInfo", "com.apple.ResourceFork"):
        subprocess.run(["xattr", "-d", attribute, item], capture_output=True)

for binary in copied:
    subprocess.run(["codesign", "--force", "--sign", "-", binary], check=True)
subprocess.run(["codesign", "--force", "--sign", "-", contents.parent], check=True)
