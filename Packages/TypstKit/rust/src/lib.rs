//! bit_typst: a C ABI around the Typst compiler for the bit apps.
//! Typst source in, PDF bytes out. Fonts come from the bundled Typst assets
//! plus font files the app passes in (New York, Nanum Myeongjo, ...).

use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;

use typst::diag::{FileError, FileResult};
use typst::foundations::{Bytes, Datetime, Duration};
use typst::syntax::{FileId, RootedPath, Source, VirtualPath, VirtualRoot};
use typst::text::{Font, FontBook};
use typst::utils::LazyHash;
use typst::{Library, LibraryExt, World};
use typst_layout::PagedDocument;

#[repr(C)]
pub struct BitTypstResult {
    pub pdf: *mut u8,
    pub pdf_len: usize,
    pub error: *mut c_char,
}

struct BitWorld {
    library: LazyHash<Library>,
    book: LazyHash<FontBook>,
    fonts: Vec<Font>,
    main: FileId,
    source: Source,
}

impl BitWorld {
    fn new(text: String, font_paths: Vec<String>) -> Self {
        let main = FileId::new(RootedPath::new(
            VirtualRoot::Project,
            VirtualPath::new("/main.typ").expect("valid path"),
        ));
        let mut fonts: Vec<Font> = Vec::new();
        for data in typst_assets::fonts() {
            fonts.extend(Font::iter(Bytes::new(data)));
        }
        for path in font_paths {
            if let Ok(data) = std::fs::read(&path) {
                fonts.extend(Font::iter(Bytes::new(data)));
            }
        }
        let book = FontBook::from_infos(fonts.iter().map(|f| f.info().clone()));
        BitWorld {
            library: LazyHash::new(Library::default()),
            book: LazyHash::new(book),
            fonts,
            main,
            source: Source::new(main, text),
        }
    }
}

impl World for BitWorld {
    fn library(&self) -> &LazyHash<Library> { &self.library }
    fn book(&self) -> &LazyHash<FontBook> { &self.book }
    fn main(&self) -> FileId { self.main }

    fn source(&self, id: FileId) -> FileResult<Source> {
        if id == self.main { Ok(self.source.clone()) } else { Err(FileError::AccessDenied) }
    }

    fn file(&self, id: FileId) -> FileResult<Bytes> {
        if id == self.main { Ok(Bytes::from_string(self.source.clone())) } else { Err(FileError::AccessDenied) }
    }

    fn font(&self, index: usize) -> Option<Font> { self.fonts.get(index).cloned() }

    fn today(&self, _offset: Option<Duration>) -> Option<Datetime> { None }
}

fn compile(source: String, font_paths: Vec<String>) -> Result<Vec<u8>, String> {
    let world = BitWorld::new(source, font_paths);
    let warned = typst::compile::<PagedDocument>(&world);
    let document = warned.output.map_err(|errors| {
        errors.iter().map(|e| e.message.to_string()).collect::<Vec<_>>().join("\n")
    })?;
    typst_pdf::pdf(&document, &typst_pdf::PdfOptions::default()).map_err(|errors| {
        errors.iter().map(|e| e.message.to_string()).collect::<Vec<_>>().join("\n")
    })
}

fn error_result(message: String) -> BitTypstResult {
    let c = CString::new(message.replace('\0', " ")).unwrap_or_default();
    BitTypstResult { pdf: ptr::null_mut(), pdf_len: 0, error: c.into_raw() }
}

/// # Safety
/// `source` must be a valid NUL-terminated UTF-8 string; `font_paths` must point
/// to `font_count` valid NUL-terminated strings (or be null when the count is 0).
#[no_mangle]
pub unsafe extern "C" fn bit_typst_compile(
    source: *const c_char,
    font_paths: *const *const c_char,
    font_count: usize,
) -> BitTypstResult {
    if source.is_null() {
        return error_result("source is null".into());
    }
    let text = unsafe { CStr::from_ptr(source) }.to_string_lossy().into_owned();
    let mut paths = Vec::with_capacity(font_count);
    for i in 0..font_count {
        let p = unsafe { *font_paths.add(i) };
        if !p.is_null() {
            paths.push(unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned());
        }
    }
    // Never let a panic cross the FFI boundary.
    match catch_unwind(AssertUnwindSafe(|| compile(text, paths))) {
        Ok(Ok(pdf)) => {
            let mut boxed = pdf.into_boxed_slice();
            let len = boxed.len();
            let data = boxed.as_mut_ptr();
            std::mem::forget(boxed);
            BitTypstResult { pdf: data, pdf_len: len, error: ptr::null_mut() }
        }
        Ok(Err(message)) => error_result(message),
        Err(_) => error_result("typst panicked".into()),
    }
}

/// # Safety
/// `result` must come from `bit_typst_compile` and be freed only once.
#[no_mangle]
pub unsafe extern "C" fn bit_typst_free(result: BitTypstResult) {
    if !result.pdf.is_null() {
        drop(unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(result.pdf, result.pdf_len)) });
    }
    if !result.error.is_null() {
        drop(unsafe { CString::from_raw(result.error) });
    }
}

#[no_mangle]
pub extern "C" fn bit_typst_version() -> *const c_char {
    c"typst 0.15.1".as_ptr()
}
