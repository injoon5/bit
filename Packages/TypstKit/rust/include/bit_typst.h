#ifndef BIT_TYPST_H
#define BIT_TYPST_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#pragma clang assume_nonnull begin

/// The result of a compile. Exactly one of `pdf` / `error` is non-null.
/// Free it with `bit_typst_free`.
typedef struct {
    uint8_t *_Nullable pdf;
    size_t pdf_len;
    char *_Nullable error;   // UTF-8, NUL-terminated
} BitTypstResult;

/// Compiles Typst `source` (UTF-8, NUL-terminated) to a PDF.
/// `font_paths` are the font files (TTF/OTF/TTC) to use; parsed fonts are
/// cached per path for the life of the process. `root` (nullable) is a folder
/// the source may read files from (images), never outside it.
BitTypstResult bit_typst_compile(const char *source, const char *_Nullable const *_Nullable font_paths, size_t font_count, const char *_Nullable root);

/// Like `bit_typst_compile`, but the bytes are the first page as SVG (M4: math on share pages).
BitTypstResult bit_typst_compile_svg(const char *source, const char *_Nullable const *_Nullable font_paths, size_t font_count, const char *_Nullable root);

void bit_typst_free(BitTypstResult result);

/// The Typst version this library was built with (static string).
const char *bit_typst_version(void);

#pragma clang assume_nonnull end

#ifdef __cplusplus
}
#endif

#endif
