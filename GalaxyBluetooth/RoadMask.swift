import Foundation

enum RoadMask {
    static let size = 640
    static let letterTop = (640 - 384) / 2
    static let width = 160
    static let height = 96
    static let chunk = 960
    static let mean: [Float] = [0.485, 0.456, 0.406]
    static let std: [Float] = [0.229, 0.224, 0.225]

    static func fillInput(_ p: UnsafeMutablePointer<Float>, y Y: [UInt8], u U: [UInt8], v V: [UInt8]) {
        let plane = size * size
        let scale = std.map { 1 / (255 * $0) }, bias = zip(mean, std).map { -$0 / $1 }
        for c in 0..<3 { (p + c * plane).initialize(repeating: 114 * scale[c] + bias[c], count: plane) }
        Y.withUnsafeBufferPointer { yp in U.withUnsafeBufferPointer { up in V.withUnsafeBufferPointer { vp in
            for y in 0..<384 {
                let row = (letterTop + y) * size
                let cr = (y >> 1) * 320
                for x in 0..<640 {
                    let yy = 1.164 * (Float(yp[y * 640 + x]) - 16)
                    let u = Float(up[cr + (x >> 1)]) - 128, v = Float(vp[cr + (x >> 1)]) - 128
                    let r = min(max(yy + 1.596 * v, 0), 255), g = min(max(yy - 0.392 * u - 0.813 * v, 0), 255), b = min(max(yy + 2.017 * u, 0), 255)
                    p[row + x] = r * scale[0] + bias[0]
                    p[plane + row + x] = g * scale[1] + bias[1]
                    p[2 * plane + row + x] = b * scale[2] + bias[2]
                }
            }
        } } }
    }

    static func pack(drive: (Int, Int) -> Bool, lane: (Int, Int) -> Bool) -> [UInt8] {
        var bits = [UInt8](repeating: 0, count: width * height / 4)
        for my in 0..<height { for mx in 0..<width {
            let sy = letterTop + my * 4 + 2, sx = mx * 4 + 2
            let v: UInt8 = (drive(sy, sx) ? 1 : 0) | (lane(sy, sx) ? 2 : 0)
            let k = my * width + mx
            bits[k >> 2] |= v << UInt8((k & 3) * 2)
        } }
        return bits
    }

    private static func le(_ v: UInt16) -> [UInt8] { [UInt8(v & 255), UInt8(v >> 8)] }
    private static func le(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> UInt32(8 * $0)) & 255) } }
    private static func le(_ v: UInt64) -> [UInt8] { (0..<8).map { UInt8((v >> UInt64(8 * $0)) & 255) } }

    static func packets(_ bits: [UInt8], magic: [UInt8], seq: UInt32, sentNs: UInt64, ms: Float) -> [Data] {
        let count = (bits.count + chunk - 1) / chunk
        return (0..<count).map { i in
            var out = magic
            out += [3, 1]
            out += le(UInt16(i)) + le(UInt16(count))
            out += le(seq) + le(sentNs) + le(ms.bitPattern)
            out += le(UInt16(width)) + le(UInt16(height))
            out += bits[(i * chunk)..<min((i + 1) * chunk, bits.count)]
            return Data(out)
        }
    }
}
