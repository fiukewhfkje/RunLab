import plistlib
import subprocess
import sys
from pathlib import Path

app = Path(sys.argv[1])
subprocess.run(["codesign", "--verify", "--strict", str(app)], check=True)
info = plistlib.loads((app / "Info.plist").read_bytes())
if not info.get("NSHealthShareUsageDescription", "").strip():
    sys.exit("Missing Apple Health read description")
if not info.get("NSHealthUpdateUsageDescription", "").strip():
    sys.exit("Missing manual workout write description")
if info.get("ITSAppUsesNonExemptEncryption") is not False:
    sys.exit("Expected ITSAppUsesNonExemptEncryption to be false")
if any(key in info for key in ("NSBluetoothAlwaysUsageDescription", "NSBluetoothPeripheralUsageDescription", "TreadmillName")) or "bluetooth-central" in info.get("UIBackgroundModes", []):
    sys.exit("Unexpected Bluetooth access in consumer build")
manifest_path = app / "PrivacyInfo.xcprivacy"
if not manifest_path.is_file():
    sys.exit("Missing privacy manifest")
manifest = plistlib.loads(manifest_path.read_bytes())
reasons = {
    entry["NSPrivacyAccessedAPIType"]: entry["NSPrivacyAccessedAPITypeReasons"]
    for entry in manifest.get("NSPrivacyAccessedAPITypes", [])
}
for category, reason in (("UserDefaults", "CA92.1"), ("FileTimestamp", "C617.1")):
    if reason not in reasons.get("NSPrivacyAccessedAPICategory" + category, []):
        sys.exit(f"Missing required reason for {category}")
entitlements = plistlib.loads(subprocess.check_output(["codesign", "-d", "--xml", "--entitlements", "-", str(app)]))
for key in ("com.apple.developer.healthkit", "com.apple.developer.healthkit.background-delivery"):
    if entitlements.get(key) is not True:
        sys.exit(f"Missing {key}")
for binary in [app / info["CFBundleExecutable"], *app.glob("*.dylib")]:
    data = binary.read_bytes()
    if any(marker in data for marker in (b"CoreBluetooth.framework/", b"RecorderModePicker", b"TraceControl", b"SavedTraceLabel")):
        sys.exit(f"Personal recorder found in {binary.name}")
    for label in (b"Preview Onboarding", b"BLE Diagnostics", b"Start Replay", b"Record T6", b"T6 Recorder", b"T6 trace saved"):
        if label in data:
            sys.exit(f"Developer control found in {binary.name}: {label.decode()}")
print("Signature, privacy descriptions and manifest, HealthKit entitlements and developer label checks passed.")
