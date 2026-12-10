import Foundation

/// A drawing kept editable inside its own PNG (ideas 2E): the page has one plain
/// `![Drawing](blob:…)` line, and the PNG carries the PencilKit data in a private ancillary chunk
/// (`biTd`) that viewers skip. Blobs are stored byte for byte, so the chunk travels with the
/// image through sync and back; a share page's JPEG copy simply drops it.
public enum DrawingImage {
    /// Ancillary (b), private (i), reserved (T), safe to copy (d).
    static let chunkType: [UInt8] = Array("biTd".utf8)
    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// `png` with `drawing` added before its end (a drawing already in it is replaced).
    /// Nil when `png` isn't a PNG.
    public static func embed(_ drawing: Data, in png: Data) -> Data? {
        guard let chunks = chunks(png) else { return nil }
        var out = Data(signature)
        for c in chunks where c.type != chunkType {
            if c.type == Array("IEND".utf8) { out += chunk(chunkType, drawing) }
            out += png[c.whole]
        }
        return out
    }

    /// The drawing data in `png`, or nil when it carries none.
    public static func drawing(in png: Data) -> Data? {
        guard let c = chunks(png)?.first(where: { $0.type == chunkType }) else { return nil }
        return png.subdata(in: c.payload)
    }

    struct Chunk {
        var type: [UInt8]
        var whole: Range<Int>
        var payload: Range<Int>
    }

    /// The PNG's chunks in order (CRCs aren't checked: the bytes are content-addressed).
    static func chunks(_ png: Data) -> [Chunk]? {
        let b = [UInt8](png)
        guard b.count >= 8, Array(b[0..<8]) == signature else { return nil }
        var out: [Chunk] = []
        var i = 8
        while i + 12 <= b.count {
            let length = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            let end = i + 12 + length
            guard length >= 0, end <= b.count else { return nil }
            let type = Array(b[(i + 4)..<(i + 8)])
            out.append(Chunk(type: type, whole: (png.startIndex + i)..<(png.startIndex + end),
                             payload: (png.startIndex + i + 8)..<(png.startIndex + i + 8 + length)))
            i = end
            if type == Array("IEND".utf8) { break }
        }
        return out.last?.type == Array("IEND".utf8) ? out : nil
    }

    static func chunk(_ type: [UInt8], _ payload: Data) -> Data {
        var d = Data()
        let n = UInt32(payload.count)
        d += [UInt8(n >> 24), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)]
        let body = Data(type) + payload
        d += body
        let c = crc32(body)
        d += [UInt8(c >> 24), UInt8(c >> 16 & 0xFF), UInt8(c >> 8 & 0xFF), UInt8(c & 0xFF)]
        return d
    }

    static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in data { c = crcTable[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}
