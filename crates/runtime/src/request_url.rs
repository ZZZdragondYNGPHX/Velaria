use super::*;
use std::{
    collections::BTreeMap,
    net::{IpAddr, Ipv4Addr},
    time::Duration,
};

const MAX_RESPONSE: usize = 10 * 1024 * 1024;

fn metadata(ip: IpAddr) -> bool {
    ip.to_canonical() == IpAddr::V4(Ipv4Addr::new(169, 254, 169, 254))
}

fn loopback(domain: &str, literal: Option<IpAddr>) -> bool {
    domain == "localhost"
        || domain.ends_with(".localhost")
        || literal.is_some_and(|ip| ip.to_canonical().is_loopback())
}

async fn checked_addresses(host: &str, port: u16) -> Result<Vec<std::net::SocketAddr>> {
    let addresses: Vec<_> = tokio::net::lookup_host((host, port))
        .await
        .map_err(|_| Error::new("request.dns", "无法解析主机名。"))?
        .collect();
    if addresses.is_empty() || addresses.iter().any(|a| metadata(a.ip())) {
        return Err(Error::invalid("禁止访问云元数据地址。"));
    }
    Ok(addresses)
}

// Let reqwest match NO_PROXY (including CIDR and suffix rules). Only the
// actual connection host is resolved locally, once, including on bypass.
struct CheckedDns;
impl reqwest::dns::Resolve for CheckedDns {
    fn resolve(&self, name: reqwest::dns::Name) -> reqwest::dns::Resolving {
        Box::pin(async move {
            let addresses = checked_addresses(name.as_str(), 0).await?;
            Ok(Box::new(addresses.into_iter()) as reqwest::dns::Addrs)
        })
    }
}

fn request_error(error: reqwest::Error) -> Error {
    let mut cause = std::error::Error::source(&error);
    while let Some(e) = cause {
        if let Some(dns) = e.downcast_ref::<Error>() {
            return dns.clone();
        }
        cause = e.source();
    }
    Error::new("request.failed", "HTTP 请求或响应读取失败。")
}

pub(super) async fn send(
    url: String,
    method: Option<String>,
    headers: BTreeMap<String, String>,
    body: Option<String>,
    timeout_ms: Option<u64>,
) -> Result<Value> {
    Ok(json!(
        send_limited(url, method, headers, body, timeout_ms, MAX_RESPONSE).await?
    ))
}

pub(super) async fn send_limited(
    url: String,
    method: Option<String>,
    headers: BTreeMap<String, String>,
    body: Option<String>,
    timeout_ms: Option<u64>,
    limit: usize,
) -> Result<api::RequestUrlResponse> {
    let (status, headers, bytes) = send_raw(url, method, headers, body, timeout_ms, limit).await?;
    let (body, encoding) = match String::from_utf8(bytes) {
        Ok(text) => (text, "utf-8"),
        Err(e) => (STANDARD.encode(e.as_bytes()), "base64"),
    };
    Ok(api::RequestUrlResponse {
        status,
        headers,
        body,
        encoding: encoding.into(),
    })
}

pub(super) async fn send_raw(
    url: String,
    method: Option<String>,
    headers: BTreeMap<String, String>,
    body: Option<String>,
    timeout_ms: Option<u64>,
    limit: usize,
) -> Result<(u16, BTreeMap<String, String>, Vec<u8>)> {
    let url = reqwest::Url::parse(&url).map_err(|_| Error::invalid("请求地址无效。"))?;
    if !matches!(url.scheme(), "http" | "https")
        || !url.username().is_empty()
        || url.password().is_some()
    {
        return Err(Error::invalid("仅允许 HTTP 和 HTTPS。"));
    }
    let method = reqwest::Method::from_bytes(method.as_deref().unwrap_or("GET").as_bytes())
        .map_err(|_| Error::invalid("HTTP 方法无效。"))?;
    let timeout = Duration::from_millis(timeout_ms.unwrap_or(30000).clamp(1, 60000));
    tokio::time::timeout(timeout, async {
        let host = url
            .host_str()
            .ok_or_else(|| Error::invalid("缺少主机名。"))?
            .trim_matches(['[', ']']);
        let literal = host.parse::<IpAddr>().ok();
        let domain = host.trim_end_matches('.');
        if literal.is_some_and(metadata) || domain.eq_ignore_ascii_case("metadata.google.internal")
        {
            return Err(Error::invalid("禁止访问云元数据地址。"));
        }
        let proxies = match url.scheme() {
            "http" => ["HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"],
            _ => ["HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy"],
        };
        let builder = reqwest::Client::builder().redirect(reqwest::redirect::Policy::none());
        let builder = if !loopback(domain, literal)
            && proxies.iter().any(|key| std::env::var_os(key).is_some())
        {
            builder.dns_resolver(Arc::new(CheckedDns))
        } else {
            let port = url
                .port_or_known_default()
                .ok_or_else(|| Error::invalid("缺少端口。"))?;
            let addresses = checked_addresses(host, port).await?;
            builder.no_proxy().resolve_to_addrs(host, &addresses)
        };
        let client = builder
            .build()
            .map_err(|_| Error::new("request.client", "无法初始化 HTTP 客户端。"))?;
        let mut request = client.request(method, url);
        for (key, value) in headers {
            if !matches!(
                key.to_ascii_lowercase().as_str(),
                "host"
                    | "content-length"
                    | "transfer-encoding"
                    | "connection"
                    | "upgrade"
                    | "proxy-authorization"
                    | "trailer"
                    | "te"
            ) {
                request = request.header(key, value);
            }
        }
        if let Some(body) = body {
            request = request.body(body);
        }
        let mut response = request.send().await.map_err(request_error)?;
        let status = response.status().as_u16();
        let headers: BTreeMap<_, _> = response
            .headers()
            .iter()
            .filter(|(k, _)| !LlmProfile::auth_header(k.as_str()))
            .map(|(k, v)| {
                (
                    k.to_string(),
                    String::from_utf8_lossy(v.as_bytes()).into_owned(),
                )
            })
            .collect();
        let mut bytes = vec![];
        while let Some(chunk) = response.chunk().await.map_err(request_error)? {
            if bytes.len() + chunk.len() > limit {
                return Err(Error::new(
                    "request.size",
                    format!("响应超过 {} MiB。", limit >> 20),
                ));
            }
            bytes.extend_from_slice(&chunk);
        }
        Ok((status, headers, bytes))
    })
    .await
    .map_err(|_| Error::new("request.timeout", "HTTP 请求超时。"))?
}

#[test]
fn local_and_fake_ips_are_allowed() {
    for host in [
        "localhost",
        "a.localhost",
        "127.255.0.1",
        "::1",
        "::ffff:127.0.0.2",
    ] {
        assert!(loopback(host, host.parse().ok()));
    }
    for host in [
        "notlocalhost",
        "localhost.example",
        "::ffff:128.0.0.1",
        "198.18.0.1",
    ] {
        assert!(!loopback(host, host.parse().ok()));
    }
    for host in ["127.0.0.1", "::1", "198.18.0.1", "198.19.255.255"] {
        assert!(!metadata(host.parse().unwrap()));
    }
    assert!(metadata("::ffff:169.254.169.254".parse().unwrap()));
}

#[tokio::test]
async fn proxy_routes_external_names_and_respects_bypass() {
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
    use tokio::net::TcpListener;

    // Never change process-wide proxy settings under parallel tests.
    const CHILD: &str = "VELARIA_PROXY_TEST_CHILD";
    if std::env::var_os(CHILD).is_some() {
        for host in [
            "169.254.169.254",
            "[::ffff:169.254.169.254]",
            "metadata.google.internal.",
        ] {
            let err = send(
                format!("http://{host}/"),
                None,
                BTreeMap::new(),
                None,
                Some(2000),
            )
            .await
            .unwrap_err();
            assert_eq!(err.code, "input.invalid");
        }
        for (url, expected) in [
            ("http://unresolvable.invalid/test".to_string(), "proxy"),
            (std::env::var(CHILD).unwrap(), "direct"),
        ] {
            let response = send(url, None, BTreeMap::new(), None, Some(3000))
                .await
                .unwrap();
            assert_eq!(response["body"], expected);
        }
        return;
    }

    async fn serve(listener: TcpListener, body: &str) -> String {
        let (mut socket, _) = listener.accept().await.unwrap();
        let mut line = String::new();
        BufReader::new(&mut socket)
            .read_line(&mut line)
            .await
            .unwrap();
        socket
            .write_all(
                format!(
                    "HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n{body}",
                    body.len()
                )
                .as_bytes(),
            )
            .await
            .unwrap();
        line
    }
    for (key, no_proxy, host) in [
        ("HTTP_PROXY", "localhost", "localhost"),
        ("all_proxy", "example.invalid", "127.0.0.1"),
        ("HTTP_PROXY", "", "127.0.0.1"),
    ] {
        let proxy = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let direct = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let mut child = tokio::process::Command::new(std::env::current_exe().unwrap());
        for name in [
            "HTTP_PROXY",
            "http_proxy",
            "ALL_PROXY",
            "all_proxy",
            "NO_PROXY",
            "no_proxy",
            "REQUEST_METHOD",
        ] {
            child.env_remove(name);
        }
        child
            .args([
                "--exact",
                "request_url::proxy_routes_external_names_and_respects_bypass",
            ])
            .env(
                CHILD,
                format!("http://{host}:{}/test", direct.local_addr().unwrap().port()),
            )
            .env(key, format!("http://{}", proxy.local_addr().unwrap()))
            .env("no_proxy", no_proxy);
        let proxy = tokio::spawn(serve(proxy, "proxy"));
        let direct = tokio::spawn(serve(direct, "direct"));
        let result = child.output().await.unwrap();
        assert!(
            result.status.success() && proxy.is_finished() && direct.is_finished(),
            "{result:?}"
        );
        assert!(
            proxy
                .await
                .unwrap()
                .starts_with("GET http://unresolvable.invalid/test ")
        );
        assert!(direct.await.unwrap().starts_with("GET /test "));
    }
}
