use super::*;
use ProviderKind::*;
use api::{FinishReason, LlmProfile, Message, ProviderKind, StreamMode};
use serde_json::json;

use std::collections::BTreeMap;
use tokio::time::Instant;
mod diagnostics;
pub(crate) use diagnostics::{LogContext, sensitive_header};
pub use diagnostics::{REQUEST_DIAGNOSTIC, RequestLog};
mod events;
mod models;
pub use models::{list_provider_models, resolve_models_endpoint};
mod request;
#[cfg(test)]
mod tests;
use events::Events;
pub use events::TokenUsage;
pub use request::is_anthropic_cacheable_model;

const FIRST: Duration = Duration::from_secs(300);
const IDLE: Duration = Duration::from_secs(300);
const GRACE: Duration = Duration::from_secs(4);

pub fn validate_images(messages: &[Message]) -> Result<()> {
    use base64::{Engine as _, engine::general_purpose::STANDARD};
    let mut total = 0;
    for message in messages {
        for image in &message.images {
            if !matches!(
                image.mime_type.as_str(),
                "image/png" | "image/jpeg" | "image/webp" | "image/gif"
            ) {
                return Err(Error::invalid("不支持此图片类型。"));
            }
            let data = image
                .base64
                .as_deref()
                .ok_or_else(|| Error::invalid("缺少图片数据。"))?;
            if data.len() > (8usize << 20).div_ceil(3) * 4 {
                return Err(Error::invalid("单张图片不能超过 8 MiB。"));
            }
            let size = STANDARD
                .decode(data)
                .map_err(|_| Error::invalid("图片编码无效。"))?
                .len();
            total += size;
            if size == 0 || size > 8 << 20 || total > 20 << 20 {
                return Err(Error::invalid(
                    "图片不能为空，单张上限 8 MiB，请求总上限 20 MiB。",
                ));
            }
        }
    }
    Ok(())
}

pub struct ChatProvider {
    profile: LlmProfile,
    transport: OpenAi,
    log: LogContext,
}

pub fn resolve_chat_endpoint(profile: &LlmProfile) -> Result<Url> {
    let mut url = validate_service(&ModelService {
        name: profile.name.clone(),
        model: profile.model.clone(),
        endpoint: profile.base_url.clone(),
        parameters: Default::default(),
    })?;
    let streaming = profile.stream_mode == StreamMode::Streaming;
    let path = url.path().trim_end_matches('/');
    match profile.provider_kind {
        _ if url.fragment() == Some("") => url.set_fragment(None),
        OpenAiCompat => {
            let model = profile.extra_body().ok().and_then(|extra| {
                extra
                    .get("model")
                    .and_then(Value::as_str)
                    .map(str::to_owned)
            });
            let model = model.as_deref().unwrap_or(&profile.model);
            let responses = path.ends_with("/responses")
                || (!path.ends_with("/chat/completions")
                    && url.host_str() == Some("api.openai.com")
                    && (profile.reasoning_effort.is_some() || request::developer_role(model)));
            resolve_model_path(
                &mut url,
                "/v1",
                if responses {
                    "responses"
                } else {
                    "chat/completions"
                },
            );
        }
        Anthropic => resolve_model_path(&mut url, "/v1", "messages"),
        Ollama => resolve_model_path(&mut url, "/api", "chat"),
        Gemini => {
            let method = if streaming {
                "streamGenerateContent"
            } else {
                "generateContent"
            };
            let resource = if let Some(resource) = path
                .strip_suffix(":generateContent")
                .or_else(|| path.strip_suffix(":streamGenerateContent"))
            {
                resource.to_owned()
            } else if path
                .rsplit_once("/models/")
                .is_some_and(|(_, model)| !model.is_empty() && !model.contains(':'))
            {
                path.to_owned()
            } else {
                let prefix = if path.is_empty() { "/v1beta" } else { path };
                format!(
                    "{prefix}/models/{}",
                    profile.model.trim_start_matches("models/")
                )
            };
            url.set_path(&format!("{resource}:{method}"));
            remove_alt(&mut url);
        }
    }
    if profile.provider_kind == Gemini
        && streaming
        && url.path().ends_with(":streamGenerateContent")
        && !url.query_pairs().any(|(key, _)| key == "alt")
    {
        url.query_pairs_mut().append_pair("alt", "sse");
    }
    Ok(url)
}

fn remove_alt(url: &mut Url) {
    // Keep routing parameters byte-for-byte, including duplicate keys.
    if let Some(query) = url.query() {
        let kept = query
            .split('&')
            .filter(|pair| !pair.is_empty())
            .zip(url.query_pairs())
            .filter_map(|(raw, (key, _))| (key != "alt").then_some(raw))
            .collect::<Vec<_>>()
            .join("&");
        url.set_query((!kept.is_empty()).then_some(&kept));
    }
}

fn custom_header(name: &str) -> bool {
    !name.trim().is_empty() && !name.eq_ignore_ascii_case("content-type")
}

fn provider_headers(
    mut request: reqwest::RequestBuilder,
    kind: ProviderKind,
    headers: &BTreeMap<String, String>,
    secret: &str,
) -> reqwest::RequestBuilder {
    for (name, value) in headers {
        if custom_header(name) {
            request = request.header(name, value);
        }
    }
    if kind == Anthropic
        && !headers
            .keys()
            .any(|s| s.eq_ignore_ascii_case("anthropic-version"))
    {
        request = request.header("anthropic-version", "2023-06-01");
    }
    match kind {
        _ if secret.is_empty() => request,
        Anthropic => request.header("x-api-key", secret),
        Gemini => request.header("x-goog-api-key", secret),
        _ => request.bearer_auth(secret),
    }
}

impl ChatProvider {
    pub fn new(profile: LlmProfile, secret: Option<String>) -> Result<Self> {
        if !profile.valid_sampling() {
            return Err(configuration_error());
        }
        let endpoint = resolve_chat_endpoint(&profile)?;
        let custom_auth = profile.has_custom_auth();
        let transport = OpenAi::connect(
            endpoint,
            secret.filter(|_| !custom_auth),
            custom_auth,
            Client::builder()
                .retry(reqwest::retry::never())
                .read_timeout(FIRST),
        )?;
        Ok(Self {
            log: LogContext::new(&profile, &transport),
            profile,
            transport,
        })
    }
    /// Keep explicit per-request tool schemas independent of profile overrides.
    pub fn clear_profile_tools(&mut self) -> Result<()> {
        let mut extra = Value::Object(self.profile.extra_body().map_err(Error::invalid)?);
        if Self::strip_tools(&mut extra) {
            self.profile.extra_body_json = extra.to_string();
        }
        Ok(())
    }

    pub fn profile(&self) -> &LlmProfile {
        &self.profile
    }
    fn uses_responses(&self) -> bool {
        self.profile.provider_kind == OpenAiCompat
            && self.transport.endpoint.path().ends_with("/responses")
    }
    /// Count the actual prompt fields, including protocol-specific tool replay.
    pub fn input_chars(&self, messages: &[Message], tools: &[Value]) -> Result<usize> {
        self.patched_input_chars(messages, Some(tools), &[])
    }

    pub fn patched_input_chars(
        &self,
        messages: &[Message],
        tools: Option<&[Value]>,
        patches: &[serde_json::Map<String, Value>],
    ) -> Result<usize> {
        let body = request::patched(
            &self.profile,
            messages,
            tools,
            self.uses_responses(),
            patches,
        )?;
        Ok(Self::wire_input_chars(messages, &body))
    }
    pub fn wire_input_chars(messages: &[Message], body: &Value) -> usize {
        let image_chars: usize = messages
            .iter()
            .flat_map(|m| &m.images)
            .filter_map(|i| i.base64.as_ref())
            .map(String::len)
            .sum();
        [
            "messages",
            "system",
            "systemInstruction",
            "contents",
            "input",
            "tools",
        ]
        .iter()
        .filter_map(|key| body.get(*key))
        .map(|v| v.to_string().chars().count())
        .sum::<usize>()
        .saturating_sub(image_chars)
    }

    pub async fn start(
        &self,
        messages: &[Message],
        cancel: &CancellationToken,
    ) -> Result<ChatStream> {
        self.start_with_tools(messages, &[], cancel).await
    }
    pub async fn start_with_tools(
        &self,
        messages: &[Message],
        tools: &[Value],
        cancel: &CancellationToken,
    ) -> Result<ChatStream> {
        validate_images(messages)?;
        self.start_custom(
            messages,
            Some(tools),
            cancel,
            &[],
            true,
            None::<fn(String) -> std::future::Ready<Result<String>>>,
        )
        .await
    }

    /// Callers resolve assets and validate images before building or sizing the wire body.
    pub async fn start_custom<F, Fut>(
        &self,
        messages: &[Message],
        tools: Option<&[Value]>,
        cancel: &CancellationToken,
        patches: &[serde_json::Map<String, Value>],
        retry_transport: bool,
        wire: Option<F>,
    ) -> Result<ChatStream>
    where
        F: FnOnce(String) -> Fut,
        Fut: Future<Output = Result<String>>,
    {
        if cancel.is_cancelled() {
            return Err(cancelled());
        }
        let p = &self.profile;
        let kind = self.profile.provider_kind;
        let http = &self.transport;
        let responses = self.uses_responses();
        let body = request::patched(p, messages, tools, responses, patches)?;
        // The callback only receives serialized JSON, before any credentials are attached.
        let mut raw = serde_json::to_string(&body)?;
        let mut changed_from = None;
        if let Some(transform) = wire {
            let next = transform(raw.clone()).await?;
            if raw != next {
                changed_from = Some(raw.len());
                raw = next;
            }
        }
        if cancel.is_cancelled() {
            return Err(cancelled());
        }
        let _ = REQUEST_DIAGNOSTIC.try_with(|log| {
            self.log_request(log, messages, &body, &raw, changed_from, patches);
        });
        drop(body);
        let send = || {
            provider_headers(
                http.client.post(http.endpoint.clone()),
                kind,
                &p.extra_headers,
                &http.secret,
            )
            .header("content-type", "application/json")
            .body(raw.clone())
            .send()
        };
        // Keep untrusted request IDs out of public errors when a proxy can echo custom headers.
        let log_secret = p.extra_headers.is_empty().then_some(http.secret.as_str());
        let mut retried = !retry_transport;
        let mut first_deadline;
        let mut response = loop {
            first_deadline = Instant::now() + FIRST;
            let result = tokio::select! {
                biased;
                _ = cancel.cancelled() => return Err(cancelled()),
                _ = tokio::time::sleep_until(first_deadline) => return Err(timeout_error(true, &self.log)),
                result = send() => result,
            };
            if retried {
                break result.map_err(|e| transport_error(e, Some(&self.log), ""))?;
            }
            match result {
                Ok(mut response) if matches!(response.status().as_u16(), 502..=504) => {
                    tokio::select! {
                        _ = cancel.cancelled() => return Err(cancelled()),
                        _ = check_http(&mut response, log_secret, Some(&self.log), "，600ms 后重试一次") => {}
                    }
                }
                Err(e) if e.is_connect() || e.is_timeout() => {
                    transport_error(e, Some(&self.log), "，600ms 后重试一次");
                }
                other => break other.map_err(|e| transport_error(e, Some(&self.log), ""))?,
            }
            retried = true;
            tokio::select! {
                biased;
                _ = cancel.cancelled() => return Err(cancelled()),
                _ = tokio::time::sleep(Duration::from_millis(600)) => {}
            }
        };
        tokio::select! {
            biased;
            _ = cancel.cancelled() => return Err(cancelled()),
            r = check_http(&mut response, log_secret, Some(&self.log), "") => r?,
        };
        let json_body = p.stream_mode == StreamMode::PseudoStream
            || kind != Ollama
                && (http.endpoint.path().ends_with(":generateContent")
                    || response
                        .headers()
                        .get("content-type")
                        .is_some_and(|v| v.as_bytes().starts_with(b"application/json")));
        Ok(ChatStream::new(Box::new(Remote {
            response,
            log: self.log.clone(),
            kind,
            responses,
            json_body,
            first_deadline,
            decoder: SseDecoder {
                ndjson: kind == Ollama,
                ..Default::default()
            },
            events: Events::default(),
            idle_deadline: None,
            grace: None,
            done: false,
            decode_error: None,
        })))
    }
}

fn merge_body(body: &mut Value, extra: serde_json::Map<String, Value>) {
    for (key, value) in extra {
        // Gemini selects SSE in the URL and does not accept a stream field.
        if key == "stream" || (key == "stream_options" && body["stream"] == false) {
            continue;
        }
        match (&mut body[&key], value) {
            (Value::Object(current), Value::Object(overrides)) => current.extend(overrides),
            (field, value) => *field = value,
        }
    }
}

fn finish_reason(kind: ProviderKind, value: &Value, log: &LogContext) -> Option<FinishReason> {
    use FinishReason::*;
    let raw = value.as_str().unwrap_or_default();
    Some(match (kind, raw) {
        (Ollama, "") => Stop,
        (_, "") => return None,
        (OpenAiCompat | Ollama, "stop")
        | (Gemini, "STOP")
        | (Anthropic, "end_turn" | "stop_sequence" | "pause_turn") => Stop,
        (OpenAiCompat | Ollama, "length") | (Gemini, "MAX_TOKENS") | (Anthropic, "max_tokens") => {
            Length
        }
        (OpenAiCompat, "content_filter")
        | (Anthropic, "refusal")
        | (
            Gemini,
            "SAFETY" | "RECITATION" | "PROHIBITED_CONTENT" | "BLOCKLIST" | "SPII" | "IMAGE_SAFETY",
        ) => ContentFilter,
        (OpenAiCompat, "tool_calls" | "function_call") | (Anthropic, "tool_use") => ToolCalls,
        _ => {
            log.error(format!("{kind:?} 未知结束原因：{raw}"));
            Other
        }
    })
}
#[derive(Debug, Default)]
pub struct ChatDelta {
    pub content: String,
    pub thinking: String,
}

/// Partial model output stays local. Only the classified error crosses the API.
#[derive(Debug)]
pub struct ProviderError {
    pub error: Error,
    pub partial_content: String,
    pub partial_thinking: String,
}
impl From<ProviderError> for Error {
    fn from(e: ProviderError) -> Self {
        e.error
    }
}

pub struct ChatStream {
    source: Box<Remote>,
    inline: InlineReasoning,
    output: ChatDelta,
}
impl ChatStream {
    fn new(source: Box<Remote>) -> Self {
        Self {
            source,
            inline: Default::default(),
            output: Default::default(),
        }
    }
    pub fn finish_reason(&self) -> Option<FinishReason> {
        self.source.events.finish_reason
    }
    pub fn usage(&self) -> TokenUsage {
        self.source.events.usage
    }
    /// Consume after next() returns None. Calls are ordered by provider index.
    pub fn into_message(self) -> Message {
        let message = Message::text("assistant", self.output.content);
        let events = self.source.events;
        Message {
            tool_calls: events.calls.into_values().collect(),
            reasoning_content: (!events.reasoning_content.is_empty())
                .then_some(events.reasoning_content),
            reasoning_blocks: events.blocks.into_values().collect(),
            ..message
        }
    }
    pub async fn next(
        &mut self,
        cancel: &CancellationToken,
    ) -> std::result::Result<Option<ChatDelta>, ProviderError> {
        let result = self.source.next(cancel).await;
        let part = match result {
            Ok(Some(part)) => Some(self.inline.split(part)),
            Ok(None) => self.inline.flush(),
            Err(error) => {
                if let Some(tail) = self.inline.flush() {
                    self.output.content.push_str(&tail.content);
                    self.output.thinking.push_str(&tail.thinking);
                }
                let output = std::mem::take(&mut self.output);
                return Err(ProviderError {
                    error,
                    partial_content: output.content,
                    partial_thinking: output.thinking,
                });
            }
        };
        if let Some(part) = &part {
            self.output.content.push_str(&part.content);
            self.output.thinking.push_str(&part.thinking);
        }
        Ok(part)
    }
}

#[derive(Default)]
struct InlineReasoning {
    pending: String,
    thinking: bool,
}
impl InlineReasoning {
    fn split(&mut self, mut delta: ChatDelta) -> ChatDelta {
        if !self.thinking && self.pending.is_empty() && !delta.content.contains('<') {
            return delta;
        }
        let mut text = std::mem::take(&mut delta.content);
        if !self.pending.is_empty() {
            text.insert_str(0, &self.pending);
            self.pending.clear();
        }
        let mut rest = text.as_str();
        while !rest.is_empty() {
            let tags = if self.thinking {
                ["</think>", "</thinking>"]
            } else {
                ["<think>", "<thinking>"]
            };
            let out = if self.thinking {
                &mut delta.thinking
            } else {
                &mut delta.content
            };
            let Some(at) = rest.find('<') else {
                out.push_str(rest);
                break;
            };
            out.push_str(&rest[..at]);
            rest = &rest[at..];
            if let Some(after) = tags.iter().find_map(|tag| rest.strip_prefix(tag)) {
                self.thinking = !self.thinking;
                rest = after;
            } else if tags.iter().any(|tag| tag.starts_with(rest)) {
                self.pending.push_str(rest);
                break;
            } else {
                out.push('<');
                rest = &rest[1..];
            }
        }
        delta
    }
    fn flush(&mut self) -> Option<ChatDelta> {
        if self.pending.is_empty() {
            return None;
        }
        let mut part = ChatDelta::default();
        let out = if self.thinking {
            &mut part.thinking
        } else {
            &mut part.content
        };
        *out = std::mem::take(&mut self.pending);
        Some(part)
    }
}

struct Remote {
    log: LogContext,
    response: Response,
    kind: ProviderKind,
    responses: bool,
    json_body: bool,
    decoder: SseDecoder,
    events: Events,
    first_deadline: Instant,
    idle_deadline: Option<Instant>,
    grace: Option<Instant>,
    done: bool,
    decode_error: Option<Error>,
}

fn timeout_error(first: bool, log: &LogContext) -> Error {
    log.error(format!(
        "timeout · {} · {}",
        log.endpoint,
        if first { "first output" } else { "idle" }
    ));
    Error::new(
        "provider.uncertain",
        if first {
            "等待模型首次输出超时。"
        } else {
            "模型输出中断超时。"
        },
    )
}

impl Remote {
    fn finish(&mut self, marker: bool) -> Result<Option<ChatDelta>> {
        self.done = true;
        let e = &mut self.events;
        if !e.complete && !marker {
            return Err(protocol_error("Missing terminal event"));
        }
        if !e.complete && (e.has_output || !e.calls.is_empty()) {
            e.finish_reason = Some(FinishReason::Length);
        }
        e.complete = true;
        if self.kind == Anthropic {
            for call in e.calls.values_mut() {
                if call.arguments_raw.is_empty() {
                    call.arguments_raw = "{}".into();
                }
            }
        }
        if !e.calls.is_empty() && matches!(e.finish_reason, None | Some(FinishReason::Stop)) {
            e.finish_reason = Some(FinishReason::ToolCalls);
        }
        Ok(None)
    }

    async fn next(&mut self, cancel: &CancellationToken) -> Result<Option<ChatDelta>> {
        loop {
            if cancel.is_cancelled() {
                return Err(cancelled());
            }
            if let Some(data) = self.decoder.frames.pop_front() {
                if data.trim().is_empty() {
                    continue;
                }
                if data.trim() == "[DONE]" {
                    self.decoder.frames.clear();
                    return self.finish(true);
                }
                let v = serde_json::from_str(&data)
                    .map_err(|_| protocol_error("Invalid stream JSON"))?;
                let tool_bytes = self.events.tool_bytes;
                let part = self.events.push(self.kind, self.responses, &v, &self.log)?;
                if self.json_body {
                    self.finish(false)?;
                }
                if !part.content.is_empty()
                    || !part.thinking.is_empty()
                    || self.events.tool_bytes > tool_bytes
                {
                    self.idle_deadline = Some(Instant::now() + IDLE);
                }
                if self.events.complete && self.grace.is_none() {
                    self.grace = Some(Instant::now() + GRACE);
                }
                if !part.content.is_empty() || !part.thinking.is_empty() {
                    return Ok(Some(part));
                }
                continue;
            }
            if let Some(error) = self.decode_error.take() {
                return Err(error);
            }
            if self.done {
                return self.finish(false);
            }
            let first = self.idle_deadline.is_none();
            let deadline = self
                .grace
                .or(self.idle_deadline)
                .unwrap_or(self.first_deadline);
            let chunk = tokio::select! {
                biased;
                _ = cancel.cancelled() => return Err(cancelled()),
                _ = tokio::time::sleep_until(deadline) => {
                    if self.grace.is_some() { return self.finish(true); }
                    return Err(timeout_error(first, &self.log));
                },
                r = self.response.chunk() => r.map_err(|e| transport_error(e, Some(&self.log), ""))?,
            };
            match chunk {
                Some(bytes) if self.json_body => {
                    if self.decoder.line.len() + bytes.len() > MAX_FRAME {
                        return Err(protocol_error("Response too large"));
                    }
                    self.decoder.line.extend_from_slice(&bytes);
                }
                Some(bytes) => {
                    // Deliver complete frames preceding a malformed frame in the same read.
                    self.decode_error = self.decoder.push(&bytes).err();
                }
                None => {
                    self.done = true;
                    if self.json_body {
                        self.decoder.ndjson = true;
                    }
                    if !self.decoder.line.is_empty() {
                        self.decoder.finish_line()?;
                    }
                    if !self.decoder.data.is_empty() {
                        self.decoder.finish_line()?;
                    }
                }
            }
        }
    }
}
