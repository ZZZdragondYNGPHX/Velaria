use super::*;
use hooks::HookResult;
use serde::Deserialize;
use std::time::Instant;

#[derive(Deserialize)]
struct Change {
    key: String,
    #[serde(default)]
    value: Value,
    #[serde(default)]
    remove: bool,
}

impl Change {
    fn value(&self) -> Option<&Value> {
        (!self.remove).then_some(&self.value)
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Output {
    pub(super) result: Value,
    kv: Vec<Change>,
    commit_kv: Vec<Change>,
}

impl Output {
    pub fn delta(emit: String) -> Self {
        Self {
            result: json!({"emit":emit}),
            kv: vec![],
            commit_kv: vec![],
        }
    }
}
#[derive(Clone, PartialEq)]
enum Source {
    Provider {
        id: String,
        updated_at: i64,
        namespace: String,
    },
    ScenarioSnapshot {
        session_id: String,
        namespace: String,
        script_id: String,
        script_asset_id: String,
    },
}

#[derive(Clone, PartialEq)]
pub(super) struct HookVersion {
    pub event: HookEvent,
    source: Source,
}

pub(super) struct Hook {
    definition: LifecycleHook,
    pub version: HookVersion,
}
impl std::ops::Deref for Hook {
    type Target = LifecycleHook;
    fn deref(&self) -> &Self::Target {
        &self.definition
    }
}
impl From<LifecycleHook> for Hook {
    fn from(definition: LifecycleHook) -> Self {
        let version = HookVersion {
            event: definition.event,
            source: Source::Provider {
                id: definition.id.clone(),
                updated_at: definition.updated_at,
                namespace: definition.namespace().to_owned(),
            },
        };
        Self {
            definition,
            version,
        }
    }
}

/// Snapshot hooks never enter providers. Load source bytes only on a worker miss.
pub(super) fn load(
    c: &storage::Connection,
    session: &Session,
    event: Option<HookEvent>,
) -> storage::Result<Vec<Hook>> {
    let mut hooks: Vec<Hook> = templates::hooks(c, event)?
        .into_iter()
        .map(Hook::from)
        .collect();
    let s = &session.scenario_snapshot;
    for h in &s.scripts {
        if event.is_some_and(|e| e != h.event) || h.event == HookEvent::OnQuickAction {
            continue;
        }
        let namespace = s.namespace();
        hooks.push(Hook {
            definition: LifecycleHook {
                id: h.id.clone(),
                name: h.name.clone(),
                event: h.event,
                order: h.order,
                plugin_id: Some(namespace.clone()),
                transport: HookTransport::Script,
                enabled: true,
                ..Default::default()
            },
            version: HookVersion {
                event: h.event,
                source: Source::ScenarioSnapshot {
                    session_id: session.id.clone(),
                    namespace,
                    script_id: h.id.clone(),
                    script_asset_id: h.script_asset_id.clone(),
                },
            },
        });
    }
    hooks.sort_by(|a, b| (a.order, &a.id).cmp(&(b.order, &b.id)));
    Ok(hooks)
}

impl HookVersion {
    pub fn scenario_session(&self) -> Option<&str> {
        match &self.source {
            Source::ScenarioSnapshot { session_id, .. } => Some(session_id),
            Source::Provider { .. } => None,
        }
    }

    pub fn model_slot(&self, c: &storage::Connection, slot: &str) -> storage::Result<String> {
        let Source::Provider { namespace, .. } = &self.source else {
            return Err(Error::invalid("剧本脚本不允许调用模型。").into());
        };
        if !c
            .prepare_cached(
                "SELECT 1 FROM providers p, json_each(p.data,'$.modelSlots') s
             WHERE p.kind='extension' AND p.data->>'pluginId'=? AND s.value->>'id'=?",
            )?
            .exists((namespace, slot))?
        {
            return Err(Error::new("plugin.slot_missing", "插件未声明该模型槽位。").into());
        }
        Ok(format!("plugin:{namespace}:{slot}"))
    }

    pub fn active(&self, c: &storage::Connection) -> storage::Result<bool> {
        match &self.source {
            Source::Provider { id, updated_at, namespace } => {
                plugin_kv::check_plugin_id(namespace)?;
                Ok(c.prepare_cached("SELECT 1 FROM providers WHERE kind='hook' AND id=? AND data->>'enabled'=1 AND data->>'updatedAt'=?")?
                    .exists((id, updated_at))?)
            }
            Source::ScenarioSnapshot { session_id, script_id, script_asset_id, .. } => {
                Ok(c.prepare_cached("SELECT 1 FROM sessions s, json_each(s.scenario_snapshot,'$.scripts') h
                    WHERE s.id=? AND s.deleted_at IS NULL AND h.value->>'id'=? AND h.value->>'scriptAssetId'=? AND h.value->>'event'=?")?
                    .exists((session_id, script_id, script_asset_id, json!(self.event).as_str()))?)
            }
        }
    }

    pub fn authorize(&self, c: &storage::Connection) -> storage::Result<()> {
        plugin_kv::authorize(c)?;
        if !self.active(c)? {
            return Err(Error::invalid("脚本已变更或停用。").into());
        }
        Ok(())
    }
}

#[derive(Default)]
pub(super) struct Pending {
    batches: HashMap<String, Vec<(HookVersion, Vec<Change>)>>,
    rewind_base: HashMap<String, plugin_kv::Entries>,
}

pub(super) struct Staged {
    pub result: Value,
    global: Option<(Vec<Change>, script_vm::Deadline)>,
    commit_kv: Vec<Change>,
}

impl Staged {
    pub fn external(result: Value) -> Self {
        Self {
            result,
            global: None,
            commit_kv: Vec::new(),
        }
    }

    pub async fn save_global(&mut self, task: &Task, hook: &Hook) -> HookResult<()> {
        let Some((kv, deadline)) = self.global.take() else {
            return Ok(());
        };
        let plugin = hook.namespace().to_owned();
        let cancel = task.cancel.clone();
        let version = hook.version.clone();
        let changed = task
            .write(move |c| {
                version.authorize(c)?;
                if cancel.is_cancelled() || Instant::now() >= *deadline.borrow() {
                    return Err(ai::cancelled().into());
                }
                save(c, None, &plugin, kv)
            })
            .await
            .map_err(|_| "无法更新插件存储")?;
        if changed {
            task.bus.publish(Event::PluginKvChanged {
                plugin_id: hook.namespace().to_owned(),
                session_id: None,
            });
        }
        Ok(())
    }

    pub fn accept(self, hook: &Hook, pending: &mut Pending) -> Value {
        if !self.commit_kv.is_empty() {
            pending
                .batches
                .entry(hook.namespace().to_owned())
                .or_default()
                .push((hook.version.clone(), self.commit_kv));
        }
        self.result
    }
}

impl Pending {
    pub fn rewind(c: &storage::Connection, head: &str, hooks: &[Hook]) -> storage::Result<Self> {
        let mut pending = Self::default();
        for hook in hooks {
            if hook.transport == HookTransport::Script
                && !pending.rewind_base.contains_key(hook.namespace())
            {
                let base = plugin_kv::read(c, Some(head), hook.namespace(), None)?;
                pending
                    .rewind_base
                    .insert(hook.namespace().to_owned(), base);
            }
        }
        Ok(pending)
    }

    // A body retry reuses the director plan but discards writes from the failed attempt.
    pub fn retain_director(&mut self) {
        self.batches.retain(|_, batches| {
            batches.retain(|(version, _)| {
                matches!(
                    version.event,
                    HookEvent::BeforeDirector | HookEvent::AfterDirector
                )
            });
            !batches.is_empty()
        });
    }

    pub fn is_empty(&self) -> bool {
        self.batches.is_empty()
    }
    pub async fn save_notice(
        self,
        task: &Task,
        trace: &Trace,
        sid: String,
        branch: String,
        head: String,
    ) -> Result<()> {
        if self.batches.is_empty() {
            return Ok(());
        }
        let cancel = task.cancel.clone();
        let session_id = sid.clone();
        let trace = trace.clone();
        let plugins = task
            .write(move |c| {
                let s = story::get(c, &sid)?;
                if cancel.is_cancelled()
                    || s.active_branch_ref_id != branch
                    || story::head(c, &s)? != head
                    || providers::settings::<AppSettings>(c, "app")?.safe_mode
                {
                    return Ok(Vec::new());
                }
                // An unshared HEAD can change in place. Check the entire write set
                // before creating a writable revision or applying any batch.
                for (plugin, batches) in &self.batches {
                    let current = plugin_kv::read(c, Some(&head), plugin, None)?;
                    let base = self.rewind_base.get(plugin);
                    if batches
                        .iter()
                        .flat_map(|(_, changes)| changes)
                        .any(|change| {
                            base.is_none_or(|base| {
                                base.get(&change.key) != current.get(&change.key)
                            })
                        })
                    {
                        trace.record(
                            DevLogLevel::Warn,
                            "on_rewind 局内存储已变更，跳过整批写入",
                            None,
                        );
                        return Ok(Vec::new());
                    }
                }
                self.save(c, &plugin_kv::writable_head(c, &s)?)
            })
            .await?;
        task.bus.commit_kv_changed(&session_id, plugins);
        Ok(())
    }

    pub fn save(self, c: &storage::Connection, head: &str) -> storage::Result<Vec<String>> {
        let mut plugins = Vec::new();
        if self.batches.is_empty() || providers::settings::<AppSettings>(c, "app")?.safe_mode {
            return Ok(plugins);
        }
        for (plugin, changes) in self.batches {
            let mut changed = false;
            for (version, batch) in changes {
                if version.active(c)? {
                    changed |= save(c, Some(head), &plugin, batch)?;
                }
            }
            if changed {
                plugins.push(plugin);
            }
        }
        Ok(plugins)
    }
}

fn save(
    c: &storage::Connection,
    head: Option<&str>,
    plugin: &str,
    changes: Vec<Change>,
) -> storage::Result<bool> {
    let mut changed = false;
    for change in changes {
        changed |= plugin_kv::write(c, head, plugin, &change.key, change.value())?;
    }
    Ok(changed)
}

#[derive(Default)]
pub(super) struct WorkerPool(std::sync::Mutex<Idle>);

#[derive(Default)]
struct Idle {
    generation: u64,
    workers: Vec<script_vm::Worker>,
}

impl WorkerPool {
    pub fn generation(&self) -> u64 {
        self.0.lock().unwrap().generation
    }

    pub fn clear(&self) {
        let mut idle = self.0.lock().unwrap();
        idle.generation += 1;
        idle.workers.clear();
    }

    pub fn clear_session(&self, session_id: &str) {
        let mut idle = self.0.lock().unwrap();
        idle.generation += 1;
        idle.workers.retain(|w| w.session_id != session_id);
    }
}

// Only the compiled worker is pooled. Each checkout starts a new Script, so even
// concurrent turns with identical revisions and pending counts reload their own head.
pub(super) async fn run_once(
    task: &Task,
    (session_id, head): (&str, &str),
    hook: &Hook,
    event: &Value,
    pending: &mut Pending,
    deadline: script_vm::Deadline,
) -> HookResult<Staged> {
    let worker = {
        let mut idle = task.workers.0.lock().unwrap();
        if idle.generation == task.worker_generation {
            let index = idle
                .workers
                .iter()
                .rposition(|w| w.matches(hook, session_id));
            index.map(|i| idle.workers.remove(i))
        } else {
            None
        }
    };
    let mut script = Script {
        worker,
        snapshot: None,
    };
    let result = run(
        task,
        (session_id, head),
        hook,
        event,
        pending,
        deadline.clone(),
        &mut script,
    )
    .await?;
    let mut idle = task.workers.0.lock().unwrap();
    if task.worker_generation == idle.generation
        && !task.cancel.is_cancelled()
        && Instant::now() < *deadline.borrow()
    {
        if idle.workers.len() == 16 {
            idle.workers.remove(0);
        }
        idle.workers.push(script.worker.unwrap());
    }
    Ok(result)
}

#[derive(Default)]
pub(super) struct Script {
    worker: Option<script_vm::Worker>,
    snapshot: Option<((u64, usize), String)>,
}
pub(super) async fn run(
    task: &Task,
    (session_id, head): (&str, &str),
    hook: &Hook,
    event: &Value,
    pending: &mut Pending,
    deadline: script_vm::Deadline,
    script: &mut Script,
) -> HookResult<Staged> {
    if hook.script.len() > HOOK_LIMIT {
        return Err("脚本超过 2 MiB".into());
    }
    // Reuse the sandbox and its KV and asset snapshots between deltas. Re-authorize
    // and refresh after any database write or a staged commit KV change.
    task.current().map_err(|_| "本轮已失效")?;
    let revision = (
        task.db.write_revision(),
        pending.batches.get(hook.namespace()).map_or(0, Vec::len),
    );
    let input = if script
        .snapshot
        .as_ref()
        .is_some_and(|(saved, commit)| *saved == revision && commit == head)
    {
        serde_json::to_string(&(event,)).map_err(|_| "脚本输入无效")?
    } else {
        let plugin = hook.namespace().to_owned();
        let commit = head.to_owned();
        let base = pending.rewind_base.get(&plugin).cloned();
        let version = hook.version.clone();
        let owned = hook
            .plugin_id
            .as_ref()
            .is_some_and(|id| !id.trim().is_empty());
        let (global, mut local, assets, names) = task
            .db
            .read(move |c| {
                version.authorize(c)?;
                let local = match base {
                    Some(entries) => entries,
                    None => plugin_kv::read(c, Some(&commit), &plugin, None)?,
                };
                if let Some(sid) = version.scenario_session() {
                    let snapshot = story::get(c, sid)?.scenario_snapshot;
                    let names: Vec<_> = snapshot.data_assets.into_iter().map(|a| a.name).collect();
                    let ids: Vec<_> = snapshot
                        .ui_assets
                        .into_iter()
                        .map(|a| a.image_asset_id)
                        .collect();
                    Ok((plugin_kv::Entries::new(), local, Some(ids), Some(names)))
                } else {
                    Ok((
                        plugin_kv::read(c, None, &plugin, None)?,
                        local,
                        owned
                            .then(|| storage::plugins::asset_ids(c, &plugin))
                            .transpose()?,
                        None,
                    ))
                }
            })
            .await
            .map_err(|_| "无法读取插件存储")?;
        if let Some(changes) = pending.batches.get(hook.namespace()) {
            for change in changes.iter().flat_map(|(_, batch)| batch) {
                if let Some(value) = change.value() {
                    local.insert(change.key.clone(), value.clone());
                } else {
                    local.remove(&change.key);
                }
            }
        }
        script.snapshot = Some((revision, head.to_owned()));
        serde_json::to_string(&(event, global, &local, assets, names))
            .map_err(|_| "脚本输入无效")?
    };
    if script.worker.is_none() {
        let source = match &hook.version.source {
            Source::Provider { .. } => hook.script.clone(),
            Source::ScenarioSnapshot {
                script_asset_id, ..
            } => {
                let key = script_asset_id.clone();
                let (mime, bytes) = task
                    .db
                    .read(move |c| assets::bytes(c, &key))
                    .await
                    .map_err(|_| "无法读取剧本脚本")?;
                if mime != "text/javascript" || bytes.len() > HOOK_LIMIT {
                    return Err("剧本脚本类型或大小无效".into());
                }
                String::from_utf8(bytes).map_err(|_| "脚本必须为 UTF-8")?
            }
        };
        script.worker = Some(script_vm::Worker::new(hook, session_id, source)?);
    }
    let worker = script.worker.as_ref().unwrap();
    let Output {
        result,
        kv,
        commit_kv,
    } = worker.call(task, input, deadline.clone()).await?;
    if !result.is_object() {
        return Err("输出需要 JSON 对象".into());
    }
    hooks::check_result(hook.event, &result)?;
    if event["isPreview"] == true && (!kv.is_empty() || !commit_kv.is_empty()) {
        return Err("试戏预审期间插件存储只读".into());
    }
    if hook.event == HookEvent::OnError && !commit_kv.is_empty() {
        return Err("on_error 的 commitKv 只读".into());
    }
    if head.is_empty() && !commit_kv.is_empty() {
        return Err("写入分支存储需要会话".into());
    }
    for change in kv.iter().chain(&commit_kv) {
        plugin_kv::validate(hook.namespace(), &change.key, change.value())
            .map_err(|_| "插件存储键无效或值超过 256 KiB")?;
    }
    if !kv.is_empty() && hook.version.scenario_session().is_some() {
        return Err("剧本脚本不允许写入全局存储".into());
    }
    let mut staged = Staged {
        result,
        global: (!kv.is_empty()).then_some((kv, deadline)),
        commit_kv,
    };
    // Request hooks still need the caller's message, tools and patch validation.
    if hook.event != HookEvent::BeforeLlmRequest {
        staged.save_global(task, hook).await?;
    }
    Ok(staged)
}

#[cfg(test)]
mod tests {
    use super::*;

    async fn rewind_fixture() -> (Task, Session, String, Hook) {
        let engine = Engine::open(":memory:".into()).await.unwrap();
        let task = engine.task().await;
        let (session, head, hook) = task.write(|c| {
            providers::configure(c, "app", AppSettings { safe_mode: false, ..Default::default() })?;
            let script = assets::put(c, "text/javascript", br#"(e,a)=>{
                a.commitKv.set("marker",true);
                a.commitKv.set("bag",(a.commitKv.get("bag")||0)+1);
                return {};
            }"#, false)?;
            let session = story::create(c, serde_json::from_value(json!({
                "type":"create_session","inlineScenario":{"title":"测试","openings":["开始"],
                "scripts":[{"id":"rewind","name":"回退","event":"on_rewind","scriptAssetId":script.id}]}
            }))?)?;
            let head = story::head(c, &session)?;
            let hook = load(c, &session, Some(HookEvent::OnRewind))?.pop().unwrap();
            Ok((session, head, hook))
        }).await.unwrap();
        (task, session, head, hook)
    }

    async fn delayed(task: &Task, session: &Session, head: &str, hook: &Hook) -> Pending {
        let s = session.clone();
        let mut pending = task
            .db
            .read(move |c| {
                Pending::rewind(
                    c,
                    &story::head(c, &s)?,
                    &load(c, &s, Some(HookEvent::OnRewind))?,
                )
            })
            .await
            .unwrap();
        hooks::run(
            hook,
            json!({"event":"on_rewind"}),
            &task.engine.trace(Category::System, id()),
            task,
            (&session.id, head),
            &mut pending,
        )
        .await
        .unwrap()
        .unwrap()
        .accept(hook, &mut pending);
        assert!(!pending.is_empty());
        pending
    }

    #[tokio::test]
    async fn delayed_rewind_checks_the_whole_write_set_on_the_same_head() {
        let (task, session, head, hook) = rewind_fixture().await;
        let trace = task.engine.trace(Category::System, id());
        for key in ["bag", "other"] {
            let pending = delayed(&task, &session, &head, &hook).await;
            let state = task
                .engine
                .command(
                    serde_json::from_value(json!({
                        "type":"commit_scenario_state","sessionId":session.id,
                        "kvPatch":[{"key":key,"value":7}]
                    }))
                    .unwrap(),
                )
                .await
                .unwrap();
            assert_eq!(state["headCommitId"], head);
            pending
                .save_notice(
                    &task,
                    &trace,
                    session.id.clone(),
                    session.active_branch_ref_id.clone(),
                    head.clone(),
                )
                .await
                .unwrap();
            let s = session.clone();
            let (current, entries) = task
                .db
                .read(move |c| Ok((story::head(c, &s)?, plugin_kv::list_scenario(c, &s)?)))
                .await
                .unwrap();
            assert_eq!(current, head);
            if key == "bag" {
                assert_eq!(json!(entries), json!([{"key":"bag","value":7}]));
            } else {
                assert_eq!(
                    json!(entries),
                    json!([{"key":"bag","value":8},{"key":"marker","value":true},{"key":"other","value":7}])
                );
            }
        }
    }

    #[tokio::test]
    async fn delayed_notice_does_not_follow_a_branch_switch_or_a_new_head() {
        let (task, s, head, hook) = rewind_fixture().await;
        let trace = task.engine.trace(Category::System, id());
        let first = delayed(&task, &s, &head, &hook).await;
        let second = delayed(&task, &s, &head, &hook).await;
        let session = s.clone();
        task.write(move |c| {
            let node = story::latest(c, &session, None)?;
            story::fork(c, session, &node.id, "旁支".into())?;
            Ok(())
        })
        .await
        .unwrap();
        first
            .save_notice(
                &task,
                &trace,
                s.id.clone(),
                s.active_branch_ref_id.clone(),
                head.clone(),
            )
            .await
            .unwrap();
        let session = s.clone();
        task.write(move |c| {
            let s = story::switch(c, story::get(c, &session.id)?, session.active_branch_ref_id)?;
            story::append(c, &s, StoryRole::User, "新楼".into(), None, None)?;
            Ok(())
        })
        .await
        .unwrap();
        second
            .save_notice(&task, &trace, s.id, s.active_branch_ref_id, head)
            .await
            .unwrap();
        assert!(
            !task
                .db
                .read(|c| Ok(c.prepare("SELECT 1 FROM commit_plugin_kv")?.exists([])?))
                .await
                .unwrap()
        );
    }
}
