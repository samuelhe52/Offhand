use super::{message, APP, FOLDER_PREFIX, INVALID, MAX_JSON, MAX_ZIP, ORIGINAL};
use crate::store::{now, INSERT_AUDIO, MAX_CLIP, SAMPLE_RATE};
use rusqlite::{params, Connection};
use serde_json::Value;
use std::{
    collections::{HashMap, HashSet},
    fs::File,
    io::{Cursor, Read, Write},
    path::Path,
};
use tempfile::TempDir;
use zip::ZipArchive;

pub(super) const MAX_WAV: u64 = 10 << 20;

pub(super) fn valid_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 64
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
}

pub(super) fn safe_name(name: &str) -> bool {
    let Some(id) = name.strip_suffix(".wav") else {
        return false;
    };
    valid_id(id) && safe_leaf(name)
}

fn safe_leaf(name: &str) -> bool {
    let upper = name
        .split('.')
        .next()
        .unwrap_or("")
        .trim_end()
        .to_ascii_uppercase();
    !name.is_empty()
        && !name.ends_with(['.', ' '])
        && !name.contains(['/', '\\', ':', '*', '?', '"', '<', '>', '|'])
        && !name.chars().any(char::is_control)
        && !matches!(upper.as_str(), "AUX" | "CON" | "NUL" | "PRN")
        && !(upper.len() == 4
            && (upper.starts_with("COM") || upper.starts_with("LPT"))
            && upper.as_bytes()[3].is_ascii_digit())
}

struct Clip {
    index: usize,
    owner: Option<String>,
}

#[derive(Default)]
pub(super) struct Recordings {
    archive: Option<ZipArchive<File>>,
    clips: HashMap<String, Clip>,
}

impl Recordings {
    pub fn is_empty(&self) -> bool {
        self.clips.is_empty()
    }
    pub fn linked(&self) -> usize {
        self.clips
            .values()
            .filter(|clip| clip.owner.is_some())
            .count()
    }
    pub fn unlinked(&self) -> usize {
        self.clips.len() - self.linked()
    }

    pub fn loose_names(&self) -> Vec<&str> {
        self.clips
            .iter()
            .filter_map(|(name, clip)| clip.owner.is_none().then_some(name.as_str()))
            .collect()
    }

    pub fn link(&mut self, id: &str, path: &str) -> Result<bool, String> {
        // The path is only a lookup key in this archive. Never open it.
        let name = path.rsplit(['/', '\\']).next().unwrap_or("");
        let Some(clip) = self.clips.get_mut(name) else {
            return Ok(false);
        };
        if clip.owner.is_some() {
            return Err(INVALID.into());
        }
        clip.owner = Some(id.to_owned());
        Ok(true)
    }

    pub fn write(&mut self, db: &Connection, root: &Path) -> Result<Option<TempDir>, String> {
        let dir = if self.unlinked() > 0 {
            let dir = tempfile::Builder::new()
                .prefix(FOLDER_PREFIX)
                .tempdir_in(root)
                .map_err(message)?;
            File::create_new(dir.path().join(".incomplete")).map_err(message)?;
            Some(dir)
        } else {
            None
        };
        let Some(archive) = &mut self.archive else {
            return Ok(None);
        };
        let mut insert = db.prepare(INSERT_AUDIO).map_err(message)?;
        let restored_at = now();
        let mut buffer = Vec::new();
        for (name, clip) in &self.clips {
            let mut member = archive.by_index(clip.index).map_err(|_| INVALID)?;
            let size = member.size();
            if let Some(id) = &clip.owner {
                buffer.clear();
                consume(&mut member, size, &mut buffer)?;
                insert
                    .execute(params![id, buffer, restored_at])
                    .map_err(message)?;
            } else {
                let mut file =
                    File::create_new(dir.as_ref().unwrap().path().join(name)).map_err(message)?;
                consume(&mut member, size, &mut file)?;
                file.sync_all().map_err(message)?;
            }
        }
        Ok(dir)
    }
}

// Reading through EOF is essential: zip reports a bad CRC on the final read.
fn consume(input: impl Read, size: u64, output: &mut impl Write) -> Result<(), String> {
    if std::io::copy(&mut input.take(size + 1), output).map_err(message)? != size {
        return Err(INVALID.into());
    }
    Ok(())
}

pub(super) fn validate_wav(bytes: &[u8]) -> Result<(), String> {
    if bytes.len() < 44
        || u32::from_le_bytes(bytes[4..8].try_into().unwrap()) as usize != bytes.len() - 8
    {
        return Err(INVALID.into());
    }
    let reader = hound::WavReader::new(Cursor::new(bytes)).map_err(|_| INVALID)?;
    let spec = reader.spec();
    let samples = reader.duration();
    if spec.channels != 1
        || spec.bits_per_sample != 16
        || spec.sample_rate != SAMPLE_RATE
        || spec.sample_format != hound::SampleFormat::Int
        || !(1..=MAX_CLIP).contains(&samples)
        || reader.into_inner().position() + u64::from(samples) * 2 > bytes.len() as u64
    {
        return Err(INVALID.into());
    }
    Ok(())
}

fn decode(bytes: &[u8]) -> Result<Value, String> {
    serde_json::from_slice(bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes))
        .map_err(|_| INVALID.into())
}

// The original SayIt uses the same envelope around different settings. This app
// did not name itself in backups before 0.4.0, but released only one such version.
// UNTIL 0.6.0: the exception for that version.
fn reject_original(data: &Value) -> Result<(), String> {
    let ours = data["app"] == APP
        || data["appVersion"]
            .as_str()
            .is_none_or(|version| version == "0.3.0");
    ours.then_some(()).ok_or_else(|| ORIGINAL.into())
}

pub(super) fn read(mut file: File, zip: bool) -> Result<(Value, Recordings), String> {
    let mut bytes = Vec::new();
    if !zip {
        file.read_to_end(&mut bytes).map_err(message)?;
        let data = decode(&bytes)?;
        reject_original(&data)?;
        return Ok((data, Recordings::default()));
    }
    let mut archive = ZipArchive::new(file).map_err(|_| INVALID)?;
    if archive.len() > 200_002 {
        return Err(INVALID.into());
    }
    // Name the real problem before judging the other files: the original app also
    // packed stray files that would make its archives look damaged.
    if let Ok(mut manifest) = archive.by_name("backup.json") {
        let length = manifest.size();
        if length <= MAX_JSON && consume(&mut manifest, length, &mut bytes).is_ok() {
            if let Ok(data) = decode(&bytes) {
                reject_original(&data)?;
            }
        }
    }
    let mut data = None;
    let mut folded = HashSet::new();
    let mut clips = HashMap::new();
    let mut size = 0u64;
    for index in 0..archive.len() {
        let mut member = archive.by_index(index).map_err(|_| INVALID)?;
        let name = std::str::from_utf8(member.name_raw())
            .map_err(|_| INVALID)?
            .to_owned();
        let length = member.size();
        let kind = member.unix_mode().unwrap_or(0) & 0o170000;
        if name == "audio/" && length == 0 && (kind == 0 || kind == 0o040000) {
            consume(&mut member, 0, &mut std::io::sink())?;
            continue;
        }
        let manifest = name == "backup.json";
        if kind != 0 && kind != 0o100000
            || length > (if manifest { MAX_JSON } else { MAX_WAV })
            || !folded.insert(name.to_ascii_lowercase())
        {
            return Err(INVALID.into());
        }
        size += length;
        if size > MAX_ZIP {
            return Err(INVALID.into());
        }
        if manifest {
            bytes.clear();
            consume(&mut member, length, &mut bytes)?;
            data = Some(decode(&bytes)?);
            continue;
        }
        let key = name.strip_prefix("audio/").ok_or(INVALID)?;
        if !safe_name(key) {
            return Err(INVALID.into());
        }
        bytes.clear();
        consume(&mut member, length, &mut bytes)?;
        validate_wav(&bytes)?;
        clips.insert(key.to_owned(), Clip { index, owner: None });
    }
    Ok((
        data.ok_or(INVALID)?,
        Recordings {
            archive: Some(archive),
            clips,
        },
    ))
}
