use super::{Event, Sender, BLOCK};
use nnnoiseless::DenoiseState;
use speexdsp_resampler::State;

const OUTPUT_HZ: usize = 16_000;
const DENOISE_HZ: usize = 48_000;
const FRAME: usize = DenoiseState::FRAME_SIZE;
const PACKET: usize = OUTPUT_HZ / 50;

pub(super) struct Processor {
    input: Converter,
    suppressor: Option<Box<Suppressor>>,
    output: Pcm,
}

impl Processor {
    pub(super) fn new(rate: usize, suppress: bool) -> Result<Self, String> {
        let target = if suppress { DENOISE_HZ } else { OUTPUT_HZ };
        Ok(Self {
            input: Converter::new(rate, target)?,
            suppressor: if suppress {
                Some(Box::new(Suppressor::new()?))
            } else {
                None
            },
            output: Pcm::default(),
        })
    }

    pub(super) fn push(&mut self, samples: &[f32], tx: &Sender<Event>) -> Result<(), String> {
        let samples = self.input.convert(samples)?;
        match &mut self.suppressor {
            Some(s) => s.push(samples, &mut self.output, tx),
            None => self.output.push(samples, tx),
        }
    }

    pub(super) fn finish(mut self, tx: &Sender<Event>) -> Result<(), String> {
        self.push(self.input.tail(), tx)?;
        if let Some(mut s) = self.suppressor {
            s.finish(&mut self.output, tx)?;
        }
        self.output.flush(tx)
    }
}

/// One continuous band-limited converter, including its fractional phase, for
/// the entire turn. The bypass borrows the callback buffer without copying.
struct Converter {
    filter: Option<State>,
    scratch: Vec<f32>,
}

impl Converter {
    fn new(from: usize, to: usize) -> Result<Self, String> {
        if from == to {
            return Ok(Self {
                filter: None,
                scratch: Vec::new(),
            });
        }
        let mut filter = State::new(1, from, to, 4)
            .map_err(|e| format!("Cannot configure microphone resampling: {e:?}"))?;
        filter.skip_zeros();
        Ok(Self {
            filter: Some(filter),
            scratch: vec![0.0; (BLOCK * to).div_ceil(from)],
        })
    }

    fn convert<'a>(&'a mut self, input: &'a [f32]) -> Result<&'a [f32], String> {
        let Some(filter) = &mut self.filter else {
            return Ok(input);
        };
        if input.is_empty() {
            return Ok(input);
        }
        let (consumed, written) = filter
            .process_float(0, input, &mut self.scratch)
            .map_err(|e| format!("Microphone resampling failed: {e:?}"))?;
        if consumed != input.len() {
            return Err("Microphone resampling buffer exhausted".into());
        }
        Ok(&self.scratch[..written])
    }

    // Replace exactly the leading delay removed by skip_zeros. At quality 4
    // the maximum delay (384 kHz -> 16 kHz) is 768 input samples.
    fn tail(&self) -> &'static [f32] {
        let delay = self.filter.as_ref().map_or(0, State::get_input_latency);
        &[0.0; BLOCK][..delay]
    }
}

struct Suppressor {
    state: Box<DenoiseState<'static>>,
    frames: [[f32; FRAME]; 2],
    current: usize,
    used: usize,
    pending: usize,
    converter: Converter,
}

impl Suppressor {
    fn new() -> Result<Self, String> {
        Ok(Self {
            state: DenoiseState::new(),
            frames: [[0.0; FRAME]; 2],
            current: 0,
            used: 0,
            pending: 0,
            converter: Converter::new(DENOISE_HZ, OUTPUT_HZ)?,
        })
    }

    fn push(
        &mut self,
        mut input: &[f32],
        output: &mut Pcm,
        tx: &Sender<Event>,
    ) -> Result<(), String> {
        while !input.is_empty() {
            let take = input.len().min(FRAME - self.used);
            self.frames[self.current][self.used..self.used + take].copy_from_slice(&input[..take]);
            input = &input[take..];
            self.used += take;
            if self.used == FRAME {
                self.process(output, tx)?;
            }
        }
        Ok(())
    }

    fn process(&mut self, output: &mut Pcm, tx: &Sender<Event>) -> Result<(), String> {
        // RNNoise synthesizes the *previous* 10 ms window. Retain a little
        // time-aligned dry signal so a misclassification cannot gate soft words.
        let mut clean = [0.0; FRAME];
        self.state
            .process_frame(&mut clean, &self.frames[self.current]);
        self.current ^= 1;
        let valid = &mut clean[..self.pending];
        for (sample, dry) in valid.iter_mut().zip(&self.frames[self.current]) {
            *sample = 0.8 * *sample + 0.2 * dry;
        }
        output.push(self.converter.convert(valid)?, tx)?;
        self.pending = self.used;
        self.used = 0;
        Ok(())
    }

    fn finish(&mut self, output: &mut Pcm, tx: &Sender<Event>) -> Result<(), String> {
        if self.used > 0 {
            self.frames[self.current][self.used..].fill(0.0);
            self.process(output, tx)?;
        }
        if self.pending > 0 {
            self.frames[self.current].fill(0.0);
            self.process(output, tx)?;
        }
        output.push(self.converter.convert(self.converter.tail())?, tx)
    }
}

#[derive(Default)]
struct Pcm {
    packet: Vec<i16>,
}

impl Pcm {
    fn push(&mut self, mut input: &[f32], tx: &Sender<Event>) -> Result<(), String> {
        while !input.is_empty() {
            if self.packet.is_empty() {
                self.packet.reserve_exact(PACKET);
            }
            let take = input.len().min(PACKET - self.packet.len());
            // Rust float -> integer casts saturate on filter overshoot.
            self.packet
                .extend(input[..take].iter().map(|x| x.round() as i16));
            input = &input[take..];
            if self.packet.len() == PACKET {
                self.flush(tx)?;
            }
        }
        Ok(())
    }

    fn flush(&mut self, tx: &Sender<Event>) -> Result<(), String> {
        if !self.packet.is_empty() {
            tx.send(Event::Samples(std::mem::take(&mut self.packet)))
                .map_err(|_| "Microphone event receiver closed")?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f32::consts::TAU;

    fn convert(input: &[f32], rate: usize, block: usize, suppress: bool) -> Vec<i16> {
        let (tx, rx) = std::sync::mpsc::channel();
        let mut processor = Processor::new(rate, suppress).unwrap();
        for part in input.chunks(block) {
            processor.push(part, &tx).unwrap();
        }
        processor.finish(&tx).unwrap();
        let mut samples = Vec::new();
        for event in rx.try_iter() {
            let Event::Samples(frame) = event else {
                panic!("unexpected fault")
            };
            assert!((1..=PACKET).contains(&frame.len()));
            samples.extend(frame);
        }
        samples
    }

    fn tone(rate: usize, hz: f32, count: usize) -> Vec<f32> {
        (0..count)
            .map(|n| 10_000.0 * (TAU * hz * n as f32 / rate as f32).sin())
            .collect()
    }

    #[test]
    fn native_rate_preserves_silence_and_saturates_instead_of_wrapping() {
        let samples = convert(&[-40_000.0, -1.0, 0.0, 1.0, 40_000.0], OUTPUT_HZ, 2, false);
        assert_eq!(samples, [i16::MIN, -1, 0, 1, i16::MAX]);
    }

    #[test]
    fn resampling_keeps_phase_and_duration_across_awkward_callback_boundaries() {
        for rate in [8_000, 44_100, 48_000, 96_000, 384_000] {
            let input = tone(rate, 930.0, 4_413);
            let audio = convert(&input, rate, 73, false);
            assert_eq!(audio.len(), (input.len() * OUTPUT_HZ).div_ceil(rate));
            assert_eq!(audio, convert(&input, rate, BLOCK, false));
        }
    }

    #[test]
    fn downsampling_rejects_frequencies_above_nyquist() {
        let peak = |hz| {
            let pcm = convert(&tone(48_000, hz, 4_800), 48_000, 512, false);
            pcm[100..1500]
                .iter()
                .map(|x| x.unsigned_abs())
                .max()
                .unwrap()
        };
        assert!(peak(1_000.0) > 9_000);
        assert!(peak(11_000.0) < 100);
    }

    #[test]
    fn suppression_keeps_a_quiet_incomplete_last_window_without_padding_the_turn() {
        let mut input = vec![0.0; 441 * 3];
        input.extend(tone(44_100, 1_000.0, 123).iter().map(|x| x * 0.002));
        let audio = convert(&input, 44_100, 157, true);
        assert_eq!(audio.len(), (input.len() * OUTPUT_HZ).div_ceil(44_100));
        assert!(audio[480..].iter().any(|x| x.unsigned_abs() >= 2));
        assert_eq!(audio, convert(&input, 44_100, BLOCK, true));
    }

    #[test]
    fn suppression_reduces_stationary_noise() {
        let mut seed = 17_u32;
        // The recurrent filter adapts over the first few hundred milliseconds.
        let noise: Vec<_> = (0..DENOISE_HZ * 2)
            .map(|_| {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                (seed as i32) as f32 / 1_000_000.0
            })
            .collect();
        let energy = |suppress| {
            let samples = convert(&noise, DENOISE_HZ, 512, suppress);
            let power = |slice: &[i16]| slice.iter().map(|x| f64::from(*x).powi(2)).sum::<f64>();
            (power(&samples[..OUTPUT_HZ / 5]), power(&samples))
        };
        let (early, full) = energy(true);
        let (dry_early, dry_full) = energy(false);
        assert!(early < dry_early);
        assert!(full < dry_full * 0.5);
    }
}
