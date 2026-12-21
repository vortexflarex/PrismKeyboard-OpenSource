#!/usr/bin/env python3
"""Dependency-free structural checks; not an Xcode compilation substitute."""
from pathlib import Path
import plistlib
import re
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
project = (root / "PrismKeyboard.xcodeproj/project.pbxproj").read_text()
for directory in ["App", "Keyboard", "Shared"]:
    for path in sorted((root / directory).glob("*.swift")):
        relative = path.relative_to(root).as_posix()
        assert f'"{relative}"' in project, f"Missing source reference: {relative}"
        assert project.count(f'"{relative}"') == 1, f"Duplicate reference: {relative}"

for path in sorted((root / "Configuration").iterdir()):
    if path.suffix in [".plist", ".entitlements", ".xcprivacy"]:
        plistlib.loads(path.read_bytes())
app = plistlib.loads((root / "Configuration/App-Info.plist").read_bytes())
keyboard = plistlib.loads((root / "Configuration/Keyboard-Info.plist").read_bytes())
assert app["PrismAppGroup"] == keyboard["PrismAppGroup"]
assert keyboard["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.keyboard-service"
assert keyboard["NSExtension"]["NSExtensionAttributes"]["RequestsOpenAccess"] is True
for target in ["App", "Keyboard"]:
    entitlement = plistlib.loads((root / f"Configuration/{target}.entitlements").read_bytes())
    assert entitlement["com.apple.security.application-groups"] == [app["PrismAppGroup"]]
assert '"dstSubfolderSpec" = 13;' in project
assert '"name" = "Embed App Extensions";' in project
assert '"APPLICATION_EXTENSION_API_ONLY" = "YES";' in project
scheme = ET.parse(root / "PrismKeyboard.xcodeproj/xcshareddata/xcschemes/Prism.xcscheme")
assert scheme.find(".//BuildableReference").attrib["BuildableName"] == "Prism.app"
for script in ["create-project.py", "package-ipa.py", "check-ipa.py", "validate-project.py"]:
    compile((root / "Scripts" / script).read_text(), script, "exec")
workflow = (root / ".github/workflows/build.yml").read_text()
assert "workflow_dispatch:" in workflow and "runs-on: macos-15" in workflow
assert "Scripts/build-ipa.sh" in workflow
assert (root / "Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png").is_file()
ids = re.findall(r'^\t\t"([A-F0-9]{24})" = \{', project, re.M)
assert len(ids) == len(set(ids)), "Duplicate PBX object IDs"
print("Project structure, property lists, shared storage, scheme and build scripts verified.")
print("This check does not compile the iOS app or verify signing.")
