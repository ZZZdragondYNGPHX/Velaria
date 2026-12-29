//! The CLI and runtime share the same offline validation and directory format.
use super::*;
use std::{collections::HashSet, path::Path};
use std::{fs::File, io::Write, time::Duration};
use storage::package::Reader;
use storage::plugins as store;
pub(super) mod directory;
pub use directory::{load, pack, unpack};

use store::{PLUGIN_FORMAT, PluginPack, identifier};
fn validate(pack: &mut PluginPack) -> Result<()> {
    identifier(&pack.plugin_id)?;
    if pack.format != PLUGIN_FORMAT || pack.name.trim().is_empty() || pack.version.trim().is_empty()
    {
        return Err(Error::invalid("插件格式、名称、版本或入口无效。"));
    }
    if let Some(raw) = &pack.update_url {
        store::update_url(raw)?;
    }
    let mut ids: HashSet<_> = pack.assets.iter().map(|a| &a.id).collect();
    if let Some(e) = &mut pack.extension {
        let actions_only = e.entry_html.is_empty()
            && (!e.quick_actions.is_empty() || !e.model_slots.is_empty())
            && !pack.hooks.is_empty();
        pack.model_slots.append(&mut e.model_slots);
        pack.quick_actions.append(&mut e.quick_actions);
        if e.id.is_empty() {
            e.id = pack.plugin_id.clone();
        }
        identifier(&e.id)?;
        if !e.plugin_id.is_empty() && e.plugin_id != pack.plugin_id {
            return Err(Error::invalid("界面归属不符。"));
        }
        if (!actions_only && e.entry_html.trim().is_empty()) || e.entry_html.len() > 4 << 20 {
            return Err(Error::invalid("扩展入口 HTML 不能为空且不能超过 4 MiB。"));
        }
        if let Some(raw) = &e.update_url {
            store::update_url(raw)?;
        }
        if e.asset_ids.len() != ids.len() || e.asset_ids.iter().any(|id| !ids.remove(id)) {
            return Err(Error::invalid("插件资产引用不匹配。"));
        }
        e.plugin_id = pack.plugin_id.clone();
        e.dev_dir = None;
        if actions_only {
            pack.extension = None;
        }
    }
    store::validate_model_slots(&pack.model_slots)?;
    store::validate_actions(&pack.quick_actions, pack.extension.is_some())?;
    if pack
        .quick_actions
        .iter()
        .any(|a| a.kind == QuickActionKind::RunAction)
        && !pack
            .hooks
            .iter()
            .any(|h| h.event == HookEvent::OnQuickAction && h.transport == HookTransport::Script)
    {
        return Err(Error::invalid(
            "声明 run_action 快捷动作的插件必须包含 on_quick_action 脚本 Hook",
        ));
    }
    if pack.extension.is_none() && pack.hooks.is_empty() {
        return Err(Error::invalid("插件缺少入口。"));
    }
    let mut hooks = HashSet::new();
    for h in &mut pack.hooks {
        identifier(&h.id)?;
        if !hooks.insert(&h.id)
            || h.plugin_id
                .as_ref()
                .is_some_and(|id| !id.is_empty() && id != &pack.plugin_id)
        {
            return Err(Error::invalid("Hook 标识重复或插件归属不符。"));
        }
        h.plugin_id = Some(pack.plugin_id.clone());
        if h.name.is_empty() {
            h.name = h.id.clone();
        }
        storage::templates::validate_hook(h)?;
        h.timeout_ms = h.effective_timeout_ms();
        if h.transport == HookTransport::Script {
            storage::script::check(&h.script)
                .map_err(|reason| Error::invalid(format!("Hook {} {reason}。", h.id)))?;
        }
    }
    Ok(())
}

fn comparable(h: &LifecycleHook) -> Value {
    let mut value = json!(h);
    let fields = value.as_object_mut().unwrap();
    for key in ["enabled", "createdAt", "updatedAt", "pluginId"] {
        fields.remove(key);
    }
    value
}
fn version_numbers(version: &str) -> Option<Vec<u64>> {
    version
        .trim_start_matches('v')
        .split('.')
        .map(|n| n.parse().ok())
        .collect()
}
async fn fetch(url: String) -> Result<Vec<u8>> {
    let (status, _, bytes) =
        request_url::send_raw(url, None, Default::default(), None, Some(15000), 8 << 20).await?;
    if !(200..300).contains(&status) {
        return Err(Error::new("plugin.update", "更新服务未返回可用的插件包。"));
    }
    Ok(bytes)
}

const TTL: Duration = Duration::from_secs(600);
#[derive(Default)]
pub(super) struct Updates {
    seq: u64,
    checking: HashMap<String, u64>,
    staged: HashMap<String, Staged>,
}
struct Staged {
    token: String,
    file: File,
    expires: tokio::time::Instant,
    version: String,
    url: String,
    epoch: u64,
}
impl Engine {
    pub(super) async fn finish_update(
        &self,
        key: String,
        token: String,
        apply: bool,
    ) -> Result<Value> {
        let invalid = || Error::invalid("更新凭证已失效，请重新检查。");
        let stage = {
            let mut updates = self.plugin_updates.lock().await;
            let entries = &mut updates.staged;
            if entries.get(&key).is_none_or(|s| s.token != token) {
                return Err(invalid());
            }
            entries.remove(&key).unwrap()
        };
        if !apply {
            return Ok(Value::Null);
        }
        let task = self.task().await;
        if stage.expires <= tokio::time::Instant::now() || stage.epoch != task.epoch {
            return Err(invalid());
        }
        task.write(move |c| {
            plugin_kv::authorize(c)?;
            let (current, _, _) = store::details(c, &key)?;
            if current.version != stage.version || current.update_url.as_ref() != Some(&stage.url) {
                return Err(invalid().into());
            }
            let pack = directory::archive(Reader::new(stage.file)?, Some(c))?;
            if pack.plugin_id != key {
                return Err(invalid().into());
            }
            Ok(json!(store::import(c, pack, true, None)?))
        })
        .await
    }
    pub(super) async fn quick_action(
        &self,
        plugin_id: String,
        action_id: String,
        session_id: Option<String>,
    ) -> Result<Value> {
        let task = self.task().await;
        let trace = self.trace(Category::System, id());
        let (hooks, input, target) = task
            .db
            .read(move |c| {
                plugin_kv::authorize(c)?;
                let (summary, _, mut hooks) = store::details(c, &plugin_id)?;
                if !summary.enabled {
                    return Err(Error::invalid("请先启用插件。").into());
                }
                let action = summary
                    .quick_actions
                    .iter()
                    .find(|a| a.id == action_id && a.kind == QuickActionKind::RunAction)
                    .ok_or_else(|| Error::invalid("没有可执行的快捷动作。"))?;
                hooks.retain(|h| {
                    h.enabled
                        && h.event == HookEvent::OnQuickAction
                        && h.transport == HookTransport::Script
                });
                if hooks.is_empty() {
                    return Err(Error::invalid("未启用快捷动作脚本。").into());
                }
                let input = json!({
                    "event": HookEvent::OnQuickAction, "pluginId": plugin_id,
                    "actionId": action_id, "payload": action.payload, "sessionId": session_id
                });
                let target = if let Some(sid) = session_id {
                    let session = story::get(c, &sid)?;
                    let head = story::head(c, &session)?;
                    Some((session, head))
                } else {
                    None
                };
                Ok((hooks, input, target))
            })
            .await?;
        let mut result = QuickActionResult::default();
        let mut pending = script_host::Pending::default();
        let scope = target
            .as_ref()
            .map_or(("", ""), |(s, head)| (s.id.as_str(), head.as_str()));
        for hook in hooks {
            let hook = script_host::Hook::from(hook);
            let output = hooks::run(&hook, input.clone(), &trace, &task, scope, &mut pending)
                .await?
                .ok_or_else(|| {
                    Error::new(
                        "plugin.action",
                        "快捷动作执行失败或已停用，请查看开发日志。",
                    )
                })?
                .accept(&hook, &mut pending);
            for (key, dest) in [
                ("notice", &mut result.notice),
                ("fillDraft", &mut result.fill_draft),
                ("sendAction", &mut result.send_action),
            ] {
                if let Some(text) = output[key].as_str() {
                    *dest = Some(text.to_owned());
                }
            }
            if let Some(open) = output["openPanel"].as_bool() {
                result.open_panel = open;
            }
        }
        if let Some((session, head)) = target
            && !pending.is_empty()
        {
            let jobs = self.jobs.clone();
            let sid = session.id.clone();
            let plugins = task
                .write(move |c| {
                    plugin_kv::authorize(c)?;
                    if jobs.lock().unwrap().contains_key(&session.id) {
                        return Err(Error::new(
                            "generation.busy",
                            "当前会话正在生成回复，请等待完成后再修改局内状态",
                        )
                        .into());
                    }
                    let s = story::current(c, &session, &head)?;
                    pending.save(c, &plugin_kv::writable_head(c, &s)?)
                })
                .await?;
            task.bus.commit_kv_changed(&sid, plugins);
        }
        Ok(json!(result))
    }
    pub(super) async fn reload_plugin(
        &self,
        key: Option<String>,
        dir: String,
        replace: bool,
    ) -> Result<Value> {
        if let Some(plugin) = &key {
            plugin_kv::check_plugin_id(plugin)?;
        }
        self.db.read(plugin_kv::authorize).await?;
        if cfg!(target_os = "android") {
            return Err(Error::new(
                "plugin.unsupported",
                "Android 不支持从开发目录重载插件。",
            ));
        }
        self.db
            .write(move |c| {
                let pack = directory::project(Path::new(&dir), Some(c))?;
                if key.as_ref().is_some_and(|id| id != &pack.plugin_id) {
                    return Err(Error::invalid("开发目录的插件标识不匹配。").into());
                }
                Ok(json!(store::import(
                    c,
                    pack,
                    key.is_some() || replace,
                    Some(dir)
                )?))
            })
            .await
    }
    pub(super) async fn check_plugin(&self, key: String) -> Result<Value> {
        self.preview(key, fetch).await.map(|p| json!(p))
    }
    async fn preview<F: Future<Output = Result<Vec<u8>>>>(
        &self,
        key: String,
        download: impl FnOnce(String) -> F,
    ) -> Result<PluginUpdatePreview> {
        let seq = {
            let mut updates = self.plugin_updates.lock().await;
            updates.seq += 1;
            let seq = updates.seq;
            updates.checking.insert(key.clone(), seq);
            updates.staged.remove(&key);
            seq
        };
        let epoch = self.restore_epoch.load(Ordering::Acquire);
        let result = self.download_preview(key.clone(), download).await;
        let mut updates = self.plugin_updates.lock().await;
        if updates.checking.get(&key) != Some(&seq) {
            return Err(Error::new("plugin.superseded", "已发起新的更新检查。"));
        }
        updates.checking.remove(&key);
        let (mut preview, file) = result?;
        let Some(file) = file else {
            return Ok(preview);
        };
        preview.staged_token = id();
        let expires = tokio::time::Instant::now() + TTL;
        updates.staged.insert(
            key.clone(),
            Staged {
                token: preview.staged_token.clone(),
                file,
                expires,
                version: preview.current_version.clone(),
                url: preview.update_url.clone(),
                epoch,
            },
        );
        let weak = Arc::downgrade(&self.plugin_updates);
        tokio::spawn(async move {
            tokio::time::sleep_until(expires).await;
            if let Some(updates) = weak.upgrade() {
                let mut updates = updates.lock().await;
                if updates
                    .staged
                    .get(&key)
                    .is_some_and(|s| s.expires <= tokio::time::Instant::now())
                {
                    updates.staged.remove(&key);
                }
            }
        });
        Ok(preview)
    }

    async fn download_preview<F: Future<Output = Result<Vec<u8>>>>(
        &self,
        key: String,
        download: impl FnOnce(String) -> F,
    ) -> Result<(PluginUpdatePreview, Option<File>)> {
        let (current, extension, hooks) = self
            .db
            .read(move |c| {
                plugin_kv::authorize(c)?;
                store::details(c, &key)
            })
            .await?;
        let update_url = current
            .update_url
            .ok_or_else(|| Error::invalid("未设置更新地址。"))?;
        let host = store::update_url(&update_url)?
            .host_str()
            .unwrap()
            .to_owned();
        let raw = download(update_url.clone()).await?;
        let dir = self.stage_dir.clone();
        let version = current.version.clone();
        let (pack, file) = tokio::task::spawn_blocking(move || -> storage::Result<_> {
            let pack = directory::archive(Reader::new(std::io::Cursor::new(&raw))?, None)?;
            if pack.plugin_id != current.plugin_id {
                return Err(Error::new("plugin.mismatch", "更新包的插件标识不匹配。").into());
            }
            if pack.version == version {
                return Ok((pack, None));
            }
            let mut file = tempfile::tempfile_in(dir)?;
            file.write_all(&raw)?;
            Ok((pack, Some(file)))
        })
        .await
        .map_err(|_| Error::invalid("插件校验未完成。"))??;
        let mut added_hooks = vec![];
        let mut changed_hooks = vec![];
        for next in &pack.hooks {
            match hooks.iter().find(|h| h.id == next.id) {
                None => added_hooks.push(next.id.clone()),
                Some(old) if comparable(old) != comparable(next) => {
                    changed_hooks.push(next.id.clone())
                }
                _ => (),
            }
        }
        let removed_hooks = hooks
            .into_iter()
            .filter(|h| !pack.hooks.iter().any(|v| v.id == h.id))
            .map(|h| h.id)
            .collect();
        fn ui(e: &ExtensionPack) -> (&str, ExtensionSlot, &str) {
            (&e.id, e.slot, &e.entry_html)
        }
        let ui_changed = extension
            .as_ref()
            .filter(|e| !e.entry_html.is_empty())
            .map(ui)
            != pack.extension.as_ref().map(ui)
            || json!(current.model_slots) != json!(pack.model_slots)
            || json!(current.quick_actions) != json!(pack.quick_actions);
        let assets_changed = extension
            .iter()
            .flat_map(|e| &e.asset_ids)
            .ne(pack.assets.iter().map(|a| &a.id));
        Ok((
            PluginUpdatePreview {
                ui_changed,
                assets_changed,
                next_update_url: pack.update_url.clone(),
                downgrade: version_numbers(&pack.version)
                    .zip(version_numbers(&current.version))
                    .is_some_and(|(next, old)| next < old),
                staged_token: String::new(),
                plugin_id: pack.plugin_id,
                name: pack.name,
                has_update: file.is_some(),
                current_version: current.version,
                latest_version: pack.version,
                update_url,
                host,
                description: pack.description,
                added_hooks,
                removed_hooks,
                changed_hooks,
            },
            file,
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    #[tokio::test]
    async fn newer_plugin_check_wins_and_unchanged_version_skips_staging() {
        let mut engine = Engine::open(":memory:".into()).await.unwrap();
        engine
            .command(
                serde_json::from_value(
                    json!({"type":"put_app_settings","value":{"safeMode":false}}),
                )
                .unwrap(),
            )
            .await
            .unwrap();
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("demo.velaplugin");
        let build = |version: &str| {
            let p: PluginPack = serde_json::from_value(json!({
                "format":PLUGIN_FORMAT,"name":"Test","version":version,"pluginId":"demo",
                "updateUrl":"https://example.test/plugin","extension":{"entryHtml":"<main/>"}
            }))
            .unwrap();
            directory::export(&backup::workspace().unwrap(), p, path.to_str().unwrap()).unwrap();
            std::fs::read(&path).unwrap()
        };
        let installed = build("1");
        engine
            .command(Command::ImportPluginPackage {
                path: path.to_str().unwrap().into(),
            })
            .await
            .unwrap();
        let mut latest = String::new();
        let stale = engine
            .preview("demo".into(), |_| async {
                latest = engine
                    .preview("demo".into(), |_| async { Ok(build("3")) })
                    .await?
                    .staged_token;
                Ok(build("2"))
            })
            .await
            .unwrap_err();
        assert_eq!(stale.code, "plugin.superseded");
        assert!(!latest.is_empty());
        assert_eq!(
            engine.plugin_updates.lock().await.staged["demo"].token,
            latest
        );

        // An unavailable staging directory must not affect a same-version check.
        engine.stage_dir = dir.path().join("missing");
        let same = engine
            .preview("demo".into(), |_| async { Ok(installed) })
            .await
            .unwrap();
        assert!(!same.has_update);
        assert!(same.staged_token.is_empty());
        let updates = engine.plugin_updates.lock().await;
        assert!(updates.staged.is_empty() && updates.checking.is_empty());
    }

    #[tokio::test]
    async fn explicit_update_download_is_preview_only_and_rejects_substitution() {
        let engine = Engine::open(":memory:".into()).await.unwrap();
        engine
            .command(
                serde_json::from_value(
                    json!({"type":"put_app_settings","value":{"safeMode":false}}),
                )
                .unwrap(),
            )
            .await
            .unwrap();
        let hook = |id: &str| json!({"id":id,"transport":"script","script":"e=>({})"});
        let mut package = json!({"format":PLUGIN_FORMAT,"name":"Test","version":"1","pluginId":"demo",
            "updateUrl":"https://example.test/plugin","hooks":[hook("changed"),hook("remove")]});
        let dir = tempfile::tempdir().unwrap();
        let path = dir
            .path()
            .join("demo.velaplugin")
            .to_str()
            .unwrap()
            .to_owned();
        let build = |doc: &Value| {
            let p: PluginPack = serde_json::from_value(doc.clone()).unwrap();
            directory::export(&backup::workspace().unwrap(), p, &path).unwrap();
            std::fs::read(&path).unwrap()
        };
        build(&package);
        let result = engine
            .command(Command::ImportPluginPackage { path: path.clone() })
            .await
            .unwrap();
        assert_eq!(result["enabled"], false);
        assert_eq!(result["hasUi"], false);
        assert_eq!(
            engine
                .query(Query::ListExtensions {
                    page: Default::default()
                })
                .await
                .unwrap(),
            json!([])
        );
        package["version"] = json!("2");
        package["hooks"][0]["script"] = json!("e=>({emit:'ok'})");
        package["hooks"][1] = hook("new");
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let local = format!("http://{}", listener.local_addr().unwrap());
        let raw = build(&package);
        let server = tokio::spawn(async move {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut buffer = [0; 4096];
            let n = socket.read(&mut buffer).await.unwrap();
            let headers = String::from_utf8_lossy(&buffer[..n]).to_ascii_lowercase();
            assert!(!headers.contains("authorization"));
            socket
                .write_all(
                    format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n", raw.len()).as_bytes(),
                )
                .await
                .unwrap();
            socket.write_all(&raw).await.unwrap();
        });
        let preview = engine
            .preview("demo".into(), |url| {
                assert_eq!(url, "https://example.test/plugin");
                fetch(local)
            })
            .await
            .unwrap();
        server.await.unwrap();
        assert_eq!(preview.host, "example.test");
        assert!(preview.has_update);
        assert_eq!(preview.changed_hooks, ["changed"]);
        assert_eq!(preview.added_hooks, ["new"]);
        assert_eq!(preview.removed_hooks, ["remove"]);
        assert_eq!(
            engine.query(Query::ListPlugins).await.unwrap()[0]["version"],
            "1"
        );
        let stale = preview.staged_token;
        package["version"] = json!("0.9.9");
        package["updateUrl"] = json!("https://updates.example/test");
        package["extension"] = json!({"entryHtml":"<main/>"});
        let preview = engine
            .preview("demo".into(), |_| async { Ok(build(&package)) })
            .await
            .unwrap();
        assert!(preview.ui_changed && preview.downgrade && !preview.assets_changed);
        assert_eq!(
            preview.next_update_url.as_deref(),
            Some("https://updates.example/test")
        );
        let apply = |staged_token| Command::ApplyPluginUpdate {
            plugin_id: "demo".into(),
            staged_token,
        };
        assert!(engine.command(apply(stale)).await.is_err());
        assert!(engine.command(apply(path.clone())).await.is_err());
        let token = preview.staged_token;
        engine
            .command(Command::CancelPluginUpdate {
                plugin_id: "demo".into(),
                staged_token: token.clone(),
            })
            .await
            .unwrap();
        assert!(engine.command(apply(token)).await.is_err());
        let next = engine
            .preview("demo".into(), |_| async { Ok(build(&package)) })
            .await
            .unwrap();
        engine
            .plugin_updates
            .lock()
            .await
            .staged
            .get_mut("demo")
            .unwrap()
            .expires = tokio::time::Instant::now();
        assert!(engine.command(apply(next.staged_token)).await.is_err());
        let next = engine
            .preview("demo".into(), |_| async { Ok(build(&package)) })
            .await
            .unwrap();
        assert_eq!(
            engine
                .command(apply(next.staged_token.clone()))
                .await
                .unwrap()["version"],
            "0.9.9"
        );
        assert!(engine.command(apply(next.staged_token)).await.is_err());
        package["pluginId"] = json!("forged");
        assert_eq!(
            engine
                .preview("demo".into(), |_| async { Ok(build(&package)) })
                .await
                .unwrap_err()
                .code,
            "plugin.mismatch"
        );
    }
}
