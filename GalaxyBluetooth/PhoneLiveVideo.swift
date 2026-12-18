import AVFoundation
import SwiftUI
import UIKit
import CryptoKit

struct PhoneLiveVideoScreen: View {
    let close: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var status = "Starting local Live View…"

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            PhoneLiveVideoContainer(status: $status).ignoresSafeArea()
            topBar
        }
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.footnote.weight(.semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text("StarPort").font(.subheadline.weight(.semibold))
                Text(status)
                    .font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 12)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel("Close Live View")
        }
        .foregroundStyle(.white)
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .frame(maxWidth: 520)
    }
}

private struct PhoneLiveVideoContainer: UIViewControllerRepresentable {
    @Binding var status: String

    func makeUIViewController(context: Context) -> PhoneLiveVideoController {
        let controller = PhoneLiveVideoController()
        controller.onStatus = { message in status = message }
        return controller
    }

    func updateUIViewController(_ controller: PhoneLiveVideoController, context: Context) {
        controller.onStatus = { message in status = message }
    }
}

@MainActor
private final class PhoneVideoConnection {
    private var client: StarPortClient?
    private var stopped = false
    init(host: String,
         certificate: Data?,
         received: @escaping (Data, UInt64, @escaping () -> Void) throws -> Void,
         ended: @escaping (Error?) -> Void) {
        client = StarPortClient(host: host, localAddress: PrivateLANHTTP.directLANSource(for: host), certificate: certificate, log: { message in
            Task { @MainActor in CarPlayLiveDiagnostics.shared.record("Phone receiver: " + message) }
        }, video: { [weak self] payload, number, _, consumed in
            Task { @MainActor in
                guard self?.stopped == false else { consumed(); return }
                do {
                    try autoreleasepool { try received(payload, number, consumed) }
                } catch { ended(error) }
            }
        }, ended: { [weak self] error in
            Task { @MainActor in
                guard self?.stopped == false else { return }
                ended(error)
            }
        })
    }
    func stop() { stopped = true; client?.stop(); client = nil }
}

@MainActor
final class PhoneLiveVideoController: UIViewController {
    var onStatus: ((String) -> Void)?

    private let video = AVSampleBufferDisplayLayer()
    private let status = UILabel()
    private var connection: PhoneVideoConnection?
    private var maintenance: Task<Void, Never>?
    private var sourceEndpoint: URL?
    private var sourceGeneration = ""
    private var format: CMVideoFormatDescription?
    private var sps = Data()
    private var pps = Data()
    private var waitingForKeyframe = true
    private var awaitingTrust = false
    private var trustRejected = false
    private var lastPacket = ProcessInfo.processInfo.systemUptime
    private var lastVideoFrame: Double?
    private var reconnectAt = 0.0

    private func report(_ message: String) {
        status.text = message
        status.isHidden = false
        onStatus?(message)
    }

    override func loadView() {
        view = UIView()
        view.backgroundColor = .black
        video.videoGravity = .resizeAspect
        view.layer.addSublayer(video)
        status.textColor = .white
        status.textAlignment = .center
        status.numberOfLines = 0
        status.font = .preferredFont(forTextStyle: .headline)
        view.addSubview(status)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        video.frame = view.bounds
        CATransaction.commit()
        status.frame = view.safeAreaLayoutGuide.layoutFrame.insetBy(dx: 24, dy: 24)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        guard maintenance == nil else { return }
        CrashCapture.shared.setPhoneLiveView(true)
        CarPlayLiveDiagnostics.shared.record("Phone Live View appeared; APP ONLY; local LAN only; standard sample-buffer renderer")
        maintenance = Task { [weak self] in
            while !Task.isCancelled {
                await self?.maintain()
                do { try await Task.sleep(for: .seconds(0.5)) } catch { return }
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        maintenance?.cancel()
        maintenance = nil
        CrashCapture.shared.setPhoneLiveView(false)
        stop()
        CarPlayLiveDiagnostics.shared.record("Phone Live View disappeared; stream stopped")
    }

    private func stop() {
        connection?.stop()
        connection = nil
        video.flushAndRemoveImage()
        format = nil
        sps = Data()
        pps = Data()
        waitingForKeyframe = true
        lastVideoFrame = nil
    }

    private func maintain() async {
        let lan = AppModel.shared.lan
        guard lan.connected, let endpoint = lan.endpoint else {
            if connection != nil { stop() }
            report("Connect to comma over local Wi-Fi for Live View.")
            return
        }
        if connection != nil && (sourceEndpoint != endpoint || sourceGeneration != lan.generation) {
            CarPlayLiveDiagnostics.shared.record("LAN identity or endpoint changed; resetting phone video stream")
            stop()
        }
        if connection != nil && ProcessInfo.processInfo.systemUptime - lastPacket > 15 {
            CarPlayLiveDiagnostics.shared.record("Phone video stalled: no packet for 15 seconds; reconnecting")
            stop()
            reconnectAt = ProcessInfo.processInfo.systemUptime + 2
        }
        if let lastVideoFrame, ProcessInfo.processInfo.systemUptime - lastVideoFrame > 3 {
            CarPlayLiveDiagnostics.shared.record("Phone video is stale: no frame for 3 seconds; clearing the old image")
            stop()
            reconnectAt = ProcessInfo.processInfo.systemUptime + 2
            report("Waiting for fresh local video…")
        }
        guard connection == nil, !awaitingTrust, !trustRejected,
              ProcessInfo.processInfo.systemUptime >= reconnectAt else { return }
        let generation = lan.generation
        guard let identity = lan.verifiedDeviceID, let host = endpoint.host else { return }
        let pinKey = "StarPortVideoCertificate." + SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        let certificate = UserDefaults.standard.data(forKey: pinKey)
        guard lan.connected, lan.endpoint == endpoint, lan.generation == generation else { return }
        sourceEndpoint = endpoint
        sourceGeneration = generation
        lastPacket = ProcessInfo.processInfo.systemUptime
        report("Starting local Live View…")
        CarPlayLiveDiagnostics.shared.record("Starting APP-ONLY tablet TCP receiver on port 5277 from the phone screen")
        connection = PhoneVideoConnection(host: host, certificate: certificate, received: { [weak self] payload, number, consumed in
            guard let self else { consumed(); return }
            try self.receive(payload, frameID: number, consumed: consumed)
        }, ended: { [weak self] error in
            guard let self else { return }
            CarPlayLiveDiagnostics.shared.record("Phone video connection ended: \(error.map { LANTransport.failureCode($0) } ?? "server closed stream")")
            self.stop()
            if let receiverError = error as? StarPortReceiverError,
               case .certificateApprovalRequired(let certificate) = receiverError {
                self.requestCertificateApproval(certificate, pinKey: pinKey, identity: identity)
                return
            }
            if let receiverError = error as? StarPortReceiverError, case .certificateChanged = receiverError {
                self.trustRejected = true
                self.report("Local video certificate changed. Recheck the comma identity before trusting a replacement.")
                return
            }
            self.report("Local video unavailable. While parked, enable StarPort and select tablet / HeadunitPad mode in Galaxy.")
            self.reconnectAt = ProcessInfo.processInfo.systemUptime + 3
        })
    }

    private func requestCertificateApproval(_ certificate: Data, pinKey: String, identity: String) {
        guard AppModel.shared.lan.connected, AppModel.shared.lan.verifiedDeviceID == identity,
              view.window != nil, presentedViewController == nil else { return }
        awaitingTrust = true
        let fingerprint = SHA256.hash(data: certificate).prefix(6).map { String(format: "%02X", $0) }.joined(separator: ":")
        report("Approve this comma’s local video certificate to continue.")
        let alert = UIAlertController(
            title: "Trust local video?",
            message: "Trust local video from your paired comma?\nCertificate \(fingerprint)",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in
            self?.awaitingTrust = false; self?.trustRejected = true
        })
        alert.addAction(UIAlertAction(title: "Trust local comma", style: .default) { [weak self] _ in
            guard let self else { return }
            if AppModel.shared.lan.connected, AppModel.shared.lan.verifiedDeviceID == identity {
                UserDefaults.standard.set(certificate, forKey: pinKey)
                CarPlayLiveDiagnostics.shared.record("Phone video certificate explicitly approved; fingerprint=\(fingerprint)")
            }
            self.awaitingTrust = false
        })
        present(alert, animated: true)
    }

    private func receive(_ payload: Data, frameID: UInt64, consumed: @escaping () -> Void) throws {
        defer { consumed() }
        let lan = AppModel.shared.lan
        guard lan.connected, lan.endpoint == sourceEndpoint, lan.generation == sourceGeneration else {
            throw CancellationError()
        }
        lastPacket = ProcessInfo.processInfo.systemUptime
        guard !payload.isEmpty else { return }
        let units = CarPlayLiveVideoController.nalUnits(payload)
        let keyframe = units.contains { $0.first.map { $0 & 31 == 5 } ?? false }
        if let next = units.first(where: { $0.first.map { $0 & 31 == 7 } ?? false }), next != sps {
            sps = next; format = nil; waitingForKeyframe = true
        }
        if let next = units.first(where: { $0.first.map { $0 & 31 == 8 } ?? false }), next != pps {
            pps = next; format = nil; waitingForKeyframe = true
        }
        if video.status == .failed {
            video.flushAndRemoveImage()
            waitingForKeyframe = true
        }
        guard !waitingForKeyframe || keyframe else { return }
        guard video.isReadyForMoreMediaData else {
            waitingForKeyframe = true
            return
        }
        if format == nil {
            guard !sps.isEmpty, !pps.isEmpty else { return }
            let result = sps.withUnsafeBytes { sequence in
                pps.withUnsafeBytes { picture in
                    let pointers = [sequence.bindMemory(to: UInt8.self).baseAddress!, picture.bindMemory(to: UInt8.self).baseAddress!]
                    let sizes = [sps.count, pps.count]
                    return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: kCFAllocatorDefault, parameterSetCount: 2,
                        parameterSetPointers: pointers, parameterSetSizes: sizes,
                        nalUnitHeaderLength: 4, formatDescriptionOut: &format)
                }
            }
            guard result == noErr else { throw BridgeError.message("H.264 format failed (\(result)).") }
        }
        guard let format else { return }
        var frame = Data()
        for unit in units where unit.first.map({ ![7, 8, 9].contains(Int($0 & 31)) }) ?? false {
            var length = UInt32(unit.count).bigEndian
            withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
            frame.append(unit)
        }
        guard !frame.isEmpty else { return }
        var block: CMBlockBuffer?
        var result = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: frame.count,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: frame.count, flags: 0, blockBufferOut: &block)
        guard result == noErr, let block else { throw BridgeError.message("Video allocation failed (\(result)).") }
        result = frame.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: frame.count)
        }
        guard result == noErr else { throw BridgeError.message("Video buffer copy failed (\(result)).") }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: CMTime(value: Int64(clamping: frameID), timescale: 30),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        var size = frame.count
        result = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        guard result == noErr, let sample else { throw BridgeError.message("Video sample failed (\(result)).") }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary],
           let first = attachments.first {
            first[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        video.enqueue(sample)
        lastVideoFrame = ProcessInfo.processInfo.systemUptime
        waitingForKeyframe = false
        if !status.isHidden {
            status.isHidden = true
            onStatus?("Live")
        }
    }
}
