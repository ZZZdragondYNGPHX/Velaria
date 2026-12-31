use api::{Error, Result};
use reqwest::{Client, Response, Url};
use serde_json::Value;
use std::{collections::VecDeque, time::Duration};
use tokio_util::sync::CancellationToken;

mod provider;
mod secrets;
pub use api::ToolCall;
pub use provider::{
    ChatDelta, ChatProvider, ChatStream, ProviderError, REQUEST_DIAGNOSTIC, RequestLog, TokenUsage,
    is_anthropic_cacheable_model, list_provider_models, resolve_chat_endpoint,
    resolve_models_endpoint, validate_images,
};
pub use secrets::{PlatformSecrets, SecretStore};
pub mod speech;
mod transcription;
pub mod webdav;
pub use speech::TtsProvider;
pub use transcription::*;
pub mod images;
pub use images::ImageProvider;

const MAX_FRAME: usize = 2 * 1024 * 1024;

pub struct OpenAi {
    client: Client,
    endpoint: Url,
    secret: String,
}

pub fn validate_service(service: &ModelService) -> Result<Url> {
    service_endpoint(service, false)
}

fn service_endpoint(service: &ModelService, allow_realtime: bool) -> Result<Url> {
    let url = Url::parse(service.endpoint.trim()).map_err(|_| configuration_error())?;
    let allowed = match url.scheme() {
        "https" => true,
        "http" => is_loopback(&url),
        "wss" => allow_realtime,
        "ws" => allow_realtime && is_loopback(&url),
        _ => false,
    };
    if !allowed
        || !url.username().is_empty()
        || url.password().is_some()
        || url
            .query_pairs()
            .any(|(key, _)| api::is_credential_query_key(&key))
        || url.fragment().is_some_and(|value| !value.is_empty())
        || service.model.trim().is_empty()
        || service.model.len() > 256
        || service.name.trim().is_empty()
        || serde_json::to_vec(service)?.len() > 32 * 1024
        || service.parameters.keys().any(|key| {
            matches!(
                key.as_str(),
                "api_key"
                    | "apiKey"
                    | "authorization"
                    | "input"
                    | "tools"
                    | "stream"
                    | "model"
                    | "store"
                    | "previous_response_id"
            )
        })
    {
        return Err(configuration_error());
    }
    Ok(url)
}

fn is_loopback(url: &Url) -> bool {
    matches!(url.host_str(), Some("127.0.0.1" | "localhost" | "[::1]"))
}

pub fn service_allows_no_auth(service: &ModelService) -> Result<bool> {
    Ok(is_loopback(&validate_service(service)?))
}

fn configuration_error() -> Error {
    Error::new("model.configuration", "请检查模型服务地址、名称和参数。")
}

impl OpenAi {
    pub fn new(service: &ModelService, secret: String) -> Result<Self> {
        Self::with_auth(service, Some(secret))
    }

    /// Only an explicitly credential-free loopback configuration uses this path.
    /// Failure to read a saved credential must keep using the authenticated path.
    pub fn without_auth(service: &ModelService) -> Result<Self> {
        Self::with_auth(service, None)
    }

    fn with_auth(service: &ModelService, secret: Option<String>) -> Result<Self> {
        Self::connect(
            validate_service(service)?,
            secret,
            false,
            Client::builder().read_timeout(Duration::from_secs(300)),
        )
    }

    fn connect(
        endpoint: Url,
        secret: Option<String>,
        custom_auth: bool,
        builder: reqwest::ClientBuilder,
    ) -> Result<Self> {
        if match &secret {
            Some(secret) => {
                secret.trim().is_empty() || reqwest::header::HeaderValue::from_str(secret).is_err()
            }
            None => !custom_auth && !is_loopback(&endpoint),
        } {
            return Err(Error::new("model.credential", "请填写模型服务密钥。"));
        }
        let client = builder
            .redirect(reqwest::redirect::Policy::none())
            .connect_timeout(Duration::from_secs(20))
            .build()
            .map_err(network_error)?;
        Ok(Self {
            client,
            endpoint,
            secret: secret.unwrap_or_default(),
        })
    }
}
// Never attach provider response bodies to the public Error or the event bus.
tokio::task_local! {
    pub static PROVIDER_DIAGNOSTIC: Box<dyn Fn(&str) + Send + Sync>;
}
fn redact_secret(mut text: String, secret: &str) -> String {
    if secret.is_empty() {
        return text;
    }
    let json = serde_json::to_string(secret).unwrap();
    let escaped = &json[1..json.len() - 1];
    if escaped != secret && text.contains(escaped) {
        text = text.replace(escaped, "[REDACTED]");
    }
    if text.contains(secret) {
        text = text.replace(secret, "[REDACTED]");
    }
    text
}
fn diagnostic(body: &str, secret: &str) {
    let _ = PROVIDER_DIAGNOSTIC.try_with(|log| log(&redact_secret(body.to_owned(), secret)));
}
fn provider_rejection(text: &str) -> Option<Error> {
    let text = text.to_ascii_lowercase();
    let contains = |terms: &[&str]| terms.iter().any(|term| text.contains(term));
    // Explicit billing codes take precedence over rate-limit wording in the message.
    let billing_code = serde_json::from_str::<Value>(&text).is_ok_and(|body| {
        let error = body.get("error").unwrap_or(&body);
        ["code", "type"].iter().any(|key| {
            matches!(
                error[*key].as_str(),
                Some("quota_exhausted" | "insufficient_quota")
            )
        })
    });
    if billing_code
        || contains(&[
            "exceeded your current quota",
            "insufficient balance",
            "insufficient_balance",
            "credit balance is too low",
            "insufficient credits",
            "out of credits",
            "credit balance exhausted",
            "billing_hard_limit",
            "余额不足",
        ])
        || (contains(&[
            "quota_exhausted",
            "insufficient_quota",
            "quota exhausted",
            "quota exceeded",
            "quota_exceeded",
            "额度不足",
            "额度耗尽",
            "额度已用尽",
            "配额已用尽",
        ]) && !contains(&[
            "per minute",
            "per second",
            "rpm",
            "tpm",
            "rate limit",
            "rate_limit",
            "每分钟",
            "每秒",
        ]))
    {
        Some(quota_exceeded())
    } else if contains(&[
        "content_filter",
        "content_policy_violation",
        "content filter",
        "content policy violation",
        "data_inspection_failed",
        "blocked by safety",
        "内容审核未通过",
        "内容被过滤",
    ]) {
        Some(Error::new(
            "provider.content_filter",
            "服务商的内容策略拦截了本次回应。",
        ))
    } else {
        None
    }
}

fn retry_after_ms(header: &str, now: std::time::SystemTime) -> Option<u64> {
    let header = header.trim();
    if header.bytes().all(|b| b.is_ascii_digit()) {
        return Some(header.parse::<u64>().ok()?.min(60) * 1000);
    }
    let delay = httpdate::parse_http_date(header)
        .ok()?
        .duration_since(now)
        .unwrap_or_default();
    Some(delay.as_millis().min(60_000) as u64)
}

fn quota_exceeded() -> Error {
    Error::new("provider.quota", "模型服务额度不足，请检查余额或计费设置。")
}

async fn check_response(response: &mut Response, log_secret: Option<&str>) -> Result<()> {
    check_http(response, log_secret, None, false).await
}

fn short_retry_ms(error: &Error) -> Option<u64> {
    let wait = error.retry_after_ms.unwrap_or_default().max(600);
    let transient = matches!(
        (error.code.as_str(), error.http_status),
        ("provider.rate_limit", Some(429)) | ("provider.uncertain", Some(500 | 502..=504))
    );
    (transient && wait <= 3000).then_some(wait)
}

async fn check_http(
    response: &mut Response,
    log_secret: Option<&str>,
    provider: Option<&provider::LogContext>,
    can_retry: bool,
) -> Result<()> {
    let Err(mut error) = check_status(response, log_secret.unwrap_or_default()) else {
        return Ok(());
    };
    const MAX_ERROR_BYTES: usize = 4 * 32768;
    let mut bytes = Vec::new();
    let _ = tokio::time::timeout(Duration::from_secs(1), async {
        while let Ok(Some(chunk)) = response.chunk().await {
            bytes.extend_from_slice(&chunk[..chunk.len().min(MAX_ERROR_BYTES - bytes.len())]);
            if bytes.len() == MAX_ERROR_BYTES {
                break;
            }
        }
    })
    .await;
    let body = String::from_utf8_lossy(&bytes);
    if !matches!(error.code.as_str(), "provider.auth" | "provider.quota")
        && let Some(rejection) = provider_rejection(&body)
    {
        error.code = rejection.code;
        error.message = rejection.message;
    }
    if log_secret.is_some() || provider.is_some() {
        let mut details = format!("HTTP {}", response.status());
        if can_retry && let Some(wait) = short_retry_ms(&error) {
            details.push_str(&format!("，{wait}ms 后重试一次"));
        }
        details.push_str(&format!(" · {}", response.url()));
        for (name, value) in response.headers() {
            if !provider::sensitive_header(name.as_str()) {
                details.push_str(&format!(
                    "\n{name}: {}",
                    String::from_utf8_lossy(value.as_bytes())
                ));
            }
        }
        details.push_str("\n\n");
        details.push_str(&body);
        if let Some(log) = provider {
            log.error(details);
        } else {
            diagnostic(&details, log_secret.unwrap_or_default());
        }
    }
    if log_secret.is_none() {
        // A proxy may echo custom authentication headers in the request ID.
        error.details = Some(format!("HTTP {}", response.status().as_u16()));
    }
    Err(error)
}
fn check_status(response: &Response, secret: &str) -> Result<()> {
    if response.status().is_success() {
        return Ok(());
    }
    let status = response.status().as_u16();
    let mut error = match status {
        401 | 403 => Error::new("provider.auth", "模型服务未接受当前密钥，请检查服务设置。"),
        402 => quota_exceeded(),
        429 => Error::new("provider.rate_limit", "模型服务请求过于频繁，请稍后重试。"),
        500.. => Error::new("provider.uncertain", "模型服务未完成这次请求。"),
        _ => Error::new("provider.rejected", "模型服务未完成这次请求。"),
    };
    error.http_status = Some(status);
    error.retry_after_ms = response
        .headers()
        .get("retry-after")
        .and_then(|v| v.to_str().ok())
        .and_then(|v| retry_after_ms(v, std::time::SystemTime::now()));
    error.details = Some(format!("HTTP {status}"));
    if let Some(request_id) = response
        .headers()
        .get("x-request-id")
        .and_then(|value| value.to_str().ok())
        .filter(|id| !id.contains("://") && !id.contains('?'))
    {
        error.details = Some(format!(
            "request_id={}",
            redact_secret(request_id.to_owned(), secret)
        ));
    }
    Err(error)
}

fn network_error(error: reqwest::Error) -> Error {
    transport_error(error, None)
}

fn transport_error(error: reqwest::Error, log: Option<&provider::LogContext>) -> Error {
    use std::error::Error as _;
    let kind = if error.is_timeout() {
        "timeout"
    } else if error.is_connect() {
        "connect"
    } else if error.is_body() {
        "body"
    } else if error.is_decode() {
        "decode"
    } else {
        "transport"
    };
    let target = log.map_or_else(
        || error.url().map_or("", Url::as_str),
        |log| log.endpoint.as_str(),
    );
    let mut chain = String::new();
    let mut source = error.source();
    while let Some(cause) = source {
        chain.push_str(&format!(" · {cause}"));
        source = cause.source();
    }
    let tls = if chain.to_ascii_lowercase().contains("tls") {
        "/tls"
    } else {
        ""
    };
    let details = format!("{kind}{tls} · {target} · {error}{chain}");
    if let Some(log) = log {
        log.error(details);
    } else {
        diagnostic(&details, "");
    }
    let message = if error.is_timeout() {
        "模型服务暂时没有响应。"
    } else {
        "与模型服务的连接中断。"
    };
    // Keep the public error independent of diagnostic details.
    Error::new("provider.uncertain", message)
}
pub fn cancelled() -> Error {
    Error::new("job.cancelled", "已停止生成。")
}
fn protocol_error(detail: &str) -> Error {
    Error::new("provider.protocol", "模型服务返回的内容未能完整读取。").detail(detail)
}
#[derive(Default)]
struct SseDecoder {
    ndjson: bool,
    line: Vec<u8>,
    data: String,
    previous_cr: bool,
    frames: VecDeque<String>,
    buffered_bytes: usize,
}

impl SseDecoder {
    fn push(&mut self, bytes: &[u8]) -> Result<()> {
        for &byte in bytes {
            if self.previous_cr && byte == b'\n' {
                self.previous_cr = false;
                continue;
            }
            self.previous_cr = byte == b'\r';
            if matches!(byte, b'\r' | b'\n') {
                self.finish_line()?;
            } else {
                self.line.push(byte);
                self.buffered_bytes += 1;
                if self.buffered_bytes > MAX_FRAME {
                    return Err(protocol_error("SSE frame exceeds budget"));
                }
            }
        }
        Ok(())
    }

    fn finish_line(&mut self) -> Result<()> {
        let line = String::from_utf8(std::mem::take(&mut self.line))
            .map_err(|_| protocol_error("Invalid UTF-8 in event"))?;
        if self.ndjson {
            if !line.is_empty() {
                self.frames.push_back(line);
            }
            self.buffered_bytes = 0;
        } else if line.is_empty() {
            if !self.data.is_empty() {
                self.data.pop();
                self.frames.push_back(std::mem::take(&mut self.data));
            }
            self.buffered_bytes = 0;
        } else if let Some(value) = line.strip_prefix("data:") {
            self.data.push_str(value.strip_prefix(' ').unwrap_or(value));
            self.data.push('\n');
        } else if line == "data" {
            self.data.push('\n');
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn model_urls_validate_decoded_query_keys_and_fragments() {
        for key in [
            "key",
            "api_key",
            "apiKey",
            "API-KEY",
            "%74oken",
            "access_token",
            "accessToken",
            "client_secret",
            "refresh_token",
            "id-token",
            "passwd",
            "xGoogApiKey",
            "secret",
            "password",
            "auth",
            "authorization",
            "sig",
            "signature",
        ] {
            assert!(
                service_url(&format!("https://gw.example/?safe=1&{key}=x#")).is_err(),
                "{key}"
            );
        }
        for base in [
            "https://user:pass@host",
            "ftp://host",
            "https://host/#part",
            "https://host/##",
            "https://host/?token=example",
            "https://host/?api_key=x",
        ] {
            assert!(service_url(base).is_err(), "{base}");
        }
    }

    #[test]
    fn model_endpoints_respect_custom_paths_and_queries() {
        for suffix in ["embeddings", "rerank"] {
            for (base, prefix) in [
                ("", "/v1"),
                ("/", "/v1"),
                ("/v1/", "/v1"),
                ("/api/v3", "/api/v3"),
                ("/api/paas/v4", "/api/paas/v4"),
            ] {
                let expected =
                    format!("https://gw.example{prefix}/{suffix}?api-version=2024-10-21");
                for path in [base.to_owned(), format!("{prefix}/{suffix}/")] {
                    let url = model_endpoint(
                        &format!(" https://gw.example{path}?api-version=2024-10-21 "),
                        suffix,
                    )
                    .unwrap();
                    assert_eq!(url.as_str(), expected);
                }
            }
            assert_eq!(
                model_endpoint("https://gw.example/custom/?x=%2F# ", suffix)
                    .unwrap()
                    .as_str(),
                "https://gw.example/custom/?x=%2F"
            );
        }
    }

    #[test]
    fn unauthenticated_models_require_explicit_loopback_and_valid_service() {
        let service = |endpoint: &str| ModelService {
            name: "本机模型".into(),
            endpoint: endpoint.into(),
            model: "local".into(),
            parameters: Default::default(),
        };
        for endpoint in [
            "http://127.0.0.1:11434/v1/responses",
            "http://localhost:1234/v1/responses",
            "https://[::1]/v1/responses",
        ] {
            assert!(OpenAi::without_auth(&service(endpoint)).is_ok());
            // Reading an empty saved credential is not an opt-in to no auth.
            assert!(OpenAi::new(&service(endpoint), String::new()).is_err());
            assert!(OpenAi::new(&service(endpoint), " ".into()).is_err());
        }
        for endpoint in [
            "https://models.example/v1/responses",
            "http://192.168.1.2/v1/responses",
            "https://127.0.0.1.example/v1/responses",
            "http://0.0.0.0/v1/responses",
            "http://user@localhost/v1/responses",
            "http://localhost/v1/responses?token=example",
            "http://localhost/v1/responses#part",
            "file://localhost/v1/responses",
        ] {
            assert!(
                OpenAi::without_auth(&service(endpoint)).is_err(),
                "{endpoint}"
            );
        }
    }

    #[test]
    fn sse_preserves_unicode_crlf_and_multiline_at_every_byte_boundary() {
        let bytes = ": comment\r\ndata: {\r\ndata: \"text\":\"钥匙🔑\"}\r\n\r\n".as_bytes();
        for boundary in 0..=bytes.len() {
            let mut decoder = SseDecoder::default();
            decoder.push(&bytes[..boundary]).unwrap();
            decoder.push(&bytes[boundary..]).unwrap();
            assert_eq!(decoder.frames.len(), 1);
            assert_eq!(
                serde_json::from_str::<Value>(&decoder.frames[0]).unwrap()["text"],
                "钥匙🔑"
            );
        }
    }

    #[test]
    fn sse_rejects_invalid_encoding_and_oversized_partial_frames() {
        assert!(SseDecoder::default().push(b"data: \xff\n").is_err());
        assert!(
            SseDecoder::default()
                .push(&vec![b'x'; MAX_FRAME + 1])
                .is_err()
        );
        let mut decoder = SseDecoder::default();
        decoder.push(b"data: {\"type\":").unwrap();
        assert!(decoder.frames.is_empty());
    }
}

#[derive(Clone, serde::Serialize)]
pub struct ModelService {
    pub name: String,
    pub model: String,
    pub endpoint: String,
    pub parameters: std::collections::BTreeMap<String, Value>,
}
pub mod embedding;
pub mod mcp;
pub mod process_tree;
pub use process_tree::OwnedChild;
pub mod rerank;
pub mod search;

fn service_url(base: &str) -> Result<Url> {
    validate_service(&ModelService {
        name: "service".into(),
        model: "service".into(),
        endpoint: base.into(),
        parameters: Default::default(),
    })
}

fn endpoint(base: &str, suffix: &str) -> Result<Url> {
    let mut url = service_url(base)?;
    let path = url.path().trim_end_matches('/');
    if !suffix.is_empty() && !path.ends_with(&format!("/{suffix}")) {
        url.set_path(&format!("{path}/{suffix}"));
    }
    Ok(url)
}
fn client() -> Result<Client> {
    Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(20))
        .build()
        .map_err(network_error)
}
async fn read_json(mut response: Response, secret: &str) -> Result<Value> {
    read_limited_json(&mut response, Some(secret), 16 * MAX_FRAME).await
}
async fn read_limited_json(
    response: &mut Response,
    log_secret: Option<&str>,
    limit: usize,
) -> Result<Value> {
    check_response(response, log_secret).await?;
    let mut body = vec![];
    while let Some(bytes) = response.chunk().await.map_err(network_error)? {
        if body.len() + bytes.len() > limit {
            return Err(protocol_error("Response too large"));
        }
        body.extend_from_slice(&bytes);
    }
    serde_json::from_slice(&body).map_err(|_| protocol_error("Invalid JSON"))
}
fn resolve_model_path(url: &mut Url, default_prefix: &str, suffix: &str) {
    let path = url.path().trim_end_matches('/');
    let prefix = if path.is_empty() {
        default_prefix
    } else {
        path
    };
    let suffix = format!("/{suffix}");
    let path = if prefix.ends_with(&suffix) {
        prefix.to_owned()
    } else {
        format!("{prefix}{suffix}")
    };
    url.set_path(&path);
}

fn model_endpoint(base: &str, suffix: &str) -> Result<Url> {
    let mut url = service_url(base)?;
    if url.fragment() == Some("") {
        url.set_fragment(None);
    } else {
        resolve_model_path(&mut url, "/v1", suffix);
    }
    Ok(url)
}

async fn model_post(
    p: &api::LlmProfile,
    secret: Option<String>,
    suffix: &str,
    body: Value,
) -> Result<Value> {
    let url = model_endpoint(&p.base_url, suffix)?;
    let mut post = client()?
        .post(url.clone())
        .timeout(Duration::from_secs(8))
        .json(&body);
    if let Some(key) = &secret {
        post = post.bearer_auth(key);
    } else if !is_loopback(&url) {
        return Err(configuration_error());
    }
    read_json(
        post.send().await.map_err(network_error)?,
        secret.as_deref().unwrap_or_default(),
    )
    .await
}

fn v1_endpoint(base: &str, suffix: &str) -> Result<Url> {
    let mut url = endpoint(base, "")?;
    if url.path() == "/" {
        url.set_path("/v1")
    }
    endpoint(url.as_str(), suffix)
}
async fn binary(mut response: Response, limit: usize, secret: &str) -> Result<Vec<u8>> {
    check_response(&mut response, Some(secret)).await?;
    let mut out = vec![];
    while let Some(chunk) = response.chunk().await.map_err(network_error)? {
        if out.len() + chunk.len() > limit {
            return Err(protocol_error("Response too large"));
        }
        out.extend_from_slice(&chunk);
    }
    if out.is_empty() {
        return Err(protocol_error("Empty response"));
    }
    Ok(out)
}

#[cfg(test)]
mod test_http {
    use tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        net::{TcpListener, TcpStream},
    };
    pub struct Server {
        listener: TcpListener,
        pub url: String,
    }
    impl Server {
        pub async fn new() -> Self {
            let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
            Self {
                url: format!("http://{}", listener.local_addr().unwrap()),
                listener,
            }
        }
        pub async fn accept(&self) -> (TcpStream, String) {
            let (mut socket, _) = self.listener.accept().await.unwrap();
            let mut buf = vec![];
            loop {
                assert_ne!(socket.read_buf(&mut buf).await.unwrap(), 0);
                if let Some(end) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                    let header = String::from_utf8_lossy(&buf[..end]).to_ascii_lowercase();
                    let len: usize = header
                        .lines()
                        .find_map(|s| s.strip_prefix("content-length: "))
                        .unwrap()
                        .parse()
                        .unwrap();
                    if buf.len() >= end + 4 + len {
                        return (socket, String::from_utf8(buf).unwrap());
                    }
                }
            }
        }
        pub async fn reply(socket: &mut TcpStream, code: u16, mime: &str, body: &str) {
            socket.write_all(format!("HTTP/1.1 {code} mock\r\nContent-Type: {mime}\r\nConnection: close\r\nContent-Length: {}\r\n\r\n{body}",body.len()).as_bytes()).await.unwrap();
        }
    }
}
