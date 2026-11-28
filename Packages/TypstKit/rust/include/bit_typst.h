#ifndef BIT_TYPST_H
#define BIT_TYPST_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The result of a compile. Exactly one of `pdf` / `error` is non-null.
/// Free it with `bit_typst_free`.
typedef struct {
    uint8_t *pdf;
    size_t pdf_len;
    char *error;   // UTF-8, NUL-terminated
} BitTypstResult;

/// Compiles Typst `source` (UTF-8, NUL-terminated) to a PDF.
/// `font_paths` are extra font files (TTF/OTF/TTC) to load in addition to the
/// bundled Typst fonts (Libertinus, New Computer Modern, DejaVu Sans Mono).
BitTypstResult bit_typst_compile(const char *source, const char *const *font_paths, size_t font_count);

void bit_typst_free(BitTypstResult result);

/// The Typst version this library was built with (static string).
const char *bit_typst_version(void);

#ifdef __cplusplus
}
#endif

#endif
