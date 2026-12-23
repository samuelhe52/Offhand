use super::{reply, send, setup, Protocol};
use crate::{catalog, Cloud, Profile};
use flate2::{read::GzDecoder, write::GzEncoder, Compression};
use serde_json::{json, Value};
use std::io::{Read, Write};
use tokio_tungstenite::tungstenite::{
    http::{HeaderValue, Request},
    Error, Message,
};
use uuid::Uuid;

const DURATION: &str = "volc.seedasr.sauc.duration";
const CONCURRENT: &str = "volc.seedasr.sauc.concurrent";
const NOT_GRANTED: &str = "Doubao recognition resource not enabled or quota exhausted";
const MALFORMED: &str = "Invalid Doubao recognition frame";

fn app_id(profile: &Profile) -> Result<Option<&str>, String> {
    let id = profile.app_id.trim();
    match profile.console.as_str() {
        "new" => Ok(None),
        "legacy" if id.is_empty() => Err("Missing legacy Doubao App ID".into()),
        _ => Ok((!id.is_empty()).then_some(id)),
    }
}

pub(super) fn request(
    profile: &Profile,
    endpoint: &str,
    resource: &'static str,
) -> Result<Request<()>, String> {
    let mut request = setup::upgrade(&format!(
        "wss://openspeech.bytedance.com/api/v3/sauc/{endpoint}"
    ))?;
    let headers = request.headers_mut();
    let key = setup::credential(profile.api_key.trim())?;
    if let Some(id) = app_id(profile)? {
        headers.insert("x-api-app-key", setup::credential(id)?);
        headers.insert("x-api-access-key", key);
    } else {
        headers.insert("x-api-key", key);
    }
    headers.insert("x-api-resource-id", HeaderValue::from_static(resource));
    for name in ["x-api-request-id", "x-api-connect-id"] {
        headers.insert(
            name,
            HeaderValue::from_str(&Uuid::new_v4().to_string()).unwrap(),
        );
    }
    Ok(request)
}

fn configuration(cloud: &Cloud) -> Result<Value, String> {
    let mut request = json!({"model_name": cloud.model.api_model, "enable_itn":true,
        "enable_punc":true, "result_type":"full", "show_utterances":true});
    let words: Vec<_> = catalog::keywords(&cloud.words)
        .take(5000)
        .map(|w| json!({"word":w}))
        .collect();
    if !words.is_empty() {
        // The API expects a serialized JSON string here, not a nested object.
        request["corpus"] = json!({"context":json!({"hotwords":words}).to_string()});
    }
    Ok(
        json!({"user":{"uid":app_id(&cloud.profile)?.unwrap_or("offhand")},
        "audio":{"format":"pcm","rate":16000,"bits":16,"channel":1}, "request":request}),
    )
}

pub(super) async fn open(cloud: &Cloud, live: bool) -> Result<setup::Socket, String> {
    // The two billing plans are separate grants. Negotiate them only before
    // sending audio; never switch endpoint in the middle of a turn.
    let endpoints: &[&str] = if live {
        &["bigmodel_async", "bigmodel"]
    } else {
        &["bigmodel_nostream"]
    };
    let mut denied = NOT_GRANTED.to_owned();
    for resource in [DURATION, CONCURRENT] {
        for endpoint in endpoints {
            let upgrade = request(&cloud.profile, endpoint, resource)?;
            let mut socket = match setup::connect(upgrade).await {
                Ok(socket) => socket,
                Err(Error::Http(response))
                    if matches!(response.status().as_u16(), 400 | 401 | 403 | 404) =>
                {
                    denied = setup::handshake_error(Error::Http(response));
                    continue;
                }
                Err(error) => return Err(setup::handshake_error(error)),
            };
            let body = configuration(cloud)?.to_string();
            send(&mut socket, frame(0x10, body.as_bytes())?).await?;
            match reply::next(&mut socket, Protocol::Doubao).await {
                Ok(ack) if !ack.last => return Ok(socket),
                Ok(_) => return Err("Doubao session closed during setup".into()),
                Err(error) if error == NOT_GRANTED => denied = error,
                Err(error) => return Err(error),
            }
        }
    }
    Err(denied)
}

// V1 header (one 32-bit word), optional JSON serialization, gzip, then a
// network-order payload length. Compress straight into the outbound frame.
fn frame(kind: u8, payload: &[u8]) -> Result<Message, String> {
    let mut bytes = Vec::with_capacity(payload.len() + 64);
    bytes.extend_from_slice(&[
        0x11,
        kind,
        if kind == 0x10 { 0x11 } else { 1 },
        0,
        0,
        0,
        0,
        0,
    ]);
    let mut encoder = GzEncoder::new(bytes, Compression::fast());
    encoder
        .write_all(payload)
        .map_err(|_| "Cannot compress Doubao packet")?;
    let mut bytes = encoder
        .finish()
        .map_err(|_| "Cannot finish Doubao packet")?;
    let size = (bytes.len() - 8) as u32;
    bytes[4..8].copy_from_slice(&size.to_be_bytes());
    Ok(Message::binary(bytes))
}

pub(super) fn audio(bytes: &[u8], last: bool) -> Result<Message, String> {
    frame(if last { 0x22 } else { 0x20 }, bytes)
}

fn status(code: u32) -> String {
    match code {
        45000030 => NOT_GRANTED.into(),
        45000002 => "Doubao received no audio".into(),
        45000081 => "Doubao timed out waiting for audio".into(),
        55000031 => "Doubao recognition service is overloaded".into(),
        _ => format!("Doubao rejected the recognition request (code {code})"),
    }
}

pub(super) fn decode(bytes: &[u8]) -> Result<(Value, bool), String> {
    let Some(&[version, kind, encoding, _]) = bytes.get(..4) else {
        return Err(MALFORMED.into());
    };
    let header_size = (version & 15) as usize * 4;
    if version >> 4 != 1 || header_size < 4 {
        return Err(MALFORMED.into());
    }
    let word = |offset: usize| -> Result<u32, String> {
        let raw = bytes.get(offset..offset + 4).ok_or(MALFORMED)?;
        Ok(u32::from_be_bytes(raw.try_into().unwrap()))
    };
    if kind >> 4 == 0xf {
        return Err(status(word(header_size)?));
    }
    if kind >> 4 != 9 || kind & 0x0c != 0 {
        return Err(MALFORMED.into());
    }
    // Flag 1 adds a signed sequence number. Flag 2 is the final result,
    // independently of whether the sequence field is present.
    let offset = header_size + if kind & 1 == 1 { 4 } else { 0 };
    let size = word(offset)? as usize;
    let payload = bytes
        .get(offset + 4..)
        .filter(|p| p.len() == size)
        .ok_or(MALFORMED)?;
    let mut plain = Vec::new();
    let body = match encoding & 15 {
        0 => payload,
        1 => {
            const LIMIT: u64 = 8 * 1024 * 1024;
            GzDecoder::new(payload)
                .take(LIMIT + 1)
                .read_to_end(&mut plain)
                .map_err(|_| MALFORMED)?;
            if plain.len() as u64 > LIMIT {
                return Err(MALFORMED.into());
            }
            plain.as_slice()
        }
        _ => return Err(MALFORMED.into()),
    };
    let data: Value = if body.is_empty() {
        Value::Null
    } else {
        serde_json::from_slice(body).map_err(|_| MALFORMED)?
    };
    if let Some(code) = data.get("code") {
        let code = code
            .as_u64()
            .and_then(|n| u32::try_from(n).ok())
            .or_else(|| code.as_str()?.parse().ok())
            .ok_or(MALFORMED)?;
        if !matches!(code, 0 | 1000 | 20000000 | 20000003) {
            return Err(status(code));
        }
    }
    Ok((data, kind & 2 != 0))
}
