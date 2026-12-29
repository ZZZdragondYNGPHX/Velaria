use super::*;
use api::{WebDavBackup, WebDavProfile};
use reqwest::{Method, RequestBuilder, StatusCode};

const MAX_BACKUP: usize = 2 * 1024 * 1024 * 1024;

fn check_size(size: u64) -> Result<()> {
    if size > MAX_BACKUP as u64 {
        return Err(Error::invalid("WebDAV 备份不能超过 2 GiB。"));
    }
    Ok(())
}

pub struct WebDav {
    client: Client,
    root: Url,
    profile: WebDavProfile,
    password: String,
}
fn segment(name: &str) -> bool {
    !name.trim().is_empty()
        && !matches!(name, "." | "..")
        && !name.contains(['/', '\\', '?', '#', '%'])
        && !name.chars().any(char::is_control)
}
fn file(name: &str) -> bool {
    segment(name) && (name.ends_with(".velaria.db") || name.ends_with(".velaria.enc"))
}
pub fn validate(p: &WebDavProfile) -> Result<Url> {
    let url = endpoint(&p.base_url, "")?;
    if p.secret_ref.trim().is_empty()
        || p.username.trim().is_empty()
        || p.username.contains(':')
        || p.remote_dir
            .split('/')
            .filter(|s| !s.is_empty())
            .any(|s| !segment(s))
    {
        return Err(Error::invalid("请检查 WebDAV 账号、密钥引用和目录。"));
    }
    Ok(url)
}
impl WebDav {
    pub fn new(profile: WebDavProfile, password: String) -> Result<Self> {
        let root = validate(&profile)?;
        let client = Client::builder()
            .timeout(Duration::from_secs(600))
            .redirect(reqwest::redirect::Policy::none())
            .build()
            .map_err(network_error)?;
        Ok(Self {
            client,
            root,
            profile,
            password,
        })
    }
    fn request(&self, method: Method, url: Url) -> RequestBuilder {
        self.client
            .request(method, url)
            .basic_auth(&self.profile.username, Some(&self.password))
    }
    fn url(&self, name: Option<&str>) -> Result<Url> {
        if name.is_some_and(|n| !file(n)) {
            return Err(Error::invalid("备份文件名无效。"));
        }
        let mut url = self.root.clone();
        url.path_segments_mut()
            .map_err(|_| configuration_error())?
            .pop_if_empty()
            .extend(self.profile.remote_dir.split('/').filter(|s| !s.is_empty()))
            .push(name.unwrap_or_default());
        Ok(url)
    }
    pub async fn test(&self) -> Result<()> {
        let mut url = self.root.clone();
        for part in self.profile.remote_dir.split('/').filter(|s| !s.is_empty()) {
            url.path_segments_mut()
                .map_err(|_| configuration_error())?
                .pop_if_empty()
                .push(part)
                .push("");
            let response = self
                .request(Method::from_bytes(b"MKCOL").unwrap(), url.clone())
                .send()
                .await
                .map_err(network_error)?;
            if response.status() != StatusCode::METHOD_NOT_ALLOWED {
                check_status(&response, &self.password)?
            }
        }
        self.propfind("0").await?;
        Ok(())
    }
    pub async fn upload(&self, name: &str, bytes: Vec<u8>) -> Result<()> {
        check_size(bytes.len() as u64)?;
        if name.ends_with(".velaria.enc") != bytes.starts_with(b"VELAENC1") {
            return Err(Error::invalid("文件扩展名与加密设置不一致。"));
        }
        check_status(
            &self
                .request(Method::PUT, self.url(Some(name))?)
                .header("If-None-Match", "*")
                .header("Content-Type", "application/octet-stream")
                .body(bytes)
                .send()
                .await
                .map_err(network_error)?,
            &self.password,
        )
    }
    pub async fn download(&self, name: &str) -> Result<Vec<u8>> {
        let response = self
            .request(Method::GET, self.url(Some(name))?)
            .send()
            .await
            .map_err(network_error)?;
        if let Some(size) = response.content_length() {
            check_size(size)?;
        }
        let bytes = binary(response, MAX_BACKUP, &self.password).await?;
        if name.ends_with(".velaria.enc") != bytes.starts_with(b"VELAENC1") {
            return Err(Error::invalid("远程备份格式不符。"));
        }
        Ok(bytes)
    }
    pub async fn delete(&self, name: &str) -> Result<()> {
        check_status(
            &self
                .request(Method::DELETE, self.url(Some(name))?)
                .send()
                .await
                .map_err(network_error)?,
            &self.password,
        )
    }
    async fn propfind(&self, depth: &str) -> Result<Vec<WebDavBackup>> {
        let response=self.request(Method::from_bytes(b"PROPFIND").unwrap(),self.url(None)?)
            .header("Depth",depth).header("Content-Type","application/xml")
            .body(r#"<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>"#)
            .send().await.map_err(network_error)?;
        let bytes = binary(response, 8 * 1024 * 1024, &self.password).await?;
        let xml = std::str::from_utf8(&bytes).map_err(|_| protocol_error("WebDAV UTF-8"))?;
        let doc = roxmltree::Document::parse(xml).map_err(|_| protocol_error("WebDAV XML"))?;
        if doc.root_element().tag_name().name() != "multistatus" {
            return Err(protocol_error("WebDAV multistatus"));
        }
        let mut entries = vec![];
        for item in doc
            .descendants()
            .filter(|n| n.tag_name().name() == "response")
        {
            let Some(href) = item
                .children()
                .find(|n| n.tag_name().name() == "href")
                .and_then(|n| n.text())
            else {
                continue;
            };
            let last = href.rsplit('/').next().unwrap_or_default();
            let Ok(name) = percent_encoding::percent_decode_str(last).decode_utf8() else {
                continue;
            };
            if !file(&name) {
                continue;
            }
            let mut size = None;
            let mut modified = "";
            let mut collection = false;
            for stat in item
                .children()
                .filter(|n| n.tag_name().name() == "propstat")
            {
                let status = stat
                    .children()
                    .find(|n| n.tag_name().name() == "status")
                    .and_then(|n| n.text())
                    .and_then(|s| s.split_whitespace().nth(1));
                if status != Some("200") {
                    continue;
                }
                for prop in stat
                    .children()
                    .filter(|n| n.tag_name().name() == "prop")
                    .flat_map(|n| n.children())
                {
                    let text = prop.text().unwrap_or_default().trim();
                    match prop.tag_name().name() {
                        "getcontentlength" => size = text.parse().ok(),
                        "getlastmodified" => modified = text,
                        "resourcetype" => {
                            collection |=
                                prop.children().any(|n| n.tag_name().name() == "collection")
                        }
                        _ => (),
                    }
                }
            }
            let Some(size) = size.filter(|_| !collection) else {
                continue;
            };
            entries.push(WebDavBackup {
                encrypted: name.ends_with(".velaria.enc"),
                name: name.into_owned(),
                size,
                modified: modified.into(),
            });
        }
        Ok(entries)
    }
    pub async fn list(&self) -> Result<Vec<WebDavBackup>> {
        self.propfind("1").await
    }
}

#[test]
fn webdav_size_boundary_is_inclusive() {
    assert!(check_size(MAX_BACKUP as u64).is_ok());
    assert!(check_size(MAX_BACKUP as u64 + 1).is_err());
}
