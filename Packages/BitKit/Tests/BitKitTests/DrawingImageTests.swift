import Foundation
import Testing
@testable import BitKit

/// A drawing's PencilKit data rides inside its PNG (ideas 2E).
@Suite struct DrawingImageTests {
    /// A 1×1 PNG.
    static let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!

    @Test func embedsAndReadsBack() throws {
        #expect(DrawingImage.drawing(in: Self.pixel) == nil)
        let data = Data((0..<300).map { UInt8($0 % 256) })
        let png = try #require(DrawingImage.embed(data, in: Self.pixel))
        #expect(DrawingImage.drawing(in: png) == data)
        // Still a PNG that ends in IEND, the chunk before it, with a good CRC.
        let chunks = try #require(DrawingImage.chunks(png))
        #expect(chunks.map { String(decoding: $0.type, as: UTF8.self) } == ["IHDR", "IDAT", "biTd", "IEND"])
        let c = chunks[2]
        let crc = png.subdata(in: c.payload.upperBound..<c.whole.upperBound)
        let expected = DrawingImage.crc32(Data("biTd".utf8) + data)
        #expect([UInt8](crc) == [UInt8(expected >> 24), UInt8(expected >> 16 & 0xFF), UInt8(expected >> 8 & 0xFF), UInt8(expected & 0xFF)])
        // The standard check value.
        #expect(DrawingImage.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
        // Saving again replaces the drawing.
        let again = try #require(DrawingImage.embed(Data([1, 2, 3]), in: png))
        #expect(DrawingImage.drawing(in: again) == Data([1, 2, 3]))
        #expect(DrawingImage.chunks(again)?.count == 4)
        #expect(DrawingImage.embed(Data([1]), in: Data("not a png".utf8)) == nil)
    }
}
