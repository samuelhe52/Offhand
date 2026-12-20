use super::{journal::Snapshot, Occurrence};
use crate::{preferences::Preferences, store::message};
use image::{
    codecs::jpeg::JpegEncoder, DynamicImage, ImageDecoder, ImageFormat, ImageReader, Limits,
};
use serde::Deserialize;
use serde_json::{json, Value};
use std::io::{Cursor, Seek, Write};
use zip::{write::SimpleFileOptions, CompressionMethod, ZipWriter};

const MIB: usize = 1024 * 1024;
const INVALID: &str = "Invalid screenshot";

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Form {
    pub server: Option<String>,
    pub occurrence: Occurrence,
    issue_type: String,
    description: String,
    images: Vec<Image>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Image {
    size: usize,
    mime: String,
}

// One line of UTF-8 JSON followed by the exact raw bodies, in order. Never
// accept file paths, filenames or arbitrary settings from the webview.
pub(super) fn parse(raw: &[u8]) -> Result<(Form, &[u8]), String> {
    let end = raw
        .iter()
        .take(64 * 1024)
        .position(|b| *b == b'\n')
        .ok_or("Invalid report")?;
    let form: Form = serde_json::from_slice(&raw[..end]).map_err(|_| "Invalid report")?;
    match form.issue_type.as_str() {
        "insert_failed" | "no_text" | "wrong_text" | "shortcut_dead" | "overlay" | "ai_result"
        | "crash" | "update_failed" => {}
        "other" if !form.description.trim().is_empty() => {}
        _ => return Err("Invalid issue".into()),
    }
    let payload = &raw[end + 1..];
    if form.images.len() > 5
        || payload.len() > 20 * MIB
        || form
            .images
            .iter()
            .any(|img| !(1..=5 * MIB).contains(&img.size))
        || form.images.iter().map(|img| img.size).sum::<usize>() != payload.len()
    {
        return Err(INVALID.into());
    }
    Ok((form, payload))
}

pub(super) fn settings(p: &Preferences) -> Value {
    json!({
        "workMode": match p.work_mode.as_str() { "server" => "server", "cloud_api" => "cloud_api", _ => "local" },
        "aiEnabled": p.ai_enabled, "aiMinDurationSec": p.ai_min_duration_sec,
        "micNoiseSuppression": p.mic_noise_suppression,
        "pasteMethod": p.validated_paste_method().unwrap_or("standard"),
        "protectClipboard": p.protect_clipboard,
        "showTranscriptOnFailure": p.show_transcript_on_failure
    })
}

fn screenshot(spec: &Image, bytes: &[u8]) -> Result<(&'static str, Vec<u8>), String> {
    let format = match spec.mime.as_str() {
        "image/png" => ImageFormat::Png,
        "image/jpeg" | "image/jpg" => ImageFormat::Jpeg,
        "image/webp" => ImageFormat::WebP,
        "image/gif" => ImageFormat::Gif,
        _ => return Err(INVALID.into()),
    };
    if image::guess_format(bytes).ok() != Some(format) {
        return Err(INVALID.into());
    }
    let mut reader = ImageReader::with_format(Cursor::new(bytes), format);
    let mut limits = Limits::default();
    limits.max_image_width = Some(16384);
    limits.max_image_height = Some(16384);
    limits.max_alloc = Some(192 * MIB as u64);
    reader.limits(limits);
    let mut decoder = reader.into_decoder().map_err(|_| INVALID)?;
    if decoder.total_bytes() > 128 * MIB as u64 {
        return Err(INVALID.into());
    }
    let orientation = decoder.orientation().map_err(|_| INVALID)?;
    let mut pixels = DynamicImage::from_decoder(decoder).map_err(|_| INVALID)?;
    pixels.apply_orientation(orientation);
    if pixels.color().has_alpha() {
        let mut rgba = pixels.into_rgba8();
        for pixel in rgba.pixels_mut() {
            let alpha = u16::from(pixel[3]);
            if alpha < 255 {
                for channel in &mut pixel.0[..3] {
                    *channel = ((u16::from(*channel) * alpha + 255 * (255 - alpha)) / 255) as u8;
                }
                pixel[3] = 255;
            }
        }
        pixels = DynamicImage::ImageRgba8(rgba);
    }
    // Only the visible raster goes to support, never EXIF, embedded comments,
    // later animation frames, original names or bytes after the image.
    let mut encoded = Vec::new();
    if format != ImageFormat::Jpeg && pixels.width().max(pixels.height()) <= 4096 {
        pixels
            .write_to(&mut Cursor::new(&mut encoded), ImageFormat::Png)
            .map_err(|_| INVALID)?;
        if encoded.len() <= 4 * MIB {
            return Ok(("png", encoded));
        }
        encoded.clear();
    }
    if pixels.width().max(pixels.height()) > 4096 {
        pixels = pixels.thumbnail(4096, 4096);
    }
    let rgb = pixels.into_rgb8();
    JpegEncoder::new_with_quality(&mut encoded, 90)
        .encode_image(&rgb)
        .map_err(|_| INVALID)?;
    if encoded.len() > 4 * MIB {
        let smaller = DynamicImage::ImageRgb8(rgb).thumbnail(1920, 1920);
        encoded.clear();
        JpegEncoder::new_with_quality(&mut encoded, 85)
            .encode_image(&smaller)
            .map_err(|_| INVALID)?;
    }
    if encoded.len() > 4 * MIB {
        return Err(INVALID.into());
    }
    Ok(("jpg", encoded))
}

pub(super) fn pack<W: Write + Seek>(
    out: W,
    p: &Preferences,
    view: &Snapshot,
    form: &Form,
    payload: &[u8],
) -> Result<(), String> {
    let mut zip = ZipWriter::new(out);
    let compressed = SimpleFileOptions::default().compression_method(CompressionMethod::Deflated);
    let summary = &view.summary;
    let manifest = json!({
        "generatedAt": summary["generatedAt"], "systemInfo": summary["systemInfo"],
        "appVersion": summary["systemInfo"]["appVersion"], "platform": summary["systemInfo"]["platform"],
        "issueWindowLabel": form.occurrence.label(), "issueOccurrence": form.occurrence,
        "issueType": form.issue_type, "description": form.description.trim(), "imageCount": form.images.len()
    });
    for (name, value) in [
        ("manifest.json", &manifest),
        ("summary.json", summary),
        ("settings.json", &settings(p)),
    ] {
        zip.start_file(name, compressed).map_err(message)?;
        serde_json::to_writer_pretty(&mut zip, value).map_err(message)?;
    }
    zip.start_file("timeline.json", compressed)
        .map_err(message)?;
    let recent = &view.entries[view.entries.len().saturating_sub(500)..];
    serde_json::to_writer_pretty(&mut zip, recent).map_err(message)?;
    zip.start_file("logs/sayit.log", compressed)
        .map_err(message)?;
    view.write_log(&mut zip)?;
    let mut rest = payload;
    for (index, spec) in form.images.iter().enumerate() {
        let (image, next) = rest.split_at(spec.size);
        let (ext, bytes) = screenshot(spec, image)?;
        zip.start_file(
            format!("images/screenshot-{}.{ext}", index + 1),
            SimpleFileOptions::default().compression_method(CompressionMethod::Stored),
        )
        .map_err(message)?;
        zip.write_all(&bytes).map_err(message)?;
        rest = next;
    }
    zip.finish().map_err(message)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::reports::journal::snapshot;
    use std::io::Read;

    #[test]
    fn rejects_inconsistent_lengths_invalid_images_and_untrusted_settings() {
        for size in [0, 1, 4, usize::MAX] {
            let message = format!("{{\"occurrence\":\"today\",\"issueType\":\"crash\",\"description\":\"\",\"images\":[{{\"mime\":\"image/png\",\"size\":{size}}}]}}\nabc");
            assert!(parse(message.as_bytes()).is_err());
        }
        let spec = Image {
            size: 8,
            mime: "image/png".into(),
        };
        assert!(screenshot(&spec, b"\x89PNG\r\n\x1a\n").is_err());
        assert!(screenshot(&spec, b"<svg/>").is_err());
        let mut prefs = Preferences {
            selected_mic: "private".into(),
            paste_method: "private".into(),
            ..Preferences::default()
        };
        prefs
            .extra
            .insert("cloudAi.apiKey".into(), json!("private"));
        assert!(!settings(&prefs).to_string().contains("private"));
    }

    #[test]
    fn archive_keeps_only_visible_pixels_and_indexable_manifest() {
        let mut pic = Cursor::new(Vec::new());
        DynamicImage::new_rgb8(3, 2)
            .write_to(&mut pic, ImageFormat::Png)
            .unwrap();
        pic.write_all(b"private").unwrap();
        let header = json!({"occurrence":"today", "issueType":"other", "description":"problem", "images":[{"mime":"image/png", "size":pic.position()}]});
        let mut bytes = format!("{header}\n").into_bytes();
        bytes.extend(pic.into_inner());
        let (form, payload) = parse(&bytes).unwrap();
        let dir = tempfile::tempdir().unwrap();
        let view = snapshot(dir.path(), 30, Occurrence::Today, chrono::Local::now()).unwrap();
        let mut out = Cursor::new(Vec::new());
        pack(&mut out, &Preferences::default(), &view, &form, payload).unwrap();
        let mut zip = zip::ZipArchive::new(out).unwrap();
        let manifest: Value =
            serde_json::from_reader(zip.by_name("manifest.json").unwrap()).unwrap();
        assert_eq!(manifest["description"], "problem");
        assert_eq!(
            manifest["systemInfo"]["appVersion"],
            env!("CARGO_PKG_VERSION")
        );
        let mut image = Vec::new();
        zip.by_name("images/screenshot-1.png")
            .unwrap()
            .read_to_end(&mut image)
            .unwrap();
        assert!(!image.windows(7).any(|w| w == b"private"));
        assert_eq!(image::load_from_memory(&image).unwrap().width(), 3);
    }
}
