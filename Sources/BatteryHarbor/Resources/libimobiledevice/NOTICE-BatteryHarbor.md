# Bundled libimobiledevice helpers

This folder is an optional, unmodified copy of the universal (arm64 + x86_64) helper
binaries and runtime libraries that the AirBattery project distributes for macOS:

- Source: https://github.com/lihaoyun6/AirBattery/tree/main/AirBattery/libimobiledevice
- libimobiledevice commit referenced by that project: `73b6fd1`
- `comptest` source: https://gist.github.com/nikias/ebc6e975dc908f3741af0f789c5b1088
- `wificonnection.c` is part of the same folder and is LGPL-2.1-or-later.

libimobiledevice and its runtime libraries are licensed under the GNU Lesser General
Public License, version 2.1 or later. The full license text is in `COPYING`. The binaries
are dynamically linked and are not modified; BatteryHarbor only invokes them as separate
processes. BatteryHarbor's own source remains under its repository license.

BatteryHarbor never requires these files: without them the app keeps the Bluetooth and
`system_profiler` paths and reports the USB / Wi-Fi bridge as unavailable.
