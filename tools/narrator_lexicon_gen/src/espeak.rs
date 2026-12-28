//! espeak-ng, loaded at RUNTIME.
//!
//! espeak-ng is GPL-3, so it is never linked or bundled: `libloading` opens the shared library
//! already on the developer's machine. It is only ever used to generate the lexicon.

use std::ffi::{c_char, c_int, c_void, CString};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use libloading::Library;

/// Names the espeak-ng shared library, overriding [`DEFAULT_LIBS`].
const LIB_ENV: &str = "NARRATOR_ESPEAK_LIB";
/// Names the espeak-ng data directory, overriding the one beside the library's prefix.
const DATA_ENV: &str = "NARRATOR_ESPEAK_DATA";
/// Where Homebrew and the distros put the library.
const DEFAULT_LIBS: [&str; 4] = [
    "/opt/homebrew/lib/libespeak-ng.dylib",
    "/usr/local/lib/libespeak-ng.dylib",
    "/usr/lib/x86_64-linux-gnu/libespeak-ng.so.1",
    "/usr/lib/libespeak-ng.so.1",
];
/// The data directory, relative to the install prefix that holds `lib/`.
const DATA_SUBDIR: &str = "share/espeak-ng-data";

/// The library and data directory on this machine, if espeak-ng is installed.
pub fn installed() -> Option<(PathBuf, PathBuf)> {
    let lib = std::env::var(LIB_ENV)
        .map(PathBuf::from)
        .ok()
        .or_else(|| DEFAULT_LIBS.iter().map(PathBuf::from).find(|p| p.is_file()))?;
    let data = std::env::var(DATA_ENV)
        .map(PathBuf::from)
        .ok()
        .or_else(|| {
            lib.parent()
                .and_then(Path::parent)
                .map(|prefix| prefix.join(DATA_SUBDIR))
        })?;
    (lib.is_file() && data.is_dir()).then_some((lib, data))
}

/// `espeak_Initialize` output mode: synchronous, no audio device is ever opened.
const AUDIO_OUTPUT_SYNCHRONOUS: c_int = 0x02;
/// `espeak_TextToPhonemes` text mode: the input is UTF-8.
const TEXT_MODE_UTF8: c_int = 1;
/// `espeak_TextToPhonemes` phoneme mode bit 1: IPA output.
const PHONEME_MODE_IPA: c_int = 0x02;
/// The byte that separates phones in the IPA output (carried in bits 8.. of the mode).
const PHONE_SEPARATOR: u8 = b'_';
/// Shift that places the separator character in the phoneme-mode word.
const PHONE_SEPARATOR_SHIFT: u32 = 8;

/// Serialises every call into the library: espeak keeps process-global state.
static ESPEAK_LOCK: Mutex<()> = Mutex::new(());

type InitializeFn = unsafe extern "C" fn(c_int, c_int, *const c_char, c_int) -> c_int;
type SetVoiceByNameFn = unsafe extern "C" fn(*const c_char) -> c_int;
type ListVoicesFn = unsafe extern "C" fn(*const c_void) -> *const *const VoiceRecord;
type TextToPhonemesFn = unsafe extern "C" fn(*mut *const c_void, c_int, c_int) -> *const c_char;
type InfoFn = unsafe extern "C" fn(*mut *const c_char) -> *const c_char;

/// The leading fields of `espeak_VOICE` — all this module reads.
#[repr(C)]
struct VoiceRecord {
    name: *const c_char,
    /// A priority byte, then the language code, NUL-terminated.
    languages: *const c_char,
    identifier: *const c_char,
}

pub struct Espeak {
    // Keeps the library mapped for as long as the fn pointers below are alive.
    _lib: Library,
    set_voice_by_name: SetVoiceByNameFn,
    list_voices: ListVoicesFn,
    text_to_phonemes: TextToPhonemesFn,
    info: InfoFn,
}

impl Espeak {
    /// Opens the shared library and initialises it against `data_path`.
    pub fn load(lib_path: &Path, data_path: &Path) -> Result<Self, String> {
        let data = CString::new(data_path.to_string_lossy().as_bytes())
            .map_err(|_| "espeak data path contains a NUL".to_string())?;
        // SAFETY: loading a shared library runs its initialisers; it is the library the developer
        // pointed us at (or a well-known system path), and the symbols are typed to its header.
        unsafe {
            let lib = Library::new(lib_path).map_err(|e| format!("cannot load espeak-ng: {e}"))?;
            let initialize: InitializeFn = *lib
                .get::<InitializeFn>(b"espeak_Initialize\0")
                .map_err(|e| e.to_string())?;
            let set_voice_by_name: SetVoiceByNameFn = *lib
                .get::<SetVoiceByNameFn>(b"espeak_SetVoiceByName\0")
                .map_err(|e| e.to_string())?;
            let list_voices: ListVoicesFn = *lib
                .get::<ListVoicesFn>(b"espeak_ListVoices\0")
                .map_err(|e| e.to_string())?;
            let text_to_phonemes: TextToPhonemesFn = *lib
                .get::<TextToPhonemesFn>(b"espeak_TextToPhonemes\0")
                .map_err(|e| e.to_string())?;
            let info: InfoFn = *lib
                .get::<InfoFn>(b"espeak_Info\0")
                .map_err(|e| e.to_string())?;
            let _guard = ESPEAK_LOCK.lock().unwrap_or_else(|p| p.into_inner());
            if initialize(AUDIO_OUTPUT_SYNCHRONOUS, 0, data.as_ptr(), 0) <= 0 {
                return Err("espeak_Initialize failed (bad data directory?)".to_string());
            }
            Ok(Self {
                _lib: lib,
                set_voice_by_name,
                list_voices,
                text_to_phonemes,
                info,
            })
        }
    }

    /// The library's version string, as its `espeak_Info` reports it.
    pub fn version(&self) -> String {
        // SAFETY: espeak returns a static NUL-terminated string; a null path out-parameter is
        // allowed.
        unsafe {
            std::ffi::CStr::from_ptr((self.info)(std::ptr::null_mut()))
                .to_string_lossy()
                .into_owned()
        }
    }

    /// `phonemizer.phonemize(text, lang, preserve_punctuation=True, with_stress=True)`, before
    /// the vocabulary filter. The parity test's path.
    #[cfg(test)]
    pub fn phonemize(&self, text: &str, lang: &str) -> Result<String, String> {
        self.with_voice(lang, || {
            narrator_lexicon::phonemize_with(text, |chunk| self.text_to_phonemes_chunk(chunk))
        })
    }

    /// The lexicon's value for each chunk in `lang`, in the order given.
    pub fn pronounce(&self, chunks: &[String], lang: &str) -> Result<Vec<String>, String> {
        self.with_voice(lang, || {
            chunks
                .iter()
                .map(|chunk| {
                    let raw = self.text_to_phonemes_chunk(chunk)?;
                    Ok(narrator_lexicon::postprocess_line(&raw))
                })
                .collect()
        })
    }

    /// Run `speak` with `lang`'s voice selected, holding the library for its duration.
    fn with_voice<T>(
        &self,
        lang: &str,
        speak: impl FnOnce() -> Result<T, String>,
    ) -> Result<T, String> {
        let _guard = ESPEAK_LOCK.lock().unwrap_or_else(|p| p.into_inner());
        let identifier = self.voice_identifier(lang)?;
        let voice = CString::new(identifier).map_err(|_| "bad voice".to_string())?;
        // SAFETY: `voice` is a valid NUL-terminated string for the call's duration.
        if unsafe { (self.set_voice_by_name)(voice.as_ptr()) } != 0 {
            return Err(format!("espeak has no voice for '{lang}'"));
        }
        speak()
    }

    /// The first non-mbrola voice listed for a language code, as phonemizer's `set_voice`
    /// picks it (espeak sorts voices by relevancy).
    fn voice_identifier(&self, lang: &str) -> Result<String, String> {
        // SAFETY: espeak returns a NULL-terminated array of records it owns for the process's
        // lifetime; every string read here is NUL-terminated.
        unsafe {
            let mut cursor = (self.list_voices)(std::ptr::null());
            if cursor.is_null() {
                return Err("espeak lists no voices".to_string());
            }
            while !(*cursor).is_null() {
                let record = &**cursor;
                if !record.languages.is_null() && !record.identifier.is_null() {
                    let languages = std::ffi::CStr::from_ptr(record.languages).to_bytes();
                    let code = String::from_utf8_lossy(languages.get(1..).unwrap_or_default());
                    let identifier = std::ffi::CStr::from_ptr(record.identifier)
                        .to_string_lossy()
                        .into_owned();
                    if code == lang && !identifier.replace('\\', "/").starts_with("mb/") {
                        return Ok(identifier);
                    }
                }
                cursor = cursor.add(1);
            }
        }
        Err(format!("espeak has no voice for '{lang}'"))
    }

    /// `EspeakWrapper.text_to_phonemes`: call until espeak consumes the whole input, joining
    /// the pieces with a space.
    fn text_to_phonemes_chunk(&self, chunk: &str) -> Result<String, String> {
        let owned = CString::new(chunk).map_err(|_| "text contains a NUL".to_string())?;
        let mut cursor: *const c_void = owned.as_ptr().cast();
        let mode = (PHONE_SEPARATOR as c_int) << PHONE_SEPARATOR_SHIFT | PHONEME_MODE_IPA;
        let mut pieces: Vec<String> = Vec::new();
        while !cursor.is_null() {
            // SAFETY: `cursor` points into `owned`, which outlives the loop; espeak advances it
            // and sets it to NULL at the end of the input.
            let ptr = unsafe { (self.text_to_phonemes)(&mut cursor, TEXT_MODE_UTF8, mode) };
            if !ptr.is_null() {
                // SAFETY: espeak returns a NUL-terminated string valid until the next call.
                let s = unsafe { std::ffi::CStr::from_ptr(ptr) }
                    .to_string_lossy()
                    .into_owned();
                if !s.is_empty() {
                    pieces.push(s);
                }
            }
        }
        Ok(pieces.join(" "))
    }
}
