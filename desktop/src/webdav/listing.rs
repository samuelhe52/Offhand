use super::address::member;
use quick_xml::{events::Event, name::ResolveResult, NsReader};
use reqwest::Url;
use serde::Serialize;

const INVALID: &str = "invalidListing";

#[derive(Serialize)]
pub struct Entry {
    pub(super) name: String,
    pub(super) size: Option<u64>,
    #[serde(skip)]
    pub(super) regular: bool,
    #[serde(skip)]
    pub(super) etag: Option<String>,
}

#[derive(Default)]
struct Properties {
    size: Option<u64>,
    regular: Option<bool>,
    etag: Option<String>,
    ok: Option<bool>,
}

impl Properties {
    fn merge(&mut self, other: Self) {
        if other.ok == Some(false) {
            return;
        }
        self.ok = Some(true);
        self.size = other.size.or(self.size);
        if let Some(file) = other.regular {
            self.regular = Some(file && self.regular != Some(false));
        }
        if other.etag.is_some() {
            self.etag = other.etag
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Field {
    Document,
    Multi,
    Response,
    Href,
    Status,
    Propstat,
    Prop,
    Size,
    Resource,
    Etag,
    Other,
}

fn field(parent: Field, name: &[u8]) -> Field {
    use Field::*;
    match (parent, name) {
        (Document, b"multistatus") => Multi,
        (Multi, b"response") => Response,
        (Response, b"href") => Href,
        (Response, b"propstat") => Propstat,
        (Response | Propstat, b"status") => Status,
        (Propstat, b"prop") => Prop,
        (Prop, b"getcontentlength") => Size,
        (Prop, b"resourcetype") => Resource,
        (Prop, b"getetag") => Etag,
        _ => Other,
    }
}

// Only flat response/href and successful property groups describe the resource.
// In particular an href in a lock, redirect or other extension is not a child.
pub(super) fn parse(xml: &[u8], base: &Url) -> Result<Vec<Entry>, String> {
    use Field::*;
    let mut reader = NsReader::from_reader(xml);
    reader.config_mut().expand_empty_elements = true;
    let mut stack = vec![Document];
    let mut text = String::new();
    let mut entries = Vec::new();
    let mut root = false;
    let mut href = None;
    let mut ignore = false;
    let mut item = Properties::default();
    let mut group = Properties::default();
    loop {
        let (ns, event) = reader.read_resolved_event().map_err(|_| INVALID)?;
        let parent = *stack.last().ok_or(INVALID)?;
        match event {
            Event::Start(node) => {
                let next = match ns {
                    ResolveResult::Unbound => field(parent, node.local_name().as_ref()),
                    ResolveResult::Bound(uri) if uri.as_ref() == b"DAV:" => {
                        field(parent, node.local_name().as_ref())
                    }
                    _ => Other,
                };
                if stack.len() > 32
                    || (parent == Document && (root || next != Multi))
                    || matches!(parent, Href | Size | Etag | Status)
                {
                    return Err(INVALID.into());
                }
                if parent == Resource {
                    group.regular = Some(false)
                }
                match next {
                    Multi => root = true,
                    Response => {
                        href = None;
                        ignore = false;
                        item = Properties::default();
                    }
                    Resource if group.regular.is_none() => group.regular = Some(true),
                    _ => (),
                }
                stack.push(next);
                text.clear();
            }
            Event::Text(s) => text.push_str(&s.decode().map_err(|_| INVALID)?),
            Event::CData(s) => text.push_str(&s.decode().map_err(|_| INVALID)?),
            Event::GeneralRef(s) => text.push(match &s[..] {
                b"amp" => '&',
                b"quot" => '"',
                b"lt" => '<',
                b"gt" => '>',
                b"apos" => '\'',
                _ => s.resolve_char_ref().map_err(|_| INVALID)?.ok_or(INVALID)?,
            }),
            Event::End(_) => {
                stack.pop();
                let content = text.trim();
                match parent {
                    Href => {
                        if href.is_some() {
                            return Err(INVALID.into());
                        }
                        href = Some(member(base, content));
                    }
                    Resource if !content.is_empty() => group.regular = Some(false),
                    Size => group.size = content.parse().ok(),
                    Status => {
                        let ok = content.split_whitespace().nth(1) == Some("200");
                        if stack.last() == Some(&Response) {
                            ignore |= !ok
                        } else {
                            group.ok = Some(ok)
                        }
                    }
                    Etag if content.len() >= 2
                        && content.len() < 1024
                        && content.starts_with('"')
                        && content.ends_with('"')
                        && !content[1..content.len() - 1].contains('"') =>
                    {
                        group.etag = Some(content.to_owned());
                    }
                    Propstat => item.merge(std::mem::take(&mut group)),
                    Response if !ignore && item.ok == Some(true) && item.regular != Some(false) => {
                        if let Some(name) = href.take().flatten() {
                            entries.push(Entry {
                                name,
                                size: item.size,
                                regular: item.regular == Some(true),
                                etag: item.etag.take(),
                            });
                        }
                    }
                    _ => (),
                }
                text.clear();
            }
            Event::Eof if root && stack == [Document] => break,
            Event::Decl(_) | Event::Comment(_) | Event::PI(_) => (),
            _ => return Err(INVALID.into()),
        }
    }
    entries.sort_unstable_by(|a, b| b.name.cmp(&a.name));
    if entries.windows(2).any(|pair| pair[0].name == pair[1].name) {
        return Err(INVALID.into());
    }
    Ok(entries)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ignores_unsuccessful_properties_and_embedded_hrefs() {
        let base = Url::parse("https://a.example/a&b/").unwrap();
        let xml = br#"<d:multistatus xmlns:d="DAV:"><d:response>
            <d:href>/a&amp;b/sayit-local-20260826T100000000Z-aaaaaaaaaaaa4aaa8aaaaaaaaaaaaaaa.zip</d:href>
            <d:propstat><d:prop><d:getcontentlength>42</d:getcontentlength><d:resourcetype/>
            <d:owner><d:href>/a&amp;b/sayit-local-20260826T100000000Z-bbbbbbbbbbbb4bbb8bbbbbbbbbbbbbbb.zip</d:href></d:owner></d:prop>
            <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
            <d:propstat><d:prop><d:getcontentlength>1</d:getcontentlength></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>
            </d:response></d:multistatus>"#;
        let entries = parse(xml, &base).unwrap();
        assert_eq!(entries.len(), 1);
        assert_eq!(
            entries[0].name,
            "sayit-local-20260826T100000000Z-aaaaaaaaaaaa4aaa8aaaaaaaaaaaaaaa.zip"
        );
        assert_eq!(entries[0].size, Some(42));
        assert!(entries[0].regular);
        for invalid in [
            "<html/>",
            "<multistatus><response>",
            "<!DOCTYPE xml><multistatus/>",
        ] {
            assert!(parse(invalid.as_bytes(), &base).is_err());
        }
    }
}
