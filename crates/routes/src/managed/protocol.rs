use super::{json, ManagedResult, Message, ServerRequest, Value};

pub(super) fn admission(request: &ServerRequest) -> Result<bool, String> {
    let id = request.device_id.strip_prefix("sayit-").unwrap_or_default();
    let version = request.app_version.as_str();
    if id.len() != 36
        || id.bytes().any(|c| c.is_ascii_uppercase())
        || uuid::Uuid::parse_str(id).is_err()
    {
        return Err("Invalid SayIt device identifier".into());
    }
    if version.len() > 128
        || version.split('.').count() != 3
        || !version
            .split('.')
            .all(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit()))
    {
        return Err("Invalid SayIt client version".into());
    }
    match request.source.as_str() {
        "live" => Ok(true),
        "history_reprocess" => Ok(false),
        _ => Err("Invalid desktop transcription source".into()),
    }
}

pub(super) fn failure(event: &Value) -> &'static str {
    match event["code"].as_str() {
        Some("quota") => "Speech server quota reached; try again later",
        Some("rejected") => "Speech server rejected this recording",
        _ if event["message"] == "Audio too long" => {
            "Recording exceeds the speech server audio limit"
        }
        _ => "Speech server could not complete transcription",
    }
}

// Only identifiers may cross into probe results and History. In particular,
// neither debug object is safe to return: they can contain prompts and output.
fn identifier(value: &Value) -> &str {
    value
        .as_str()
        .filter(|s| {
            s.len() <= 128
                && !s.starts_with('/')
                && s.bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"._-/+:".contains(&b))
        })
        .unwrap_or_default()
}

pub(super) struct Ready {
    pub asr: bool,
    pub llm: bool,
    context: bool,
    pub deferred_cleanup: bool,
    pub report: Value,
}

impl Ready {
    pub fn parse(event: Value) -> Result<Self, String> {
        let (Some(asr), Some(llm)) = (event["asr"].as_bool(), event["llm"].as_bool()) else {
            return Err("Missing speech server readiness flags".into());
        };
        if event["type"] != "ready"
            || (event.get("client").is_some() && event["client"] != "desktop")
        {
            return Err("Expected a desktop speech server ready message".into());
        }
        let context = event["capabilities"]["text_context"] == true;
        let mut report = json!({"asr":asr, "llm":llm, "capabilities":{"text_context":context}});
        for key in ["revision", "asr_revision", "llm_revision"] {
            if event[key].is_u64() || !identifier(&event[key]).is_empty() {
                report[key] = event[key].clone();
            }
        }
        Ok(Self {
            asr,
            llm,
            context,
            deferred_cleanup: event["capabilities"]["deferred_cleanup"] == true,
            report,
        })
    }
}

pub(super) struct Policy {
    pub enabled: bool,
    context: bool,
    selection: bool,
}

pub(super) fn start(
    request: ServerRequest,
    ready: &Ready,
    veto: bool,
    deferred: bool,
) -> Result<(Message, Policy), String> {
    if !ready.asr {
        return Err("Speech recognition is unavailable on this server".into());
    }
    let selection = request
        .context
        .as_ref()
        .is_some_and(|ctx| !ctx.selection.is_empty());
    // A selected edit cannot safely degrade into ordinary dictation. The old
    // server truncates at 6000 characters; never send it an incomplete edit.
    let can_edit = ready.context
        && request.context.as_ref().is_some_and(|ctx| {
            !ctx.selection.contains('\0') && ctx.selection.chars().nth(6000).is_none()
        });
    let enabled = !veto && ready.llm && (!selection || can_edit);
    let mut msg = json!({
        "cmd":"start", "source":request.source, "disable_ai":!enabled,
        "client_meta":{"device_id":request.device_id, "client_version":request.app_version},
    });
    if !request.language.is_empty() && request.language != "auto" {
        msg["language"] = request.language.into();
    }
    if !request.hotwords.is_empty() {
        msg["hotwords"] = request.hotwords.into();
    }
    let mut context = false;
    if deferred {
        msg["defer_cleanup"] = true.into();
    } else if enabled {
        if !request.prompt.is_empty() {
            msg["system_prompt"] = request.prompt.into();
        }
        let process = if request.process.is_empty() {
            request.app
        } else {
            request.process
        };
        if !process.is_empty() {
            // Match the desktop client: no window title, which can contain document text.
            msg["app_context"] = json!({"process_name":process});
        }
        if let Some(mut ctx) = request.context.filter(|_| ready.context) {
            if let Some((index, _)) = ctx.before.char_indices().rev().nth(499) {
                ctx.before.drain(..index);
            }
            if let Some((index, _)) = ctx.after.char_indices().nth(300) {
                ctx.after.truncate(index);
            }
            if selection || !ctx.before.is_empty() || !ctx.after.is_empty() {
                context = true;
                let mut text = json!({"source":"desktop", "selection_truncated":false});
                text["text_before"] = ctx.before.into();
                text["selected_text"] = ctx.selection.into();
                text["text_after"] = ctx.after.into();
                msg["text_context"] = text;
            }
        }
    }
    Ok((
        Message::Text(msg.to_string()),
        Policy {
            enabled,
            context,
            selection,
        },
    ))
}

fn take_string(field: &mut Value) -> Option<String> {
    match field.take() {
        Value::String(s) => Some(s),
        _ => None,
    }
}

pub(super) fn final_result(
    mut event: Value,
    ready: &Ready,
    policy: Policy,
    veto: bool,
) -> Result<ManagedResult, String> {
    let raw = take_string(&mut event["asr_text"]).ok_or("Speech server omitted the transcript")?;
    let output = take_string(&mut event["llm_text"]).filter(|s| !s.trim().is_empty());
    let llm_ms = event["llm_ms"].as_u64().unwrap_or_default();
    let debug = &event["llm_debug"];
    let mut provider = identifier(&event["ai_provider"]);
    if provider.is_empty() {
        provider = identifier(&debug["provider"]);
    }
    let context_applied = policy.context && event["context_applied"] == true;
    let status = if veto || raw.trim().is_empty() {
        "skipped"
    } else if !policy.enabled {
        "unavailable"
    } else if event["llm_skipped"].as_str().is_some_and(|s| !s.is_empty())
        || event["llm_skipped"] == true
    {
        "skipped"
    } else {
        // Older deployments have only llm_debug and timing. An explicit error
        // beats timing, and a provider is evidence even when timing rounds to 0.
        match event["ai_status"].as_str() {
            Some(status @ ("applied" | "failed" | "skipped" | "unavailable")) => status,
            _ if debug["error"].as_str().is_some_and(|e| !e.is_empty()) => "failed",
            _ if !provider.is_empty() || llm_ms > 0 => "applied",
            _ => "unavailable",
        }
    };
    let status =
        if status == "applied" && (output.is_none() || (policy.selection && !context_applied)) {
            "failed"
        } else {
            status
        };
    let attempted = matches!(status, "applied" | "failed");
    Ok(ManagedResult {
        cleaned: output
            .filter(|_| status == "applied")
            .unwrap_or_else(|| raw.clone()),
        raw,
        model: identifier(&event["asr_model"]).into(),
        engine: identifier(&event["asr_engine"]).into(),
        asr_ms: event["asr_ms"].as_u64().unwrap_or_default(),
        llm_ms: if attempted { llm_ms } else { 0 },
        ai_available: ready.llm,
        ai_status: status.into(),
        ai_provider: if attempted {
            provider.into()
        } else {
            String::new()
        },
        context_applied: status == "applied" && context_applied,
    })
}
