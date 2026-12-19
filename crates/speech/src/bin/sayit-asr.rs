//! Batch recognizer for the private trial's `command` backend.
use sayit_speech::{analyze, Config, Engine};
use std::io::{self, Read};
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = std::env::args().skip(1);
    if args.next().as_deref() != Some("--language") {
        return Err("Expected --language".into());
    }
    let language = match args.next().as_deref() {
        Some("en" | "English") => "en",
        Some("zh" | "Chinese") => "zh",
        _ => "auto",
    };
    let config = Config {
        path: std::env::var_os("SAYIT_SENSEVOICE_GGUF")
            .ok_or("Set SAYIT_SENSEVOICE_GGUF")?
            .into(),
        model: "sensevoice-small-gguf".into(),
        accelerator: "cpu".into(),
        device: String::new(),
        language: language.into(),
    };
    const LIMIT: usize = 10 * 1024 * 1024;
    let mut raw = Vec::new();
    io::stdin().take((LIMIT + 1) as u64).read_to_end(&mut raw)?;
    if raw.len() > LIMIT || raw.len() % 2 != 0 {
        return Err("Expected 16 kHz mono PCM16".into());
    }
    let pcm: Vec<i16> = raw
        .chunks_exact(2)
        .map(|p| i16::from_le_bytes([p[0], p[1]]))
        .collect();
    let analysis = analyze(&pcm)?;
    let text = Engine::new().transcribe(&config, &pcm, Some(&analysis))?;
    println!(
        "{}",
        serde_json::json!({"text":text,"model":config.model,"engine":"cpu","speech_ms":analysis.voiced_samples/16})
    );
    Ok(())
}
