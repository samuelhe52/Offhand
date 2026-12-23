//! One native microphone stream per turn. The hardware callback only downmixes
//! into pooled buffers; a worker owns the device and speech processing state.

mod audio;

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{FromSample, Sample, SampleFormat, SizedSample};
use serde::Serialize;
use std::sync::mpsc::{self, Receiver, Sender, SyncSender};
use std::thread::{self, JoinHandle};
use std::time::Duration;

#[derive(Debug, Serialize)]
pub struct Device {
    pub id: String,
    pub name: String,
    pub default: bool,
}

/// IDs are backend-qualified device UIDs, not names or enumeration indices.
pub fn devices() -> Result<Vec<Device>, String> {
    let host = cpal::default_host();
    let default = host.default_input_device().and_then(|d| d.id().ok());
    let inputs = host
        .input_devices()
        .map_err(|e| format!("Cannot list microphones: {e}"))?;
    let mut devices = Vec::new();
    for device in inputs {
        // A device can disappear between enumeration and the UID query.
        let Ok(id) = device.id() else { continue };
        let name = device
            .description()
            .map(|d| d.name().to_owned())
            .unwrap_or_else(|_| id.id().to_owned());
        devices.push(Device {
            default: default.as_ref() == Some(&id),
            id: id.to_string(),
            name,
        });
    }
    Ok(devices)
}

fn select(id: &str) -> Result<cpal::Device, String> {
    let host = cpal::default_host();
    if id.is_empty() {
        return host
            .default_input_device()
            .ok_or_else(|| "No default microphone is available".into());
    }
    // Never fall back to another microphone or accept an output loopback device.
    let id = id
        .parse()
        .map_err(|_| "Invalid microphone ID. Select a microphone again.")?;
    host.device_by_id(&id)
        .filter(DeviceTrait::supports_input)
        .ok_or_else(|| {
            "The selected microphone is unavailable. Reconnect it or choose another.".into()
        })
}

#[cfg(target_os = "macos")]
pub fn microphone_permission() -> &'static str {
    use objc2_av_foundation::{AVAuthorizationStatus, AVCaptureDevice, AVMediaTypeAudio};
    let Some(audio) = (unsafe { AVMediaTypeAudio }) else {
        return "restricted";
    };
    match unsafe { AVCaptureDevice::authorizationStatusForMediaType(audio) } {
        AVAuthorizationStatus::Authorized => "authorized",
        AVAuthorizationStatus::NotDetermined => "not_determined",
        AVAuthorizationStatus::Denied => "denied",
        _ => "restricted",
    }
}

#[cfg(target_os = "macos")]
pub fn authorize() -> Result<(), String> {
    use block2::RcBlock;
    use objc2::runtime::Bool;
    use objc2_av_foundation::{AVAuthorizationStatus, AVCaptureDevice, AVMediaTypeAudio};

    // CoreAudio can successfully start a silent stream when TCC denies access.
    // SAFETY: AVMediaTypeAudio is a valid media type for both permission APIs.
    let audio = unsafe { AVMediaTypeAudio }.ok_or("Audio capture is unavailable")?;
    let granted = match unsafe { AVCaptureDevice::authorizationStatusForMediaType(audio) } {
        AVAuthorizationStatus::Authorized => true,
        AVAuthorizationStatus::NotDetermined => {
            let (tx, rx) = mpsc::channel();
            let completion = RcBlock::new(move |granted: Bool| {
                let _ = tx.send(granted.as_bool());
            });
            // SAFETY: the copied block owns its thread-safe sender, even if the
            // user answers after this turn's permission wait has ended.
            unsafe {
                AVCaptureDevice::requestAccessForMediaType_completionHandler(audio, &completion)
            };
            rx.recv_timeout(Duration::from_secs(60))
                .map_err(|_| "Microphone permission request timed out. Allow access and retry.")?
        }
        _ => false,
    };
    if granted {
        Ok(())
    } else {
        Err("Allow microphone access in System Settings > Privacy & Security > Microphone, then retry.".into())
    }
}

pub enum Event {
    /// Mono 16 kHz signed PCM, in capture order, including quiet and silent frames.
    Samples(Vec<i16>),
    /// Terminal capture error. The device has been released.
    Fault(String),
}

#[must_use = "dropping the stream stops the microphone"]
pub struct Stream {
    pub device_id: Option<String>,
    control: SyncSender<Message>,
    worker: Option<JoinHandle<()>>,
}

impl Drop for Stream {
    fn drop(&mut self) {
        let _ = self.control.send(Message::Stop);
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

#[test]
fn canceled_open_does_not_query_a_device_or_prompt() {
    let (tx, _) = mpsc::channel();
    assert_eq!(
        open_while("unavailable", false, tx, || false)
            .err()
            .as_deref(),
        Some("Canceled")
    );
}

const BLOCK: usize = 1024;
const BUFFERS: usize = 32;
const DEVICE_TIMEOUT: Duration = Duration::from_secs(5);

enum Message {
    Audio(Vec<f32>),
    Error(cpal::Error),
    Overrun,
    Stop,
}

struct Callback {
    channels: usize,
    pool: Receiver<Vec<f32>>,
    queue: SyncSender<Message>,
}

impl Callback {
    fn build<T>(
        self,
        device: &cpal::Device,
        config: cpal::StreamConfig,
    ) -> Result<cpal::Stream, cpal::Error>
    where
        T: SizedSample,
        f32: FromSample<T>,
    {
        let errors = self.queue.clone();
        device.build_input_stream(
            config,
            move |data: &[T], _| self.capture(data),
            move |err| {
                // CoreAudio also reports device-wide overloads here. They are
                // recoverable and do not mean that this input stream stopped.
                if err.kind() != cpal::ErrorKind::Xrun {
                    let _ = errors.try_send(Message::Error(err));
                }
            },
            Some(DEVICE_TIMEOUT),
        )
    }

    fn capture<T: Sample>(&self, data: &[T])
    where
        f32: FromSample<T>,
    {
        let scale = 32768.0 / self.channels as f32;
        for chunk in data.chunks(BLOCK * self.channels) {
            let Ok(mut mono) = self.pool.try_recv() else {
                let _ = self.queue.try_send(Message::Overrun);
                return;
            };
            // RNNoise takes floats in signed 16-bit units. Keep fractional
            // samples through filtering and quantize only once at the output.
            mono.extend(chunk.chunks_exact(self.channels).map(|frame| {
                let sum: f32 = frame.iter().map(|&x| f32::from_sample(x)).sum();
                if sum.is_finite() {
                    (sum * scale).clamp(-32768.0, 32768.0)
                } else {
                    0.0
                }
            }));
            if self.queue.try_send(Message::Audio(mono)).is_err() {
                return;
            }
        }
    }
}

/// Open the named input, or the current system default for an empty ID.
/// Call off the UI thread. Drop the handle before draining the final events:
/// shutdown flushes both filter delay and any partial denoiser frame.
pub fn open(id: &str, noise_suppression: bool, tx: Sender<Event>) -> Result<Stream, String> {
    open_while(id, noise_suppression, tx, || true)
}

pub fn open_while(
    id: &str,
    noise_suppression: bool,
    tx: Sender<Event>,
    active: impl Fn() -> bool,
) -> Result<Stream, String> {
    if !active() {
        return Err("Canceled".into());
    }
    let device = select(id)?;
    let device_id = device.id().ok().map(|id| id.to_string());
    #[cfg(target_os = "macos")]
    authorize()?;
    if !active() {
        return Err("Canceled".into());
    }
    let native = device
        .default_input_config()
        .map_err(|e| format!("Cannot configure microphone: {e}"))?;
    let config = native.config();
    if config.channels == 0 || !(8_000..=384_000).contains(&config.sample_rate) {
        return Err(format!(
            "Unsupported microphone configuration: {} channels at {} Hz",
            config.channels, config.sample_rate
        ));
    }
    let build = match native.sample_format() {
        SampleFormat::F32 => Callback::build::<f32>,
        SampleFormat::F64 => Callback::build::<f64>,
        SampleFormat::I8 => Callback::build::<i8>,
        SampleFormat::I16 => Callback::build::<i16>,
        SampleFormat::I24 => Callback::build::<cpal::I24>,
        SampleFormat::I32 => Callback::build::<i32>,
        SampleFormat::I64 => Callback::build::<i64>,
        SampleFormat::U8 => Callback::build::<u8>,
        SampleFormat::U16 => Callback::build::<u16>,
        SampleFormat::U24 => Callback::build::<cpal::U24>,
        SampleFormat::U32 => Callback::build::<u32>,
        SampleFormat::U64 => Callback::build::<u64>,
        other => return Err(format!("Unsupported microphone sample format: {other}")),
    };
    let mut audio = audio::Processor::new(config.sample_rate as usize, noise_suppression)?;
    let (recycle, pool) = mpsc::sync_channel(BUFFERS);
    for _ in 0..BUFFERS {
        recycle
            .send(Vec::with_capacity(BLOCK))
            .expect("buffer pool is connected");
    }
    // At most BUFFERS audio messages can exist. Reserve space for a terminal
    // notification even when the processing thread falls behind.
    let (control, incoming) = mpsc::sync_channel(BUFFERS + 1);
    let callback = Callback {
        channels: config.channels as usize,
        pool,
        queue: control.clone(),
    };
    let mic =
        build(callback, &device, config).map_err(|e| format!("Cannot open microphone: {e}"))?;
    if !active() {
        return Err("Canceled".into());
    }
    mic.play()
        .map_err(|e| format!("Cannot start microphone: {e}"))?;
    let worker = thread::Builder::new()
        .name("offhand-input".into())
        .spawn(move || {
            let result = loop {
                match incoming.recv_timeout(DEVICE_TIMEOUT) {
                    Ok(Message::Audio(mut block)) => {
                        if let Err(e) = audio.push(&block, &tx) {
                            break Err(e);
                        }
                        block.clear();
                        let _ = recycle.try_send(block);
                    }
                    Ok(Message::Stop) => break Ok(()),
                    Ok(Message::Error(e)) => break Err(format!("Microphone failed: {e}")),
                    Ok(Message::Overrun) => {
                        break Err("Microphone processing could not keep up with capture".into())
                    }
                    Err(_) => {
                        break Err(
                            "The microphone stopped delivering audio. Reconnect it and retry."
                                .into(),
                        )
                    }
                }
            };
            drop(mic);
            if let Err(e) = result.and_then(|()| audio.finish(&tx)) {
                let _ = tx.send(Event::Fault(e));
            }
        })
        .map_err(|e| format!("Cannot start microphone worker: {e}"))?;
    Ok(Stream {
        device_id,
        control,
        worker: Some(worker),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unsigned_stereo_is_centered_before_downmix_and_overrun_is_terminal() {
        let (recycle, pool) = mpsc::sync_channel(1);
        recycle.send(Vec::with_capacity(BLOCK)).unwrap();
        let (queue, incoming) = mpsc::sync_channel(2);
        let callback = Callback {
            channels: 2,
            pool,
            queue,
        };
        callback.capture(&[0_u16, 0, 32768, 32768, 65535, 32769]);
        callback.capture(&[32768_u16, 32768]);
        let Message::Audio(samples) = incoming.try_recv().unwrap() else {
            panic!("missing audio")
        };
        assert_eq!(samples, [-32768.0, 0.0, 16384.0]);
        assert!(matches!(incoming.try_recv().unwrap(), Message::Overrun));
    }
}
