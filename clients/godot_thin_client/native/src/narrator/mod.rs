//! The spoken narrator's native half: Kokoro-82M over ONNX Runtime, fed phonemes from the
//! `narrator_lexicon` pronunciation table. Presentation only — nothing here touches the simulation.
//!
//! * [`engine`] — `NarratorEngine`, the `GodotClass` GDScript drives.
//! * [`Narrator`] — the engine-free core: ONE background worker, a request queue, a finished
//!   list the main thread polls, and a bounded cache of synthesized lines.
//! * [`anchors`] — the pauses in a finished line matched to its punctuation.
//! * [`kokoro`] / [`tokenizer`] — text to phonemes and inference; vocabulary + chunker.

pub(crate) mod anchors;
pub(crate) mod engine;
pub(crate) mod kokoro;
pub(crate) mod tokenizer;

pub use engine::NarratorEngine;

use std::collections::{HashMap, VecDeque};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;

use anchors::Anchor;
use kokoro::{Kokoro, SynthError};

/// Most distinct (voice, speed, text) lines kept; the oldest is evicted past this. A page is a
/// handful of lines at ~100 KB each, so this holds several pages without growing unbounded.
pub const CACHE_ENTRY_CAP: usize = 64;

#[derive(Clone, Debug)]
pub struct Paths {
    pub model: PathBuf,
    pub voices: PathBuf,
}

impl Paths {
    /// Every file narration needs exists. Only paths are checked — the model is not opened.
    pub fn all_exist(&self) -> bool {
        self.model.is_file() && self.voices.is_file()
    }
}

/// One synthesized line, as cached.
pub struct Line {
    pub pcm: Vec<u8>,
    /// Scanned on the worker, so reading them costs the frame nothing.
    pub anchors: Vec<Anchor>,
}

pub struct Completed {
    pub id: i64,
    pub result: Result<Arc<Line>, SynthError>,
}

type CacheKey = (String, u32, String);

struct Job {
    id: i64,
    generation: u64,
    voice: String,
    speed: f32,
    text: String,
}

#[derive(Default)]
struct Shared {
    queue: Mutex<VecDeque<Job>>,
    wake: Condvar,
    finished: Mutex<Vec<(u64, Completed)>>,
    cache: Mutex<Cache>,
    generation: AtomicU64,
    /// Set by `warm_up`: the worker loads the model on its next wake even with nothing queued.
    warm: AtomicBool,
    /// The model is loaded and the worker can synthesize at once.
    ready: AtomicBool,
    /// Why the model could not load (ORT, a corrupt file). Set once by the worker; the
    /// load is never retried, so this verdict is final.
    load_error: Mutex<Option<String>>,
}

#[derive(Default)]
struct Cache {
    entries: HashMap<CacheKey, Arc<Line>>,
    order: VecDeque<CacheKey>,
}

impl Cache {
    fn get(&self, key: &CacheKey) -> Option<Arc<Line>> {
        self.entries.get(key).cloned()
    }

    fn insert(&mut self, key: CacheKey, line: Arc<Line>) {
        if self.entries.insert(key.clone(), line).is_none() {
            self.order.push_back(key);
        }
        while self.order.len() > CACHE_ENTRY_CAP {
            if let Some(oldest) = self.order.pop_front() {
                self.entries.remove(&oldest);
            }
        }
    }
}

pub struct Narrator {
    paths: Paths,
    shared: Arc<Shared>,
    next_id: i64,
    worker_started: bool,
}

impl Narrator {
    pub fn new(paths: Paths) -> Self {
        Self {
            paths,
            shared: Arc::new(Shared::default()),
            next_id: 1,
            worker_started: false,
        }
    }

    /// Queues a line. The worker (and the model) start on the first call.
    pub fn request(&mut self, text: String, voice: String, speed: f32) -> i64 {
        let id = self.next_id;
        self.next_id += 1;
        let generation = self.shared.generation.load(Ordering::SeqCst);
        let key = (voice.clone(), speed.to_bits(), text.clone());
        let cached = self
            .shared
            .cache
            .lock()
            .ok()
            .and_then(|cache| cache.get(&key));
        if let Some(line) = cached {
            if let Ok(mut finished) = self.shared.finished.lock() {
                finished.push((
                    generation,
                    Completed {
                        id,
                        result: Ok(line),
                    },
                ));
            }
            return id;
        }
        self.ensure_worker();
        if let Ok(mut queue) = self.shared.queue.lock() {
            queue.push_back(Job {
                id,
                generation,
                voice,
                speed,
                text,
            });
        }
        self.shared.wake.notify_one();
        id
    }

    /// Starts the worker and has it load the model now, so the first real line does not pay for
    /// the load. Idempotent; never blocks the caller.
    pub fn warm_up(&mut self) {
        self.ensure_worker();
        self.shared.warm.store(true, Ordering::SeqCst);
        // Take the queue lock so the notify cannot slip between the worker's check and its wait.
        drop(self.shared.queue.lock());
        self.shared.wake.notify_one();
    }

    /// The reason the model failed to load, once the worker has tried and failed.
    pub fn load_error(&self) -> Option<String> {
        self.shared.load_error.lock().ok().and_then(|e| e.clone())
    }

    /// True once the model is loaded.
    pub fn is_ready(&self) -> bool {
        self.shared.ready.load(Ordering::SeqCst)
    }

    /// Completed requests since the last call, in finishing order. Results of cancelled
    /// requests never appear.
    pub fn poll(&mut self) -> Vec<Completed> {
        let current = self.shared.generation.load(Ordering::SeqCst);
        match self.shared.finished.lock() {
            Ok(mut finished) => finished
                .drain(..)
                .filter(|(generation, _)| *generation == current)
                .map(|(_, done)| done)
                .collect(),
            Err(_) => Vec::new(),
        }
    }

    /// Drops queued requests; a running one finishes but its result is discarded.
    pub fn cancel_all(&mut self) {
        self.shared.generation.fetch_add(1, Ordering::SeqCst);
        if let Ok(mut queue) = self.shared.queue.lock() {
            queue.clear();
        }
        if let Ok(mut finished) = self.shared.finished.lock() {
            finished.clear();
        }
    }

    fn ensure_worker(&mut self) {
        if self.worker_started {
            return;
        }
        self.worker_started = true;
        let shared = Arc::clone(&self.shared);
        let paths = self.paths.clone();
        let spawned = thread::Builder::new()
            .name("narrator-worker".to_string())
            .spawn(move || worker_loop(shared, paths));
        if spawned.is_err() {
            self.worker_started = false;
        }
    }
}

fn load_model(paths: &Paths) -> Result<Kokoro, String> {
    Kokoro::load(&paths.model, &paths.voices)
}

/// Publishes whether the model loaded: `ready` on success, `load_error` on failure.
fn publish_load_verdict(shared: &Shared, loaded: &Result<Kokoro, String>) {
    shared.ready.store(loaded.is_ok(), Ordering::SeqCst);
    if let (Err(e), Ok(mut slot)) = (loaded, shared.load_error.lock()) {
        if slot.is_none() {
            *slot = Some(e.clone());
        }
    }
}

fn worker_loop(shared: Arc<Shared>, paths: Paths) {
    // Loaded lazily on the first job, so a game that never narrates never pays for it.
    let mut model: Option<Result<Kokoro, String>> = None;
    loop {
        let job = {
            let Ok(mut queue) = shared.queue.lock() else {
                return;
            };
            loop {
                if shared.warm.swap(false, Ordering::SeqCst) {
                    break None;
                }
                if let Some(job) = queue.pop_front() {
                    break Some(job);
                }
                queue = match shared.wake.wait(queue) {
                    Ok(q) => q,
                    Err(_) => return,
                };
            }
        };
        let Some(job) = job else {
            let loaded = model.get_or_insert_with(|| load_model(&paths));
            publish_load_verdict(&shared, loaded);
            continue;
        };
        if job.generation != shared.generation.load(Ordering::SeqCst) {
            continue;
        }
        let loaded = model.get_or_insert_with(|| load_model(&paths));
        publish_load_verdict(&shared, loaded);
        let result = match loaded {
            Ok(kokoro) => kokoro
                .synthesize(&job.text, &job.voice, job.speed)
                .map(|pcm| {
                    let anchors = anchors::anchors(&job.text, &pcm, kokoro::SAMPLE_RATE);
                    Arc::new(Line { pcm, anchors })
                }),
            Err(e) => Err(SynthError::Failed(e.clone())),
        };
        if let Ok(line) = &result {
            if let Ok(mut cache) = shared.cache.lock() {
                cache.insert(
                    (job.voice.clone(), job.speed.to_bits(), job.text.clone()),
                    Arc::clone(line),
                );
            }
        }
        if let Ok(mut finished) = shared.finished.lock() {
            finished.push((job.generation, Completed { id: job.id, result }));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use narrator_lexicon::Lexicon;
    use std::path::Path;
    use tokenizer::Vocab;

    const FIXTURE: &str = include_str!("../../tests/fixtures/phoneme_fixture.json");
    /// The first telling is a sentence of ordinary length: plausible audio is a few seconds.
    const PLAUSIBLE_SECONDS: std::ops::RangeInclusive<f32> = 2.0..=30.0;
    /// The voice and speed of each medium (`HudNarratorVocab.VOICES`).
    const SHIPPED_VOICES: [(&str, f32); 3] = [
        ("bm_george", 0.85),
        ("am_michael", 0.90),
        ("af_heart", 0.95),
    ];
    /// A 16-bit peak below this is silence.
    const AUDIBLE_PEAK: u16 = 1000;
    /// No beat, species or site says this, so the lexicon has no row for it.
    const UNKNOWN_TEXT: &str = "A zeppelin quibbles over the marmalade.";

    #[test]
    fn phonemes_and_tokens_match_the_python_reference() {
        let lexicon = Lexicon::embedded();
        let vocab = Vocab::embedded();
        let rows: Vec<serde_json::Value> = serde_json::from_str(FIXTURE).expect("fixture parses");
        assert!(!rows.is_empty());
        let mut failures = Vec::new();
        for row in &rows {
            let text = row["text"].as_str().unwrap();
            let lang = row["lang"].as_str().unwrap();
            let want = row["phonemes"].as_str().unwrap();
            let want_tokens: Vec<i64> = row["tokens"]
                .as_array()
                .unwrap()
                .iter()
                .map(|t| t.as_i64().unwrap())
                .collect();
            match kokoro::phonemize(&lexicon, &vocab, text, lang) {
                Ok(got) if got == want && vocab.tokenize(&got) == want_tokens => {}
                got => failures.push(format!("[{lang}] {text}\n  want {want}\n  got  {got:?}")),
            }
        }
        assert!(
            failures.is_empty(),
            "{} of {} rows differ:\n{}",
            failures.len(),
            rows.len(),
            failures.join("\n")
        );
        println!("parity: {} rows match", rows.len());
    }

    #[test]
    fn text_outside_the_lexicon_is_an_error() {
        let got = kokoro::phonemize(
            &Lexicon::embedded(),
            &Vocab::embedded(),
            UNKNOWN_TEXT,
            "en-gb",
        );
        assert!(
            matches!(got, Err(SynthError::Unpronounceable(_))),
            "{got:?}"
        );
    }

    #[test]
    fn one_line_synthesizes_in_every_shipped_voice() {
        let Some(dir) = std::env::var("NARRATOR_MODEL_DIR").ok().map(PathBuf::from) else {
            println!("SKIP synth: NARRATOR_MODEL_DIR is not set");
            return;
        };
        let model = dir.join("kokoro-v1.0.int8.onnx");
        let voices = dir.join("voices-v1.0.bin");
        if !Path::new(&model).is_file() || !voices.is_file() {
            println!("SKIP synth: model files not in {}", dir.display());
            return;
        }
        let rows: Vec<serde_json::Value> = serde_json::from_str(FIXTURE).unwrap();
        let text = rows[0]["text"].as_str().unwrap();
        let started = std::time::Instant::now();
        let mut kokoro = Kokoro::load(&model, &voices).expect("model loads");
        println!("synth: load {:?}", started.elapsed());
        for (voice, speed) in SHIPPED_VOICES {
            let synth_started = std::time::Instant::now();
            let pcm = kokoro
                .synthesize(text, voice, speed)
                .unwrap_or_else(|e| panic!("{voice}: {e}"));
            let took = synth_started.elapsed();
            let samples: Vec<i16> = pcm
                .as_chunks::<2>()
                .0
                .iter()
                .map(|b| i16::from_le_bytes(*b))
                .collect();
            let seconds = samples.len() as f32 / kokoro::SAMPLE_RATE as f32;
            let peak = samples.iter().map(|s| s.unsigned_abs()).max().unwrap_or(0);
            println!("synth: {voice} {took:?} for {seconds:.1}s of audio, peak {peak}");
            assert!(
                PLAUSIBLE_SECONDS.contains(&seconds),
                "{voice}: {seconds}s of audio"
            );
            assert!(peak > AUDIBLE_PEAK, "{voice} is silent (peak {peak})");
            let found = anchors::anchors(text, &pcm, kokoro::SAMPLE_RATE);
            println!("synth: {voice} anchors {found:?}");
            // A real telling pauses at some of its punctuation, and time only goes forward.
            assert!(found.len() > 2, "{voice}: no pause was matched");
            assert!(found
                .windows(2)
                .all(|p| p[0].0 <= p[1].0 && p[0].1 <= p[1].1));
        }
    }

    #[test]
    fn the_cache_evicts_oldest_past_its_cap() {
        let mut cache = Cache::default();
        for n in 0..(CACHE_ENTRY_CAP + 5) {
            let line = Line {
                pcm: vec![0u8],
                anchors: Vec::new(),
            };
            cache.insert(("v".into(), 0, n.to_string()), Arc::new(line));
        }
        assert_eq!(cache.entries.len(), CACHE_ENTRY_CAP);
        assert!(cache.get(&("v".into(), 0, "0".into())).is_none());
    }
}
