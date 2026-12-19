#if DEV_REPLAY
import SwiftUI
import MetalKit
import CryptoKit
import UniformTypeIdentifiers

struct DevReplayEntry: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Label("Offline 3D replay", systemImage: "play.rectangle")
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 14)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("dev-replay-open")
        .buttonStyle(.plain)
    }
}

struct ReplaySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var playing = true
    @State private var tick = 0
    @State private var failed = false
    @State private var picking = false
    @State private var selection: URL?
    @State private var recording: ReplayRecording?
    @State private var rejected = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text("\(recording?.name ?? "Synthetic scene") • Offline").foregroundStyle(.secondary)
                if selection != nil {
                    ProgressView("Checking recording")
                } else if failed {
                    ContentUnavailableView("Metal replay unavailable", systemImage: "exclamationmark.triangle")
                } else {
                    ReplaySurface(tick: tick, recording: recording, failed: $failed)
                        .id(recording?.name)
                        .aspectRatio(2, contentMode: .fit)
                    HStack {
                        Button(playing ? "Pause" : "Play") { playing.toggle() }
                        Slider(value: Binding(get: { Double(tick) }, set: {
                            playing = false
                            tick = Int($0)
                        }), in: 0...95, step: 1)
                        .accessibilityLabel("Replay frame")
                        Text("\(tick + 1)/96").monospacedDigit()
                    }
                }
                Button("Open local recording") { playing = false; picking = true }
                    .disabled(selection != nil)
                if rejected {
                    Text("Choose the verified Passing or Overtake .bin file from On My iPhone.")
                        .font(.footnote)
                }
            }
            .padding()
            .navigationTitle("Offline 3D replay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
                guard case let .success(url) = result else { rejected = true; return }
                rejected = false
                failed = false
                recording = nil
                selection = url
            }
            .task(id: selection) {
                guard let url = selection else { return }
                let clip = try? await ReplayRecording.read(url)
                guard !Task.isCancelled else { return }
                recording = clip
                rejected = clip == nil
                selection = nil
                tick = 0
                playing = clip != nil
            }
            .task(id: playing && phase == .active && !failed) {
                guard playing, phase == .active, !failed else { return }
                let clock = ContinuousClock()
                let start = clock.now
                let first = tick
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(41)) } catch { return }
                    let elapsed = start.duration(to: clock.now).components
                    let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                    tick = (first + Int(seconds * 24)) % 96
                }
            }
        }
    }
}

private struct ReplaySurface: UIViewRepresentable {
    let tick: Int
    let recording: ReplayRecording?
    @Binding var failed: Bool

    func makeCoordinator() -> ReplayRenderer { ReplayRenderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: 960, height: 480)
        if context.coordinator.prepare(view, recording: recording) {
            view.delegate = context.coordinator
        } else {
            DispatchQueue.main.async { failed = true }
        }
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.tick = tick
        view.setNeedsDisplay()
    }
}

private final class ReplayRenderer: NSObject, MTKViewDelegate {
    var tick = 0
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var atlas: [Int: MTLTexture] = [:]
    private var depthStates: [MTLDepthStencilState] = []
    private var recording: ReplayRecording?
    private var frames: [MTLBuffer] = []
    private let slots = DispatchSemaphore(value: 2)

    // Frozen replay flat batch. Seven 32-bit words per vertex, packed RGBA last.
    static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct O {float4 p [[position]]; float2 uv; float4 c;};
    vertex O vs(device const uint* v [[buffer(0)]],uint i [[vertex_id]]){
      uint j=i*7; float4 p=float4(as_type<float>(v[j]),as_type<float>(v[j+1]),
      as_type<float>(v[j+2]),as_type<float>(v[j+3]));p.z=(p.z+p.w)*0.5f;
      return O{p,float2(as_type<float>(v[j+4]),as_type<float>(v[j+5])),
      float4(as_type<uchar4>(v[j+6]))/255.0f};}
    fragment float4 fs(O o [[stage_in]],texture2d<float> atlas [[texture(0)]]){
      constexpr sampler point(address::repeat,filter::nearest);
      constexpr sampler smoothTex(address::repeat,filter::linear,mip_filter::linear);
      return o.c*(atlas.get_num_mip_levels()>1?atlas.sample(smoothTex,o.uv):atlas.sample(point,o.uv));}
    """

    func prepare(_ view: MTKView, recording: ReplayRecording?) -> Bool {
        guard let device = view.device,
              let library = try? device.makeLibrary(source: Self.shader, options: nil) else { return false }
        let target = MTLRenderPipelineDescriptor()
        view.depthStencilPixelFormat = .depth32Float
        target.depthAttachmentPixelFormat = .depth32Float
        view.clearColor = MTLClearColorMake(0, 0, 0, 1)
        for depth in [false, true] {
            let state = MTLDepthStencilDescriptor()
            state.depthCompareFunction = depth ? .less : .always
            state.isDepthWriteEnabled = depth
            guard let built = device.makeDepthStencilState(descriptor: state) else { return false }
            depthStates.append(built)
        }
        target.vertexFunction = library.makeFunction(name: "vs")
        target.fragmentFunction = library.makeFunction(name: "fs")
        let color = target.colorAttachments[0]!
        color.pixelFormat = view.colorPixelFormat
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .sourceAlpha
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        pipeline = try? device.makeRenderPipelineState(descriptor: target)
        guard let queue = device.makeCommandQueue(), pipeline != nil else { return false }
        self.queue = queue
        if let recording {
            self.recording = recording
            return recording.bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                guard let base = raw.baseAddress else { return false }
                for (key, size, offset) in ReplayRecording.atlases {
                    let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: key == 5)
                    desc.storageMode = .shared
                    if key != 1 { desc.swizzle = MTLTextureSwizzleChannels(red: .red, green: .red, blue: .red, alpha: .green) }
                    guard let texture = device.makeTexture(descriptor: desc) else { return false }
                    texture.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0,
                                    withBytes: base.advanced(by: offset + 24), bytesPerRow: size * 4)
                    if key == 5 {
                        guard let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() else { return false }
                        blit.generateMipmaps(for: texture)
                        blit.endEncoding()
                        cmd.commit()
                    }
                    atlas[key] = texture
                }
                return true
            }
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        desc.storageMode = .shared
        atlas[1] = device.makeTexture(descriptor: desc)
        var white = UInt32.max
        atlas[1]?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &white, bytesPerRow: 4)
        for i in 0..<96 {
            let words = ReplayFixture.frame(i)
            guard let buffer = device.makeBuffer(bytes: words, length: words.count * 4, options: .storageModeShared) else { return false }
            frames.append(buffer)
        }
        return atlas[1] != nil
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard (0..<96).contains(tick), let pipeline,
              slots.wait(timeout: .now()) == .success else { return }
        let buffer: MTLBuffer
        let draws: [ReplayRecording.Draw]
        if let recording {
            let frame = recording.frames[tick]
            let upload = recording.bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                view.device?.makeBuffer(bytes: raw.baseAddress!.advanced(by: frame.range.lowerBound),
                                        length: frame.range.count, options: .storageModeShared)
            }
            guard let upload else { slots.signal(); return }
            buffer = upload
            draws = frame.draws
        } else {
            buffer = frames[tick]
            draws = [.init(depth: 0, texture: 1, offset: 0, count: buffer.length / 28)]
        }
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = queue?.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass)
        else { slots.signal(); return }
        encoder.setRenderPipelineState(pipeline)
        for draw in draws {
            encoder.setDepthStencilState(depthStates[draw.depth])
            encoder.setFragmentTexture(atlas[draw.texture], index: 0)
            encoder.setVertexBuffer(buffer, offset: draw.offset, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: draw.count)
        }
        encoder.endEncoding()
        command.addCompletedHandler { [slots] _ in slots.signal() }
        command.present(drawable)
        command.commit()
    }
}

// The private files contain three raw atlas records followed by one SPV1 clip.
// Accept only these reviewed byte sequences. Never extract an archive or execute input.
struct ReplayRecording: Sendable {
    struct Draw: Sendable {
        let depth, texture, offset, count: Int
    }
    struct Frame: Sendable {
        let range: Range<Int>
        let draws: [Draw]
    }
    static let atlases = [(1, 1, 0), (2, 128, 28), (5, 2048, 65588)]
    let name: String
    let bytes: Data
    let frames: [Frame]

    static func read(_ url: URL) async throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let invalid = CocoaError(.fileReadCorruptFile)
        guard url.isFileURL else { throw invalid }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey, .isUbiquitousItemKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, info.isUbiquitousItem != true,
              let size = info.fileSize, size == 44139332 || size == 48980336 else { throw invalid }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: size + 1), data.count == size else { throw invalid }
        try Task.checkCancellation()
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let name: String
        switch digest {
        case "62867bf3f6e7f733d1e04b8e8b190a198bdaed185594beee0d40d0d5c1399ca3": name = "Passing"
        case "49b94fd9025cad4ae464c1bac5f82fc5c7bc84c7c86c1a03b53e5468d031938b": name = "Overtake"
        default: throw invalid
        }
        return try Self(name: name, bytes: data, frames: parse(data))
    }

    static func parse(_ data: Data) throws -> [Frame] {
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let invalid = CocoaError(.fileReadCorruptFile)
            var pos = 0
            func word() throws -> Int {
                guard pos + 4 <= raw.count else { throw invalid }
                defer { pos += 4 }
                return Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: pos, as: UInt32.self)))
            }
            for (_, side, start) in atlases {
                guard pos == start, try word() == side, try word() == side else { throw invalid }
                pos += 16 + side * side * 4
            }
            guard try word() == 0x31565053, try word() == 96 else { throw invalid }
            var frames = [Frame]()
            for _ in 0..<96 {
                let size = try word()
                guard (1...8388608).contains(size), size <= raw.count - pos else { throw invalid }
                let range = pos..<(pos + size)
                var draws = [Draw]()
                while pos < range.upperBound {
                    guard range.upperBound - pos >= 12, draws.count < 512 else { throw invalid }
                    let depth = try word(), key = try word(), count = try word()
                    guard depth <= 1, [1, 2, 5].contains(key), count > 0, count % 3 == 0,
                          count <= (range.upperBound - pos) / 28 else { throw invalid }
                    draws.append(Draw(depth: depth, texture: key, offset: pos - range.lowerBound, count: count))
                    pos += 28 * count
                }
                frames.append(Frame(range: range, draws: draws))
            }
            guard pos == raw.count else { throw invalid }
            return frames
        }
    }
}

// Deterministic projection test, with no camera, GPS or detector input.
enum ReplayFixture {
    static func frame(_ tick: Int) -> [UInt32] {
        var words = [UInt32]()
        func quad(_ left: Float, _ right: Float, _ bottom: Float, _ top: Float, _ rgba: UInt32) {
            for (x, y) in [(left,bottom),(right,bottom),(right,top),(left,bottom),(right,top),(left,top)] {
                let scale = 0.18 + (1 - y) * 0.45
                words += [(x * scale).bitPattern, y.bitPattern, 0, Float(1).bitPattern, 0, 0, rgba]
            }
        }
        quad(-6, 6, -1, 1, 0xff211a14)
        quad(-0.94, 0.94, -1, 1, 0xff413730)
        for x: Float in [-0.91, 0.91] { quad(x-0.006, x+0.006, -1, 1, 0xffebe6df) }
        for x: Float in [-0.30, 0.30] {
            for n in 0...8 {
                let y = Float(n) / 4 - 1.25 + Float(23 - tick % 24) / 96
                quad(x-0.006, x+0.006, y, y+0.12, 0xffd9d4cb)
            }
        }
        func car(_ x: Float, _ y: Float, _ color: UInt32) {
            quad(x-0.14, x+0.14, y, y+0.42, color)
            quad(x-0.115, x+0.115, y+0.1, y+0.32, 0xff251d17)
            for dx: Float in [-0.10, 0.10] { quad(x+dx-0.03, x+dx+0.03, y, y+0.035, 0xff5650f4) }
        }
        car(0, -0.75, 0xfff1be53)
        car(-0.60, Float(tick)/32 - 1.5, 0xffe9e5df)
        return words
    }
}
#endif
