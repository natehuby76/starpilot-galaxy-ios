#!/bin/sh
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/Wire.swift GalaxyBluetooth/PairingCode.swift GalaxyBluetooth/PairingKeyStore.swift tests/PairingPhoneRegression.swift -o "$test_dir/pairing-phone-tests"

swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/Wire.swift GalaxyBluetooth/PairingCode.swift GalaxyBluetooth/ClaimPairing.swift tests/ClaimPairingRegression.swift -o "$test_dir/claim-pairing-tests"
"$test_dir/claim-pairing-tests"
python3 tests/extract_claim_transport.py "$test_dir/ClaimTransportProbe.swift"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/Wire.swift GalaxyBluetooth/PairingCode.swift "$test_dir/ClaimTransportProbe.swift" -o "$test_dir/claim-transport-tests"
"$test_dir/claim-transport-tests"
"$test_dir/pairing-phone-tests"

python3 tests/extract_carplay_navigation.py "$test_dir/NavigationProbe.swift"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library "$test_dir/NavigationProbe.swift" -o "$test_dir/carplay-navigation-tests"
"$test_dir/carplay-navigation-tests"

python3 tests/extract_carplay_video.py "$test_dir/CarPlayVideoProbe.swift"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library "$test_dir/CarPlayVideoProbe.swift" -o "$test_dir/carplay-video-tests"
"$test_dir/carplay-video-tests"

python3 tests/extract_discovery_lifecycle.py "$test_dir/DiscoveryLifecycle.swift"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library "$test_dir/DiscoveryLifecycle.swift" -o "$test_dir/discovery-lifecycle-tests"
"$test_dir/discovery-lifecycle-tests"

python3 tests/extract_connection_monitor.py "$test_dir/MonitorProbe.swift"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library "$test_dir/MonitorProbe.swift" -o "$test_dir/monitor-tests"
"$test_dir/monitor-tests"

python3 tests/extract_bluetooth_reads.py "$test_dir/BluetoothReadProbe.swift"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library "$test_dir/BluetoothReadProbe.swift" -o "$test_dir/bluetooth-read-tests"
"$test_dir/bluetooth-read-tests"
python3 tests/extract_bluetooth_setup.py "$test_dir/BluetoothSetupProbe.swift"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library "$test_dir/BluetoothSetupProbe.swift" -o "$test_dir/bluetooth-setup-tests"
"$test_dir/bluetooth-setup-tests"
python3 tests/extract_bluetooth_reconnect.py "$test_dir/BluetoothReconnectProbe.swift"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library "$test_dir/BluetoothReconnectProbe.swift" -o "$test_dir/bluetooth-reconnect-tests"
"$test_dir/bluetooth-reconnect-tests"

swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/GalaxyRequestTransport.swift tests/GalaxyReadCacheRegression.swift -o "$test_dir/read-cache-tests"
"$test_dir/read-cache-tests"

swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/AudioPairing.swift tests/AudioPairingRegression.swift -o "$test_dir/audio-pairing-tests"
"$test_dir/audio-pairing-tests"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NotificationSharing.swift tests/NotificationSharingRegression.swift -o "$test_dir/notification-sharing-tests"
"$test_dir/notification-sharing-tests"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/PhoneLocation.swift tests/PhoneLocationRegression.swift -o "$test_dir/phone-location-tests"
"$test_dir/phone-location-tests"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/Wire.swift GalaxyBluetooth/GalaxyRequestTransport.swift tests/LANPairingRegression.swift -o "$test_dir/lan-pairing-tests"
"$test_dir/lan-pairing-tests"

swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/Wire.swift GalaxyBluetooth/HTTP.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NetworkTransport.swift GalaxyBluetooth/PrivateLANHTTP.swift tests/SecretGoodLANRegression.swift -o "$test_dir/secretgood-lan-tests"
"$test_dir/secretgood-lan-tests"
python3 tests/check_lan_contract.py
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/Wire.swift GalaxyBluetooth/HTTP.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NetworkTransport.swift GalaxyBluetooth/PrivateLANHTTP.swift GalaxyBluetooth/GalaxyAssetStore.swift tests/SecretGoodAssetsRegression.swift -o "$test_dir/secretgood-assets-tests"
"$test_dir/secretgood-assets-tests"

python3 tests/extract_legacy_link.py "$test_dir/LegacyLinkProbe.swift"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library "$test_dir/LegacyLinkProbe.swift" -o "$test_dir/legacy-link-tests"
"$test_dir/legacy-link-tests"

swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/Wire.swift GalaxyBluetooth/HTTP.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NetworkTransport.swift GalaxyBluetooth/PrivateLANHTTP.swift GalaxyBluetooth/LoopbackServer.swift tests/LoopbackRecoveryRegression.swift -o "$test_dir/loopback-recovery-tests"
"$test_dir/loopback-recovery-tests"

if command -v node >/dev/null 2>&1; then
  node tests/GalaxyThemeStartup.mjs
  node tests/ToggleSearchRegression.mjs
  node tests/RouteFootageRegression.mjs
else
  echo "Node unavailable: run tests/ToggleSearchRegression.mjs locally for JavaScript search checks."
fi

# Integrated navigation uses the existing destination API and never replays writes.
sed -n '/^struct PhoneRoute {/,/^import CoreLocation/{ /^import CoreLocation/!p; }' GalaxyBluetooth/Navigation/NavigationModel.swift > "$test_dir/phone-route-body"
{ echo 'import MapKit'; cat "$test_dir/phone-route-body"; } > "$test_dir/PhoneRoute.swift"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library "$test_dir/PhoneRoute.swift" tests/MappedJunctionRegression.swift -o "$test_dir/junction-tests"
"$test_dir/junction-tests"

swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/Wire.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/Navigation/NavigationContract.swift GalaxyBluetooth/Navigation/CommaRoute.swift GalaxyBluetooth/Navigation/NativeNavigationAPI.swift tests/NativeNavigationRegression.swift -o "$test_dir/native-navigation-tests"
"$test_dir/native-navigation-tests"

# Places shared from Google or Apple Maps open their coordinates; short links only follow Google redirects.
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/SharedDestination.swift tests/SharedDestinationRegression.swift -o "$test_dir/shared-destination-tests"
"$test_dir/shared-destination-tests"
swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/SharedDestination.swift GalaxyBluetooth/ShareRelay.swift tests/ShareRelayRegression.swift -o "$test_dir/share-relay-tests"
"$test_dir/share-relay-tests"

swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library GalaxyBluetooth/Wire.swift GalaxyBluetooth/HTTP.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NetworkTransport.swift GalaxyBluetooth/PrivateLANHTTP.swift tests/TunnelRegression.swift -o "$test_dir/tunnel-tests"
"$test_dir/tunnel-tests"

python3 tests/check_connection_log.py
python3 tests/check_report_budget.py
python3 tests/check_download_policy.py

python3 tests/check_navigation_recovery.py

python3 tests/check_sentry_push.py
