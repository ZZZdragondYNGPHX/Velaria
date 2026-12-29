use super::*;
use std::{
    fs,
    io::{self, Read, Write},
    path::{Path, PathBuf},
    sync::Weak,
};
use storage::{package, scenario::media_origins};
use tokio::sync::{OnceCell, Semaphore};

mod fetch;
#[cfg(test)]
mod tests;

const LIMIT: usize = 16 << 20;
const DISK_BUDGET: DiskBudget = DiskBudget {
    high: 512 << 20,
    low: 384 << 20,
};
type Flight = OnceCell<Result<ResolvedRemoteMedia>>;

#[derive(Clone, Copy)]
struct DiskBudget {
    high: u64,
    low: u64,
}

impl DiskBudget {
    fn trim(self, dir: &Path, current: &Path) {
        let Ok(entries) = fs::read_dir(dir) else {
            return;
        };
        let mut total = 0u64;
        let mut candidates = Vec::new();
        for entry in entries.flatten() {
            let Ok(meta) = entry.metadata() else {
                continue;
            };
            if !meta.is_file() {
                continue;
            }
            total += meta.len();
            let path = entry.path();
            if path != current
                && let Ok(modified) = meta.modified()
            {
                candidates.push((modified, path, meta.len()));
            }
        }
        if total <= self.high {
            return;
        }
        candidates.sort_unstable_by_key(|(modified, _, _)| *modified);
        for (_, path, size) in candidates {
            if total <= self.low {
                break;
            }
            match fs::remove_file(path) {
                Ok(()) => total -= size,
                Err(e) if e.kind() == io::ErrorKind::NotFound => total -= size,
                Err(_) => continue,
            }
        }
    }
}

#[derive(Default)]
struct Pending {
    requests: HashMap<PathBuf, Weak<Flight>>,
    cancel: CancellationToken,
}

impl Pending {
    fn cancel_all(&mut self) {
        std::mem::take(self).cancel.cancel();
    }
}

pub(super) struct Cache {
    dir: PathBuf,
    budget: DiskBudget,
    _temporary: Option<tempfile::TempDir>,
    active: Mutex<Pending>,
    downloads: Semaphore,
    json_reads: Semaphore,
    #[cfg(test)]
    test_server: Option<std::net::SocketAddr>,
}

fn media_type(path: &str) -> Result<(String, &'static str)> {
    if !(1..=256).contains(&path.chars().count())
        || path.contains(['\\', ':', '%', '?', '#'])
        || path.contains("..")
        || path.chars().any(char::is_control)
        || path.split('/').any(|s| matches!(s, "" | "."))
    {
        return Err(Error::invalid(
            "远程媒体须使用安全的相对路径，最长 256 字符。",
        ));
    }
    let ext = path
        .rsplit('/')
        .next()
        .and_then(|s| s.rsplit_once('.'))
        .filter(|(stem, _)| !stem.is_empty())
        .ok_or_else(|| Error::invalid("远程媒体缺少文件名或扩展名。"))?
        .1
        .to_ascii_lowercase();
    let mime = package::remote_media_mime(&ext)?;
    Ok((ext, mime))
}

fn valid(mime: &str, data: &[u8]) -> bool {
    match mime {
        "image/png" => data.starts_with(b"\x89PNG\r\n\x1a\n"),
        "image/jpeg" => data.starts_with(b"\xff\xd8\xff"),
        "image/webp" => data.starts_with(b"RIFF") && data.get(8..12) == Some(b"WEBP"),
        "image/gif" => data.starts_with(b"GIF87a") || data.starts_with(b"GIF89a"),
        "image/avif" => matches!(data.get(4..12), Some(b"ftypavif" | b"ftypavis")),
        "audio/mp4" => data.get(4..12) == Some(b"ftypM4A "),
        "audio/mpeg" => {
            data.starts_with(b"ID3")
                || matches!(data, [0xff, b, ..] if b & 0xe6 == 0xe2 && b & 0x18 != 0x08)
        }
        "audio/ogg" => data.starts_with(b"OggS"),
        "audio/wav" => data.starts_with(b"RIFF") && data.get(8..12) == Some(b"WAVE"),
        "audio/flac" => data.starts_with(b"fLaC"),
        // Validate the whole document without materializing a potentially huge tree.
        "application/json" => std::str::from_utf8(data)
            .is_ok_and(|text| serde_json::from_str::<serde::de::IgnoredAny>(text).is_ok()),
        _ => false,
    }
}

async fn disk<T: Send + 'static>(
    work: impl FnOnce() -> io::Result<T> + Send + 'static,
) -> Result<T> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|_| Error::new("storage.worker", "媒体缓存操作中断。"))?
        .map_err(|e| Error::from(storage::Failure::from(e)))
}

fn check_directory(dir: &Path) -> io::Result<bool> {
    match dir.symlink_metadata() {
        Ok(m) if m.is_dir() => Ok(true),
        Ok(_) => Err(io::Error::other("媒体缓存路径必须是独立目录。")),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(false),
        Err(e) => Err(e),
    }
}

fn cached(path: &Path, mime: &str) -> io::Result<Option<u64>> {
    if !check_directory(path.parent().unwrap())? {
        return Ok(None);
    }
    let info = match path.symlink_metadata() {
        Ok(m) if m.is_file() && (1..=LIMIT as u64).contains(&m.len()) => m,
        Ok(_) => return Ok(None),
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e),
    };
    let mut data = Vec::new();
    let limit = if mime == "application/json" {
        info.len()
    } else {
        12
    };
    // Another download may have evicted this entry since the metadata lookup.
    let file = match fs::File::open(path) {
        Ok(file) => file,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e),
    };
    file.take(limit).read_to_end(&mut data)?;
    Ok(valid(mime, &data).then_some(info.len()))
}

impl Cache {
    pub(super) fn new(database: &str) -> Result<Self> {
        let temporary = (database == ":memory:")
            .then(tempfile::tempdir)
            .transpose()
            .map_err(storage::Failure::from)?;
        let parent = temporary
            .as_ref()
            .map(|t| t.path())
            .or_else(|| Path::new(database).parent())
            .ok_or_else(|| Error::invalid("找不到数据库目录。"))?;
        Ok(Self {
            dir: parent.join("remote-media-cache"),
            budget: DISK_BUDGET,
            _temporary: temporary,
            active: Default::default(),
            downloads: Semaphore::new(4),
            json_reads: Semaphore::new(2),
            #[cfg(test)]
            test_server: None,
        })
    }

    pub(super) async fn cancel(&self) {
        self.active.lock().await.cancel_all();
    }

    pub(super) async fn stats(&self, clear: bool) -> Result<RemoteMediaCacheStats> {
        let mut active = self.active.lock().await;
        if clear {
            // A response already on the wire must not repopulate a cleared cache.
            active.cancel_all();
        }
        let dir = self.dir.clone();
        disk(move || {
            let mut stats = RemoteMediaCacheStats::default();
            if check_directory(&dir)? {
                for item in fs::read_dir(dir)? {
                    let item = item?;
                    let meta = item.metadata()?;
                    if meta.is_file() {
                        if clear {
                            fs::remove_file(item.path())?;
                        }
                        stats.file_count += 1;
                        stats.total_bytes += meta.len();
                    }
                }
            }
            Ok(stats)
        })
        .await
    }

    async fn resolve(
        &self,
        origins: Vec<String>,
        rel_path: String,
        cancel: CancellationToken,
    ) -> Result<ResolvedRemoteMedia> {
        let (ext, mime) = media_type(&rel_path)?;
        let hash = package::digest(format!("{}\0{rel_path}", origins.join("\n")).as_bytes());
        let path = self.dir.join(format!("{hash}.{ext}"));
        let flight = {
            let mut active = self.active.lock().await;
            if cancel.is_cancelled() {
                return Err(ai::cancelled());
            }
            active.requests.retain(|_, entry| entry.strong_count() != 0);
            let entry = active.requests.entry(path.clone()).or_default();
            entry.upgrade().unwrap_or_else(|| {
                let flight = Arc::new(Flight::new());
                *entry = Arc::downgrade(&flight);
                flight
            })
        };
        flight
            .get_or_init(|| async {
                let candidate = path.clone();
                // A JSON hit needs the whole document. Binary hits only read 12 bytes.
                let hit = {
                    let _buffer = if mime == "application/json" {
                        Some(self.json_reads.acquire().await.unwrap())
                    } else {
                        None
                    };
                    disk(move || cached(&candidate, mime)).await?
                };
                if cancel.is_cancelled() {
                    return Err(ai::cancelled());
                }
                let cache_path = path.to_string_lossy().into_owned();
                let byte_length = if let Some(size) = hit {
                    size
                } else {
                    let (_permit, bytes) = tokio::select! {
                        biased;
                        _ = cancel.cancelled() => return Err(ai::cancelled()),
                        result = async {
                            let permit = self.downloads.acquire().await.unwrap();
                            self.fetch(&origins, &rel_path, mime).await.map(|bytes| (permit, bytes))
                        } => result?,
                    };
                    let size = bytes.len() as u64;
                    let _active = self.active.lock().await;
                    if cancel.is_cancelled() {
                        return Err(ai::cancelled());
                    }
                    let budget = self.budget;
                    disk(move || {
                        let dir = path.parent().unwrap();
                        if !check_directory(dir)? {
                            fs::create_dir_all(dir)?;
                        }
                        let mut file = tempfile::NamedTempFile::new_in(dir)?;
                        file.write_all(&bytes)?;
                        file.persist(&path).map_err(|e| e.error)?;
                        budget.trim(dir, &path);
                        Ok(())
                    })
                    .await?;
                    size
                };
                Ok(ResolvedRemoteMedia {
                    cache_path,
                    mime_type: mime.into(),
                    byte_length,
                    from_cache: hit.is_some(),
                })
            })
            .await
            .clone()
    }
}

impl Engine {
    pub(super) async fn resolve_remote_media(
        &self,
        session_id: String,
        rel_path: String,
    ) -> Result<ResolvedRemoteMedia> {
        let cancel = {
            // Restore holds admission closed until the new settings and sessions agree.
            let _admission = self.background.lock().await;
            self.remote_media.active.lock().await.cancel.clone()
        };
        let origins = self
            .db
            .read(move |c| {
                if providers::settings::<AppSettings>(c, "app")?.safe_mode {
                    return Err(
                        Error::new("safe_mode.blocked", "安全模式下禁止读取远程媒体。").into(),
                    );
                }
                media_origins::for_session(c, &session_id)
            })
            .await?;
        self.remote_media.resolve(origins, rel_path, cancel).await
    }
}
