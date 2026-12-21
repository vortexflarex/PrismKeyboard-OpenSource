#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 Scripts/create-project.py
mkdir -p build/Diagnostics
prism_simulator_id="$(xcrun simctl list devices available --json | python3 -c 'import sys,json; d=json.load(sys.stdin); phones=[x for runtime,items in d["devices"].items() for x in items if "iOS-18-5" in runtime and "iPhone" in x["name"] and x.get("isAvailable",False)]; assert phones,"No available iPhone simulator"; print(next((x["udid"] for x in phones if x["state"]=="Booted"), phones[0]["udid"]))')"
xcrun simctl boot "$prism_simulator_id" || true
xcrun simctl bootstatus "$prism_simulator_id" -b
printf %s "Prism clipboard fixture" | xcrun simctl pbcopy "$prism_simulator_id"
set +e
xcodebuild -project PrismKeyboard.xcodeproj -scheme Prism -configuration Debug \
  -sdk iphonesimulator -destination "platform=iOS Simulator,id=$prism_simulator_id" \
  -derivedDataPath build/Simulator -resultBundlePath build/PrismRuntimeTests.xcresult \
  -parallel-testing-enabled NO ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- test
prism_test_status=$?
xcrun xcresulttool export attachments --path build/PrismRuntimeTests.xcresult --output-path build/Diagnostics/Attachments >/dev/null 2>&1 || true
xcrun simctl spawn "$prism_simulator_id" log show --last 10m --style compact --predicate 'process == "PrismKeyboard"' >build/Diagnostics/keyboard-system.log 2>&1
python3 - <<'PY'
from pathlib import Path
import shutil,os
reports=Path.home()/"Library/Logs/DiagnosticReports"
target=Path("build/Diagnostics")
for p in reports.glob("*PrismKeyboard*"):
    if p.is_file():
        shutil.copy2(p,target/p.name)
        if p.suffix in [".ips",".crash"]:
            print("KEYBOARD CRASH REPORT:",p.name)
            print(p.read_text(errors="replace")[:35_000])
PY
exit "$prism_test_status"
