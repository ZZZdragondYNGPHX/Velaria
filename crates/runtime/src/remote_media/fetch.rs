use super::*;
use reqwest::{Response, Url, dns, header, redirect::Policy};
use std::{
    net::{IpAddr, SocketAddr},
    time::Duration,
};

fn validate_addresses(addresses: &[SocketAddr]) -> Result<()> {
    // A local TUN proxy can map public names to 198.18.0.0/15. Allow this only
    // in DNS answers. HTTPS still uses the checked domain for SNI and CA verification.
    let allowed = |addr: &SocketAddr| match addr.ip().to_canonical() {
        IpAddr::V4(ip) if matches!(ip.octets(), [198, 18 | 19, ..]) => true,
        ip => media_origins::public_ip(ip),
    };
    if addresses.is_empty() || !addresses.iter().all(allowed) {
        return Err(Error::invalid("远程媒体地址未全部解析到公网。"));
    }
    Ok(())
}

async fn checked_addresses(host: &str, port: u16) -> Result<Vec<SocketAddr>> {
    let addresses: Vec<_> = tokio::net::lookup_host((host, port))
        .await
        .map_err(|_| Error::new("request.dns", "无法解析远程媒体地址。"))?
        .collect();
    validate_addresses(&addresses)?;
    Ok(addresses)
}

// Let reqwest choose the proxy and apply NO_PROXY. On bypass, return only
// the checked addresses to the connector. The configured proxy may be local.
struct MediaDns {
    target: String,
}

impl dns::Resolve for MediaDns {
    fn resolve(&self, name: dns::Name) -> dns::Resolving {
        let direct = name.as_str().eq_ignore_ascii_case(&self.target);
        Box::pin(async move {
            if direct {
                let addresses = checked_addresses(name.as_str(), 0).await?;
                Ok(Box::new(addresses.into_iter()) as dns::Addrs)
            } else {
                let proxy = tokio::net::lookup_host((name.as_str().to_owned(), 0)).await?;
                Ok(Box::new(proxy) as dns::Addrs)
            }
        })
    }
}

fn failed(error: reqwest::Error) -> Error {
    let mut cause = std::error::Error::source(&error);
    while let Some(e) = cause {
        if let Some(dns) = e.downcast_ref::<Error>() {
            return dns.clone();
        }
        cause = e.source();
    }
    Error::new("request.failed", "远程媒体请求或读取失败。")
}

fn too_large() -> Error {
    Error::new("request.size", "远程媒体超过 16 MiB。")
}

fn check_content_type(response: &Response, mime: &str) -> Result<()> {
    // Some static hosts omit the header or only know the binary default.
    // It never determines the MIME served by the host.
    for header in response.headers().get_all(header::CONTENT_TYPE) {
        let ty = header
            .to_str()
            .unwrap_or_default()
            .split(';')
            .next()
            .unwrap_or_default()
            .trim()
            .to_ascii_lowercase();
        if ty != mime
            && ty != "application/octet-stream"
            && !matches!(
                (mime, ty.as_str()),
                ("image/jpeg", "image/jpg")
                    | ("audio/wav", "audio/x-wav")
                    | ("audio/ogg", "application/ogg")
                    | ("audio/mp4", "audio/x-m4a")
                    | ("audio/mpeg", "audio/mp3")
                    | ("audio/flac", "audio/x-flac")
            )
        {
            return Err(Error::invalid("远程媒体响应类型与扩展名不符。"));
        }
    }
    Ok(())
}

impl Cache {
    async fn get(&self, url: &Url) -> Result<Response> {
        media_origins::check_url(url)?;
        let host = url
            .domain()
            .ok_or_else(|| Error::invalid("远程媒体仅允许使用公网域名。"))?;
        let builder = reqwest::Client::builder().redirect(Policy::none());
        #[cfg(test)]
        if let Some(addr) = self.test_server {
            assert_eq!(host, "media.test");
            let mut local = url.clone();
            local.set_scheme("http").unwrap();
            local.set_port(Some(addr.port())).unwrap();
            return builder
                .no_proxy()
                .resolve_to_addrs(host, &[addr])
                .build()
                .map_err(failed)?
                .get(local)
                .send()
                .await
                .map_err(failed);
        }
        let builder = if ["HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy"]
            .iter()
            .any(|key| std::env::var_os(key).is_some())
        {
            builder.dns_resolver(Arc::new(MediaDns {
                target: host.into(),
            }))
        } else {
            let addresses = checked_addresses(host, url.port_or_known_default().unwrap()).await?;
            builder.resolve_to_addrs(host, &addresses)
        };
        builder
            .build()
            .map_err(failed)?
            .get(url.clone())
            .send()
            .await
            .map_err(failed)
    }

    async fn download(&self, prefix: &str, rel_path: &str, mime: &str) -> Result<Vec<u8>> {
        let mut url = Url::parse(prefix).map_err(|_| Error::invalid("媒体前缀无效。"))?;
        url.path_segments_mut()
            .map_err(|_| Error::invalid("媒体路径无效。"))?
            .pop_if_empty()
            .extend(rel_path.split('/'));
        let mut redirects = 0;
        let mut response = loop {
            let response = self.get(&url).await?;
            match response.status().as_u16() {
                200 => break response,
                301 | 302 | 303 | 307 | 308 if redirects < 3 => {
                    url = response
                        .headers()
                        .get(header::LOCATION)
                        .and_then(|v| v.to_str().ok())
                        .and_then(|s| url.join(s).ok())
                        .ok_or_else(|| Error::invalid("远程媒体重定向无效。"))?;
                    redirects += 1;
                }
                status => {
                    return Err(Error::new(
                        "request.status",
                        format!("远程媒体请求失败（HTTP {status}）。"),
                    ));
                }
            }
        };
        check_content_type(&response, mime)?;
        if response.content_length().is_some_and(|n| n > LIMIT as u64) {
            return Err(too_large());
        }
        let mut bytes = Vec::new();
        while let Some(chunk) = response.chunk().await.map_err(failed)? {
            if chunk.len() > LIMIT - bytes.len() {
                return Err(too_large());
            }
            bytes.extend_from_slice(&chunk);
        }
        if !valid(mime, &bytes) {
            return Err(Error::invalid("远程媒体内容与扩展名不符。"));
        }
        Ok(bytes)
    }

    pub(super) async fn fetch(
        &self,
        origins: &[String],
        rel_path: &str,
        mime: &str,
    ) -> Result<Vec<u8>> {
        let mut last = Error::new("not_found", "没有可用的远程媒体源。");
        for origin in origins {
            match tokio::time::timeout(
                Duration::from_secs(12),
                self.download(origin, rel_path, mime),
            )
            .await
            {
                Ok(Ok(bytes)) => return Ok(bytes),
                Ok(Err(e)) => last = e,
                Err(_) => last = Error::new("request.timeout", "远程媒体请求超时。"),
            }
        }
        Err(last)
    }
}

#[test]
fn mixed_dns_answers_are_not_usable() {
    let public = "8.8.8.8:443".parse().unwrap();
    let fake = "198.18.0.42:443".parse().unwrap();
    let end = "198.19.255.255:443".parse().unwrap();
    assert!(validate_addresses(&[fake]).is_ok());
    assert!(validate_addresses(&[public, fake, end]).is_ok());
    assert!(validate_addresses(&[]).is_err());
    for ip in [
        "0.0.0.1",
        "127.0.0.1",
        "10.0.0.1",
        "100.64.0.1",
        "169.254.169.254",
        "168.63.129.16",
        "172.16.0.1",
        "192.168.1.1",
        "198.51.100.1",
        "224.0.0.1",
        "240.0.0.1",
        "::",
        "::1",
        "fc00::1",
        "fe80::1",
        "ff00::1",
        "::ffff:127.0.0.1",
        "::ffff:10.0.0.1",
        "64:ff9b::a9fe:a9fe",
    ] {
        let blocked = SocketAddr::new(ip.parse().unwrap(), 443);
        assert!(validate_addresses(&[blocked]).is_err(), "{ip}");
        assert!(
            validate_addresses(&[public, fake, blocked]).is_err(),
            "{ip}"
        );
    }
}

#[tokio::test]
async fn proxy_bypass_still_checks_the_target_dns_answers() {
    let proxy = reqwest::Proxy::https("http://127.0.0.1:1")
        .unwrap()
        .no_proxy(reqwest::NoProxy::from_string("localhost"));
    let error = reqwest::Client::builder()
        .proxy(proxy)
        .dns_resolver(Arc::new(MediaDns {
            target: "localhost".into(),
        }))
        .build()
        .unwrap()
        .get("https://localhost/")
        .send()
        .await
        .unwrap_err();
    assert_eq!(failed(error).code, "input.invalid");
}
