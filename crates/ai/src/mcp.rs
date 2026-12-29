use super::*;
use api::{McpServer, Transport};
use serde_json::json;
use std::process::Stdio;
use tokio::{
    io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    process::{ChildStdin, ChildStdout, Command},
};

const VERSION: &str = "2025-06-18";
enum Channel {
    Pipes {
        _child: OwnedChild,
        input: ChildStdin,
        output: BufReader<ChildStdout>,
    },
    Http {
        client: Client,
        url: Url,
        secret: Option<String>,
        session: Option<reqwest::header::HeaderValue>,
        version: String,
    },
}
pub struct McpClient {
    channel: Channel,
    seq: u64,
}
fn bad() -> Error {
    Error::new("mcp.protocol", "MCP 服务响应无效或连接已断开。")
}
// Match before JSON escaping, including text nested in resource blocks.
fn redact_content(value: &mut Value, secret: &str) {
    match value {
        Value::String(text) => *text = redact_secret(std::mem::take(text), secret),
        Value::Array(items) => items.iter_mut().for_each(|v| redact_content(v, secret)),
        Value::Object(fields) => fields.values_mut().for_each(|v| redact_content(v, secret)),
        _ => (),
    }
}
impl McpClient {
    pub async fn connect(
        p: &McpServer,
        secret: Option<String>,
        cancel: &CancellationToken,
    ) -> Result<Self> {
        if !p.enabled {
            return Err(configuration_error());
        }
        let channel = match p.transport {
            Transport::Stdio => {
                let mut child = OwnedChild::spawn(
                    Command::new(&p.command)
                        .args(&p.args)
                        .stdin(Stdio::piped())
                        .stdout(Stdio::piped())
                        .stderr(Stdio::null()),
                )
                .map_err(|_| bad())?;
                Channel::Pipes {
                    input: child.child_mut().stdin.take().ok_or_else(bad)?,
                    output: BufReader::new(child.child_mut().stdout.take().ok_or_else(bad)?),
                    _child: child,
                }
            }
            Transport::StreamableHttp => Channel::Http {
                client: client()?,
                url: endpoint(&p.url, "")?,
                secret,
                session: None,
                version: VERSION.into(),
            },
        };
        let mut m = Self { channel, seq: 0 };
        let init=m.rpc("initialize",json!({"protocolVersion":VERSION,"capabilities":{},"clientInfo":{"name":"Velaria","version":"1"}}),cancel).await?;
        if let Channel::Http { version, .. } = &mut m.channel
            && let Some(v) = init["protocolVersion"].as_str()
        {
            *version = v.to_owned();
        }
        m.rpc("notifications/initialized", json!({}), cancel)
            .await?;
        Ok(m)
    }
    pub async fn list(&mut self, cancel: &CancellationToken) -> Result<Vec<Value>> {
        let mut tools = vec![];
        let mut params = json!({});
        for _ in 0..16 {
            let result = self.rpc("tools/list", params, cancel).await?;
            tools.extend_from_slice(result["tools"].as_array().ok_or_else(bad)?);
            let Some(cursor) = result["nextCursor"].as_str() else {
                return Ok(tools);
            };
            params = json!({"cursor":cursor});
        }
        Err(bad())
    }
    pub async fn call(
        &mut self,
        name: &str,
        arguments: Value,
        cancel: &CancellationToken,
    ) -> Result<Value> {
        self.rpc(
            "tools/call",
            json!({"name":name,"arguments":arguments}),
            cancel,
        )
        .await
    }
    async fn rpc(
        &mut self,
        method: &str,
        params: Value,
        cancel: &CancellationToken,
    ) -> Result<Value> {
        let mut body = json!({"jsonrpc":"2.0","method":method,"params":params});
        if !method.starts_with("notifications/") {
            self.seq += 1;
            body["id"] = self.seq.into();
        }
        let reply = tokio::select! {biased;
            _=cancel.cancelled()=>return Err(cancelled()),
            r=tokio::time::timeout(Duration::from_secs(20),self.channel.exchange(&body))=>r.map_err(|_|Error::new("mcp.timeout","MCP 服务响应超时。"))??
        };
        if body["id"].is_null() {
            return Ok(Value::Null);
        }
        let secret = match &self.channel {
            Channel::Http { secret, .. } => secret.as_deref().unwrap_or_default(),
            Channel::Pipes { .. } => "",
        };
        if reply["jsonrpc"] != "2.0" || reply["id"] != body["id"] || !reply["error"].is_null() {
            diagnostic(&reply["error"].to_string(), secret);
            return Err(bad());
        }
        if reply["result"]["isError"] == true {
            let mut content = reply["result"]["content"].clone();
            redact_content(&mut content, secret);
            diagnostic(&content.to_string(), "");
            return Ok(json!({"isError":true, "content":content}));
        }
        reply.get("result").cloned().ok_or_else(bad)
    }
}
impl Channel {
    async fn exchange(&mut self, body: &Value) -> Result<Value> {
        let notice = body["id"].is_null();
        match self {
            Self::Pipes { input, output, .. } => {
                input
                    .write_all(format!("{body}\n").as_bytes())
                    .await
                    .map_err(|_| bad())?;
                if notice {
                    return Ok(Value::Null);
                }
                loop {
                    let mut line = vec![];
                    (&mut *output)
                        .take(MAX_FRAME as u64)
                        .read_until(b'\n', &mut line)
                        .await
                        .map_err(|_| bad())?;
                    let reply: Value = serde_json::from_slice(&line).map_err(|_| bad())?;
                    if reply["id"] == body["id"] {
                        return Ok(reply);
                    }
                }
            }
            Self::Http {
                client,
                url,
                secret,
                session,
                version,
            } => {
                let mut req = client
                    .post(url.clone())
                    .header("accept", "application/json, text/event-stream")
                    .json(body);
                if body["method"] != "initialize" {
                    req = req.header("mcp-protocol-version", version.as_str());
                }
                if let Some(id) = session {
                    req = req.header("mcp-session-id", id.clone());
                }
                if let Some(secret) = secret {
                    req = req.bearer_auth(secret);
                }
                let mut response = req.send().await.map_err(network_error)?;
                let secret = secret.as_deref().unwrap_or_default();
                check_response(&mut response, Some(secret)).await?;
                if let Some(id) = response.headers().get("mcp-session-id") {
                    *session = Some(id.clone());
                }
                if notice {
                    return Ok(Value::Null);
                }
                if !response
                    .headers()
                    .get("content-type")
                    .is_some_and(|v| v.as_bytes().starts_with(b"text/event-stream"))
                {
                    return read_json(response, secret).await;
                }
                let mut decoder = SseDecoder::default();
                while let Some(chunk) = response.chunk().await.map_err(network_error)? {
                    decoder.push(&chunk)?;
                    for frame in decoder.frames.drain(..) {
                        let reply: Value = serde_json::from_str(&frame).map_err(|_| bad())?;
                        if reply["id"] == body["id"] {
                            return Ok(reply);
                        }
                    }
                }
                Err(bad())
            }
        }
    }
}
