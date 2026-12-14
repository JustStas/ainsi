#!/bin/bash
# Source with one dedicated simulator UDID before starting Xcode.
# Only a full UDID is safe here. simctl also accepts selectors such as "all".
readonly test_simulator_id=${1:?Pass a dedicated simulator UDID}
if [[ ! "$test_simulator_id" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]]; then
    echo "Expected one simulator UDID." >&2
    exit 2
fi

simulator_is_stopped() {
    xcrun simctl list devices "$test_simulator_id" | grep -Fqi "($test_simulator_id) (Shutdown)"
}

stop_test_simulator() {
    trap - EXIT
    if simulator_is_stopped; then return 0; fi
    if ! xcrun simctl shutdown "$test_simulator_id" || ! simulator_is_stopped; then
        echo "Could not confirm simulator shutdown. Check xcrun simctl list devices." >&2
        return 1
    fi
}

trap stop_test_simulator EXIT
