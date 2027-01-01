import plistlib
import subprocess
import sys
from pathlib import Path

app = Path(sys.argv[1])
subprocess.run(["codesign", "--verify", "--strict", str(app)], check=True)
info = plistlib.loads((app / "Info.plist").read_bytes())
if not info.get("NSHealthShareUsageDescription", "").strip():
    sys.exit("Missing Apple Health read description")
if "NSHealthUpdateUsageDescription" in info:
    sys.exit("Unexpected Apple Health write description")
if "NSBluetoothAlwaysUsageDescription" in info or "bluetooth-central" in info.get("UIBackgroundModes", []):
    sys.exit("Unexpected Bluetooth access in consumer build")
entitlements = plistlib.loads(subprocess.check_output(["codesign", "-d", "--xml", "--entitlements", "-", str(app)]))
for key in ("com.apple.developer.healthkit", "com.apple.developer.healthkit.background-delivery"):
    if entitlements.get(key) is not True:
        sys.exit(f"Missing {key}")
for binary in [app / info["CFBundleExecutable"], *app.glob("*.dylib")]:
    data = binary.read_bytes()
    for label in (b"Preview Onboarding", b"BLE Diagnostics", b"Start Replay", b"Record T6", b"Personal mode"):
        if label in data:
            sys.exit(f"Developer control found in {binary.name}: {label.decode()}")
print("Signature, privacy descriptions, HealthKit entitlements and developer label checks passed.")
