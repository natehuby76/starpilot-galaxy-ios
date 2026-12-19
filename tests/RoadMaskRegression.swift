import Foundation

@main struct RoadMaskRegression {
    static func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); exit(1) } }
    static func main() {
        let S = RoadMask.size
        var buf = [Float](repeating: 0, count: 3 * S * S)
        let y = [UInt8](repeating: 235, count: 640 * 384), u = [UInt8](repeating: 128, count: 320 * 192), v = u
        buf.withUnsafeMutableBufferPointer { RoadMask.fillInput($0.baseAddress!, y: y, u: u, v: v) }
        let white = (1 - 0.485) / 0.229, pad = (114.0 / 255 - 0.485) / 0.229
        check(abs(Double(buf[(RoadMask.letterTop + 10) * S + 10]) - white) < 0.02, "white pixel red")
        check(abs(Double(buf[5 * S + 5]) - pad) < 0.001, "letterbox pad top")
        check(abs(Double(buf[(RoadMask.letterTop + 384 + 3) * S + 5]) - pad) < 0.001, "letterbox pad bottom")
        let blueWhite = (1 - 0.406) / 0.225
        check(abs(Double(buf[2 * S * S + (RoadMask.letterTop + 10) * S + 10]) - blueWhite) < 0.02, "white pixel blue plane")
        let bits = RoadMask.pack(drive: { y, x in y < 300 && x < 320 }, lane: { y, x in x >= 600 })
        check(bits.count == 3840, "bit count")
        func px(_ mx: Int, _ my: Int) -> UInt8 { let k = my * 160 + mx; return (bits[k >> 2] >> UInt8((k & 3) * 2)) & 3 }
        check(px(0, 0) == 1, "drive only at top left")
        check(px(100, 0) == 0, "empty")
        check(px(155, 50) == 2, "lane only at right")
        check(px(10, 90) == 0, "below drive cutoff")
        let magic: [UInt8] = [0x53, 0x50, 0x4F, 0x31]
        let pk = RoadMask.packets(bits, magic: magic, seq: 0x01020304, sentNs: 0x1112131415161718, ms: 1.5)
        check(pk.count == 4, "packet count")
        check(pk.allSatisfy { $0.count <= 30 + 960 }, "mtu")
        let h = [UInt8](pk[2].prefix(30))
        check(Array(h[0..<4]) == magic && h[4] == 3 && h[5] == 1, "magic/type/version")
        check(h[6] == 2 && h[7] == 0 && h[8] == 4 && h[9] == 0, "idx/count")
        check(h[10] == 4 && h[11] == 3 && h[12] == 2 && h[13] == 1, "seq")
        check(h[14] == 0x18 && h[21] == 0x11, "sentNs")
        check(h[22...25].elementsEqual([0, 0, 0xC0, 0x3F]), "ms float")
        check(h[26] == 160 && h[27] == 0 && h[28] == 96 && h[29] == 0, "width and height")
        var joined = Data(); for p in pk { joined.append(p.dropFirst(30)) }
        check([UInt8](joined) == bits, "payload roundtrip")
        print("Road mask regression passed")
    }
}
