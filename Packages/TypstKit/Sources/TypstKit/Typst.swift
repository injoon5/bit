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
    public static func pdf(from source: String, fonts: [URL]) async throws -> Data {
        try compileSync(source, fonts: fonts)
    }

    public static func compileSync(_ source: String, fonts: [URL]) throws -> Data {
        let paths = fonts.map { strdup($0.path) }
        defer { paths.forEach { free($0) } }
        let result = paths.map { UnsafePointer($0) }.withUnsafeBufferPointer { buffer in
            source.withCString { bit_typst_compile($0, buffer.baseAddress, buffer.count) }
        }
        defer { bit_typst_free(result) }
        if let error = result.error {
            throw CompileError(description: String(cString: error))
        }
        guard let pdf = result.pdf else { throw CompileError(description: "no output") }
        return Data(bytes: pdf, count: result.pdf_len)
    }
}
