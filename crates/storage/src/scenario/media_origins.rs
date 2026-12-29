use super::*;
use std::net::{IpAddr, Ipv4Addr};
use url::{Host, Url};

// Apply the same policy to URL literals and every address returned by DNS.
pub fn public_ip(ip: IpAddr) -> bool {
    match ip.to_canonical() {
        IpAddr::V4(ip) => {
            !ip.is_private()
                && !ip.is_loopback()
                && !ip.is_link_local()
                && !ip.is_documentation()
                && !matches!(
                    ip.octets(),
                    [0 | 224..=255, ..]
                        | [100, 64..=127, ..]
                        | [192, 0, 0, _]
                        | [192, 88, 99, _]
                        | [198, 18 | 19, ..]
                        | [168, 63, 129, 16] // Azure platform services
                )
        }
        IpAddr::V6(ip) => match ip.segments() {
            // Keep IPv6-only clients using the well-known NAT64 prefix working.
            [0x64, 0xff9b, 0, 0, 0, 0, hi, lo] => {
                public_ip(Ipv4Addr::from((u32::from(hi) << 16) | u32::from(lo)).into())
            }
            [0x2001, 0..=0x1ff | 0xdb8, ..] | [0x2002 | 0x3fff, ..] => false,
            [0x2000..=0x3fff, ..] => true,
            _ => false,
        },
    }
}

/// Redirects can carry a signed query string, but must use public HTTPS too.
pub fn check_url(url: &Url) -> Result<()> {
    let allowed = match url.host() {
        Some(Host::Ipv4(ip)) => public_ip(ip.into()),
        Some(Host::Ipv6(ip)) => public_ip(ip.into()),
        Some(Host::Domain(host)) => {
            let name = host.strip_suffix('.').unwrap_or(host);
            name.contains('.')
                && ![".localhost", ".local", ".internal", ".lan", ".home.arpa"]
                    .iter()
                    .any(|suffix| name.ends_with(suffix))
                && name.split('.').all(|s| {
                    (1..=63).contains(&s.len())
                        && !s.starts_with('-')
                        && !s.ends_with('-')
                        && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
                })
        }
        None => false,
    };
    if !allowed || url.scheme() != "https" || !url.username().is_empty() || url.password().is_some()
    {
        return Err(invalid("远程媒体仅允许不含凭据的公网 HTTPS 地址。"));
    }
    Ok(())
}

pub(super) fn normalize(origins: &[String]) -> Result<Vec<String>> {
    if origins.len() > 4 {
        return Err(invalid("远程媒体源最多 4 条。"));
    }
    let mut result = Vec::with_capacity(origins.len());
    for raw in origins {
        // Reject URL parser repairs such as https:///host and empty userinfo.
        let authority = raw
            .split_once("://")
            .filter(|(s, _)| s.eq_ignore_ascii_case("https"))
            .and_then(|(_, rest)| rest.split('/').next());
        if raw.chars().count() > 256
            || raw.contains(['\\', '?', '#'])
            || raw.chars().any(|c| c.is_control() || c.is_whitespace())
            || authority.is_none_or(|s| s.is_empty() || s.contains('@'))
        {
            return Err(invalid(
                "远程媒体源须为不含查询串和片段的 HTTPS 前缀，最长 256 字符。",
            ));
        }
        let url = Url::parse(raw).map_err(|_| invalid("远程媒体源地址无效。"))?;
        check_url(&url)?;
        let mut prefix = String::from(url);
        if !prefix.ends_with('/') {
            prefix.push('/');
        }
        if prefix.len() > 256 || result.contains(&prefix) {
            return Err(invalid("规范化后的远程媒体源不能重复或超过 256 字符。"));
        }
        result.push(prefix);
    }
    Ok(result)
}

/// Read only the frozen prefixes, not the entire cast, for each media request.
pub fn for_session(c: &Connection, session_id: &str) -> Result<Vec<String>> {
    let raw: String = c.prepare_cached(
        "SELECT coalesce(scenario_snapshot->'mediaOrigins','[]') FROM sessions WHERE id=? AND deleted_at IS NULL",
    )?.query_row([session_id], |r| r.get(0))?;
    let origins: Vec<String> = decode(raw)?;
    if origins.is_empty() {
        return Err(Error::new("not_found", "当前剧本未声明远程媒体源。").into());
    }
    normalize(&origins)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalizes_public_https_prefixes_in_order() {
        let mut scenario = Scenario::default();
        assert!(scenario.media_origins.is_empty());
        scenario.media_origins = vec![
            "https://STATIC.example.org:443/game".into(),
            "https://mirror.example.org".into(),
            "https://8.8.8.8:8443/assets/".into(),
            "https://[2606:4700:4700::1111]".into(),
        ];
        prepare(&mut scenario).unwrap();
        assert_eq!(
            scenario.media_origins,
            [
                "https://static.example.org/game/",
                "https://mirror.example.org/",
                "https://8.8.8.8:8443/assets/",
                "https://[2606:4700:4700::1111]/",
            ]
        );
        scenario
            .media_origins
            .push("https://fifth.example.org".into());
        assert!(prepare(&mut scenario).is_err());
        assert!(
            normalize(&[
                "https://cdn.example.org/a".into(),
                "https://CDN.example.org:443/a/".into()
            ])
            .is_err()
        );
        assert!(normalize(&[format!("https://cdn.example.org/{}/", "x".repeat(256))]).is_err());
    }

    #[test]
    fn rejects_unsafe_or_ambiguous_prefixes() {
        for prefix in [
            "not a url",
            "http://cdn.example.org/",
            "https:/cdn.example.org/",
            "https:///cdn.example.org/",
            "https://@cdn.example.org/",
            "https://user:pw@cdn.example.org/",
            "https://user@cdn.example.org/",
            "https://cdn.example.org/a?",
            "https://cdn.example.org/#frag",
            "https://cdn.example.org/a\nb",
            "https://cdn.example.org\\path",
            "https://localhost",
            "https://a.localhost.",
            "https://router.local",
            "https://metadata.google.internal.",
            "https://169.254.169.254",
            "https://168.63.129.16",
            "https://100.100.100.200",
            "https://0.0.0.0",
            "https://127.0.0.1",
            "https://127.1",
            "https://2130706433",
            "https://10.0.0.1",
            "https://172.31.42.7",
            "https://192.168.0.1",
            "https://198.18.0.1",
            "https://224.0.0.1",
            "https://[::]",
            "https://[::1]",
            "https://[::ffff:127.0.0.1]",
            "https://[fc00::1]",
            "https://[fe80::1]",
            "https://[64:ff9b::a9fe:a9fe]",
        ] {
            assert!(normalize(&[prefix.into()]).is_err(), "{prefix}");
        }
    }
}
