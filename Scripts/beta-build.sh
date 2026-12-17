#!/bin/bash
# Build and verify a committed snapshot. Only the calling release lane can upload it.
set -euo pipefail
umask 077
fail() { echo "$*" >&2; exit 1; }
[[ $# == 4 ]] || fail "Usage: $0 OUTPUT_DIR BUILD_NUMBER COMMIT VERSION"
out=$1 build=$2 commit=$3 version=$4
[[ "$out" == /* && -d "$out" && -z "$(ls -A "$out")" ]] || fail "Expected an empty absolute output directory"
[[ "$build" =~ ^[1-9][0-9]*$ && "$version" =~ ^[0-9]+([.][0-9]+){0,2}$ ]] || fail "Invalid build or version"
[[ "$commit" =~ ^[0-9a-f]{40}$ && "$(git rev-parse --verify "$commit^{commit}")" == "$commit" ]] || fail "Expected a full commit SHA"
[[ ${DEVELOPMENT_TEAM:-} =~ ^[A-Z0-9]{10}$ ]] || fail "Set DEVELOPMENT_TEAM to the Apple Developer team ID"

# Avoid inheriting opt-in live HealthKit, network and personal fixture tests.
for flag in "${!TEST_RUNNER_@}" "${!SIMCTL_CHILD_@}" "${!LIVE_@}" "${!FOOD_AUDIT_@}"; do unset "$flag"; done
unset RESTAURANT_FIXTURES RECEIPT_FIXTURES
sim=$(python3 - "${SIMULATOR_ID:-}" <<'PY'
import json, re, subprocess, sys

devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]
choices = []
for runtime, items in devices.items():
    ios = re.search(r"\.iOS-(\d+)-(\d+)", runtime)
    if not ios or int(ios[1]) < 17:
        continue
    for device in items:
        if ".iPhone-" not in device.get("deviceTypeIdentifier", ""):
            continue
        name, udid = device["name"], device["udid"]
        qa = name.startswith(("Ainsi", "Ritm")) and "QA" in name
        if sys.argv[1] and udid != sys.argv[1]:
            continue
        if not sys.argv[1] and (device["state"] != "Shutdown" or not (qa or name.startswith("iPhone"))):
            continue
        choices.append((qa, int(ios[1]), int(ios[2]), udid))
if not choices:
    sys.exit("Set SIMULATOR_ID to an available iPhone simulator with iOS 17 or later.")
print(max(choices)[-1])
PY
)

mkdir "$out/src"
git archive --format=tar "$commit" | tar -xf - -C "$out/src"
cd "$out/src"
source Scripts/test-simulator.sh "$sim"
base=(-project Ainsi.xcodeproj -scheme Ainsi -jobs 4 "CURRENT_PROJECT_VERSION=$build")
echo "Archiving Ainsi $version ($build) and running AinsiTests in parallel…"
xcodebuild "${base[@]}" -configuration Release -destination 'generic/platform=iOS' \
    -archivePath "$out/Release.xcarchive" -derivedDataPath "$out/DD" \
    "DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM" -allowProvisioningUpdates archive >"$out/archive.log" 2>&1 &
archive_pid=$!
xcodebuild "${base[@]}" -parallel-testing-enabled NO -destination "platform=iOS Simulator,id=$sim" \
    -derivedDataPath "$out/Sim" -resultBundlePath "$out/tests.xcresult" \
    -only-testing:AinsiTests test >"$out/tests.log" 2>&1 &
tests_pid=$!
trap 'kill "$archive_pid" "$tests_pid" 2>/dev/null || true; wait "$tests_pid" 2>/dev/null || true; exit 1' INT TERM HUP
failed=0
wait "$tests_pid" || { echo "Tests failed. See $out/tests.log" >&2; failed=1; }
trap 'kill "$archive_pid" 2>/dev/null || true; exit 1' INT TERM HUP
# Release the simulator even if the device archive is still compiling.
stop_test_simulator || failed=1
wait "$archive_pid" || { echo "Archive failed. See $out/archive.log" >&2; failed=1; }
trap - INT TERM HUP
[[ $failed == 0 ]] || exit 1
grep -E 'Executed [1-9][0-9]* tests?,' "$out/tests.log" | tail -1 || fail "No XCTest results in $out/tests.log"

python3 - "$out" "$build" "$version" "$DEVELOPMENT_TEAM" <<'PY'
import plistlib, subprocess, sys
from pathlib import Path

out = Path(sys.argv[1])
build, version, team = sys.argv[2:]
app = out / "Release.xcarchive/Products/Applications/Ainsi.app"
widget, = (app / "PlugIns").glob("*.appex")
watch, = (app / "Watch").glob("*.app")
complications, = (watch / "PlugIns").glob("*.appex")
watch_id = "local.ration.Ritm.watchkitapp"
for bundle, identifier in [(app, "local.ration.Ritm"), (widget, "local.ration.Ritm.AnalysisWidget"),
                           (watch, watch_id), (complications, watch_id + ".widgets")]:
    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    identity = info["CFBundleIdentifier"], info["CFBundleShortVersionString"], info["CFBundleVersion"]
    if identity != (identifier, version, build):
        sys.exit(f"Unexpected identity or version in {bundle.name}")
    if bundle == app and info.get("ITSAppUsesNonExemptEncryption") is not False:
        sys.exit("Review the app's export compliance declaration before distributing.")
    if bundle == watch and info.get("WKCompanionAppBundleIdentifier") != "local.ration.Ritm":
        sys.exit("Unexpected companion for the watch app")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", bundle], check=True)
    signed = subprocess.check_output(["codesign", "-d", "--entitlements", ":-", bundle], stderr=subprocess.DEVNULL)
    profile = subprocess.check_output(["security", "cms", "-D", "-i", bundle / "embedded.mobileprovision"])
    for index, rights in enumerate((plistlib.loads(signed), plistlib.loads(profile)["Entitlements"])):
        if rights["application-identifier"] != f"{team}.{identifier}":
            sys.exit(f"Unexpected team or identifier in {bundle.name}")
        if bundle in (watch, complications):
            groups = rights.get("keychain-access-groups", [])
            expected = f"{team}.{watch_id}.snapshot"
            if expected not in groups and not (index == 1 and f"{team}.*" in groups):
                sys.exit(f"Missing shared watch Keychain group in {bundle.name}")
        elif "group.local.ration.Ritm" not in rights["com.apple.security.application-groups"]:
            sys.exit(f"Missing App Group in {bundle.name}")
        if bundle == app and (not rights["com.apple.developer.healthkit"] or
                "iCloud.local.ration.Ritm" not in rights["com.apple.developer.icloud-container-identifiers"] or
                rights["com.apple.developer.icloud-services"] not in (["CloudKit"], "*")):
            sys.exit("Missing HealthKit or CloudKit capabilities")

(out / "ExportOptions.plist").write_bytes(plistlib.dumps({
    "method": "app-store-connect", "destination": "upload", "teamID": team,
    "signingStyle": "automatic", "manageAppVersionAndBuildNumber": False, "uploadSymbols": True,
}))
print("Verified iPhone and watch apps, widget versions, signatures and capabilities.")
PY
