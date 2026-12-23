use std::ops::Range;

use silero_vad_crs::{SileroVad, DEFAULT_CHUNK_SAMPLES as FRAME, SAMPLE_RATE as HZ};

const VOICE: f32 = 0.30;
const BREAK: usize = HZ / 4;
const MARGIN: usize = HZ * 450 / 1000;

/// Frame-level speech time and recognition boundaries for one 16 kHz mono clip.
#[derive(Clone, Debug)]
pub struct Analysis {
    /// Only actual samples of positive frames, never silence between them or ASR margins.
    pub voiced_samples: usize,
    len: usize,
    scale: f32,
    regions: Vec<Range<usize>>,
}

impl Analysis {
    fn new(len: usize) -> Self {
        Self {
            len,
            voiced_samples: 0,
            scale: 0.0,
            regions: Vec::new(),
        }
    }

    fn voice(&mut self, frame: Range<usize>) {
        self.voiced_samples += frame.len();
        if let Some(last) = self.regions.last_mut() {
            if frame.start - last.end < BREAK {
                last.end = frame.end;
                return;
            }
        }
        self.regions.push(frame);
    }

    fn pad(&mut self) {
        // Ignore isolated clicks for recognition. Do not round the measured time
        // up to this minimum, or turn the detector's partial last frame into 512 samples.
        self.regions.retain(|r| r.len() >= HZ * 60 / 1000);
        let mut previous_end = 0;
        for i in 0..self.regions.len() {
            let end = self.regions[i].end;
            // If both margins won't fit, share the pause instead of feeding
            // any samples to the decoder twice. Keep the midpoint as a cut.
            let until = self
                .regions
                .get(i + 1)
                .map_or(self.len, |next| end + (next.start - end) / 2);
            let span = &mut self.regions[i];
            span.start = span.start.saturating_sub(MARGIN).max(previous_end);
            span.end = (end + MARGIN).min(until);
            previous_end = span.end;
        }
    }
}

// A fixed gain across the clip preserves pauses and relative levels. Boost a
// quiet microphone by at most 30 dB; don't attenuate ordinary mic input.
fn scale(pcm: &[i16]) -> f32 {
    let peak = pcm.iter().map(|x| x.unsigned_abs()).max().unwrap_or(0);
    if peak == 0 {
        return 0.0;
    }
    (16_384.0 / f32::from(peak)).clamp(1.0, 32.0) / 32_768.0
}

/// Run Silero once, in temporal order. No detector state crosses recordings.
pub fn analyze(pcm: &[i16]) -> Result<Analysis, String> {
    let mut result = Analysis::new(pcm.len());
    // Keep the frame grid anchored to the signal, not the duration of any
    // digital silence on either side (including zeroes added by a caller).
    let Some(first) = pcm.iter().position(|&x| x != 0) else {
        return Ok(result);
    };
    let end = pcm.iter().rposition(|&x| x != 0).unwrap() + 1;
    let signal = &pcm[first..end];
    result.scale = scale(signal);
    let mut detector = SileroVad::new().map_err(|e| e.to_string())?;
    let mut input = [0.0; FRAME];
    for (i, frame) in signal.chunks(FRAME).enumerate() {
        for (out, &sample) in input.iter_mut().zip(frame) {
            *out = f32::from(sample) * result.scale;
        }
        input[frame.len()..].fill(0.0);
        let probability = detector.forward_chunk(&input).map_err(|e| e.to_string())?;
        if probability >= VOICE && frame.iter().any(|&x| x != 0) {
            let start = first + i * FRAME;
            result.voice(start..start + frame.len());
        }
    }
    result.pad();
    Ok(result)
}

/// A missing detector is different from a positive finding of silence. In
/// that case preserve the whole non-silent recording, still with bounded runs.
pub(crate) struct Clip<'a> {
    pcm: &'a [i16],
    pub scale: f32,
    regions: Option<&'a [Range<usize>]>,
}

impl<'a> Clip<'a> {
    pub fn prepare(pcm: &'a [i16], analysis: Option<&'a Analysis>) -> Result<Option<Self>, String> {
        let (scale, regions) = match analysis {
            Some(a) if a.len != pcm.len() => {
                return Err("Speech analysis does not match the recording".into())
            }
            Some(a) if a.regions.is_empty() => return Ok(None),
            Some(a) => (a.scale, Some(a.regions.as_slice())),
            None => (scale(pcm), None),
        };
        Ok((scale != 0.0).then_some(Self {
            pcm,
            scale,
            regions,
        }))
    }

    /// Stream slices directly from the original PCM. Pack short phrases together,
    /// but skip long dead air. Only split inside a phrase when it exceeds the cap.
    pub fn chunks(&self, limit: usize) -> impl Iterator<Item = &'a [i16]> + '_ {
        let pcm = self.pcm;
        let mut regions = self
            .regions
            .into_iter()
            .flatten()
            .cloned()
            .chain(self.regions.is_none().then_some(0..pcm.len()))
            .peekable();
        let mut next = regions.next();
        std::iter::from_fn(move || {
            let mut span = next.take()?;
            if span.len() > limit {
                let cut = span.start + quiet_cut(&pcm[span.start..span.start + limit]);
                next = Some(cut..span.end);
                span.end = cut;
            } else {
                while let Some(following) = regions.peek() {
                    if following.end - span.start > limit || following.start - span.end >= 3 * HZ {
                        break;
                    }
                    span.end = following.end;
                    regions.next();
                }
                next = regions.next();
            }
            Some(&pcm[span])
        })
    }
}

// Search the last third of a full window for the quietest 100 ms. The midpoint
// leaves context on both sides and avoids a tiny tail just over a model limit.
fn quiet_cut(window: &[i16]) -> usize {
    let width = HZ / 10;
    let start = window.len() * 2 / 3;
    window[start..]
        .windows(width)
        .step_by(width / 2)
        .enumerate()
        .min_by_key(|(_, block)| block.iter().map(|&v| i64::from(v).pow(2)).sum::<i64>())
        .map_or(window.len(), |(i, _)| start + (i + 1) * (width / 2))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn speech_time_excludes_gaps_margins_and_tail_padding() {
        let mut a = Analysis::new(20 * HZ);
        a.voice(100..24_100);
        a.voice(24_200..47_900);
        a.voice(48_000..48_300);
        a.pad();
        assert_eq!(a.voiced_samples, 3 * HZ);
        assert_eq!(a.regions, std::slice::from_ref(&(0..48_300 + MARGIN)));
    }

    #[test]
    fn adjacent_margins_share_a_pause_without_duplicate_audio() {
        let mut a = Analysis::new(4 * HZ);
        a.voice(0..HZ);
        a.voice(HZ + HZ / 2..3 * HZ);
        a.pad();
        assert_eq!(a.voiced_samples, 5 * HZ / 2);
        assert_eq!(a.regions, [0..20_000, 20_000..3 * HZ + MARGIN]);
        let pcm = vec![1; a.len];
        a.scale = scale(&pcm);
        let clip = Clip::prepare(&pcm, Some(&a)).unwrap().unwrap();
        assert_eq!(
            clip.chunks(3 * HZ).map(<[i16]>::len).collect::<Vec<_>>(),
            [20_000, 35_200]
        );
    }

    #[test]
    fn failed_detection_still_preserves_every_sample_and_finds_a_quiet_cut() {
        let mut pcm = vec![i16::MIN; 4 * HZ];
        pcm[40_000..41_600].fill(0);
        let clip = Clip::prepare(&pcm, None).unwrap().unwrap();
        let parts: Vec<_> = clip.chunks(3 * HZ).collect();
        assert_eq!(parts[0].len(), 40_800);
        assert!(parts.iter().all(|p| !p.is_empty() && p.len() <= 3 * HZ));
        assert_eq!(parts.concat(), pcm);
        assert_eq!(f32::from(i16::MIN) * clip.scale, -1.0);
    }

    #[test]
    fn digital_silence_never_needs_recognition() {
        let pcm = [0; FRAME + 7];
        let a = analyze(&pcm).unwrap();
        assert_eq!(a.voiced_samples, 0);
        assert!(Clip::prepare(&pcm, Some(&a)).unwrap().is_none());
        assert!(Clip::prepare(&pcm, None).unwrap().is_none());
        assert!(Clip::prepare(&pcm[1..], Some(&a)).is_err());
    }

    #[test]
    fn quiet_speech_uses_the_same_frame_grid_with_extra_silence() {
        let quiet: Vec<i16> = include_bytes!("../../../fixtures/zh.wav")[44..]
            .as_chunks::<2>()
            .0
            .iter()
            .map(|x| i16::from_le_bytes([x[0], x[1]]) / 32)
            .collect();
        let mut padded = vec![0; HZ + 19];
        padded.extend_from_slice(&quiet);
        padded.resize(padded.len() + HZ + 41, 0);
        let a = analyze(&quiet).unwrap();
        assert!(a.voiced_samples > HZ / 2);
        assert_eq!(analyze(&padded).unwrap().voiced_samples, a.voiced_samples);
    }
}
