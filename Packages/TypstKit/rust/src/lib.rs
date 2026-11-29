//! bit_typst: a C ABI around the Typst compiler for the bit apps.
//! Typst source in, PDF bytes out. Fonts come from the bundled Typst assets
//! plus font files the app passes in (New York, Nanum Myeongjo, ...).

use std::collections::HashMap;
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::PathBuf;
use std::ptr;
use std::sync::{Mutex, OnceLock};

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
    /// Files the source may read (images), relative to this folder. None: no files.
    root: Option<PathBuf>,
}

/// Parsed fonts by path, kept for the life of the process: template previews
/// compile many times, and parsing ~30 MB of fonts each time is wasted work.
fn font_cache() -> &'static Mutex<HashMap<String, Vec<Font>>> {
    static CACHE: OnceLock<Mutex<HashMap<String, Vec<Font>>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

impl BitWorld {
    fn new(text: String, font_paths: Vec<String>, root: Option<PathBuf>) -> Self {
        let main = FileId::new(RootedPath::new(
            VirtualRoot::Project,
            VirtualPath::new("/main.typ").expect("valid path"),
        ));
        let mut fonts: Vec<Font> = Vec::new();
        {
            let mut cache = font_cache().lock().unwrap_or_else(|e| e.into_inner());
            for path in font_paths {
                if let Some(found) = cache.get(&path) {
                    fonts.extend(found.iter().cloned());
                } else if let Ok(data) = std::fs::read(&path) {
                    let parsed: Vec<Font> = Font::iter(Bytes::new(data)).collect();
                    fonts.extend(parsed.iter().cloned());
                    cache.insert(path, parsed);
                }
            }
        }
        let book = FontBook::from_infos(fonts.iter().map(|f| f.info().clone()));
        BitWorld {
            library: LazyHash::new(Library::default()),
            book: LazyHash::new(book),
            fonts,
            main,
            source: Source::new(main, text),
            root,
        }
    }

    /// A project file under the root folder (never outside it).
    fn read(&self, id: FileId) -> FileResult<Bytes> {
        let root = self.root.as_ref().ok_or(FileError::AccessDenied)?;
        let rel = id.vpath().get_without_slash();
        if rel.split('/').any(|c| c == ".." || c.is_empty()) {
            return Err(FileError::AccessDenied);
        }
        let path = root.join(rel);
        std::fs::read(&path).map(Bytes::new).map_err(|e| FileError::from_io(e, &path))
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
        if id == self.main { Ok(Bytes::from_string(self.source.clone())) } else { self.read(id) }
    }

    fn font(&self, index: usize) -> Option<Font> { self.fonts.get(index).cloned() }

    fn today(&self, _offset: Option<Duration>) -> Option<Datetime> { None }
}

fn compile(source: String, font_paths: Vec<String>, root: Option<PathBuf>, svg: bool) -> Result<Vec<u8>, String> {
    let world = BitWorld::new(source, font_paths, root);
    let warned = typst::compile::<PagedDocument>(&world);
    let document = warned.output.map_err(|errors| {
        errors.iter().map(|e| e.message.to_string()).collect::<Vec<_>>().join("\n")
    })?;
    if svg {
        // The first page only (a formula is one small page).
        let page = document.pages().first().ok_or_else(|| "no pages".to_string())?;
        return Ok(typst_svg::svg(page, &typst_svg::SvgOptions::default()).into_bytes());
    }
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
/// to `font_count` valid NUL-terminated strings (or be null when the count is 0);
/// `root` is null or a NUL-terminated folder path the source may read files from.
#[no_mangle]
pub unsafe extern "C" fn bit_typst_compile(
    source: *const c_char,
    font_paths: *const *const c_char,
    font_count: usize,
    root: *const c_char,
) -> BitTypstResult {
    unsafe { compile_ffi(source, font_paths, font_count, root, false) }
}

/// # Safety
/// As `bit_typst_compile`; the result's bytes are the first page as SVG (UTF-8).
#[no_mangle]
pub unsafe extern "C" fn bit_typst_compile_svg(
    source: *const c_char,
    font_paths: *const *const c_char,
    font_count: usize,
    root: *const c_char,
) -> BitTypstResult {
    unsafe { compile_ffi(source, font_paths, font_count, root, true) }
}

unsafe fn compile_ffi(
    source: *const c_char,
    font_paths: *const *const c_char,
    font_count: usize,
    root: *const c_char,
    svg: bool,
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
    let root = if root.is_null() { None } else { Some(PathBuf::from(unsafe { CStr::from_ptr(root) }.to_string_lossy().into_owned())) };
    // Never let a panic cross the FFI boundary.
    match catch_unwind(AssertUnwindSafe(|| compile(text, paths, root, svg))) {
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
    c"typst 0.15.1 (bit 3)".as_ptr()
}
