import Foundation
import BitTypstFFI

/// Compiles Typst source to PDF with the embedded Typst compiler.
public enum Typst {

    public struct CompileError: Error, CustomStringConvertible, Sendable {
        public let description: String
    }

    public static var version: String { String(cString: bit_typst_version()) }

    /// Compiles `source` into PDF bytes. `fonts` are extra font files to load
    /// (the bundled Typst fonts are always available). Runs off the caller's actor.
    @concurrent
    public static func pdf(from source: String, fonts: [URL], root: URL? = nil) async throws -> Data {
        try compileSync(source, fonts: fonts, root: root)
    }

    /// The first page as SVG (M4: math on share pages).
    public static func svgSync(_ source: String, fonts: [URL]) throws -> String {
        String(decoding: try compileSync(source, fonts: fonts, root: nil, svg: true), as: UTF8.self)
    }

    /// `root`: a folder the source may read files from (images), or nil.
    public static func compileSync(_ source: String, fonts: [URL], root: URL? = nil, svg: Bool = false) throws -> Data {
        let paths = fonts.map { strdup($0.path) }
        defer { paths.forEach { free($0) } }
        let rootPath = root.flatMap { strdup($0.path) }
        defer { rootPath.map { free($0) } }
        let result = paths.map { UnsafePointer($0) }.withUnsafeBufferPointer { buffer in
            source.withCString { svg ? bit_typst_compile_svg($0, buffer.baseAddress, buffer.count, rootPath.map { UnsafePointer($0) })
                                    : bit_typst_compile($0, buffer.baseAddress, buffer.count, rootPath.map { UnsafePointer($0) }) }
        }
        defer { bit_typst_free(result) }
        if let error = result.error {
            throw CompileError(description: String(cString: error))
        }
        guard let pdf = result.pdf else { throw CompileError(description: "no output") }
        return Data(bytes: pdf, count: result.pdf_len)
    }
}
