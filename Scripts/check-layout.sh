#!/bin/bash
# Use only a dedicated simulator. All meals come from local test fixtures.
set -eu
cd "$(dirname "$0")/.."
sim=${1:?Pass a dedicated simulator UDID}
out=${2:-$(mktemp -d "${TMPDIR:-/tmp}/ritm-layout.XXXXXX")}
mkdir -p "$out"
echo "Layout results in $out"
base=(-project Ritm.xcodeproj -scheme Ritm -destination "platform=iOS Simulator,id=$sim" -derivedDataPath "$out/build" -parallel-testing-enabled NO -jobs 2)
xcodebuild "${base[@]}" build-for-testing >"$out/build.log" 2>&1 || { tail -40 "$out/build.log"; exit 1; }
failed=0
export TEST_RUNNER_RITM_LAYOUT=1
for size in ${RITM_SIZES:-L XXXL AccessibilityXXL AccessibilityXXXL}; do
    case "$size" in
        L|XXXL|AccessibilityXXL|AccessibilityXXXL) ;;
        *) echo "Unknown text size $size" >&2; exit 2 ;;
    esac
    export TEST_RUNNER_RITM_TEXT_SIZE="UICTContentSizeCategory$size"
    cases=(-only-testing:RitmUITests/RitmUITests/testCompactAndAccessibleLayout
           -only-testing:RitmUITests/RitmUITests/testCopyYesterdayToToday
           -only-testing:RitmUITests/RitmUITests/testEmptyDayAndBarcodeLayout)
    if [[ "$size" == L ]]; then cases+=(-only-testing:RitmUITests/RitmUITests/testAccessibilityReview); fi
    xcodebuild "${base[@]}" "${cases[@]}" -resultBundlePath "$out/$size.xcresult" test-without-building >"$out/$size.log" 2>&1 || failed=1
    grep -E 'error:|Test Case .* (failed|passed)|Invalid frame dimension|^Accessibility ' "$out/$size.log" || true
done
exit "$failed"
