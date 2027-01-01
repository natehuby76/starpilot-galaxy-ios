from pathlib import Path
app = Path('GalaxyBluetooth/GalaxyBluetoothApp.swift').read_text(encoding='utf-8')
settings = Path('GalaxyBluetooth/ConnectionSettingsView.swift').read_text(encoding='utf-8')
forget = app.split('func resetPairingForReconnect() {')[1].split('func selectDiscoveredComma')[0]
for needed in ['bluetooth.forgetSavedDevice()', 'PairingKeyStore.remove()', 'galaxy.comma.identity', 'galaxy.lan.address', 'forgetTunnel()', 'lan.clearEndpoint()', 'discovery.start()']:
  assert needed in forget, f'Forget this comma must clear {needed}'
reset = app.split('func resetNetworkConnection() {')[1].split('func forgetComma()')[0]
for kept in ['PairingKeyStore.remove()', 'forgetTunnel()', 'galaxy.comma.identity', 'galaxy.lan.address', 'forgetSavedDevice']:
  assert kept not in reset, f'Reset network must keep saved data: {kept}'
assert 'restartNetworkSearch(' in reset
assert app.count('restartNetworkSearch(reason:') == 3
assert 'model.resetNetworkConnection()' in settings and 'model.forgetComma()' in settings
assert 'Forget this comma?' in settings
