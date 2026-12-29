use super::*;

type RecordRequest = dyn Fn(&str, &str) + Send + Sync;

pub struct RequestLog {
    pub used: usize,
    pub step: usize,
    pub attempt: u8,
    pub safe_mode: bool,
    pub hooks: String,
    pub record: Box<RecordRequest>,
}

tokio::task_local! {
    pub static REQUEST_DIAGNOSTIC: RequestLog;
}

pub(crate) fn sensitive_header(name: &str) -> bool {
    let name = name.to_ascii_lowercase();
    matches!(
        name.as_str(),
        "cookie"
            | "set-cookie"
            | "proxy-authorization"
            | "authentication-info"
            | "ocp-apim-subscription-key"
    ) || name.starts_with("x-auth")
        || api::is_credential_query_key(&name)
        || name.ends_with("-token")
        || name.ends_with("-api-key")
        || name.ends_with("-secret")
}

// Retain the same credential filter after the stream outlives its provider.
#[derive(Clone, Default)]
pub(crate) struct LogContext {
    pub endpoint: String,
    credentials: Vec<String>,
}

impl LogContext {
    pub(super) fn new(p: &LlmProfile, http: &OpenAi) -> Self {
        let mut credentials = vec![];
        if !http.secret.is_empty() {
            credentials.push(http.secret.clone());
        }
        for (key, value) in &p.extra_headers {
            if sensitive_header(key) && !value.is_empty() {
                credentials.push(value.clone());
                if let Some((_, token)) = value.split_once(' ')
                    && !token.trim().is_empty()
                {
                    credentials.push(token.trim().into());
                }
            }
        }
        Self {
            endpoint: http.endpoint.to_string(),
            credentials,
        }
    }

    fn redact(&self, mut text: String) -> String {
        for secret in &self.credentials {
            text = redact_secret(text, secret);
        }
        text
    }

    pub(crate) fn error(&self, text: String) {
        let _ = PROVIDER_DIAGNOSTIC.try_with(|log| log(&self.redact(text)));
    }
}

impl ChatProvider {
    pub(super) fn log_request(
        &self,
        log: &RequestLog,
        messages: &[Message],
        body: &Value,
        raw: &str,
        changed_from: Option<usize>,
        patches: &[serde_json::Map<String, Value>],
    ) {
        let parsed = changed_from.and_then(|_| serde_json::from_str::<Value>(raw).ok());
        let used = parsed
            .as_ref()
            .map_or(log.used, |v| Self::wire_input_chars(messages, v));
        let body = parsed.as_ref().unwrap_or(body);
        let p = &self.profile;
        let streaming = p.stream_mode == StreamMode::Streaming;
        let stream = if streaming {
            "streaming"
        } else {
            "pseudo_stream"
        };
        let protocol = match p.provider_kind {
            OpenAiCompat if self.uses_responses() => "OpenAiCompat/responses",
            OpenAiCompat => "OpenAiCompat/chat",
            Gemini if streaming => "Gemini/streamGenerateContent",
            Gemini => "Gemini/generateContent",
            Anthropic => "Anthropic",
            Ollama => "Ollama",
        };
        let wire = match changed_from {
            Some(n) => format!("modified {n}B->{}B", raw.len()),
            None => "unchanged".into(),
        };
        let hooks = if log.safe_mode {
            "skipped(safeMode)".to_owned()
        } else {
            format!("{}, wire={wire}", log.hooks)
        };
        let model = body["model"].as_str().unwrap_or(&p.model);

        let limit = p.context_window - p.output_limit();
        let (count, structure) = message_summary(body);
        let summary = format!(
            "请求 {model} · {protocol} · {count} 条消息 · {} B · 约 {used}/{limit} 字符",
            raw.len()
        );
        let mut details = format!(
            "endpoint: {}\nmode: protocol={protocol}, stream={stream}, step={}, attempt={}, safeMode={}\nbudget: used={used}/{limit} chars, contextWindow={}, outputLimit={}, wireBytes={}\nhooks: {hooks}",
            self.transport.endpoint,
            log.step,
            log.attempt,
            log.safe_mode,
            p.context_window,
            p.output_limit(),
            raw.len()
        );
        if !p.extra_headers.is_empty() {
            let headers = p
                .extra_headers
                .iter()
                .filter(|(k, _)| custom_header(k))
                .map(|(k, v)| {
                    let value = if sensitive_header(k) { "[REDACTED]" } else { v };
                    format!("{k}={value}")
                })
                .collect::<Vec<_>>()
                .join(", ");
            if !headers.is_empty() {
                details.push_str(&format!("\nheaders: {headers}"));
            }
        }
        let extra = p.extra_body().unwrap_or_default();
        let patch_keys = patches
            .iter()
            .flat_map(|p| p.keys())
            .map(String::as_str)
            .collect::<std::collections::BTreeSet<_>>();
        let params = body
            .as_object()
            .into_iter()
            .flatten()
            .filter(|(key, _)| {
                !matches!(
                    key.as_str(),
                    "messages" | "input" | "system" | "contents" | "systemInstruction" | "tools"
                )
            })
            .collect::<BTreeMap<_, _>>();
        if let Ok(params) = serde_json::to_string(&params)
            && params.len() <= 2048
        {
            details.push_str(&format!("\nparams: {params}"));
        }
        details.push_str(&format!(
            "\nextraBody: [{}]\nbodyPatch: [{}]\ntools: {}\nmessages: {structure}\nbody: ",
            extra
                .keys()
                .map(String::as_str)
                .collect::<Vec<_>>()
                .join(", "),
            patch_keys.into_iter().collect::<Vec<_>>().join(", "),
            tools(body)
        ));
        append_body(&mut details, raw);
        (log.record)(&self.log.redact(summary), &self.log.redact(details));
    }
}

// Copy only the text around long base64 runs. Never build a full-size log copy of images.
fn append_body(details: &mut String, raw: &str) {
    use std::fmt::Write;

    let mut copied = 0;
    let mut start = 0;
    for (end, byte) in raw.bytes().chain([0]).enumerate() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'+' | b'/' | b'_' | b'-') {
            continue;
        }
        if end - start > 512 {
            details.push_str(&raw[copied..start]);
            copied = end
                + raw[end..]
                    .bytes()
                    .take(2)
                    .take_while(|&b| b == b'=')
                    .count();
            write!(
                details,
                "<binary: ~{} KB>",
                ((copied - start) * 3).div_ceil(4096)
            )
            .unwrap();
        }
        start = end + 1;
    }
    details.push_str(&raw[copied..]);
}

fn array(v: &Value) -> &[Value] {
    v.as_array().map_or(&[], Vec::as_slice)
}

fn name(tool: &Value) -> &str {
    tool["function"]["name"]
        .as_str()
        .or_else(|| tool["name"].as_str())
        .or_else(|| tool["type"].as_str())
        .unwrap_or("?")
}

fn tools(body: &Value) -> String {
    let mut names = vec![];
    for tool in array(&body["tools"]) {
        if let Some(declarations) = tool["functionDeclarations"].as_array() {
            names.extend(declarations.iter().map(name));
        } else {
            names.push(name(tool));
        }
    }
    if names.is_empty() {
        "0".into()
    } else {
        format!("{} [{}]", names.len(), names.join(", "))
    }
}

fn message_summary(body: &Value) -> (usize, String) {
    let mut lines = vec![];
    let mut count = 0;
    for key in [
        "system",
        "systemInstruction",
        "messages",
        "input",
        "contents",
    ] {
        let Some(field) = body.get(key) else { continue };
        let rows = field
            .as_array()
            .map_or(std::slice::from_ref(field), Vec::as_slice);
        for (index, row) in rows.iter().enumerate() {
            let i = count;
            count += 1;
            if rows.len() > 16 && (8..rows.len() - 8).contains(&index) {
                if index == 8 {
                    lines.push(format!("… {} 条 …", rows.len() - 16));
                }
                continue;
            }
            let role = row["role"]
                .as_str()
                .or_else(|| row["type"].as_str().filter(|_| key == "input"))
                .unwrap_or(key);
            let mut chars = 0;
            let mut images = array(&row["images"]).len();
            let mut calls = array(&row["tool_calls"])
                .iter()
                .map(name)
                .collect::<Vec<_>>();
            let mut flags = std::collections::BTreeSet::new();
            for part in std::iter::once(row)
                .chain(array(&row["content"]))
                .chain(array(&row["parts"]))
            {
                for field in [part, &part["text"], &part["content"], &part["output"]] {
                    chars += field.as_str().map_or(0, |s| s.chars().count());
                }
                if part.get("image_url").is_some()
                    || part.get("inlineData").is_some()
                    || part["type"] == "image"
                {
                    images += 1;
                }
                if let Some(call) = part.get("functionCall") {
                    calls.push(name(call));
                }
                if matches!(part["type"].as_str(), Some("function_call" | "tool_use")) {
                    calls.push(name(part));
                }
                if ["tool_call_id", "tool_use_id", "call_id", "functionResponse"]
                    .iter()
                    .any(|k| part.get(k).is_some())
                {
                    flags.insert("tool_call_id");
                }
                if ["reasoning", "reasoning_content", "thinking", "thought"]
                    .iter()
                    .any(|k| part.get(k).is_some())
                    || part["type"] == "reasoning"
                {
                    flags.insert("reasoning");
                }
                for key in ["cache_control", "thoughtSignature"] {
                    if part.get(key).is_some() {
                        flags.insert(key);
                    }
                }
            }
            let mut line = format!("[{i}] {role} {chars}c");
            if images != 0 {
                line.push_str(&format!(" (+{images} img)"));
            }
            if !calls.is_empty() {
                line.push_str(&format!(
                    " tool_calls={} [{}]",
                    calls.len(),
                    calls.join(", ")
                ));
            }
            for flag in flags {
                line.push(' ');
                line.push_str(flag);
            }
            lines.push(line);
        }
    }
    (count, lines.join(" | "))
}
