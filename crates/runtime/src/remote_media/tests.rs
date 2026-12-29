use super::*;
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::{TcpListener, TcpStream},
    sync::Notify,
    time::{Duration, timeout},
};

const WEBP: &[u8] = b"RIFF\x12\0\0\0WEBPVP8L\x05\0\0\0\x2f\0\0\0\0\0";
const SOURCE: &str = "https://media.test/story/";

#[test]
fn fake_ip_is_not_a_valid_media_origin() {
    let url = reqwest::Url::parse("https://198.18.0.42/").unwrap();
    assert!(media_origins::check_url(&url).is_err());
}

#[tokio::test]
async fn proxy_receives_the_media_domain_without_local_resolution() {
    // Isolate proxy settings from other tests running in parallel.
    const CHILD: &str = "VELARIA_MEDIA_PROXY_TEST_CHILD";
    if std::env::var_os(CHILD).is_some() {
        let cache = Cache::new(":memory:").unwrap();
        let err = cache
            .fetch(&["https://media.invalid/".into()], "x.webp", "image/webp")
            .await
            .unwrap_err();
        // The mock proxy closes the tunnel after reading CONNECT.
        assert_eq!(err.code, "request.failed");
        return;
    }

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let mut child = tokio::process::Command::new(std::env::current_exe().unwrap());
    child
        .args([
            "--exact",
            "remote_media::tests::proxy_receives_the_media_domain_without_local_resolution",
        ])
        .env(CHILD, "1")
        .env_remove("REQUEST_METHOD")
        .env("NO_PROXY", "other.invalid")
        .env(
            "HTTPS_PROXY",
            format!("http://localhost:{}", listener.local_addr().unwrap().port()),
        );
    let proxy = tokio::spawn(async move {
        let (socket, _) = listener.accept().await.unwrap();
        let mut line = String::new();
        BufReader::new(socket).read_line(&mut line).await.unwrap();
        line
    });
    let result = child.output().await.unwrap();
    assert!(result.status.success() && proxy.is_finished(), "{result:?}");
    assert!(
        proxy
            .await
            .unwrap()
            .starts_with("CONNECT media.invalid:443 ")
    );
}

#[test]
fn restricts_paths_and_checks_each_format_by_content() {
    for path in [
        "",
        "/",
        "/a.webp",
        "a//b.png",
        "./a.png",
        "a/../b.jpg",
        "..\\a.png",
        "a\\b.jpg",
        "//other.com/x.gif",
        "https:other/foo.png",
        "a?b.gif",
        "a#b.gif",
        "x\0.jpg",
        "x\n.jpg",
        "%2e%2e/b.png",
        "a%2fb.webp",
        "a.svg",
        "x.webp.js",
        "a.html",
        "a.mp4",
        "svg",
        "x/.png",
    ] {
        assert!(media_type(path).is_err(), "{path}");
    }
    assert!(media_type(&format!("{}.png", "图".repeat(252))).is_ok());
    assert!(media_type(&format!("{}.png", "图".repeat(253))).is_err());
    for (path, content) in [
        ("头像/小 岚.WEBP", WEBP),
        ("a.png", b"\x89PNG\r\n\x1a\n"),
        ("a.jpg", b"\xff\xd8\xff"),
        ("a.jpeg", b"\xff\xd8\xff"),
        ("a.gif", b"GIF89a"),
        ("a.avif", b"\0\0\0\x18ftypavif"),
        ("a.m4a", b"\0\0\0\x18ftypM4A "),
        ("a.mp3", b"ID3\x04"),
        ("b.mp3", b"\xff\xfb\x90\x64"),
        ("a.ogg", b"OggS"),
        ("a.wav", b"RIFF\0\0\0\0WAVE"),
        ("a.flac", b"fLaC"),
        ("a.json", br#"{"a":[1,true]}"#),
    ] {
        let (_, mime) = media_type(path).unwrap();
        assert!(valid(mime, content), "{path}");
        assert!(!valid(mime, b"<html>not a media file</html>"));
        assert!(!valid(mime, b""));
    }
    for bad in [b"[1,]".as_slice(), b"[1]x", b"\"\xff\""] {
        assert!(!valid("application/json", bad));
    }
    assert!(!valid("audio/wav", WEBP));
}

#[derive(Default)]
struct Server {
    paths: std::sync::Mutex<Vec<String>>,
    started: Notify,
    release: Notify,
}

impl Server {
    fn paths(&self) -> Vec<String> {
        self.paths.lock().unwrap().clone()
    }

    async fn serve(&self, socket: TcpStream) -> io::Result<()> {
        let mut socket = BufReader::new(socket);
        let mut line = String::new();
        socket.read_line(&mut line).await?;
        let path = line.split_whitespace().nth(1).unwrap().to_string();
        self.paths.lock().unwrap().push(path.clone());
        let ok = "200 OK\r\nContent-Type: image/webp";
        let (headers, body) = match path.as_str() {
            "/story/slow.webp" => {
                self.started.notify_one();
                self.release.notified().await;
                (ok, WEBP)
            }
            "/story/fail.webp" => ("500 Error", &[][..]),
            "/story/missing.webp" => ("404 Missing", &[][..]),
            "/story/fake.webp" => (ok, b"<html><script/></html>".as_slice()),
            "/story/header.webp" => ("200 OK\r\nContent-Type: text/html", WEBP),
            "/story/script.webp" => ("200 OK\r\nContent-Type: text/javascript", WEBP),
            "/story/large.webp" => {
                // Close-delimited body with no Content-Length to exercise the streaming cap.
                socket
                    .write_all(b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n")
                    .await?;
                socket.write_all(WEBP).await?;
                let block = vec![0; 64 << 10];
                for _ in 0..LIMIT / block.len() {
                    socket.write_all(&block).await?;
                }
                return Ok(());
            }
            "/story/private.webp" => ("302 Found\r\nLocation: https://10.0.0.1/test", WEBP),
            "/story/fake-ip.webp" => ("302 Found\r\nLocation: https://198.18.0.42/test", WEBP),
            "/story/public-ip.webp" => ("302 Found\r\nLocation: https://8.8.8.8/test", WEBP),
            "/story/ipv6.webp" => (
                "302 Found\r\nLocation: https://[2606:4700:4700::1111]/",
                WEBP,
            ),
            "/story/internal.webp" => (
                "302 Found\r\nLocation: https://metadata.google.internal/",
                WEBP,
            ),
            "/story/http.webp" => ("302 Found\r\nLocation: http://media.test/test", WEBP),
            "/story/user.webp" => ("302 Found\r\nLocation: https://user@media.test/test", WEBP),
            "/story/loop.webp" => ("307 Redirect\r\nLocation: loop.webp", WEBP),
            "/story/redir.webp" => ("302 Found\r\nLocation: /2", WEBP),
            "/2" => ("307 Redirect\r\nLocation: /3", WEBP),
            "/3" => ("308 Redirect\r\nLocation: /file?token=ok", WEBP),
            "/story/state.json" => (
                "200 OK\r\nContent-Type: application/json; charset=utf-8",
                b"[]".as_slice(),
            ),
            _ => (ok, WEBP),
        };
        socket
            .write_all(
                format!(
                    "HTTP/1.1 {headers}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                    body.len()
                )
                .as_bytes(),
            )
            .await?;
        socket.write_all(body).await
    }
}

struct Fixture {
    engine: Engine,
    server: Arc<Server>,
    session: String,
    dir: tempfile::TempDir,
}

impl Fixture {
    async fn new(origins: &[&str]) -> Self {
        Self::with_budget(origins, DISK_BUDGET).await
    }

    async fn with_budget(origins: &[&str], budget: DiskBudget) -> Self {
        let dir = tempfile::tempdir().unwrap();
        let mut engine = Engine::open(dir.path().join("stage.db").to_str().unwrap().into())
            .await
            .unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let cache = Arc::get_mut(&mut engine.remote_media).unwrap();
        cache.test_server = Some(listener.local_addr().unwrap());
        cache.budget = budget;
        let server = Arc::new(Server::default());
        let task = server.clone();
        tokio::spawn(async move {
            while let Ok((socket, _)) = listener.accept().await {
                let server = task.clone();
                tokio::spawn(async move {
                    let _ = server.serve(socket).await;
                });
            }
        });
        let session = engine.command(serde_json::from_value(json!({
            "type":"create_session","inlineScenario":{"title":"Gallery","mediaOrigins":origins}
        })).unwrap()).await.unwrap()["id"].as_str().unwrap().to_owned();
        Self {
            engine,
            session,
            server,
            dir,
        }
    }

    async fn safe(&self, safe_mode: bool) {
        self.engine
            .command(Command::PutAppSettings {
                value: AppSettings {
                    safe_mode,
                    ..Default::default()
                },
            })
            .await
            .unwrap();
    }

    async fn resolve(&self, path: &str) -> Result<Value> {
        self.engine
            .command(Command::ResolveScenarioRemoteMedia {
                session_id: self.session.clone(),
                rel_path: path.into(),
            })
            .await
    }

    async fn stats(&self) -> Value {
        self.engine
            .query(Query::RemoteMediaCacheStats)
            .await
            .unwrap()
    }

    async fn clear(&self) -> Value {
        self.engine
            .command(Command::ClearRemoteMediaCache)
            .await
            .unwrap()
    }

    async fn snapshot_digest(&self) -> String {
        self.engine
            .db
            .read(|c| {
                let mut bytes = Vec::new();
                backup::append_snapshot(c, &mut bytes, 0)?;
                Ok(package::digest(&bytes))
            })
            .await
            .unwrap()
    }
}

#[tokio::test]
async fn library_edits_do_not_retarget_frozen_sessions_or_share_the_wrong_cache() {
    let f = Fixture::new(&[]).await;
    f.safe(false).await;
    let open = async |prefix: &str| {
        f.engine
            .command(Command::PutScenario {
                value: Box::new(Scenario {
                    id: "gallery".into(),
                    title: "Gallery".into(),
                    media_origins: vec![prefix.into()],
                    ..Default::default()
                }),
            })
            .await
            .unwrap();
        let create =
            serde_json::from_value(json!({"type":"create_session","scenarioId":"gallery"}))
                .unwrap();
        f.engine.command(create).await.unwrap()["id"]
            .as_str()
            .unwrap()
            .to_owned()
    };
    let original = open("https://media.test/story").await;
    let updated = open("https://media.test/new").await;
    let path = "cast/hero 1.webp";
    let old = f
        .engine
        .resolve_remote_media(original, path.into())
        .await
        .unwrap();
    let new = f
        .engine
        .resolve_remote_media(updated, path.into())
        .await
        .unwrap();
    assert_ne!(old.cache_path, new.cache_path);
    assert_eq!(
        f.server.paths(),
        ["/story/cast/hero%201.webp", "/new/cast/hero%201.webp"]
    );
}

#[tokio::test]
async fn safe_mode_precedes_lookup_and_cache_hits() {
    let f = Fixture::new(&[]).await;
    assert_eq!(
        f.resolve("../x.webp").await.unwrap_err().code,
        "safe_mode.blocked"
    );
    f.safe(false).await;
    assert_eq!(f.resolve("x.webp").await.unwrap_err().code, "not_found");
    assert!(f.server.paths().is_empty());

    let f = Fixture::new(&[SOURCE]).await;
    assert_eq!(
        f.resolve("x.webp").await.unwrap_err().code,
        "safe_mode.blocked"
    );
    f.safe(false).await;
    assert!(f.resolve("../x.webp").await.is_err());
    assert!(f.server.paths().is_empty());
    f.resolve("x.webp").await.unwrap();
    f.safe(true).await;
    assert_eq!(
        f.resolve("x.webp").await.unwrap_err().code,
        "safe_mode.blocked"
    );
    assert_eq!(f.server.paths(), ["/story/x.webp"]);
}

#[tokio::test]
async fn caches_on_disk_only_revalidates_and_clears() {
    let f = Fixture::new(&[SOURCE]).await;
    f.safe(false).await;
    let empty = json!({"fileCount":0,"totalBytes":0});
    assert_eq!(f.stats().await, empty);
    let original = f.engine.db.read(storage::sync::inventory).await.unwrap();
    let snapshot = f.snapshot_digest().await;
    let first = f.resolve("a.webp").await.unwrap();
    let key = package::digest(format!("{SOURCE}\0a.webp").as_bytes());
    let path = f
        .dir
        .path()
        .join("remote-media-cache")
        .join(format!("{key}.webp"));
    assert_eq!(
        first,
        json!({"fromCache":false,"cachePath":path,"mimeType":"image/webp","byteLength":WEBP.len()})
    );
    assert_eq!(fs::read(&path).unwrap(), WEBP);
    assert_eq!(f.resolve("a.webp").await.unwrap()["fromCache"], true);
    assert_eq!(f.server.paths(), ["/story/a.webp"]);
    for bad in [b"".as_slice(), b"<html>"] {
        fs::write(&path, bad).unwrap();
        assert_eq!(f.resolve("a.webp").await.unwrap()["fromCache"], false);
    }
    f.resolve("state.json").await.unwrap();
    assert_eq!(f.resolve("state.json").await.unwrap()["fromCache"], true);
    let expected = json!({"fileCount":2,"totalBytes":WEBP.len()+2});
    assert_eq!(f.stats().await, expected);
    let after = f.engine.db.read(storage::sync::inventory).await.unwrap();
    assert_eq!(original.assets, after.assets);
    assert_eq!(snapshot, f.snapshot_digest().await);
    assert_eq!(f.clear().await, expected);
    assert!(!path.exists());
    assert_eq!(f.stats().await, empty);
    assert_eq!(f.clear().await, empty);
}

#[tokio::test]
async fn exceeding_disk_budget_evicts_oldest_files_to_low_watermark() {
    let size = WEBP.len() as u64;
    let budget = DiskBudget {
        high: 3 * size,
        low: 2 * size,
    };
    let f = Fixture::with_budget(&[SOURCE], budget).await;
    f.safe(false).await;
    let download = async |name: &str| {
        let result = f.resolve(name).await.unwrap();
        PathBuf::from(result["cachePath"].as_str().unwrap())
    };
    let newest = download("a.webp").await;
    let oldest = download("b.webp").await;
    let middle = download("c.webp").await;
    assert_eq!(f.stats().await["totalBytes"], budget.high);

    // Make the next download older than every candidate so only explicit protection keeps it.
    let future = std::time::SystemTime::now() + Duration::from_secs(3600);
    for (index, path) in [&oldest, &middle, &newest].into_iter().enumerate() {
        fs::File::options()
            .write(true)
            .open(path)
            .unwrap()
            .set_modified(future + Duration::from_secs(index as u64 * 60))
            .unwrap();
    }
    let current = download("d.webp").await;
    assert!(!oldest.exists());
    assert!(!middle.exists());
    assert_eq!(fs::read(newest).unwrap(), WEBP);
    assert_eq!(fs::read(current).unwrap(), WEBP);
    assert_eq!(
        f.stats().await,
        json!({"fileCount":2,"totalBytes":budget.low})
    );
}

#[tokio::test]
async fn falls_back_in_order_and_follows_three_checked_hops() {
    let f = Fixture::new(&[SOURCE, "https://media.test/backup"]).await;
    f.safe(false).await;
    for name in ["fail.webp", "missing.webp", "redir.webp"] {
        assert_eq!(f.resolve(name).await.unwrap()["fromCache"], false);
        assert_eq!(f.resolve(name).await.unwrap()["fromCache"], true);
    }
    assert_eq!(
        f.server.paths(),
        [
            "/story/fail.webp",
            "/backup/fail.webp",
            "/story/missing.webp",
            "/backup/missing.webp",
            "/story/redir.webp",
            "/2",
            "/3",
            "/file?token=ok",
        ]
    );
}

#[tokio::test]
async fn rejects_unsafe_redirects_disguised_content_and_oversized_streams() {
    let f = Fixture::new(&[SOURCE]).await;
    f.safe(false).await;
    let rejected = [
        "fake.webp",
        "header.webp",
        "script.webp",
        "private.webp",
        "fake-ip.webp",
        "public-ip.webp",
        "ipv6.webp",
        "internal.webp",
        "http.webp",
        "user.webp",
    ];
    for name in rejected {
        assert_eq!(
            f.resolve(name).await.unwrap_err().code,
            "input.invalid",
            "{name}"
        );
    }
    assert_eq!(
        f.resolve("large.webp").await.unwrap_err().code,
        "request.size"
    );
    assert_eq!(
        f.resolve("loop.webp").await.unwrap_err().code,
        "request.status"
    );
    assert_eq!(f.server.paths().len(), rejected.len() + 1 + 4);
    assert_eq!(f.stats().await, json!({"fileCount":0,"totalBytes":0}));
}

#[tokio::test]
async fn restore_cancels_in_flight_download_before_the_server_replies() {
    let f = Fixture::new(&[SOURCE]).await;
    f.safe(false).await;
    let path = f
        .dir
        .path()
        .join("snapshot.db")
        .to_string_lossy()
        .into_owned();
    f.engine
        .command(Command::Backup {
            path: path.clone(),
            passphrase: None,
            include_secrets: false,
        })
        .await
        .unwrap();

    let (result, _) = timeout(Duration::from_secs(3), async {
        tokio::join!(f.resolve("slow.webp"), async {
            f.server.started.notified().await;
            f.engine
                .command(Command::Restore {
                    path,
                    passphrase: None,
                })
                .await
                .unwrap();
        })
    })
    .await
    .unwrap();
    assert_eq!(result.unwrap_err().code, "job.cancelled");
    f.server.release.notify_one();
    assert_eq!(f.stats().await, json!({"fileCount":0,"totalBytes":0}));
    assert_eq!(f.resolve("next.webp").await.unwrap()["fromCache"], false);
    assert_eq!(f.stats().await["fileCount"], 1);
}

#[tokio::test]
async fn concurrent_requests_share_one_download_and_clear_cancels_late_writes() {
    let f = Fixture::new(&[SOURCE]).await;
    f.safe(false).await;
    let (a, b, _) = tokio::join!(f.resolve("slow.webp"), f.resolve("slow.webp"), async {
        timeout(Duration::from_secs(3), f.server.started.notified())
            .await
            .unwrap();
        f.server.release.notify_one();
    });
    assert_eq!(a.unwrap()["cachePath"], b.unwrap()["cachePath"]);
    assert_eq!(f.server.paths(), ["/story/slow.webp"]);
    f.clear().await;
    for block in [false, true] {
        let (result, _) = tokio::join!(f.resolve("slow.webp"), async {
            timeout(Duration::from_secs(3), f.server.started.notified())
                .await
                .unwrap();
            if block {
                f.safe(true).await
            } else {
                f.clear().await;
            }
            f.server.release.notify_one();
        });
        assert_eq!(result.unwrap_err().code, "job.cancelled");
        assert_eq!(f.stats().await["fileCount"], 0);
    }
}
