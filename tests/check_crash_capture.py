from pathlib import Path
import re
capture = Path('GalaxyBluetooth/CrashCapture.swift').read_text(encoding='utf-8')
app = Path('GalaxyBluetooth/GalaxyBluetoothApp.swift').read_text(encoding='utf-8')
delegate = Path('GalaxyBluetooth/SentryPush.swift').read_text(encoding='utf-8')
logs = Path('GalaxyBluetooth/ConnectionEventLog.swift').read_text(encoding='utf-8')
project = Path('GalaxyBluetooth.xcodeproj/project.pbxproj').read_text(encoding='utf-8')

assert 'MXMetricManagerSubscriber' in capture and 'MXMetricManager.shared.add(self)' in capture
assert 'func didReceive(_ payloads: [MXDiagnosticPayload])' in capture
for kind in ['crashDiagnostics', 'hangDiagnostics', 'cpuExceptionDiagnostics']:
    assert f'payload.{kind}' in capture, kind
assert 'pastDiagnosticPayloads' in capture, 'Diagnostics delivered while the app was not running must be collected'
assert 'jsonRepresentation()' in capture

for name in ['maximumTotalBytes', 'maximumRecordBytes', 'maximumRecords', 'reportBytes']:
    match = re.search(rf'static let {name} = ([0-9* ]+)', capture)
    assert match and eval(match.group(1)) > 0, name
assert 'prune()' in capture and 'index >= Self.maximumRecords || total > Self.maximumTotalBytes' in capture

for state in ['"foreground"', '"background"', '"terminated"']:
    assert state in capture, state
assert 'old.state == "foreground"' in capture, 'Only a run that ended in the foreground counts as abnormal'
assert 'previous run ended abnormally' in capture and 'old.version' in capture and 'old.build' in capture and 'seconds' in capture
assert 'KERN_BOOTTIME' in capture
phone = Path('GalaxyBluetooth/PhoneLiveVideo.swift').read_text(encoding='utf-8')
assert 'setPhoneLiveView(true)' in phone[phone.index('override func viewDidAppear'):phone.index('override func viewDidDisappear')]
assert 'setPhoneLiveView(false)' in phone[phone.index('override func viewDidDisappear'):phone.index('private func stop()')]
assert 'current.sampleLiveMemory()' in capture[capture.index('source.setEventHandler'):capture.index('source.resume()')]
assert 'samples.suffix(40)' in capture and 'didReceiveMemoryWarningNotification' in capture
for field in ['phoneLiveSeconds', 'availableMemoryMiB', 'liveMemoryWarnings']:
    assert f'record["{field}"]' in capture
detector = Path('GalaxyBluetooth/DetectorOffloadService.swift').read_text(encoding='utf-8')
assert re.search(r'while started.*?autoreleasepool\s*\{\s*handle\(', detector, re.S)
assert 'try autoreleasepool { try received(' in phone
assert 'phoneState == "background" && carPlayActive' in capture and 'CrashCapture.shared.setCarPlay(active)' in app, 'CarPlay running with the phone backgrounded must count as foreground'

for forbidden in ['UserDefaults', 'Keychain', 'PairingKey', 'Tunnel', 'Bluetooth', 'CoreLocation', 'identifierForVendor', 'ConnectionEventLog']:
    assert forbidden not in capture, f'Crash capture must not touch {forbidden}'

assert 'CrashCapture.shared.start()' in delegate and 'CrashCapture.shared.start()' in app
assert 'CrashCapture.shared.previousRunSummary' in app
support = app[app.index('func supportReport()'):app.index('func setCarPlayActive')]
assert 'CrashCapture.shared.report()' in support, 'Report diagnostics must carry the latest crash records'
assert 'Export crash diagnostics' in logs and 'CrashCapture.shared.report(maximumBytes: CrashCapture.maximumTotalBytes)' in logs

assert project.count('CrashCapture.swift in Sources') == 2 and project.count('path = CrashCapture.swift') == 1 and project.count('\t\t\t\tD15C000000000000000000C2 /* CrashCapture.swift */,') == 1, 'CrashCapture.swift must be in the file list, group and Sources phase'
print('Crash capture: MetricKit subscription, size caps, launch marker, report attachment and export passed')
