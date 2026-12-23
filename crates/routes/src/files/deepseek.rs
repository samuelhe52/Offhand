use super::{http, samples, wav_part, Error, FileResult, Target, RATE};
use bytes::Bytes;
use futures_util::{stream::FuturesOrdered, TryStreamExt};
use reqwest::multipart::Form;
use std::time::Duration;

const URL: &str = "https://api.deepseek.com/v1/tools/asr";
const SINGLE: usize = 118 * RATE; // Leave headroom below the service's 120-second limit.
const LOW: usize = 60 * RATE;
const HIGH: usize = 110 * RATE;
const WINDOW: usize = RATE / 10;

// Use energy only to place a contiguous cut. This does not classify speech for
// cleanup, discard silence or change the length of the recording.
fn cut(pcm: &[i16]) -> usize {
    let mut quietest = (u64::MAX, LOW);
    let mut start = LOW;
    let mut pause = (0, LOW);
    for (i, window) in pcm[LOW..HIGH].as_chunks::<WINDOW>().0.iter().enumerate() {
        let offset = LOW + i * WINDOW;
        let energy = window
            .iter()
            .map(|&s| (i64::from(s).pow(2)) as u64)
            .sum::<u64>();
        if energy <= quietest.0 {
            quietest = (energy, offset + WINDOW / 2);
        }
        let end = offset + WINDOW;
        if energy > 256 * 256 * WINDOW as u64 {
            start = end;
        } else if end - start >= pause.0 {
            pause = (end - start, (start + end) / 2);
        }
    }
    if pause.0 >= 2 * WINDOW {
        pause.1
    } else {
        quietest.1
    }
}

fn chunks(mut pcm: &[i16]) -> impl Iterator<Item = &[i16]> {
    std::iter::from_fn(move || {
        if pcm.is_empty() {
            return None;
        }
        let boundary = if pcm.len() <= SINGLE {
            pcm.len()
        } else {
            cut(pcm)
        };
        let (next, rest) = pcm.split_at(boundary);
        pcm = rest;
        Some(next)
    })
}

async fn part(target: &Target<'_>, pcm: &[i16]) -> FileResult<String> {
    let wav = Bytes::from(samples(pcm, true));
    let timeout = Duration::from_millis(10_000 + (pcm.len() * 100 / RATE) as u64);
    let request = || -> FileResult<_> {
        let form = Form::new().part("file", wav_part(&wav)?);
        Ok(target.post(URL)?.timeout(timeout).multipart(form))
    };
    match http::text(request()?, false).await {
        // DeepSeek occasionally drops the connection before completing a response.
        // Retry that part only, never a server rejection or an invalid payload.
        Err(Error::Transport(_)) => http::text(request()?, false).await,
        result => result,
    }
}

fn unspaced(c: char) -> bool {
    matches!(c, '\u{3000}'..='\u{30ff}' | '\u{3400}'..='\u{9fff}' | '\u{f900}'..='\u{faff}' | '\u{ff00}'..='\u{ffef}' | '\u{20000}'..='\u{323af}')
}

fn append(text: &mut String, next: &str) {
    if let (Some(a), Some(b)) = (text.chars().next_back(), next.chars().next()) {
        if !unspaced(a) && !unspaced(b) {
            text.push(' ');
        }
    }
    text.push_str(next);
}

pub(super) async fn transcribe(target: &Target<'_>, pcm: &[i16]) -> FileResult<String> {
    if pcm.len() <= SINGLE {
        return part(target, pcm).await;
    }
    // Ordered, bounded futures: cancellation drops even the in-flight requests.
    let mut replies = FuturesOrdered::new();
    let mut chunks = chunks(pcm);
    let mut text = String::new();
    loop {
        for audio in chunks.by_ref().take(4 - replies.len()) {
            replies.push_back(part(target, audio));
        }
        let Some(piece) = replies.try_next().await? else {
            break;
        };
        append(&mut text, &piece);
    }
    Ok(text)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn long_clip_splits_in_longest_pause_without_losing_samples() {
        let mut pcm = vec![1000; SINGLE + 1];
        pcm[65 * RATE..66 * RATE].fill(0);
        pcm[80 * RATE..84 * RATE].fill(0);
        let mut parts = chunks(&pcm);
        assert_eq!(parts.next().unwrap(), &pcm[..82 * RATE]);
        assert_eq!(parts.next().unwrap(), &pcm[82 * RATE..]);
        assert!(parts.next().is_none());
    }

    #[test]
    fn boundaries_preserve_word_spacing() {
        let mut text = String::new();
        for part in ["first", "", "word", "你好", "世界。", "Next"] {
            append(&mut text, part);
        }
        assert_eq!(text, "first word你好世界。Next");
    }
}
