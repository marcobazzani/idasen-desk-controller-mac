#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/desk-bluetooth-tests.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT
# A recording module tests the actual manager without initializing the Bluetooth radio.
xcrun swiftc -emit-module -emit-library -module-name CoreBluetooth \
  Tests/CoreBluetooth.swift -o "$build_dir/libCoreBluetooth.dylib" \
  -emit-module-path "$build_dir/CoreBluetooth.swiftmodule"
xcrun swiftc -swift-version 6 -I "$build_dir" -L "$build_dir" -lCoreBluetooth \
  -Xlinker -rpath -Xlinker "$build_dir" \
  "Desk Controller/BluetoothManager.swift" "Desk Controller/Desk control/DeskController.swift" \
  Tests/BluetoothManagerTests.swift \
  -o "$build_dir/BluetoothManagerTests"
"$build_dir/BluetoothManagerTests"
