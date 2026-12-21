#!/usr/bin/env python3
"""Carry the requested App Group in each bundle for downstream provisioning."""
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

app = Path(sys.argv[1]).resolve()
plugin, = (app / "PlugIns").glob("*.appex")
with tempfile.TemporaryDirectory() as temp:
    for bundle in (plugin, app):
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        group = info["PrismAppGroup"]
        if not group.startswith("group.") or "$" in group:
            raise ValueError("Expected an expanded App Group identifier")
        entitlements = {"com.apple.security.application-groups": [group]}
        path = Path(temp) / "groups.plist"
        path.write_bytes(plistlib.dumps(entitlements))
        # An ad-hoc signature carries the request to the personal signer. The
        # final device signature and its provisioning profile authorize access.
        subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none",
                        "--generate-entitlement-der", "--entitlements", str(path), str(bundle)], check=True)
        actual = subprocess.check_output(["codesign", "--display", "--entitlements", "-", "--xml", str(bundle)])
        if plistlib.loads(actual).get("com.apple.security.application-groups") != [group]:
            raise ValueError(f"Missing requested App Group in {bundle.name}")
        subprocess.run(["codesign", "--verify", "--strict", str(bundle)], check=True)
        print(f"Verified requested App Group {group} on {bundle.name}")
