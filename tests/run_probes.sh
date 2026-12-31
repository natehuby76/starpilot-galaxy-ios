#!/bin/sh
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
: > "$test_dir/jobs"

probe() {
  name="$1"
  shift
  { swiftc -module-cache-path "$test_dir/module-cache" -swift-version 5 -parse-as-library "$@" -o "$test_dir/$name" && "$test_dir/$name"; } > "$test_dir/$name.log" 2>&1 &
  echo "$! $name" >> "$test_dir/jobs"
}

finish() {
  failed=0
  while read -r pid name; do
    if wait "$pid"; then
      cat "$test_dir/$name.log"
    else
      cat "$test_dir/$name.log"
      echo "$name failed" >&2
      failed=1
    fi
  done < "$test_dir/jobs"
  [ "$failed" = 0 ]
}

probe pairing-phone-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/PairingCode.swift GalaxyBluetooth/PairingKeyStore.swift tests/PairingPhoneRegression.swift

probe claim-pairing-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/PairingCode.swift GalaxyBluetooth/ClaimPairing.swift tests/ClaimPairingRegression.swift
python3 tests/extract_claim_transport.py "$test_dir/ClaimTransportProbe.swift"
probe claim-transport-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/PairingCode.swift "$test_dir/ClaimTransportProbe.swift"

python3 tests/extract_carplay_navigation.py "$test_dir/NavigationProbe.swift"
probe carplay-navigation-tests "$test_dir/NavigationProbe.swift"

python3 tests/extract_discovery_lifecycle.py "$test_dir/DiscoveryLifecycle.swift"
probe discovery-lifecycle-tests "$test_dir/DiscoveryLifecycle.swift"

python3 tests/extract_connection_monitor.py "$test_dir/MonitorProbe.swift"
probe monitor-tests "$test_dir/MonitorProbe.swift"

python3 tests/extract_bluetooth_reads.py "$test_dir/BluetoothReadProbe.swift"
probe bluetooth-read-tests "$test_dir/BluetoothReadProbe.swift"
python3 tests/extract_bluetooth_setup.py "$test_dir/BluetoothSetupProbe.swift"
probe bluetooth-setup-tests "$test_dir/BluetoothSetupProbe.swift"
python3 tests/extract_bluetooth_reconnect.py "$test_dir/BluetoothReconnectProbe.swift"
probe bluetooth-reconnect-tests "$test_dir/BluetoothReconnectProbe.swift"

probe read-cache-tests GalaxyBluetooth/GalaxyRequestTransport.swift tests/GalaxyReadCacheRegression.swift

probe audio-pairing-tests GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/AudioPairing.swift tests/AudioPairingRegression.swift
probe notification-sharing-tests GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NotificationSharing.swift tests/NotificationSharingRegression.swift
probe phone-location-tests GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/PhoneLocation.swift tests/PhoneLocationRegression.swift
probe lan-pairing-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/GalaxyRequestTransport.swift tests/LANPairingRegression.swift

probe secretgood-lan-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/HTTP.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NetworkTransport.swift GalaxyBluetooth/PrivateLANHTTP.swift tests/SecretGoodLANRegression.swift
probe zerog-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/HTTP.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NetworkTransport.swift GalaxyBluetooth/PrivateLANHTTP.swift tests/ZeroGRegression.swift
python3 tests/check_lan_contract.py
python3 tests/check_forget_reset.py
probe secretgood-assets-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/HTTP.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NetworkTransport.swift GalaxyBluetooth/PrivateLANHTTP.swift GalaxyBluetooth/GalaxyAssetStore.swift tests/SecretGoodAssetsRegression.swift

python3 tests/extract_legacy_link.py "$test_dir/LegacyLinkProbe.swift"
probe legacy-link-tests "$test_dir/LegacyLinkProbe.swift"

probe loopback-recovery-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/HTTP.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NetworkTransport.swift GalaxyBluetooth/PrivateLANHTTP.swift GalaxyBluetooth/LoopbackServer.swift tests/LoopbackRecoveryRegression.swift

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
probe junction-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/HTTP.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NetworkTransport.swift GalaxyBluetooth/PrivateLANHTTP.swift GalaxyBluetooth/InternetHTTP.swift "$test_dir/PhoneRoute.swift" tests/MappedJunctionRegression.swift

probe internet-http-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/HTTP.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NetworkTransport.swift GalaxyBluetooth/PrivateLANHTTP.swift GalaxyBluetooth/InternetHTTP.swift tests/InternetHTTPRegression.swift

probe native-navigation-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/Navigation/NavigationContract.swift GalaxyBluetooth/Navigation/CommaRoute.swift GalaxyBluetooth/Navigation/NativeNavigationAPI.swift tests/NativeNavigationRegression.swift

# Places shared from Google or Apple Maps open their coordinates; short links only follow Google redirects.
probe shared-destination-tests GalaxyBluetooth/SharedDestination.swift tests/SharedDestinationRegression.swift
probe share-relay-tests GalaxyBluetooth/SharedDestination.swift GalaxyBluetooth/ShareRelay.swift tests/ShareRelayRegression.swift

probe tunnel-tests GalaxyBluetooth/Wire.swift GalaxyBluetooth/HTTP.swift GalaxyBluetooth/GalaxyRequestTransport.swift GalaxyBluetooth/NetworkTransport.swift GalaxyBluetooth/PrivateLANHTTP.swift tests/TunnelRegression.swift

probe home-link-tests GalaxyBluetooth/HomeLink.swift tests/HomeLinkRegression.swift
probe car-status-tests GalaxyBluetooth/CarStatus.swift tests/CarStatusRegression.swift

python3 tests/check_connection_log.py
python3 tests/check_report_budget.py
python3 tests/check_download_policy.py

python3 tests/check_navigation_recovery.py

python3 tests/check_sentry_push.py

python3 tests/check_crash_capture.py

finish
