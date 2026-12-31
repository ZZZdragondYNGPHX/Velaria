use super::*;
use regex::{Captures, Regex};
use std::{
    collections::VecDeque,
    sync::{LazyLock, Mutex},
    time::{Duration, Instant},
};

const CAPACITY: usize = 500;

pub(super) fn redact(text: &str, limit: usize) -> String {
    static BINARY: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"[A-Za-z0-9+/_-]{513,}={0,2}").unwrap());
    let text = BINARY.replace_all(text, |c: &Captures| {
        format!("<binary: ~{} KB>", (c[0].len() * 3).div_ceil(4096))
    });
    static QUERY_PAIR: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"([?&])([^?&=\s"'<>#]+)=([^&\s"'<>#]*)"#).unwrap());
    let text = QUERY_PAIR.replace_all(&text, |c: &Captures| {
        let key = &c[2];
        let credential = api::is_credential_query_key(key)
            || key.contains('%')
                && reqwest::Url::parse(&format!("https://local/?{key}=")).is_ok_and(|url| {
                    url.query_pairs()
                        .any(|(k, _)| api::is_credential_query_key(&k))
                });
        if credential {
            format!("{}{key}=[REDACTED]", &c[1])
        } else {
            c[0].to_owned()
        }
    });
    static CREDENTIAL: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(concat!(
            r#"(?i)(?<url>[a-z][a-z0-9+.-]*://)[^/\s?#]+@|"#,
            r#"(?<boundary>^|[^A-Za-z0-9_-])(?:(?:sk|gg)-[a-z0-9_-]{8,}|AIza[a-z0-9_-]{12,})|"#,
            r#"(?<header>\b(?:(?:proxy-)?authorization|(?:set-)?cookie|x-auth[a-z0-9_-]*|ocp-apim-subscription-key)[ \t]*[:=][ \t]*)"#,
            r#"(\[REDACTED\]|(?:\\.|[^"\\\r\n}\]])+)|"#,
            r#"(?<password>(?:password|passphrase)\s*[:=]\s*)[^"'\s“][^,;&\r\n}\]]*|"#,
            r#"(?<field>\b(?:(?:proxy-)?authorization|(?:set-)?cookie|x-auth[a-z0-9_-]*|ocp-apim-subscription-key|(?:x-(?:goog-)?)?api[_-]?key|client[_-]?secret|secret(?:_?ref)?|password|passphrase|access[_-]?token|refresh[_-]?token|token)(?:\\?["'])?\s*[:=]\s*)"#,
            r#"(?<value>\[REDACTED\]|(?:\\".*?(?:\\"|$))|“[^”]*(?:”|$)|"(?:\\.|[^"\\])*(?:"|$)|'(?:\\.|[^'\\])*(?:'|$)|(?:bearer\s+)?[^\s,;&}\]]+)|"#,
            r#"(?<bearer>\bbearer\s+)[^\s,;"'&}\]]+"#
        )).unwrap()
    });
    let text = CREDENTIAL.replace_all(&text, |c: &Captures| {
        if let Some(url) = c.name("url") {
            return format!("{}[REDACTED]@", url.as_str());
        }
        let prefix = ["boundary", "header", "password", "field", "bearer"]
            .into_iter()
            .find_map(|name| c.name(name))
            .unwrap();
        let quote = if c.name("value").is_some_and(|v| v.as_str().starts_with('"')) {
            "\""
        } else {
            ""
        };
        format!("{}{quote}[REDACTED]{quote}", prefix.as_str())
    });
    text.chars().take(limit).collect()
}

#[derive(Default)]
struct Ring {
    last_id: u64,
    entries: VecDeque<DevLogEntry>,
}

#[derive(Default)]
pub(super) struct DevLogBuffer(Mutex<Ring>);

impl DevLogBuffer {
    pub fn clear(&self) {
        self.0.lock().unwrap().entries.clear();
    }

    pub fn list(
        &self,
        category: Option<DevLogCategory>,
        level: Option<DevLogLevel>,
        trace: Option<String>,
        search: Option<String>,
        limit: Option<u32>,
    ) -> Vec<DevLogEntry> {
        let search = search.map(|s| s.to_lowercase());
        self.0
            .lock()
            .unwrap()
            .entries
            .iter()
            .rev()
            .filter(|e| {
                category.is_none_or(|c| c == e.category)
                    && level.is_none_or(|l| l == e.level)
                    && trace.as_ref().is_none_or(|t| t == &e.trace_id)
                    && search.as_ref().is_none_or(|q| {
                        e.summary.to_lowercase().contains(q)
                            || e.details
                                .as_ref()
                                .is_some_and(|s| s.to_lowercase().contains(q))
                    })
            })
            .take(limit.map_or(CAPACITY, |n| n as usize))
            .cloned()
            .collect()
    }
}

#[derive(Clone)]
pub(super) struct Trace {
    logs: Arc<DevLogBuffer>,
    id: String,
    category: DevLogCategory,
    start: Instant,
}

impl Engine {
    pub(super) fn trace(&self, category: DevLogCategory, id: String) -> Trace {
        Trace {
            logs: self.logs.clone(),
            id,
            category,
            start: Instant::now(),
        }
    }
}

fn token_counts(u: ai::TokenUsage) -> String {
    let ratio = 100. * u.cached_tokens as f64 / u.input_tokens.max(1) as f64;
    format!(
        "input={} cached={} cache_write={} output={} thinking={} 命中率={ratio:.1}%",
        u.input_tokens, u.cached_tokens, u.cache_write_tokens, u.output_tokens, u.thinking_tokens
    )
}

impl Trace {
    pub fn elapsed(&self) -> Duration {
        self.start.elapsed()
    }

    pub fn usage(&self, usage: ai::TokenUsage) {
        self.info(&format!("TokenUsage {}", token_counts(usage)));
    }

    pub fn auxiliary_usage(&self, role: &str, model: &str, stream: &ai::ChatStream) {
        let reason = json!(stream.finish_reason());
        self.info(&format!(
            "{role} TokenUsage model={model} {} finish={}",
            token_counts(stream.usage()),
            reason.as_str().unwrap_or("unknown")
        ));
    }

    pub fn id(&self) -> &str {
        &self.id
    }
    pub fn child(&self, category: DevLogCategory) -> Self {
        Self {
            category,
            start: Instant::now(),
            ..self.clone()
        }
    }

    pub fn record(&self, level: DevLogLevel, summary: &str, details: Option<&str>) {
        self.record_redacted(level, summary, details.map(|s| redact(s, 32768)));
    }

    pub fn record_redacted(&self, level: DevLogLevel, summary: &str, details: Option<String>) {
        self.push(level, summary, details, self.elapsed());
    }

    pub fn info_with_duration(&self, summary: &str, duration: Duration) {
        self.push(DevLogLevel::Info, summary, None, duration);
    }

    fn push(&self, level: DevLogLevel, summary: &str, details: Option<String>, duration: Duration) {
        let duration_ms = Some(duration.as_millis() as u64);
        let summary = redact(summary, 512);
        let mut ring = self.logs.0.lock().unwrap();
        if ring.entries.len() == CAPACITY {
            ring.entries.pop_front();
        }
        ring.last_id += 1;
        let id = ring.last_id;
        ring.entries.push_back(DevLogEntry {
            id,
            timestamp_ms: storage::now(),
            trace_id: self.id.clone(),
            level,
            category: self.category,
            summary,
            details,
            duration_ms,
        });
    }

    pub fn info(&self, summary: &str) {
        self.record(DevLogLevel::Info, summary, None);
    }

    pub fn finish<T>(&self, label: &str, result: &Result<T>) {
        match result {
            Ok(_) => self.info(&format!("{label}完成")),
            Err(e) => {
                let (level, state) = if e.code == "job.cancelled" {
                    (DevLogLevel::Warn, "取消")
                } else {
                    (DevLogLevel::Error, "失败")
                };
                self.record(
                    level,
                    &format!("{label}{state} · {e}"),
                    e.details.as_deref(),
                );
            }
        }
    }

    pub async fn scope<T>(&self, task: impl Future<Output = T>) -> T {
        let trace = self.clone();
        ai::PROVIDER_DIAGNOSTIC
            .scope(
                Box::new(move |body| {
                    trace.record(DevLogLevel::Error, "服务端错误", Some(body));
                }),
                task,
            )
            .await
    }

    pub async fn run<T>(&self, label: &str, task: impl Future<Output = Result<T>>) -> Result<T> {
        let result = self.scope(task).await;
        self.finish(label, &result);
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounded_reverse_order_and_filters() {
        let trace = Trace {
            logs: Default::default(),
            id: id(),
            category: Category::System,
            start: Instant::now(),
        };
        for n in 0..505 {
            trace.info(&n.to_string());
        }
        let logs = &trace.logs;
        let all = logs.list(None, None, None, None, None);
        assert_eq!(all.len(), 500);
        assert_eq!(all[0].id, 505);
        assert_eq!(all[499].id, 6);
        trace.record(
            DevLogLevel::Warn,
            "Bearer hidden",
            Some("API_KEY=private Marker"),
        );
        let hit = logs.list(
            Some(Category::System),
            Some(DevLogLevel::Warn),
            Some(trace.id.clone()),
            Some("MARKER".into()),
            Some(1),
        );
        assert_eq!(hit.len(), 1);
        assert!(!hit[0].summary.contains("hidden"));
        assert!(!hit[0].details.as_ref().unwrap().contains("private"));
        assert!(logs.list(None, None, Some(id()), None, None).is_empty());
        logs.clear();
        assert!(logs.list(None, None, None, None, None).is_empty());
    }

    #[test]
    fn keeps_routing_and_sampling_but_masks_query_credentials() {
        assert_eq!(
            redact(
                r#"GET /v1/chat/completions?route=alpha&%74oken=private&n=1 "https://host/?api-version=beta&key=hidden&alt=sse""#,
                256
            ),
            r#"GET /v1/chat/completions?route=alpha&%74oken=[REDACTED]&n=1 "https://host/?api-version=beta&key=[REDACTED]&alt=sse""#
        );
    }

    #[test]
    fn provider_keys_are_masked_without_hiding_token_budgets() {
        let input = r#"{"max_tokens":1024,"max_output_tokens":123,"token_count":45,"api_key":"opaque","x":"gg-123456789abcdef","y":"AIza123456789abcdef","Authorization":"Basic a2V5"}"#;
        let safe = redact(input, 32768);
        let json: Value = serde_json::from_str(&safe).unwrap();
        assert_eq!(json["max_tokens"], 1024);
        assert_eq!(json["max_output_tokens"], 123);
        assert_eq!(json["token_count"], 45);
        assert_eq!(safe.matches("[REDACTED]").count(), 4, "{safe}");
    }

    #[test]
    fn credentials_preserve_surrounding_prose_and_routing() {
        let public =
            "A basic example of code\nX-Project: demo\nhttps://example.org/v1?route=east&alt=sse";
        assert_eq!(redact(public, 1024), public);
        for header in [
            "Authorization: Custom BAD credential",
            "Proxy-Authorization: Basic BAD",
            "Authorization: Token BAD",
            "Cookie: session=BAD; other=BAD",
            "Set-Cookie: id=BAD; Path=/; HttpOnly",
            "X-Auth: BAD",
            "x-auth-user: BAD",
            "Ocp-Apim-Subscription-Key: BAD",
        ] {
            let (name, _) = header.split_once(':').unwrap();
            assert_eq!(
                redact(&format!("{header}\n{public}"), 1024),
                format!("{name}: [REDACTED]\n{public}")
            );
        }
        let json = r#"{"client_secret":"BAD","Proxy-Authorization":"Custom BAD","Set-Cookie":"x=BAD; y=BAD","X-Auth":"BAD","msg":"Authorization: Token BAD","ok":"visible"}"#;
        let safe = redact(json, 1024);
        assert!(!safe.contains("BAD"), "{safe}");
        assert_eq!(
            serde_json::from_str::<Value>(&safe).unwrap()["ok"],
            "visible"
        );
        assert_eq!(
            redact(
                "密钥sk-test12345678，密钥gg-test12345678，密钥AIza123456789abc",
                1024
            ),
            "密钥[REDACTED]，密钥[REDACTED]，密钥[REDACTED]"
        );
    }

    #[test]
    fn secrets_and_binary_are_removed_before_truncation() {
        let text = format!(
            r#"Authorization: Bearer BAD1
        Bearer BAD2 x-api-key: BAD3, api_key=BAD4
        {{"secret":"BAD5","password":"BAD6 escaped \" quote","passphrase":"a long BAD7 pass"}}
        https://BAD8:BAD9@example.org/path?apiKey=BAD10&ok=visible
        passphrase=long BAD11 with spaces
        nested="{{\"password\":\"a long BAD12 phrase\"}}"
        Incorrect API key provided: sk-BAD13_secret
        {{"secretRef":"BAD14","secret_ref":"BAD15"}}
        audio=data:audio/wav;base64,{} tail"#,
            "a".repeat(8192)
        );
        let safe = redact(&text, 1024);
        assert!(!safe.contains("BAD"), "{safe}");
        assert_eq!(safe.matches("[REDACTED]").count(), 14);
        assert!(safe.contains("https://[REDACTED]@example.org/path?apiKey=[REDACTED]&ok=visible"));
        assert!(safe.ends_with("<binary: ~6 KB> tail"));
        assert_eq!(redact(&"文".repeat(10000), 512).chars().count(), 512);
    }
}

fn crash_report(info: &str, logs: &DevLogBuffer) -> String {
    let mut text = redact(info, 2048);
    if let Ok(ring) = logs.0.try_lock() {
        for entry in ring.entries.iter().rev().take(30).rev() {
            let line = format!(
                "\n{} {:?} {:?} {} {}",
                entry.timestamp_ms, entry.category, entry.level, entry.trace_id, entry.summary
            );
            text.push_str(&line[..line.floor_char_boundary(1900)]);
        }
    }
    text
}

pub(super) fn last_crash(db: Option<&str>) -> Option<String> {
    use std::io::Read;
    let path = std::path::Path::new(db.filter(|v| !v.is_empty())?).with_file_name("last-crash.log");
    let mut bytes = vec![];
    std::fs::File::open(path)
        .ok()?
        .take(64 * 1024)
        .read_to_end(&mut bytes)
        .ok()?;
    Some(redact(&String::from_utf8_lossy(&bytes), 64 * 1024))
}

pub(super) fn install(path: &str) -> Arc<DevLogBuffer> {
    use std::{
        path::{Path, PathBuf},
        sync::{Once, Weak},
    };
    static INSTALL: Once = Once::new();
    static ACTIVE: Mutex<Option<(PathBuf, Weak<DevLogBuffer>)>> = Mutex::new(None);
    let logs = Arc::new(DevLogBuffer::default());
    if path == ":memory:" {
        return logs;
    }
    let destination = Path::new(path).with_file_name("last-crash.log");
    *ACTIVE.lock().unwrap() = Some((destination, Arc::downgrade(&logs)));
    INSTALL.call_once(|| {
        let prior = std::panic::take_hook();
        std::panic::set_hook(Box::new(move |info| {
            if let Ok(active) = ACTIVE.try_lock()
                && let Some((path, logs)) = active.as_ref()
                && let Some(logs) = logs.upgrade()
            {
                let _ = std::fs::write(path, crash_report(&info.to_string(), &logs));
            }
            prior(info);
        }));
    });
    logs
}

#[test]
fn crash_dump_is_bounded_and_redacted() {
    let trace = Trace {
        logs: Default::default(),
        id: id(),
        category: Category::System,
        start: Instant::now(),
    };
    for n in 0..31 {
        trace.record(
            DevLogLevel::Info,
            &format!("item-{n} "),
            Some(&"文".repeat(4096)),
        );
    }
    trace.record(DevLogLevel::Warn, "脚本异常 · TypeError", Some("boom_xyz"));
    let dump = crash_report(&format!("Bearer BAD {}", "文".repeat(4000)), &trace.logs);
    assert!(dump.len() <= 65536 && !dump.contains("BAD") && !dump.contains("item-0 "));
    assert_eq!(dump.matches("item-").count(), 29);
    assert!(dump.contains("TypeError") && !dump.contains("boom_xyz"));
}

#[tokio::test]
async fn crash_report_omits_literal_provider_secret() {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let profile = LlmProfile {
        name: "测试".into(),
        model: "demo".into(),
        base_url: format!("http://{}", listener.local_addr().unwrap()),
        ..Default::default()
    };
    let provider = ai::ChatProvider::new(profile, Some("X_P.P=".into())).unwrap();
    let trace = Trace {
        logs: Default::default(),
        id: id(),
        category: Category::Llm,
        start: Instant::now(),
    };
    let serve = async {
        let (mut socket, _) = listener.accept().await.unwrap();
        socket.read_u8().await.unwrap();
        socket.write_all(b"HTTP/1.1 400 Bad Request\r\nX-Request-Id: id-X_P.P=\r\nConnection: close\r\n\r\necho X_P.P=").await.unwrap();
        socket.shutdown().await.unwrap();
    };
    let cancel = CancellationToken::new();
    let (result, ()) = tokio::join!(trace.run("生成", provider.start(&[], &cancel)), serve);
    assert_eq!(
        result.err().unwrap().details.as_deref(),
        Some("request_id=id-[REDACTED]")
    );
    let report = crash_report("test", &trace.logs);
    assert!(!report.contains("X_P.P=") && !report.contains("echo"));
    assert!(report.contains("服务端错误"));
}
