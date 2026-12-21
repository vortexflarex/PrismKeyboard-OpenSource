#!/usr/bin/env python3
"""Verify extension embedding and matching shared-container configuration."""
import plistlib
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    names = archive.namelist()
    app_infos = [p for p in names if p.startswith("Payload/") and p.count("/") == 2 and p.endswith(".app/Info.plist")]
    if len(app_infos) != 1:
        raise SystemExit("Expected exactly one app.")
    app_info_path = app_infos[0]
    app = plistlib.loads(archive.read(app_info_path))
    extension_infos = [p for p in names if p.startswith(app_info_path.removesuffix("Info.plist") + "PlugIns/") and p.endswith(".appex/Info.plist")]
    if len(extension_infos) != 1:
        raise SystemExit("The IPA must contain the Prism keyboard extension.")
    extension = plistlib.loads(archive.read(extension_infos[0]))
    if extension.get("NSExtension", {}).get("NSExtensionPointIdentifier") != "com.apple.keyboard-service":
        raise SystemExit("The embedded extension isn't an iOS keyboard.")
    if app.get("PrismAppGroup") != extension.get("PrismAppGroup") or not app.get("PrismAppGroup", "").startswith("group."):
        raise SystemExit("The app and keyboard do not have matching App Group identifiers.")
    if not extension["CFBundleIdentifier"].startswith(app["CFBundleIdentifier"] + "."):
        raise SystemExit("The keyboard bundle identifier must be within the app's bundle identifier.")
    for info_path, info in [(app_info_path, app), (extension_infos[0], extension)]:
        executable = info_path.removesuffix("Info.plist") + info["CFBundleExecutable"]
        data = archive.read(executable)
        if data[:4] != b"\xcf\xfa\xed\xfe" or int.from_bytes(data[4:8], "little") != 0x0100000C:
            raise SystemExit("Expected thin arm64 device executables for the app and keyboard.")
    if "iPhoneSimulator" in app.get("CFBundleSupportedPlatforms", []):
        raise SystemExit("A simulator build cannot be installed on an iPhone.")
    print("IPA structure verified: app, arm64 keyboard extension and matching shared-storage identifier.")
    print("Signing entitlements, provisioning and real-device behavior still need verification.")
