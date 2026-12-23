use super::{address, listing, progress, Login};
use futures_util::TryStreamExt;
use listing::Entry;
use reqwest::{header, Client, Method, RequestBuilder, Response, Url};
use sha2::{Digest, Sha256};
use std::{path::Path, time::Duration};
use tauri::AppHandle;
use tokio::{fs::File, io::AsyncWriteExt};
use tokio_util::io::ReaderStream;

pub(super) const MAX_ARCHIVE: u64 = 16 * 1024 * 1024 * 1024;
const MAX_LISTING: usize = 4 * 1024 * 1024;
const METADATA: Duration = Duration::from_secs(30);
const TRANSFER: Duration = Duration::from_secs(2 * 60 * 60);
const QUERY: &str = r#"<?xml version="1.0" encoding="utf-8"?><propfind xmlns="DAV:"><prop><getcontentlength/><resourcetype/><getetag/></prop></propfind>"#;

pub(super) struct Remote<'a> {
    client: Client,
    login: &'a Login,
    source: Url,
}

// Keep the authenticated, redirect-disabled GET native and bound to the exact
// URL that furnished the preview, including for an unsaved read-only account.
pub(crate) struct Archive {
    request: RequestBuilder,
    bytes: u64,
    etag: Option<header::HeaderValue>,
}

impl Archive {
    pub(crate) async fn unchanged(&self, digest: &[u8; 32]) -> Result<bool, String> {
        let mut request = self.request.try_clone().ok_or("invalidUrl")?;
        if let Some(tag) = &self.etag {
            request = request.header(header::IF_MATCH, tag);
        }
        let mut response = send(request, &[200]).await?;
        if response.content_length().is_some_and(|n| n != self.bytes) {
            return Ok(false);
        }
        // A strong HTTP validator is sufficient. If the server doesn't provide
        // one, compare all bytes, not just the file name, timestamp or size.
        if let Some(expected) = &self.etag {
            if let Some(actual) = response.headers().get(header::ETAG) {
                return Ok(actual == expected);
            }
        }
        let mut hash = Sha256::new();
        let mut received = 0;
        while let Some(chunk) = response.chunk().await.map_err(|_| "unreachable")? {
            received += chunk.len() as u64;
            if received > self.bytes {
                return Ok(false);
            }
            hash.update(&chunk);
        }
        Ok(received == self.bytes && hash.finalize()[..] == digest[..])
    }

    #[cfg(test)]
    pub(crate) fn fixture(status: u16, content: Vec<u8>) -> Self {
        use tokio::io::{AsyncBufReadExt, BufReader};
        let listener =
            tauri::async_runtime::block_on(tokio::net::TcpListener::bind("127.0.0.1:0")).unwrap();
        let url = format!(
            "http://{}/original/offhand-backup-test.zip",
            listener.local_addr().unwrap()
        );
        let request = Client::builder()
            .no_proxy()
            .build()
            .unwrap()
            .get(url)
            .timeout(Duration::from_secs(3));
        let bytes = content.len() as u64;
        tauri::async_runtime::spawn(async move {
            let (socket, _) = listener.accept().await.unwrap();
            let mut io = BufReader::new(socket);
            let mut line = String::new();
            io.read_line(&mut line).await.unwrap();
            assert_eq!(line, "GET /original/offhand-backup-test.zip HTTP/1.1\r\n");
            loop {
                line.clear();
                assert_ne!(io.read_line(&mut line).await.unwrap(), 0);
                if line == "\r\n" {
                    break;
                }
            }
            let response = format!(
                "HTTP/1.1 {status} Test\r\nContent-Length: {bytes}\r\nConnection: close\r\n\r\n"
            );
            io.write_all(response.as_bytes()).await.unwrap();
            let _ = io.write_all(&content).await;
        });
        Self {
            request,
            bytes,
            etag: None,
        }
    }
}

// Neither request URLs nor remote response text belong in logs or saved errors.
async fn send(request: RequestBuilder, expected: &[u16]) -> Result<Response, String> {
    let response = request.send().await.map_err(|_| "unreachable")?;
    match response.status().as_u16() {
        code if expected.contains(&code) => Ok(response),
        401 | 403 => Err("unauthorized".into()),
        300..=399 => Err("redirect".into()),
        code => Err(format!("HTTP {code}")),
    }
}

impl<'a> Remote<'a> {
    pub(super) fn connect(login: &'a Login) -> Result<Self, String> {
        let source = login.validate()?;
        let client = Client::builder()
            .user_agent(concat!("Offhand/", env!("CARGO_PKG_VERSION")))
            .redirect(reqwest::redirect::Policy::none())
            .https_only(true)
            .connect_timeout(Duration::from_secs(15))
            .read_timeout(Duration::from_secs(90))
            .build()
            .map_err(|_| "unreachable")?;
        Ok(Self {
            client,
            login,
            source,
        })
    }

    fn request(&self, verb: &str, url: Url) -> RequestBuilder {
        self.client
            .request(
                Method::from_bytes(verb.as_bytes()).expect("DAV method"),
                url,
            )
            .basic_auth(self.login.username.trim(), Some(&self.login.password))
            .timeout(METADATA)
    }

    async fn propfind(&self, folder: Url) -> Result<Response, String> {
        let request = self
            .request("PROPFIND", folder)
            .header("Depth", "1")
            .header(header::CONTENT_TYPE, "application/xml; charset=utf-8")
            .body(QUERY);
        send(request, &[207, 200, 404]).await
    }

    pub(super) async fn list(&self) -> Result<Vec<Entry>, String> {
        let base = address::destination(&self.source);
        let mut response = self.propfind(base.clone()).await?;
        if response.status() == 404 {
            // Nothing backed up yet, unless the folder the user named is wrong.
            return if self.propfind(self.source.clone()).await?.status() == 404 {
                Err("missingSource".into())
            } else {
                Ok(Vec::new())
            };
        }
        let mut body = Vec::new();
        while let Some(chunk) = response.chunk().await.map_err(|_| "unreachable")? {
            if body.len() + chunk.len() > MAX_LISTING {
                return Err("largeListing".into());
            }
            body.extend_from_slice(&chunk);
        }
        tauri::async_runtime::spawn_blocking(move || listing::parse(&body, &base))
            .await
            .map_err(|_| "invalidListing")?
    }

    pub(super) async fn download(
        &self,
        name: &str,
        expected: Option<u64>,
        mut file: File,
    ) -> Result<Archive, String> {
        if !address::archive(name) {
            return Err("badName".into());
        }
        let url = address::child(&address::destination(&self.source), name);
        let request = self
            .request("GET", url)
            .header(header::CACHE_CONTROL, "no-cache")
            .header(header::ACCEPT_ENCODING, "identity")
            .timeout(TRANSFER);
        let mut response = send(request.try_clone().ok_or("invalidUrl")?, &[200]).await?;
        let etag = response
            .headers()
            .get(header::ETAG)
            .filter(|value| {
                let raw = value.as_bytes();
                raw.len() >= 2
                    && raw[0] == b'"'
                    && raw[raw.len() - 1] == b'"'
                    && !raw[1..raw.len() - 1].contains(&b'"')
            })
            .cloned();
        if expected
            .into_iter()
            .chain(response.content_length())
            .any(|n| n > MAX_ARCHIVE)
        {
            return Err("largeArchive".into());
        }
        let mut received = 0;
        while let Some(chunk) = response.chunk().await.map_err(|_| "unreachable")? {
            received += chunk.len() as u64;
            if received > MAX_ARCHIVE {
                return Err("largeArchive".into());
            }
            if expected.is_some_and(|n| received > n) {
                return Err("downloadSize".into());
            }
            file.write_all(&chunk).await.map_err(|_| "disk")?;
        }
        if received == 0 {
            return Err("emptyDownload".into());
        }
        if expected.is_some_and(|n| n != received) {
            return Err("downloadSize".into());
        }
        file.flush().await.map_err(|_| "disk")?;
        Ok(Archive {
            request,
            bytes: received,
            etag,
        })
    }

    // No argument can select the source folder for a mutating method.
    pub(super) async fn publish(
        &self,
        app: &AppHandle,
        path: &Path,
        bytes: u64,
        name: &str,
        keep: usize,
    ) -> Result<bool, String> {
        let dir = address::destination(&self.source);
        let collection = send(self.request("MKCOL", dir.clone()), &[201, 405, 409]).await?;
        if collection.status() == 409 {
            return Err("mkcolConflict".into());
        }
        let final_url = address::child(&dir, name);
        let part = address::child(&dir, &format!("{name}.part"));
        let input = File::open(path).await.map_err(|_| "disk")?;
        let mut sent = 0;
        let mut percent = 50;
        let handle = app.clone();
        progress(app, "uploading", percent);
        let stream = ReaderStream::with_capacity(input, 128 * 1024).inspect_ok(move |chunk| {
            sent += chunk.len() as u64;
            let next = 50 + (sent * 47 / bytes) as u8;
            if next > percent {
                percent = next;
                progress(&handle, "uploading", next);
            }
        });
        let upload = self
            .request("PUT", part.clone())
            .timeout(TRANSFER)
            .header(header::IF_NONE_MATCH, "*")
            .header(header::CONTENT_LENGTH, bytes)
            .header(header::CONTENT_TYPE, "application/zip")
            .body(reqwest::Body::wrap_stream(stream));
        let uploaded = send(upload, &[200, 201, 204]).await?;
        let mut rename = self
            .request("MOVE", part.clone())
            .header("Destination", final_url.as_str())
            .header("Overwrite", "F");
        let etag = uploaded
            .headers()
            .get(header::ETAG)
            .filter(|s| s.as_bytes().starts_with(b"\""));
        if let Some(tag) = etag {
            rename = rename.header(header::IF_MATCH, tag)
        }
        if let Err(error) = send(rename, &[200, 201, 204]).await {
            // Only remove the exact temporary object we successfully created.
            if let Some(tag) = etag {
                let _ = send(
                    self.request("DELETE", part).header(header::IF_MATCH, tag),
                    &[200, 204],
                )
                .await;
            }
            return Err(error);
        }
        progress(app, "verifying", 99);
        self.verify_and_prune(name, bytes, keep).await
    }

    // Some DAV servers omit getcontentlength. HEAD describes the selected
    // representation in its headers, not in its (always empty) response body.
    async fn published_size(&self, url: Url, expected: u64) -> Result<u64, String> {
        let head = self
            .request("HEAD", url.clone())
            .header(header::ACCEPT_ENCODING, "identity");
        let response = send(head, &[200, 405, 501]).await?;
        if response.status() == 200 {
            if let Some(size) = response.headers().get(header::CONTENT_LENGTH) {
                return size
                    .to_str()
                    .ok()
                    .and_then(|s| s.parse().ok())
                    .ok_or_else(|| "verifySize".into());
            }
        }

        // HEAD unsupported or length unknown: avoid buffering another archive.
        // Count a chunked body only up to the expected length, plus one chunk.
        let get = self
            .request("GET", url)
            .header(header::ACCEPT_ENCODING, "identity")
            .timeout(TRANSFER);
        let mut response = send(get, &[200]).await?;
        if let Some(size) = response.content_length() {
            return Ok(size);
        }
        let mut received = 0;
        while let Some(chunk) = response.chunk().await.map_err(|_| "unreachable")? {
            received += chunk.len() as u64;
            if received > expected {
                break;
            }
        }
        Ok(received)
    }

    async fn verify_and_prune(&self, name: &str, bytes: u64, keep: usize) -> Result<bool, String> {
        let dir = address::destination(&self.source);
        let files = self.list().await?;
        let uploaded = files
            .iter()
            .find(|entry| entry.name == name)
            .ok_or("verifyMissing")?;
        let size = match uploaded.size {
            Some(size) => size,
            None => {
                self.published_size(address::child(&dir, name), bytes)
                    .await?
            }
        };
        if size != bytes {
            return Err("verifySize".into());
        }
        // Unknown resource types may be directories. They count toward the
        // limit, but cannot be deleted or displace a verified backup.
        let mut remaining = files.len();
        for old in surplus(&files, name, keep) {
            let mut request = self.request("DELETE", address::child(&dir, &old.name));
            if let Some(tag) = &old.etag {
                request = request.header(header::IF_MATCH, tag)
            }
            if send(request, &[200, 204, 404]).await.is_err() {
                return Ok(false);
            }
            remaining -= 1;
        }
        // A cleanup warning must not schedule another expensive upload.
        Ok(remaining <= keep)
    }
}

fn surplus<'a>(
    files: &'a [Entry],
    current: &'a str,
    keep: usize,
) -> impl Iterator<Item = &'a Entry> {
    // Reserve a slot for this upload even if another device's clock runs ahead.
    files
        .iter()
        .filter(move |e| e.name != current && e.regular && address::archive(&e.name))
        .skip(keep.saturating_sub(1))
}

#[cfg(test)]
mod tests {
    use super::*;

    use tokio::io::{AsyncBufReadExt, AsyncReadExt, BufReader};
    use tokio::net::{TcpListener, TcpStream};

    async fn loopback() -> (TcpListener, Login) {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let login = Login {
            url: format!("http://{}/original/", listener.local_addr().unwrap()),
            username: "fixture".into(),
            password: "fixture".into(),
        };
        (listener, login)
    }

    fn client(login: &Login) -> Remote<'_> {
        Remote {
            client: Client::builder().no_proxy().build().unwrap(),
            login,
            source: Url::parse(&login.url).unwrap(),
        }
    }

    async fn accept(listener: &TcpListener) -> (TcpStream, String) {
        let (socket, _) = listener.accept().await.unwrap();
        let mut io = BufReader::new(socket);
        let mut line = String::new();
        io.read_line(&mut line).await.unwrap();
        let mut header = String::new();
        loop {
            header.clear();
            assert_ne!(io.read_line(&mut header).await.unwrap(), 0);
            if header == "\r\n" {
                break;
            }
        }
        if line.starts_with("PROPFIND ") {
            io.read_exact(&mut [0; QUERY.len()]).await.unwrap();
        }
        (io.into_inner(), line)
    }

    #[tokio::test]
    async fn an_empty_destination_is_not_an_error_but_a_wrong_address_is() {
        for (parent, expected) in [
            ("207 Multi-Status", Ok(0)),
            ("404 Not Found", Err("missingSource".to_owned())),
        ] {
            let (listener, login) = loopback().await;
            let remote = client(&login);
            let serve = async {
                for (path, status) in [
                    ("/original/Offhand/", "404 Not Found"),
                    ("/original/", parent),
                ] {
                    let (mut io, line) = accept(&listener).await;
                    assert_eq!(line, format!("PROPFIND {path} HTTP/1.1\r\n"));
                    let reply = format!(
                        "HTTP/1.1 {status}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    );
                    io.write_all(reply.as_bytes()).await.unwrap();
                }
            };
            let (listed, ()) = tokio::time::timeout(Duration::from_secs(3), async {
                tokio::join!(remote.list(), serve)
            })
            .await
            .expect("listing stalled");
            assert_eq!(listed.map(|files| files.len()), expected);
        }
    }

    #[tokio::test]
    async fn missing_listing_size_requires_verification_before_retention() {
        let (listener, login) = loopback().await;
        let remote = client(&login);
        let current = "offhand-20260201T030405000Z-aaaaaaaaaaaa4aaa8aaaaaaaaaaaaaaa.zip";
        let old = "offhand-20250101T030405000Z-aaaaaaaaaaaa4aaa8aaaaaaaaaaaaaaa.zip";
        let folder = "/original/Offhand/";
        let mut xml = String::from("<multistatus xmlns=\"DAV:\">");
        for name in [current, old] {
            xml.push_str(&format!(
                "<response><href>{folder}{name}</href><propstat><prop><resourcetype/></prop>\
                 <status>HTTP/1.1 200 OK</status></propstat></response>"
            ));
        }
        xml.push_str("</multistatus>");

        for (head, get, valid) in [
            ("200 OK\r\nContent-Length: 4", None, true),
            ("200 OK\r\nContent-Length: 3", None, false),
            ("405 Method Not Allowed", Some("abcd"), true),
            ("200 OK", Some("abc"), false),
        ] {
            let mut deleted = false;
            let server = async {
                loop {
                    let (mut io, line) = accept(&listener).await;
                    let mut parts = line.split_whitespace();
                    let method = parts.next().unwrap();
                    let path = parts.next().unwrap();
                    let (status, body) = match method {
                        "PROPFIND" => {
                            assert_eq!(path, folder);
                            ("207 Multi-Status", xml.as_str())
                        }
                        "HEAD" => {
                            assert_eq!(path, format!("{folder}{current}"));
                            (head, "")
                        }
                        "GET" => {
                            assert_eq!(path, format!("{folder}{current}"));
                            ("200 OK", get.expect("must not override a reported size"))
                        }
                        "DELETE" => {
                            assert_eq!(path, format!("{folder}{old}"));
                            assert!(valid && !deleted);
                            deleted = true;
                            ("204 No Content", "")
                        }
                        _ => panic!("unexpected {method}"),
                    };
                    let response = format!("HTTP/1.1 {status}\r\nConnection: close\r\n\r\n{body}");
                    io.write_all(response.as_bytes()).await.unwrap();
                }
            };
            let result = tokio::select! {
                value = remote.verify_and_prune(current, 4, 1) => value,
                _ = server => unreachable!(),
                _ = tokio::time::sleep(Duration::from_secs(3)) => panic!("verification stalled"),
            };
            assert_eq!(
                result,
                if valid {
                    Ok(true)
                } else {
                    Err("verifySize".into())
                }
            );
            assert_eq!(deleted, valid);
        }
    }

    #[tokio::test]
    async fn unknown_types_warn_only_when_retention_cannot_be_met() {
        let (listener, login) = loopback().await;
        let remote = client(&login);
        let current = "offhand-20260201T030405000Z-aaaaaaaaaaaa4aaa8aaaaaaaaaaaaaaa.zip";
        let old = "offhand-20250101T030405000Z-aaaaaaaaaaaa4aaa8aaaaaaaaaaaaaaa.zip";
        let unavailable = "<propstat><prop><resourcetype/></prop>\
            <status>HTTP/1.1 404 Not Found</status></propstat>";
        for missing in ["", unavailable] {
            let mut xml = String::from("<multistatus xmlns=\"DAV:\">");
            for name in [current, old] {
                xml.push_str(&format!(
                    "<response><href>/original/Offhand/{name}</href>\
                     <propstat><prop><getcontentlength>4</getcontentlength></prop>\
                     <status>HTTP/1.1 200 OK</status></propstat>{missing}</response>"
                ));
            }
            xml.push_str("</multistatus>");

            for keep in [2, 1] {
                let serve = async {
                    loop {
                        let (mut io, line) = accept(&listener).await;
                        assert_eq!(line, "PROPFIND /original/Offhand/ HTTP/1.1\r\n");
                        let response =
                            format!("HTTP/1.1 207 Multi-Status\r\nConnection: close\r\n\r\n{xml}");
                        io.write_all(response.as_bytes()).await.unwrap();
                    }
                };
                let result = tokio::select! {
                    result = remote.verify_and_prune(current, 4, keep) => result,
                    _ = serve => unreachable!(),
                    _ = tokio::time::sleep(Duration::from_secs(3)) => panic!("retention stalled"),
                };
                assert_eq!(result, Ok(keep == 2));
            }
        }
    }

    #[test]
    fn keep_one_only_targets_a_verified_direct_fork_file() {
        let base = address::directory("https://example.org/Offhand/Offhand").unwrap();
        let old = "offhand-20251201T030405000Z-aaaaaaaaaaaa4aaa8aaaaaaaaaaaaaaa.zip";
        let current = address::new_name();
        let mut xml = String::from("<multistatus xmlns=\"DAV:\">");
        for (dir, name, kind) in [
            (base.path(), old, ""),
            (base.path(), &current, ""),
            (
                base.path(),
                "offhand-backup-2025-12-01_03-04-05-000.zip",
                "",
            ),
            (base.path(), "offhand-photos.zip", ""),
            (base.path(), &address::new_name(), "<collection/>"),
            ("/Offhand/", &address::new_name(), ""),
            ("/Offhand/Offhand2/", &address::new_name(), ""),
        ] {
            xml.push_str(&format!("<response><href>{dir}{name}</href><propstat><prop><getcontentlength>100</getcontentlength><resourcetype>{kind}</resourcetype></prop><status>HTTP/1.1 200 OK</status></propstat></response>"));
        }
        xml.push_str("</multistatus>");
        let files = listing::parse(xml.as_bytes(), &base).unwrap();
        assert!(files.iter().any(|f| f.name == current));
        assert_eq!(
            surplus(&files, &current, 1)
                .map(|f| f.name.as_str())
                .collect::<Vec<_>>(),
            [old]
        );
        assert!(surplus(&files, &current, 2).next().is_none());
    }
}
