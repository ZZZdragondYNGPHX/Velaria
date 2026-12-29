use super::*;

const LATEST: &str = "https://api.github.com/repos/ZZZdragondYNGPHX/Velaria/releases/latest";
const RELEASES: &str = "https://github.com/ZZZdragondYNGPHX/Velaria/releases";

pub(super) async fn check() -> Result<AppUpdateInfo> {
    check_app_update_from(LATEST, env!("CARGO_PKG_VERSION")).await
}

fn error(message: &str) -> Error {
    Error::new("update.check", message)
}

async fn check_app_update_from(endpoint: &str, current_version: &str) -> Result<AppUpdateInfo> {
    let response = request_url::send_limited(
        endpoint.into(),
        None,
        [
            ("Accept".into(), "application/vnd.github+json".into()),
            ("User-Agent".into(), format!("Velaria/{current_version}")),
        ]
        .into(),
        None,
        Some(15_000),
        1 << 20,
    )
    .await
    .map_err(|e| match e.code.as_str() {
        "request.size" => error("GitHub 返回的版本信息超过 1 MiB。"),
        _ => error("无法连接 GitHub，请检查网络后重试。"),
    })?;
    let mut info = AppUpdateInfo {
        status: AppUpdateStatus::NoRelease,
        has_update: false,
        current_version: current_version.into(),
        latest_version: None,
        release_name: None,
        notes: String::new(),
        release_url: RELEASES.into(),
        published_at: None,
        assets: vec![],
    };
    match response.status {
        404 => return Ok(info),
        403 | 429 => return Err(error("GitHub 暂时限制了更新检查请求，请稍后重试。")),
        500..=599 => return Err(error("GitHub 服务暂时不可用，请稍后重试。")),
        200 => {}
        status => return Err(error(&format!("检查更新失败，GitHub 返回 HTTP {status}。"))),
    }
    let release: Value = serde_json::from_str(&response.body)
        .map_err(|_| error("无法解析 GitHub 返回的版本信息。"))?;
    let tag = release["tag_name"].as_str().unwrap_or_default().trim();
    let latest = tag.strip_prefix(['v', 'V']).unwrap_or(tag);
    info.has_update = version(latest)? > version(current_version)?;
    info.status = if info.has_update {
        AppUpdateStatus::UpdateAvailable
    } else {
        AppUpdateStatus::UpToDate
    };
    info.latest_version = Some(latest.into());
    info.release_name = release["name"].as_str().map(str::to_owned);
    info.published_at = release["published_at"].as_str().map(str::to_owned);
    info.notes = release["body"]
        .as_str()
        .unwrap_or_default()
        .chars()
        .take(8000)
        .collect();
    if let Some(url) = https(&release["html_url"]) {
        info.release_url = url;
    }
    info.assets = release["assets"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|asset| {
            Some(AppUpdateAsset {
                name: asset["name"].as_str()?.to_owned(),
                download_url: https(&asset["browser_download_url"])?,
                size: asset["size"].as_u64()?,
            })
        })
        .take(32)
        .collect();
    Ok(info)
}

fn https(value: &Value) -> Option<String> {
    let url = reqwest::Url::parse(value.as_str()?).ok()?;
    (url.scheme() == "https" && url.username().is_empty() && url.password().is_none())
        .then(|| url.into())
}

// SemVer precedence: numeric identifiers sort before text, all prereleases before stable.
#[derive(PartialEq, Eq, PartialOrd, Ord)]
enum Identifier<'a> {
    Number(usize, &'a str),
    Text(&'a str),
}

#[derive(PartialEq, Eq, PartialOrd, Ord)]
struct Version<'a> {
    core: [u64; 3],
    stable: bool,
    pre: Vec<Identifier<'a>>,
}

fn version(raw: &str) -> Result<Version<'_>> {
    let invalid = || error("无法识别发布版本号。");
    let valid =
        |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-');
    let raw = if let Some((version, build)) = raw.split_once('+') {
        if !build.split('.').all(valid) {
            return Err(invalid());
        }
        version
    } else {
        raw
    };
    let (core, pre) = raw
        .split_once('-')
        .map_or((raw, None), |(core, pre)| (core, Some(pre)));
    let mut numbers = core.split('.');
    let mut core = [0; 3];
    for n in &mut core {
        let part = numbers.next().ok_or_else(invalid)?;
        if part.len() > 1 && part.starts_with('0') {
            return Err(invalid());
        }
        *n = part.parse().map_err(|_| invalid())?;
    }
    if numbers.next().is_some() {
        return Err(invalid());
    }
    let mut result = Version {
        core,
        stable: pre.is_none(),
        pre: vec![],
    };
    if let Some(pre) = pre {
        for part in pre.split('.') {
            if !valid(part) {
                return Err(invalid());
            }
            result
                .pre
                .push(if part.bytes().all(|b| b.is_ascii_digit()) {
                    if part.len() > 1 && part.starts_with('0') {
                        return Err(invalid());
                    }
                    Identifier::Number(part.len(), part)
                } else {
                    Identifier::Text(part)
                });
        }
    }
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        net::TcpListener,
    };

    async fn mock(status: u16, release: Value, current: &str) -> Result<AppUpdateInfo> {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}/latest", listener.local_addr().unwrap());
        let server = async {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut request = vec![];
            while !request.ends_with(b"\r\n\r\n") {
                assert_ne!(socket.read_buf(&mut request).await.unwrap(), 0);
            }
            let headers = String::from_utf8(request).unwrap().to_ascii_lowercase();
            assert!(headers.starts_with("get /latest "));
            assert!(headers.contains("accept: application/vnd.github+json"));
            assert!(headers.contains(&format!("user-agent: velaria/{current}")));
            let body = release.to_string();
            socket
                .write_all(
                    format!(
                        "HTTP/1.1 {status} mock\r\nContent-Length: {}\r\n\r\n{body}",
                        body.len()
                    )
                    .as_bytes(),
                )
                .await
                .unwrap();
        };
        let (result, ()) = tokio::join!(check_app_update_from(&url, current), server);
        result
    }

    #[tokio::test]
    async fn release_comparison_and_safe_links() {
        let release = json!({
            "tag_name":"V0.2.0-rc.1", "name":"Preview", "body":"字".repeat(9000),
            "html_url":"http://example.org", "published_at":"2026-01-01T00:00:00Z",
            "assets":[{"name":"unsafe","browser_download_url":"http://example.org/file","size":1},
                {"name":"safe","browser_download_url":"https://example.org/file","size":42}]
        });
        let info = mock(200, release, "0.1.0").await.unwrap();
        assert_eq!(info.status, AppUpdateStatus::UpdateAvailable);
        assert!(info.has_update);
        assert_eq!(info.latest_version.as_deref(), Some("0.2.0-rc.1"));
        assert_eq!(info.release_name.as_deref(), Some("Preview"));
        assert_eq!(info.notes.chars().count(), 8000);
        assert_eq!(info.release_url, RELEASES);
        assert_eq!(info.assets.len(), 1);
        assert_eq!(info.assets[0].download_url, "https://example.org/file");
        for (tag, current, newer) in [
            ("v0.2.0", "0.2.0", false),
            ("0.2.0-rc.1", "0.2.0", false),
            ("v0.2.0", "0.2.0-rc.1", true),
            ("v0.2.0-rc.10", "0.2.0-rc.2", true),
            ("0.2.0+build.5", "0.2.0+build.4", false),
        ] {
            let info = mock(200, json!({"tag_name":tag}), current).await.unwrap();
            assert_eq!(info.has_update, newer);
            assert_eq!(
                info.status,
                if newer {
                    AppUpdateStatus::UpdateAvailable
                } else {
                    AppUpdateStatus::UpToDate
                }
            );
        }
    }

    #[tokio::test]
    async fn no_release_and_failures_are_distinct() {
        let empty = mock(404, Value::Null, "0.1.0").await.unwrap();
        assert_eq!(empty.status, AppUpdateStatus::NoRelease);
        assert!(!empty.has_update);
        assert_eq!(empty.release_url, RELEASES);
        assert!(empty.latest_version.is_none());
        for status in [403, 429, 500, 302, 200] {
            let err = mock(status, json!({"tag_name":"main"}), "0.1.0")
                .await
                .unwrap_err();
            assert_eq!(err.code, "update.check");
            assert!(!err.message.is_empty());
        }
        let err = mock(200, json!({"body":"x".repeat(1<<20)}), "0.1.0")
            .await
            .unwrap_err();
        assert_eq!(err.code, "update.check");
        assert!(err.message.contains("1 MiB"));
    }
}
