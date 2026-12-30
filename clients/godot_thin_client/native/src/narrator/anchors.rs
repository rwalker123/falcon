//! Where the voice is, over time: the pauses in a synthesized line matched to its punctuation.
//!
//! The model gives no word timings. It does pause at punctuation, so each quiet run in the audio is
//! a known character, and the text between two of them is read at a near-even rate. The client
//! writes the line by hand at the pace these anchors give.

/// The window one loudness reading covers.
const WINDOW_SECONDS: f32 = 0.02;
/// A window whose RMS (full scale = 1) is below this is quiet.
const QUIET_RMS: f32 = 0.012;
/// The shortest quiet run that counts as a pause.
const MIN_PAUSE_SECONDS: f32 = 0.18;
/// The marks the voice may pause at.
const MARKS: [char; 6] = ['.', ',', ':', ';', '\u{2014}', '\u{2013}'];
/// The marks that take a long rest, and how many characters' time each kind of mark takes. Used to
/// guess when each mark is reached before the pauses say.
const LONG_MARKS: [char; 2] = ['.', ':'];
const LONG_WEIGHT: f32 = 9.0;
const MARK_WEIGHT: f32 = 5.0;
/// The last anchor sits this far before the end of the audio, past the trailing silence.
const TAIL_SECONDS: f32 = 0.1;
/// Full scale of a 16-bit sample.
const FULL_SCALE: f32 = 32768.0;

/// `(character index, seconds)`, counted in Unicode scalar values as GDScript counts them.
pub type Anchor = (f32, f32);

/// The quiet runs of `pcm` (16-bit little-endian mono) as `(start, end)` seconds. A run touching
/// either end of the audio is not a pause.
fn pauses(pcm: &[u8], sample_rate: u32) -> Vec<(f32, f32)> {
    let window = (sample_rate as f32 * WINDOW_SECONDS) as usize;
    if window == 0 {
        return Vec::new();
    }
    let samples: Vec<f32> = pcm
        .as_chunks::<2>()
        .0
        .iter()
        .map(|b| f32::from(i16::from_le_bytes(*b)) / FULL_SCALE)
        .collect();
    let windows = samples.len() / window;
    let shortest = (MIN_PAUSE_SECONDS / WINDOW_SECONDS).round() as usize;
    let mut out = Vec::new();
    let mut start = None;
    for (index, chunk) in samples.chunks_exact(window).enumerate() {
        let rms = (chunk.iter().map(|s| s * s).sum::<f32>() / window as f32).sqrt();
        if rms < QUIET_RMS {
            start.get_or_insert(index);
        } else if let Some(from) = start.take() {
            if from > 0 && index - from >= shortest && index < windows {
                out.push((from as f32 * WINDOW_SECONDS, index as f32 * WINDOW_SECONDS));
            }
        }
    }
    out
}

/// The anchors of `text` read as `pcm`: the start, both ends of each pause matched to a punctuation
/// mark (never the line's last mark), and the end.
pub fn anchors(text: &str, pcm: &[u8], sample_rate: u32) -> Vec<Anchor> {
    let chars: Vec<char> = text.chars().collect();
    let duration = (pcm.len() / 2) as f32 / sample_rate.max(1) as f32;
    let mut marks: Vec<usize> = (0..chars.len())
        .filter(|&i| MARKS.contains(&chars[i]))
        .collect();
    marks.pop();

    let mut pauses = pauses(pcm, sample_rate);
    // More pauses than marks: the longest ones are the ones at marks.
    pauses.sort_by(|a, b| (b.1 - b.0).total_cmp(&(a.1 - a.0)));
    pauses.truncate(marks.len());
    pauses.sort_by(|a, b| a.0.total_cmp(&b.0));

    let mut out = vec![(0.0, 0.0)];
    for (mark, (from, to)) in match_in_order(&chars, &marks, &pauses, duration) {
        let index = (mark + 1) as f32;
        out.push((index, from));
        out.push((index, to));
    }
    let last = out.last().map_or(0.0, |a| a.1);
    out.push((chars.len() as f32, (duration - TAIL_SECONDS).max(last)));
    out
}

/// Give every pause its own mark, keeping both in order, so that the total distance between each
/// pause and where its mark was guessed to fall is least. `pauses` is never longer than `marks`.
fn match_in_order(
    chars: &[char],
    marks: &[usize],
    pauses: &[(f32, f32)],
    duration: f32,
) -> Vec<(usize, (f32, f32))> {
    let mut reached = Vec::with_capacity(chars.len());
    let mut total = 0.0;
    for c in chars {
        total += match c {
            c if LONG_MARKS.contains(c) => LONG_WEIGHT,
            c if MARKS.contains(c) => MARK_WEIGHT,
            _ => 1.0,
        };
        reached.push(total);
    }
    let guess = |mark: usize| reached[mark] / total * duration;

    let (n, m) = (pauses.len(), marks.len());
    // cost[i][j]: the least distance giving the first i pauses marks among the first j.
    let mut cost = vec![vec![f32::INFINITY; m + 1]; n + 1];
    cost[0] = vec![0.0; m + 1];
    let mut taken = vec![vec![false; m + 1]; n + 1];
    for i in 1..=n {
        for j in 1..=m {
            let with = cost[i - 1][j - 1] + (guess(marks[j - 1]) - pauses[i - 1].0).abs();
            taken[i][j] = with < cost[i][j - 1];
            cost[i][j] = with.min(cost[i][j - 1]);
        }
    }
    let mut out = Vec::with_capacity(n);
    let (mut i, mut j) = (n, m);
    while i > 0 && j > 0 {
        if taken[i][j] {
            out.push((marks[j - 1], pauses[i - 1]));
            i -= 1;
        }
        j -= 1;
    }
    out.reverse();
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: u32 = 24_000;
    /// Loud enough to be speech.
    const TONE: i16 = 8_000;
    const TOLERANCE: f32 = 0.021;

    /// PCM made of `(seconds, loud)` spans.
    fn audio(spans: &[(f32, bool)]) -> Vec<u8> {
        let mut out = Vec::new();
        for &(seconds, loud) in spans {
            for n in 0..(seconds * RATE as f32).round() as usize {
                let sample = if loud && n % 2 == 0 {
                    TONE
                } else if loud {
                    -TONE
                } else {
                    0
                };
                out.extend_from_slice(&sample.to_le_bytes());
            }
        }
        out
    }

    fn assert_close(got: &[Anchor], want: &[Anchor]) {
        assert_eq!(got.len(), want.len(), "{got:?}");
        for (g, w) in got.iter().zip(want) {
            assert!(
                g.0 == w.0 && (g.1 - w.1).abs() <= TOLERANCE,
                "got {got:?}\nwant {want:?}"
            );
        }
    }

    #[test]
    fn two_gaps_land_on_the_two_marks_before_the_last() {
        let pcm = audio(&[
            (1.0, true),
            (0.3, false),
            (1.0, true),
            (0.3, false),
            (1.0, true),
            (0.2, false),
        ]);
        let got = anchors("aaaaaaaa, bbbbbbbb, cccccccc.", &pcm, RATE);
        assert_close(
            &got,
            &[
                (0.0, 0.0),
                (9.0, 1.0),
                (9.0, 1.3),
                (19.0, 2.3),
                (19.0, 2.6),
                (29.0, 3.7),
            ],
        );
    }

    #[test]
    fn with_more_gaps_than_marks_the_longest_are_kept() {
        let pcm = audio(&[
            (1.0, true),
            (0.2, false),
            (0.5, true),
            (0.6, false),
            (1.5, true),
        ]);
        let got = anchors("aaaaaaaa, bbbbbbbb.", &pcm, RATE);
        assert_close(&got, &[(0.0, 0.0), (9.0, 1.7), (9.0, 2.3), (19.0, 3.7)]);
    }

    #[test]
    fn audio_with_no_gap_is_one_span() {
        // A quiet run at either end is not a pause, nor is one too short to be one.
        let pcm = audio(&[
            (0.4, false),
            (1.0, true),
            (0.1, false),
            (1.0, true),
            (0.4, false),
        ]);
        let got = anchors("aaaa, bbbb.", &pcm, RATE);
        assert_close(&got, &[(0.0, 0.0), (11.0, 2.8)]);
    }

    #[test]
    fn an_em_dash_is_a_mark_and_indexes_count_scalars() {
        let pcm = audio(&[(1.0, true), (0.3, false), (1.0, true)]);
        // Multi-byte letters before the dash: the index counts scalars, not bytes.
        let got = anchors("éééé ééé\u{2014}bbbbbbbb.", &pcm, RATE);
        assert_close(&got, &[(0.0, 0.0), (9.0, 1.0), (9.0, 1.3), (18.0, 2.2)]);
    }
}
