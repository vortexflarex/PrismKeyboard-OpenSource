#!/usr/bin/env python3
"""Package an already-compiled device .app. Never treats source as an IPA."""
from pathlib import Path
import plistlib
import stat
import sys
import zipfile

app = Path(sys.argv[1]).resolve()
output = Path(sys.argv[2]).resolve()
if not app.is_dir() or not app.name.endswith(".app"):
    raise SystemExit("Expected a compiled iPhone .app directory.")
info = plistlib.loads((app / "Info.plist").read_bytes())
binary = app / info["CFBundleExecutable"]
if not binary.is_file() or binary.read_bytes()[:4] not in (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
    raise SystemExit("The app does not contain a compiled Mach-O executable.")
output.parent.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
    for file in sorted(app.rglob("*")):
        if file.is_dir():
            continue
        name = "Payload/" + file.relative_to(app.parent).as_posix()
        if file.is_symlink():
            entry = zipfile.ZipInfo(name)
            entry.create_system = 3
            entry.external_attr = (stat.S_IFLNK | 0o777) << 16
            archive.writestr(entry, str(file.readlink()))
        else:
            archive.write(file, name)
print(output)
