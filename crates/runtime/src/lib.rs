use ai::{PlatformSecrets, SecretStore};
use api::*;
use base64::{Engine as _, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, HashMap},
    sync::{
        Arc,
        atomic::{AtomicU64, Ordering},
    },
};
use storage::{
    Database, assets, backup, cognition, plugin_kv, projection, providers, search, story, templates,
};
use tokio::sync::Mutex;
use tokio_util::sync::CancellationToken;

mod agent_tools;
mod app_update;
mod chat;
mod cocreator;
mod dev_log;
mod director;
mod hooks;
mod image_writer;
mod lan_sync;
mod media;
mod memory;
pub mod plugins;
mod remote_media;
mod request_url;
mod script_host;
mod script_vm;
mod snapshots;
mod stream_bus;
mod voice_director;
mod world;
use DevLogCategory as Category;
use dev_log::Trace;

#[derive(Clone)]
struct Task {
    engine: Arc<Engine>,
    llm_calls: Arc<AtomicU64>,
    worker_generation: u64,
    bus: Arc<stream_bus::StreamBus>,
    db: Database,
    workers: Arc<script_host::WorkerPool>,
    restore_epoch: Arc<AtomicU64>,
    epoch: u64,
    cancel: CancellationToken,
}

impl Task {
    fn current(&self) -> Result<()> {
        if self.restore_epoch.load(Ordering::Acquire) != self.epoch {
            return Err(ai::cancelled());
        }
        Ok(())
    }

    // The writer queue also serializes restore. A check before queueing would
    // miss a restore that wins the race while this write waits for its turn.
    async fn write<T: Send + 'static>(
        &self,
        work: impl FnOnce(&storage::Connection) -> storage::Result<T> + Send + 'static,
    ) -> Result<T> {
        let epoch = self.epoch;
        let current = self.restore_epoch.clone();
        self.db
            .write(move |c| {
                if current.load(Ordering::Acquire) != epoch {
                    return Err(ai::cancelled().into());
                }
                work(c)
            })
            .await
    }
}

struct Job {
    regenerate: bool,
    info: ActiveTask,
    cancel: CancellationToken,
}
type Jobs = HashMap<String, Job>;

struct Registration {
    engine: Engine,
    key: String,
    task_id: String,
}
impl Drop for Registration {
    fn drop(&mut self) {
        let mut jobs = self.engine.jobs.lock().unwrap();
        if jobs
            .get(&self.key)
            .is_some_and(|job| job.info.task_id == self.task_id)
        {
            jobs.remove(&self.key);
            self.engine.tasks_changed(&jobs);
        }
    }
}
#[derive(Clone)]
pub struct Engine {
    db: Database,
    plugin_updates: Arc<Mutex<plugins::Updates>>,
    stage_dir: std::path::PathBuf,
    remote_media: Arc<remote_media::Cache>,
    in_flight_assets: media::AssetCounts,
    workers: Arc<script_host::WorkerPool>,
    restore_epoch: Arc<AtomicU64>,
    background: Arc<Mutex<CancellationToken>>,
    secrets: Arc<dyn SecretStore>,
    last_image_request: Arc<Mutex<Option<tokio::time::Instant>>>,
    lan: Arc<Mutex<Option<lan_sync::Host>>>,
    jobs: Arc<std::sync::Mutex<Jobs>>,
    bus: Arc<stream_bus::StreamBus>,
    recall: Arc<memory::Cache>,
    director: Arc<director::State>,
    logs: Arc<dev_log::DevLogBuffer>,
}

impl Engine {
    fn tasks(jobs: &Jobs) -> Vec<ActiveTask> {
        let mut tasks: Vec<_> = jobs.values().map(|job| job.info.clone()).collect();
        tasks.sort_by(|a, b| a.task_id.cmp(&b.task_id));
        tasks
    }
    fn tasks_changed(&self, jobs: &Jobs) {
        self.bus.publish(Event::ActiveTasksChanged {
            tasks: Self::tasks(jobs),
        });
    }
    fn register(&self, task: &Task, key: String, info: ActiveTask) -> Result<Registration> {
        self.register_job(task, key, info, false)
    }

    fn register_job(
        &self,
        task: &Task,
        key: String,
        info: ActiveTask,
        regenerate: bool,
    ) -> Result<Registration> {
        let mut jobs = self.jobs.lock().unwrap();
        task.current()?;
        if jobs.contains_key(&key) {
            return Err(if info.kind == TaskKind::Chat {
                Error::new("generation.busy", "本局正在生成。")
            } else if info.kind == TaskKind::Chronicle {
                Error::new("chronicle.busy", "此段正文正在抽取。")
            } else {
                Error::new("media.busy", "此项任务仍在进行。")
            });
        }
        let task_id = info.task_id.clone();
        jobs.insert(
            key.clone(),
            Job {
                regenerate,
                info,
                cancel: task.cancel.clone(),
            },
        );
        self.tasks_changed(&jobs);
        Ok(Registration {
            engine: self.clone(),
            key,
            task_id,
        })
    }
    pub async fn open(database_path: String) -> Result<Self> {
        Self::open_with_secrets(database_path, Arc::new(PlatformSecrets)).await
    }
    pub async fn open_with_secrets(path: String, secrets: Arc<dyn SecretStore>) -> Result<Self> {
        let db = Database::open(path.clone()).await?;
        db.write(templates::seed).await?;
        let logs = dev_log::install(&path);
        Ok(Self {
            db,
            plugin_updates: Default::default(),
            remote_media: Arc::new(remote_media::Cache::new(&path)?),
            stage_dir: if path == ":memory:" {
                std::env::temp_dir()
            } else {
                std::path::Path::new(&path)
                    .parent()
                    .unwrap_or(std::path::Path::new("."))
                    .to_owned()
            },
            in_flight_assets: Default::default(),
            workers: Default::default(),
            restore_epoch: Default::default(),
            background: Default::default(),
            secrets,
            last_image_request: Default::default(),
            lan: Default::default(),
            jobs: Default::default(),
            bus: Default::default(),
            recall: Default::default(),
            director: Default::default(),
            logs,
        })
    }
    async fn task(&self) -> Task {
        let background = self.background.lock().await;
        Task {
            engine: Arc::new(self.clone()),
            llm_calls: Default::default(),
            worker_generation: self.workers.generation(),
            bus: self.bus.clone(),
            db: self.db.clone(),
            workers: self.workers.clone(),
            restore_epoch: self.restore_epoch.clone(),
            epoch: self.restore_epoch.load(Ordering::Acquire),
            cancel: background.child_token(),
        }
    }
    pub async fn dispatch_json(&self, request: String) -> String {
        let result = match serde_json::from_str(&request) {
            // Keep the large command future off the caller's stack, especially
            // for media requests that await several nested model operations.
            Ok(Request::Command { command }) => Box::pin(self.command(*command)).await,
            Ok(Request::Query { query }) => self.query(query).await,
            Err(e) => Err(e.into()),
        };
        match result {
            Ok(result) => json!({"result":result,"error":null}),
            Err(error) => json!({"result":null,"error":error}),
        }
        .to_string()
    }
    pub async fn asset_bytes(&self, id: String, offset: u32, limit: u32) -> Result<Vec<u8>> {
        self.db
            .read(move |c| assets::chunk(c, &id, offset, limit))
            .await
    }
    pub async fn query(&self, query: Query) -> Result<Value> {
        use Query::*;
        if matches!(query, RemoteMediaCacheStats) {
            return Ok(json!(self.remote_media.stats(false).await?));
        }
        if matches!(query, GetLanSyncStatus) {
            return Ok(json!(self.lan_status().await));
        }
        if let DiscoverLanSyncPeers { timeout_ms } = query {
            return Ok(json!(lan_sync::discover(timeout_ms).await?));
        }
        if matches!(query, DiagnosticsSnapshot) {
            let (safe_mode, mut provider_summary, last_crash_log) = self
                .db
                .read(|c| {
                    let safe = providers::settings::<api::AppSettings>(c, "app")?.safe_mode;
                    Ok((safe, providers::summary(c)?, dev_log::last_crash(c.path())))
                })
                .await?;
            for provider in &mut provider_summary {
                provider.name = dev_log::redact(&provider.name, 512);
            }
            let mut recent_logs = self.logs.list(None, None, None, None, Some(50));
            for entry in &mut recent_logs {
                entry.details = None;
            }
            return Ok(json!(api::DiagnosticsSnapshot {
                schema_version: storage::CURRENT_SCHEMA_VERSION,
                safe_mode,
                active_tasks: Self::tasks(&self.jobs.lock().unwrap()),
                recent_logs,
                last_crash_log,
                provider_summary,
            }));
        }
        if matches!(query, ListActiveTasks) {
            return Ok(json!(Self::tasks(&self.jobs.lock().unwrap())));
        }
        if let ListDevLogs {
            category,
            level,
            trace_id,
            search,
            limit,
        } = query
        {
            return Ok(json!(
                self.logs.list(category, level, trace_id, search, limit)
            ));
        }
        if let Events {
            after,
            wait_ms,
            limit,
        } = query
        {
            return Ok(json!(self.bus.read(after, wait_ms, limit).await?));
        }
        if let StarMap {
            session_id,
            perspective,
            max_depth,
            viewer_entity_id,
        } = query
        {
            return Ok(json!(
                self.star_map(session_id, perspective, max_depth, viewer_entity_id)
                    .await?
            ));
        }
        if let RecallXRay {
            session_id,
            text,
            perspective,
            profile_id,
        } = query
        {
            return Ok(json!(
                self.xray(session_id, text, perspective, profile_id).await?
            ));
        }
        if let ListWebDavBackups { profile_id } = query {
            return self
                .trace(Category::Backup, id())
                .run("WebDAV 列表", async {
                    Ok(json!(self.webdav(profile_id).await?.list().await?))
                })
                .await;
        }
        if matches!(query, Status) {
            return Ok(json!(ConnectionInfo {
                schema_version: storage::CURRENT_SCHEMA_VERSION,
                event_cursor: self.bus.cursor(),
            }));
        }
        if let Story { session_id, page } = query {
            let mut nodes = self
                .db
                .read(move |c| story::page(c, &session_id, page))
                .await?;
            self.correct_pending(&mut nodes);
            return Ok(json!(nodes));
        }
        if let DirectorState { session_id } = query {
            return self.director_state(session_id, None).await;
        }
        self.db
            .read(move |c| {
                Ok(match query {
                    ListScenarioKv { session_id } => {
                        json!(plugin_kv::list_scenario(c, &story::get(c, &session_id)?)?)
                    }
                    GetPluginKv {
                        plugin_id,
                        key,
                        session_id,
                    } => {
                        plugin_kv::check_plugin_id(&plugin_id)?;
                        let head = plugin_kv::scope(c, session_id.as_deref())?;
                        plugin_kv::read(c, head.as_deref(), &plugin_id, Some(&key))?
                            .remove(&key)
                            .unwrap_or_default()
                    }
                    ListPluginKv {
                        plugin_id,
                        session_id,
                    } => {
                        plugin_kv::check_plugin_id(&plugin_id)?;
                        let head = plugin_kv::scope(c, session_id.as_deref())?;
                        json!(plugin_kv::read(c, head.as_deref(), &plugin_id, None)?)
                    }
                    ListChangeLogs { limit } => json!(storage::change_logs::list(c, limit)?),
                    ListScenarios { page } => {
                        json!(templates::list(c, ResourceKind::Scenario, page)?)
                    }
                    ListPlayerProfiles { page } => {
                        json!(templates::list(c, ResourceKind::PlayerProfile, page)?)
                    }
                    ListTrash => json!(storage::trash::list(c)?),
                    CheckScenarioHealth { scenario } => {
                        json!(storage::scenario::health(c, &scenario)?)
                    }
                    DiagnosticsSnapshot
                    | RemoteMediaCacheStats
                    | Story { .. }
                    | DirectorState { .. }
                    | GetLanSyncStatus
                    | DiscoverLanSyncPeers { .. }
                    | ListActiveTasks
                    | ListDevLogs { .. }
                    | ListWebDavBackups { .. } => {
                        unreachable!()
                    }
                    ListWebDavProfiles { page } => {
                        json!(templates::list(c, ResourceKind::WebDav, page)?)
                    }
                    ListMediaLibrary {
                        kind,
                        session_id,
                        node_id,
                        annotation_id,
                        favorite_only,
                        keyword,
                        page,
                    } => json!(storage::media::library(
                        c,
                        storage::media::Filter {
                            kind,
                            session_id,
                            node_id,
                            annotation_id,
                            favorite_only,
                            keyword,
                            page
                        },
                        None
                    )?),
                    ListAnnotations { node_id } => json!(storage::media::list(c, &node_id)?),
                    ListAnnotationsForNodes { node_ids } => {
                        json!(storage::media::list_for_nodes(c, &node_ids)?)
                    }
                    StorageStats => json!(assets::stats(c)?),
                    Status | RecallXRay { .. } => unreachable!(),
                    ListSkills { page } => json!(templates::list(c, ResourceKind::Skill, page)?),
                    ListSearchProfiles { page } => {
                        json!(templates::list(c, ResourceKind::SearchProfile, page)?)
                    }
                    ListExtensions { page } => {
                        json!(templates::list(c, ResourceKind::ExtensionPack, page)?)
                    }
                    InspectPluginPackage { path } => json!(plugins::directory::inspect(c, &path)?),
                    InspectScenarioPackage { path } => json!(backup::inspect(c, &path)?),
                    ListPlugins => json!(storage::plugins::list(c)?),
                    ListLifecycleHooks { page } => {
                        json!(templates::list(c, ResourceKind::LifecycleHook, page)?)
                    }
                    ListMcpServers { page } => {
                        json!(templates::list(c, ResourceKind::McpServer, page)?)
                    }
                    StageState { session_id } => json!(projection::state(
                        c,
                        &story::get(c, &session_id)?,
                        Perspective::Player,
                        None
                    )?),
                    ExportCognition {
                        session_id,
                        perspective,
                    } => json!(projection::state(
                        c,
                        &story::get(c, &session_id)?,
                        perspective,
                        None
                    )?),
                    StarMap { .. } => unreachable!(),
                    GetResource {
                        kind: ResourceKind::LlmProfile,
                        id,
                    } => public_profile(templates::get(c, ResourceKind::LlmProfile, &id)?),
                    GetResource { kind, id } => templates::get(c, kind, &id)?,
                    ListCharacters { page } => {
                        json!(templates::list(c, ResourceKind::Character, page)?)
                    }
                    ListWorlds { page } => json!(templates::list(c, ResourceKind::World, page)?),
                    GetStyleCatalog => json!(storage::style_catalog()),
                    ListNarrativeStyles { page } => {
                        json!(templates::list(c, ResourceKind::NarrativeStyle, page)?)
                    }
                    ListLlmProfiles { page } => templates::list(c, ResourceKind::LlmProfile, page)?
                        .into_iter()
                        .map(public_profile)
                        .collect(),
                    GetMediaSettings => json!(providers::settings::<MediaSettings>(c, "media")?),
                    ListImageConnections { page } => {
                        json!(templates::list(c, ResourceKind::ImageConnection, page)?)
                    }
                    ListImagePromptPresets { page } => {
                        json!(templates::list(c, ResourceKind::ImagePromptPreset, page)?)
                    }
                    ListImageProfiles { page } => {
                        json!(templates::list(c, ResourceKind::ImageProfile, page)?)
                    }
                    ListImageStylePresets { page } => {
                        json!(templates::list(c, ResourceKind::ImageStylePreset, page)?)
                    }
                    ListTtsProfiles { page } => {
                        json!(templates::list(c, ResourceKind::TtsProfile, page)?)
                    }
                    ListSttProfiles { page } => {
                        json!(templates::list(c, ResourceKind::SttProfile, page)?)
                    }
                    AppSettings => json!(providers::settings::<api::AppSettings>(c, "app")?),
                    RecallSettings => {
                        json!(providers::settings::<api::RecallSettings>(c, "recall")?)
                    }
                    ListSessions { page } => json!(story::list(c, page)?),
                    GetSession { session_id } => json!(story::get(c, &session_id)?),
                    ListReplyVariants { session_id } => {
                        json!(story::reply_variants(c, &story::get(c, &session_id)?)?)
                    }
                    Refs {
                        session_id,
                        kind,
                        page,
                    } => json!(story::refs(c, &session_id, kind, page)?),
                    AssetInfo { asset_id } => json!(assets::info(c, &asset_id)?),
                    ExportResource { kind, id } => json!(backup::export(c, kind, &id)?),
                    Search { text, page } => json!(search::global(c, &text, page)?),
                    Events { .. } => unreachable!(),
                })
            })
            .await
    }
    fn correct_pending(&self, nodes: &mut [StoryNode]) {
        let jobs = self.jobs.lock().unwrap();
        for node in nodes {
            if node.meta.chronicle_status.as_deref() == Some("pending")
                && !jobs.contains_key(&format!("chronicle:{}", node.id))
            {
                node.meta.chronicle_status = Some("stale".into());
            }
        }
    }

    pub async fn command(&self, command: Command) -> Result<Value> {
        use Command::*;
        let block_remote_media = matches!(&command, PutAppSettings { value } if value.safe_mode);
        let invalidate_workers = match &command {
            PutAppSettings { value } => value.safe_mode,
            PutLifecycleHook { .. }
            | ApplyPluginUpdate { .. }
            | ImportPluginPackage { .. }
            | ReloadPluginFromDir { .. }
            | UninstallPlugin { .. }
            | TogglePlugin { .. }
            | ImportResource { .. }
            | UndoChangeLog { .. }
            | DeleteResource {
                kind: ResourceKind::LifecycleHook,
                ..
            }
            | BulkDeleteResources {
                kind: ResourceKind::LifecycleHook,
                ..
            } => true,
            _ => false,
        };
        let result = match command {
            RunPluginQuickAction {
                plugin_id,
                action_id,
                session_id,
            } => self.quick_action(plugin_id, action_id, session_id).await,
            CheckAppUpdate => Ok(json!(app_update::check().await?)),
            ListProviderModels {
                provider_kind,
                base_url,
                profile_id,
                api_key,
                extra_headers,
            } => {
                let endpoint = ai::resolve_models_endpoint(provider_kind, &base_url)?;
                let origin = endpoint.origin();
                let store = self.secrets.clone();
                let (headers, key) = self
                    .db
                    .read(move |c| {
                        let saved: Option<LlmProfile> = match profile_id.as_deref() {
                            Some(id) if !id.is_empty() => {
                                providers::pick_optional(c, "llm", Some(id))?
                            }
                            _ => None,
                        };
                        let same_origin = saved.as_ref().is_some_and(|profile| {
                            reqwest::Url::parse(profile.base_url.trim())
                                .is_ok_and(|url| url.origin() == origin)
                        });
                        Ok(model_credentials(
                            store.as_ref(),
                            saved.as_ref(),
                            same_origin,
                            extra_headers,
                            api_key,
                        )?)
                    })
                    .await?;
                Ok(json!(
                    ai::list_provider_models(provider_kind, endpoint, &headers, key).await?
                ))
            }
            ExportScenarioPackage {
                scenario_id,
                scenario,
                output_path,
            } => {
                self.db
                    .read(move |c| {
                        Ok(json!(backup::export_pack(
                            c,
                            scenario_id.as_deref(),
                            scenario,
                            &output_path
                        )?))
                    })
                    .await
            }
            ExportPluginPackage {
                plugin_id,
                output_path,
            } => {
                self.db
                    .read(move |c| {
                        Ok(json!(plugins::directory::export(
                            c,
                            storage::plugins::export(c, &plugin_id)?,
                            &output_path
                        )?))
                    })
                    .await
            }
            CheckPluginUpdate { plugin_id } => self.check_plugin(plugin_id).await,
            ReloadPluginFromDir {
                plugin_id,
                dir,
                replace_existing,
            } => self.reload_plugin(plugin_id, dir, replace_existing).await,
            ApplyPluginUpdate {
                plugin_id,
                staged_token,
            } => self.finish_update(plugin_id, staged_token, true).await,
            CancelPluginUpdate {
                plugin_id,
                staged_token,
            } => self.finish_update(plugin_id, staged_token, false).await,
            StartLanSyncHost { device_name, port } => {
                Ok(json!(self.start_lan(device_name, port).await?))
            }
            StopLanSyncHost => {
                self.stop_lan().await;
                Ok(Value::Null)
            }
            RunLanSync {
                address,
                pairing_code,
                direction,
            } => Ok(json!(self.run_lan(address, pairing_code, direction).await?)),
            CancelTask { task_id } => {
                let jobs = self.jobs.lock().unwrap();
                if let Some(job) = jobs.values().find(|job| job.info.task_id == task_id) {
                    job.cancel.cancel();
                    return Ok(json!(true));
                }
                Ok(json!(false))
            }
            ResolveScenarioRemoteMedia {
                session_id,
                rel_path,
            } => Ok(json!(
                self.resolve_remote_media(session_id, rel_path).await?
            )),
            ClearRemoteMediaCache => Ok(json!(self.remote_media.stats(true).await?)),
            RequestUrl {
                url,
                method,
                headers,
                body,
                timeout_ms,
            } => {
                if self
                    .db
                    .read(|c| Ok(providers::settings::<api::AppSettings>(c, "app")?.safe_mode))
                    .await?
                {
                    return Err(Error::new(
                        "safe_mode.blocked",
                        "安全模式下禁止扩展发起网络请求。",
                    ));
                }
                request_url::send(url, method, headers, body, timeout_ms).await
            }
            ClearDevLogs => {
                self.logs.clear();
                Ok(Value::Null)
            }
            BackfillChronicle {
                session_id,
                node_id,
                force,
            } => self.backfill_chronicle(session_id, node_id, force).await,
            AdvanceThread {
                session_id,
                thread_id,
            } => {
                self.trace(Category::Cognition, id())
                    .run("线索推进", self.advance(session_id, thread_id))
                    .await
            }
            RefreshDirectorCues {
                session_id,
                profile_id,
            } => Box::pin(self.refresh_director_cues(session_id, profile_id)).await,
            ConferDirector {
                session_id,
                profile_id,
                message,
                history,
            } => {
                Box::pin(self.consult(
                    session_id,
                    profile_id,
                    director::Consultation::Confer { message, history },
                ))
                .await
            }
            RollInstantCue {
                session_id,
                profile_id,
                focus_hint,
            } => {
                Box::pin(self.consult(
                    session_id,
                    profile_id,
                    director::Consultation::Instant(focus_hint),
                ))
                .await
            }
            ApplyDirectedTrack { session_id, track } => {
                self.director_state(session_id, Some(director::Change::Track(track)))
                    .await
            }
            UpdateDirectorArc {
                session_id,
                activate_cue_id,
                custom_cue,
                abandon_active_arc,
            } => {
                self.director_state(
                    session_id,
                    Some(director::Change::Arc {
                        activate_cue_id,
                        custom_cue,
                        abandon_active_arc,
                    }),
                )
                .await
            }
            PreviewDirector {
                session_id,
                content,
                guidance,
                profile_id,
                regenerate,
                retry_pending_user,
                avoid_summary,
            } => {
                Box::pin(self.preview_director(director::PreviewRequest {
                    session_id,
                    content,
                    guidance,
                    profile_id,
                    regenerate,
                    retry_pending_user,
                    avoid_summary,
                }))
                .await
            }
            DiscardDirectorPreview {
                session_id,
                preview_id,
            } => Ok(json!(
                self.director.discard(&session_id, preview_id.as_deref())
            )),
            CommitScenarioState {
                session_id,
                patch,
                kv_patch,
            } => {
                let jobs = self.jobs.clone();
                let sid = session_id.clone();
                let (state, namespace) = self
                    .db
                    .write(move |c| {
                        if jobs.lock().unwrap().contains_key(&sid) {
                            return Err(Error::new("generation.busy", "本局正在生成。").into());
                        }
                        let s = story::get(c, &sid)?;
                        let state = story::commit_scenario_state(c, &s, patch, &kv_patch)?;
                        Ok((
                            state,
                            (!kv_patch.is_empty()).then(|| s.scenario_snapshot.namespace()),
                        ))
                    })
                    .await?;
                if let Some(plugin_id) = namespace {
                    self.director.discard(&session_id, None);
                    self.bus.publish(Event::PluginKvChanged {
                        plugin_id,
                        session_id: Some(session_id),
                    });
                }
                Ok(json!(state))
            }
            SendMessage {
                director_preview_id,
                director_brief_override,
                session_id,
                content,
                profile_id,
                skip_reply: false,
                pre_patch,
                scenario_kv_patch,
                outcome_brief,
            } => {
                self.generate_reply(
                    session_id,
                    profile_id,
                    chat::Reply {
                        kind: chat::ReplyKind::Send,
                        content: (!content.trim().is_empty()).then_some(content),
                        pre_patch,
                        scenario_kv_patch,
                        guidance: outcome_brief,
                        director_preview_id,
                        director_brief_override,
                    },
                )
                .await
            }
            SendMessage {
                session_id,
                content,
                pre_patch,
                scenario_kv_patch,
                skip_reply: true,
                director_preview_id,
                ..
            } => {
                if director_preview_id.is_some() {
                    return Err(Error::invalid("只发送玩家楼时不能消费试戏预审。"));
                }
                let state = self.director.clone();
                let sid = session_id.clone();
                let jobs = self.jobs.clone();
                let (node, radar, namespace) = self
                    .db
                    .write(move |c| {
                        if (!scenario_kv_patch.is_empty()
                            || pre_patch.as_ref().is_some_and(|p| !p.is_empty()))
                            && jobs.lock().unwrap().contains_key(&sid)
                        {
                            return Err(Error::new("generation.busy", "本局正在生成。").into());
                        }
                        let mut s = story::get(c, &sid)?;
                        let node =
                            story::append_user(c, &s, content, pre_patch, &scenario_kv_patch)?;
                        let radar = state.manual_send(c, &mut s, &node)?;
                        Ok((
                            node,
                            radar,
                            (!scenario_kv_patch.is_empty())
                                .then(|| s.scenario_snapshot.namespace()),
                        ))
                    })
                    .await?;
                self.director.discard(&session_id, None);
                self.director.settled(&session_id, radar);
                if let Some(plugin_id) = namespace {
                    self.bus.publish(Event::PluginKvChanged {
                        plugin_id,
                        session_id: Some(session_id),
                    });
                }
                Ok(json!(node))
            }
            NextTurn {
                retry_pending_user,
                director_preview_id,
                director_brief_override,
                session_id,
                profile_id,
            } => {
                self.generate_reply(
                    session_id,
                    profile_id,
                    chat::Reply {
                        kind: chat::ReplyKind::next(retry_pending_user),
                        content: None,
                        pre_patch: None,
                        scenario_kv_patch: vec![],
                        guidance: None,
                        director_preview_id,
                        director_brief_override,
                    },
                )
                .await
            }
            RegenerateLast {
                director_preview_id,
                director_brief_override,
                session_id,
                guidance,
                profile_id,
            } => {
                self.generate_reply(
                    session_id,
                    profile_id,
                    chat::Reply {
                        kind: chat::ReplyKind::Regenerate,
                        content: None,
                        pre_patch: None,
                        scenario_kv_patch: vec![],
                        guidance,
                        director_preview_id,
                        director_brief_override,
                    },
                )
                .await
            }
            StopGeneration {
                session_id,
                generation_id,
            } => {
                let jobs = self.jobs.lock().unwrap();
                if let Some(job) = jobs.get(&session_id)
                    && generation_id.is_none_or(|id| id == job.info.task_id)
                {
                    job.cancel.cancel();
                    return Ok(json!(true));
                }
                Ok(json!(false))
            }
            UndoChangeLog { id, force } => {
                let store = self.secrets.clone();
                let trace = self.trace(Category::System, id.clone());
                self.db
                    .write(move |c| {
                        if let Some(old) = storage::change_logs::undo(c, &id, force, |key| {
                            let exists = store.previous(key)?.is_some();
                            if !exists {
                                trace.info("撤销时已移除缺失的鉴权请求头，请重新填写凭据。");
                            }
                            Ok(exists)
                        })? {
                            remove_profile_credentials(c, store.as_ref(), old)?;
                        }
                        Ok(Value::Null)
                    })
                    .await
            }
            SetSecret { reference, secret } => {
                if reference.trim().is_empty() || secret.trim().is_empty() {
                    return Err(Error::invalid("请填写凭据名称和密钥。"));
                }
                let store = self.secrets.clone();
                self.db
                    .write(move |c| {
                        backup::remember(c, &reference)?;
                        store.put(&reference, &secret)?;
                        Ok(Value::Null)
                    })
                    .await
            }
            Backup {
                path,
                passphrase,
                include_secrets,
            } => {
                let trace = self.trace(Category::Backup, id());
                trace
                    .run("本地备份", async {
                        self.snapshot(Some(path), passphrase, include_secrets, trace.clone())
                            .await?;
                        Ok(Value::Null)
                    })
                    .await
            }
            Restore { path, passphrase } => {
                let trace = self.trace(Category::Backup, id());
                trace
                    .run("本地恢复", async {
                        self.restore_snapshot(
                            snapshots::Source::Local(path),
                            passphrase,
                            trace.clone(),
                        )
                        .await
                    })
                    .await
            }
            TestWebDav { profile_id } => {
                let trace = self.trace(Category::Backup, id());
                trace
                    .run("WebDAV 测试", async {
                        self.webdav(profile_id).await?.test().await?;
                        Ok(json!(true))
                    })
                    .await
            }
            UploadWebDavBackup {
                profile_id,
                name,
                passphrase,
                include_secrets,
            } => {
                let trace = self.trace(Category::Backup, id());
                trace
                    .run("WebDAV 上传备份", async {
                        let dav = self.webdav(profile_id).await?;
                        let ext = if passphrase.is_some() { "enc" } else { "db" };
                        let name =
                            name.unwrap_or_else(|| format!("{}.velaria.{ext}", storage::now()));
                        let bytes = self
                            .snapshot(None, passphrase, include_secrets, trace.clone())
                            .await?;
                        dav.upload(&name, bytes).await?;
                        Ok(json!(name))
                    })
                    .await
            }
            RestoreWebDavBackup {
                profile_id,
                name,
                passphrase,
            } => {
                let trace = self.trace(Category::Backup, id());
                trace
                    .run("WebDAV 恢复", async {
                        self.restore_snapshot(
                            snapshots::Source::WebDav { profile_id, name },
                            passphrase,
                            trace.clone(),
                        )
                        .await
                    })
                    .await
            }
            DeleteWebDavBackup { profile_id, name } => {
                let trace = self.trace(Category::Backup, id());
                trace
                    .run("WebDAV 删除备份", async {
                        self.webdav(profile_id).await?.delete(&name).await?;
                        Ok(Value::Null)
                    })
                    .await
            }
            GarbageCollectAssets | ClearCache => {
                let trace = self.trace(Category::Backup, id());
                let cache_only = matches!(command, ClearCache);
                let counts = self.in_flight_assets.clone();
                let result = self
                    .db
                    .write(move |c| {
                        let protected = counts.lock().unwrap().keys().cloned().collect::<Vec<_>>();
                        assets::collect(c, cache_only, &protected)
                    })
                    .await;
                match &result {
                    Ok(count) => trace.info(&format!("安全 GC 完成 · 回收 {count} 项")),
                    Err(_) => trace.finish("安全 GC", &result),
                }
                Ok(json!(result?))
            }
            StopMedia { task_id } => {
                if let Some(job) = self.jobs.lock().unwrap().get(&format!("media:{task_id}")) {
                    job.cancel.cancel();
                    return Ok(json!(true));
                }
                Ok(json!(false))
            }
            CreateIllustrationDraft { .. }
            | RenderIllustration { .. }
            | PrepareAudioScript { .. }
            | SynthesizeAudioLine { .. }
            | ExtractCharacterVisuals { .. }
            | ReviewStyleDrift { .. }
            | ExtractStyleFromSample { .. }
            | AssistText { .. }
            | CocreateDraft { .. } => self.media_task(command).await,
            DeleteSession {
                session_id,
                preserve_asset_ids,
            } => {
                let job = {
                    let mut jobs = self.jobs.lock().unwrap();
                    for job in jobs
                        .values()
                        .filter(|job| job.info.session_id.as_ref() == Some(&session_id))
                    {
                        job.cancel.cancel();
                    }
                    jobs.remove(&session_id)
                };
                let sid = session_id.clone();
                if let Err(error) = self
                    .db
                    .write(move |c| story::delete(c, &sid, false, &preserve_asset_ids))
                    .await
                {
                    if let Some(job) = job {
                        self.tasks_changed(&self.jobs.lock().unwrap());
                        self.bus.publish(Event::Failed {
                            session_id,
                            generation_id: job.info.task_id,
                            user_reverted: false,
                            error: error.clone(),
                        });
                    }
                    return Err(error);
                }
                {
                    let mut jobs = self.jobs.lock().unwrap();
                    jobs.retain(|_, job| {
                        if job.info.session_id.as_ref() == Some(&session_id) {
                            job.cancel.cancel();
                            return false;
                        }
                        true
                    });
                    self.bus.forget(&session_id);
                    self.tasks_changed(&jobs);
                }
                self.director.reset(&session_id, None);
                self.workers.clear_session(&session_id);
                self.recall.clear().await;
                Ok(Value::Null)
            }
            EditNode {
                session_id,
                node_id,
                content,
            } => {
                let sid = session_id.clone();
                let node = self
                    .db
                    .write(move |c| story::edit(c, &story::get(c, &sid)?, &node_id, content))
                    .await?;
                self.director.reset(&session_id, None);
                self.workers.clear_session(&session_id);
                Ok(json!(node))
            }
            op @ UpdateSession { .. } => {
                let jobs = self.jobs.clone();
                let (session, restricted) = self
                    .db
                    .write(move |c| {
                        let (session, restricted, previous_mode) = story::configure(c, op)?;
                        let gentle = session.director_mode == DirectorMode::Gentle
                            && previous_mode != DirectorMode::Gentle;
                        if (restricted || gentle)
                            && let Some(job) = jobs.lock().unwrap().get(&session.id)
                            && job.info.kind == TaskKind::Chat
                        {
                            job.cancel.cancel();
                        }
                        if restricted {
                            director::restrict(c, &session)?;
                        }
                        Ok((session, restricted))
                    })
                    .await?;
                if restricted {
                    self.director.reset(&session.id, None);
                }
                Ok(json!(session))
            }
            op @ (SelectReplyVariant { .. }
            | DeleteFromNode { .. }
            | ForkBranch { .. }
            | SwitchBranch { .. }
            | RestoreBookmark { .. }) => {
                let task = self.task().await;
                let engine = task.engine.clone();
                let (result, rewind) = task
                    .write(move |c| {
                        let mut deleted = None;
                        let mut result = None;
                        let (session, reason) = match op {
                            SelectReplyVariant {
                                session_id,
                                node_id,
                            } => {
                                if engine.jobs.lock().unwrap().contains_key(&session_id) {
                                    return Err(
                                        Error::new("generation.busy", "本局正在生成。").into()
                                    );
                                }
                                let s = story::get(c, &session_id)?;
                                let (mut node, changed) =
                                    story::select_reply_variant(c, &s, &node_id)?;
                                engine.correct_pending(std::slice::from_mut(&mut node));
                                if !changed {
                                    return Ok((json!(node), None));
                                }
                                result = Some(json!(node));
                                (s, "select_reply_variant")
                            }
                            DeleteFromNode {
                                session_id,
                                node_id,
                            } => {
                                let s = story::get(c, &session_id)?;
                                deleted = director::State::deleted(c, &s, &node_id)?;
                                story::delete_from_node(c, &s, &node_id)?;
                                result = Some(Value::Null);
                                (s, "delete_from_node")
                            }
                            ForkBranch {
                                session_id,
                                node_id,
                                name,
                            } => (
                                story::fork(c, story::get(c, &session_id)?, &node_id, name)?,
                                "fork_branch",
                            ),
                            SwitchBranch { session_id, ref_id } => (
                                story::switch(c, story::get(c, &session_id)?, ref_id)?,
                                "switch_branch",
                            ),
                            RestoreBookmark { ref_id } => {
                                (story::restore(c, &ref_id)?, "restore_bookmark")
                            }
                            _ => unreachable!(),
                        };
                        let notice = hooks::Notice::rewind(c, &session, reason)?;
                        Ok((
                            result.unwrap_or_else(|| json!(session)),
                            Some((session.id, notice, deleted)),
                        ))
                    })
                    .await?;
                if let Some((session_id, notice, deleted)) = rewind {
                    self.director.reset(&session_id, deleted);
                    self.workers.clear_session(&session_id);
                    if let Some(notice) = notice {
                        notice.send(task, self.trace(Category::System, id()));
                    }
                }
                Ok(result)
            }
            other => {
                let store = self.secrets.clone();
                let (value, event) = self
                    .db
                    .write(move |c| {
                        let mut event = None;
                        let value = match other {
                            PutPluginKv {
                                plugin_id,
                                key,
                                value,
                                session_id,
                            } => {
                                plugin_kv::check_plugin_id(&plugin_id)?;
                                let head = plugin_kv::writable_scope(c, session_id.as_deref())?;
                                plugin_kv::write(
                                    c,
                                    head.as_deref(),
                                    &plugin_id,
                                    &key,
                                    Some(&value),
                                )?;
                                event = Some(Event::PluginKvChanged {
                                    plugin_id,
                                    session_id,
                                });
                                value
                            }
                            DeletePluginKv {
                                plugin_id,
                                key,
                                session_id,
                            } => {
                                plugin_kv::check_plugin_id(&plugin_id)?;
                                let head = plugin_kv::writable_scope(c, session_id.as_deref())?;
                                if plugin_kv::write(c, head.as_deref(), &plugin_id, &key, None)? {
                                    event = Some(Event::PluginKvChanged {
                                        plugin_id,
                                        session_id,
                                    });
                                }
                                Value::Null
                            }
                            PutWebDav { value } => {
                                ai::webdav::validate(&value)?;
                                templates::put(c, ResourceKind::WebDav, value)?
                            }
                            BulkUpdateGroup { kind, ids, group } => {
                                json!(templates::bulk(c, kind, ids, Some(group))?)
                            }
                            BulkDeleteResources { kind, ids } => {
                                json!(templates::bulk(c, kind, ids, None)?)
                            }
                            GarbageCollectAssets | ClearCache => unreachable!(),
                            DeleteMedia { media_id } => {
                                json!(storage::media::delete(c, &media_id)?)
                            }
                            SelectMediaCandidate { media_id } => {
                                json!(storage::media::select(c, &media_id)?)
                            }
                            ToggleMediaFavorite { media_id } => {
                                json!(storage::media::favorite(c, &media_id)?)
                            }
                            SetMediaNsfw { media_id, nsfw } => {
                                json!(storage::media::nsfw(c, &media_id, nsfw)?)
                            }
                            BindAssetToCharacter {
                                asset_id,
                                character_id,
                                slot,
                            } => assets::bind(c, &asset_id, &character_id, slot)?,
                            PutScenario { value } => {
                                templates::put(c, ResourceKind::Scenario, value)?
                            }
                            PutPlayerProfile { value } => {
                                templates::put(c, ResourceKind::PlayerProfile, value)?
                            }
                            RestoreTrash { kind, id } => {
                                json!(storage::trash::restore(c, kind, &id)?)
                            }
                            PurgeTrash { kind, id } => {
                                json!(storage::trash::purge(c, kind, id.as_deref())?)
                            }
                            ImportScenarioPackage {
                                path,
                                mode,
                                target_scenario_id,
                            } => json!(backup::import_pack(
                                c,
                                storage::package::Reader::open(&path)?,
                                mode,
                                target_scenario_id.as_deref(),
                            )?),
                            ImportPluginPackage { path } => {
                                let pack = plugins::directory::archive(
                                    storage::package::Reader::open(&path)?,
                                    Some(c),
                                )?;
                                json!(storage::plugins::import(c, pack, true, None)?)
                            }
                            UpdateAudioLine {
                                annotation_id,
                                spoken_text,
                                expressive_text,
                                speaker,
                                emotion,
                                direction,
                            } => media::edit_line(
                                c,
                                &annotation_id,
                                spoken_text,
                                expressive_text,
                                speaker,
                                emotion,
                                direction,
                            )?,
                            PutSkill { value } => templates::put(c, ResourceKind::Skill, value)?,
                            PutSearchProfile { value } => {
                                templates::put(c, ResourceKind::SearchProfile, value)?
                            }
                            TogglePlugin { plugin_id, enabled } => {
                                json!(storage::plugins::toggle(c, &plugin_id, enabled)?)
                            }
                            UninstallPlugin {
                                plugin_id,
                                clear_kv,
                            } => {
                                if storage::plugins::uninstall(c, &plugin_id, clear_kv)? {
                                    event = Some(Event::PluginKvChanged {
                                        plugin_id,
                                        session_id: None,
                                    });
                                }
                                Value::Null
                            }
                            PutExtension { value } => {
                                templates::put(c, ResourceKind::ExtensionPack, value)?
                            }
                            PutLifecycleHook { value } => {
                                templates::put(c, ResourceKind::LifecycleHook, value)?
                            }
                            PutMcpServer { value } => {
                                templates::put(c, ResourceKind::McpServer, value)?
                            }
                            AdvanceThread { .. } | BackfillChronicle { .. } => unreachable!(),
                            CommitCognition { session_id, patch } => {
                                json!(cognition::revise(c, &session_id, patch, None)?)
                            }
                            ForgetClaimForEntity {
                                session_id,
                                entity_id,
                                claim_id,
                            } => json!(cognition::revise(
                                c,
                                &session_id,
                                CognitivePatch {
                                    knowledge: vec![KnowledgePatch {
                                        entity_id,
                                        claim_id,
                                        action: Some(BeliefAction::Forget),
                                        ..Default::default()
                                    }],
                                    ..Default::default()
                                },
                                None
                            )?),
                            ReviseEntityBelief {
                                session_id,
                                entity_id,
                                claim_id,
                                attitude,
                                believed_value,
                                about_entity_id,
                            } => json!(cognition::revise(
                                c,
                                &session_id,
                                CognitivePatch {
                                    knowledge: vec![KnowledgePatch {
                                        entity_id,
                                        claim_id,
                                        attitude,
                                        believed_value,
                                        about_entity_id,
                                        action: Some(BeliefAction::Revise),
                                        ..Default::default()
                                    }],
                                    ..Default::default()
                                },
                                None
                            )?),
                            ChangeClaim {
                                session_id,
                                claim_id,
                                action,
                            } => json!(cognition::revise(
                                c,
                                &session_id,
                                Default::default(),
                                Some((claim_id, action))
                            )?),
                            EditClaim {
                                session_id,
                                claim_id,
                                value,
                            } => json!(cognition::edit(c, &session_id, claim_id, value)?),
                            PutCharacter { value } => {
                                templates::put(c, ResourceKind::Character, value)?
                            }
                            PutWorld { value } => templates::put(c, ResourceKind::World, value)?,
                            PutNarrativeStyle { value } => {
                                templates::put(c, ResourceKind::NarrativeStyle, value)?
                            }
                            DuplicateLlmProfile { profile_id, name } => {
                                duplicate_profile(c, store.as_ref(), &profile_id, name)?
                            }
                            PutLlmProfile { value, api_key } => {
                                save_profile(c, store.as_ref(), value, api_key)?
                            }
                            DeleteResource {
                                kind: ResourceKind::LlmProfile,
                                id,
                            } => {
                                let old: LlmProfile =
                                    templates::get(c, ResourceKind::LlmProfile, &id)?;
                                templates::delete(c, ResourceKind::LlmProfile, &id)?;
                                remove_profile_credentials(c, store.as_ref(), old)?;
                                Value::Null
                            }
                            PutImageConnection { value } => {
                                templates::put(c, ResourceKind::ImageConnection, value)?
                            }
                            PutImagePromptPreset { value } => {
                                templates::put(c, ResourceKind::ImagePromptPreset, value)?
                            }
                            ImportStylePresetJson { json } => templates::import_style(c, &json)?,
                            BindAssetToProfileCover {
                                asset_id,
                                profile_id,
                            } => {
                                let mut p: ImageProfile =
                                    templates::get(c, ResourceKind::ImageProfile, &profile_id)?;
                                p.cover_asset_id = Some(asset_id);
                                templates::put(c, ResourceKind::ImageProfile, p)?
                            }
                            PutMediaSettings { value } => {
                                if value.context_previous_messages > 5
                                    || !(1..=5).contains(&value.auto_select_max_sentences)
                                {
                                    return Err(Error::invalid(
                                        "前文范围为 0–5 条，自动选句为 1–5 句。",
                                    )
                                    .into());
                                }
                                if value.tts_playback_rate <= 0.
                                    || !(0.0..=86400.).contains(&value.image_request_interval_sec)
                                {
                                    return Err(Error::invalid(
                                        "播放速度须为正数，生图间隔为 0–86400 秒。",
                                    )
                                    .into());
                                }
                                providers::configure(c, "media", value)?
                            }
                            PutImageProfile { value } => {
                                templates::put(c, ResourceKind::ImageProfile, value)?
                            }
                            PutImageStylePreset { value } => {
                                templates::put(c, ResourceKind::ImageStylePreset, value)?
                            }
                            PutTtsProfile { value } => {
                                templates::put(c, ResourceKind::TtsProfile, value)?
                            }
                            PutSttProfile { value } => {
                                templates::put(c, ResourceKind::SttProfile, value)?
                            }
                            DeleteResource { kind, id } => json!(templates::delete(c, kind, &id)?),
                            PutAppSettings { value } => providers::configure(c, "app", value)?,
                            PutRecallSettings { value } => {
                                providers::configure(c, "recall", value)?
                            }
                            CreateSession { .. } => json!(story::create(c, other)?),
                            UpdateSession { .. } => unreachable!(),
                            DeleteSession { .. } => unreachable!(),
                            SendMessage { .. } | CommitScenarioState { .. } => unreachable!(),
                            AppendMessage {
                                session_id,
                                role,
                                content,
                            } => json!(story::append(
                                c,
                                &story::get(c, &session_id)?,
                                role,
                                content,
                                None,
                                None
                            )?),
                            CreateBookmark {
                                session_id,
                                name,
                                note,
                            } => json!(story::bookmark(
                                c,
                                &story::get(c, &session_id)?,
                                name,
                                note
                            )?),
                            DeleteBookmark { ref_id } => {
                                json!(story::delete(c, &ref_id, true, &[])?)
                            }
                            UploadAsset {
                                mime_type,
                                base64,
                                cache,
                            } => {
                                let bytes = STANDARD
                                    .decode(base64)
                                    .map_err(|_| Error::invalid("文件编码无效。"))?;
                                json!(assets::put(c, &mime_type, &bytes, cache)?)
                            }
                            ImportResource { json } => backup::import(c, &json)?,
                            CreateIllustrationDraft { .. }
                            | RenderIllustration { .. }
                            | PrepareAudioScript { .. }
                            | SynthesizeAudioLine { .. }
                            | ExtractCharacterVisuals { .. }
                            | ReviewStyleDrift { .. }
                            | ExtractStyleFromSample { .. }
                            | AssistText { .. }
                            | CocreateDraft { .. }
                            | StopMedia { .. }
                            | TestWebDav { .. }
                            | UploadWebDavBackup { .. }
                            | RestoreWebDavBackup { .. }
                            | DeleteWebDavBackup { .. }
                            | ApplyPluginUpdate { .. }
                            | CancelPluginUpdate { .. }
                            | ReloadPluginFromDir { .. }
                            | RunPluginQuickAction { .. }
                            | CheckAppUpdate
                            | ListProviderModels { .. }
                            | ExportScenarioPackage { .. }
                            | ExportPluginPackage { .. }
                            | CheckPluginUpdate { .. }
                            | StartLanSyncHost { .. }
                            | StopLanSyncHost
                            | RunLanSync { .. }
                            | CancelTask { .. }
                            | RequestUrl { .. }
                            | ResolveScenarioRemoteMedia { .. }
                            | ClearRemoteMediaCache
                            | ClearDevLogs
                            | SetSecret { .. }
                            | Backup { .. }
                            | Restore { .. }
                            | StopGeneration { .. }
                            | RefreshDirectorCues { .. }
                            | ConferDirector { .. }
                            | ApplyDirectedTrack { .. }
                            | RollInstantCue { .. }
                            | UpdateDirectorArc { .. }
                            | PreviewDirector { .. }
                            | DiscardDirectorPreview { .. }
                            | NextTurn { .. }
                            | EditNode { .. }
                            | SelectReplyVariant { .. }
                            | DeleteFromNode { .. }
                            | ForkBranch { .. }
                            | SwitchBranch { .. }
                            | RestoreBookmark { .. }
                            | UndoChangeLog { .. }
                            | RegenerateLast { .. } => unreachable!(),
                        };
                        Ok((value, event))
                    })
                    .await?;
                if let Some(event) = event {
                    self.bus.publish(event);
                }
                Ok(value)
            }
        };
        if invalidate_workers && result.is_ok() {
            self.workers.clear();
        }
        if block_remote_media && result.is_ok() {
            self.remote_media.cancel().await;
        }
        result
    }
}
fn brief_error(error: &Error) -> String {
    error
        .message
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .chars()
        .take(160)
        .collect()
}

fn secret_error() -> Error {
    Error::new("model.secret_store", "无法访问系统密钥库。")
}

// Settings and extension dispatch share these responses. Keep credentials
// write-only, and round-trip the placeholder solely for the original endpoint.
const MASKED_AUTH: &str = "[redacted]";
fn public_profile(mut profile: Value) -> Value {
    if let Some(headers) = profile
        .get_mut("extraHeaders")
        .and_then(Value::as_object_mut)
    {
        for (name, value) in headers {
            if LlmProfile::auth_header(name) {
                *value = MASKED_AUTH.into();
            }
        }
    }
    profile
}

fn auth_refs(profile: &LlmProfile) -> impl Iterator<Item = String> + '_ {
    profile
        .extra_headers
        .iter()
        .filter(|(name, _)| LlmProfile::auth_header(name))
        .map(|(_, v)| v.clone())
}

fn remove_profile_credentials(
    c: &storage::Connection,
    store: &dyn SecretStore,
    old: LlmProfile,
) -> storage::Result<()> {
    let mut keys = auth_refs(&old).collect::<Vec<_>>();
    if let Some(key) = old.secret_ref
        && !providers::uses_secret(c, &key)?
    {
        keys.push(key);
    }
    update_secrets(store, keys.into_iter().map(|key| (key, None)))?;
    Ok(())
}

fn profile_secret(store: &dyn SecretStore, key: &str) -> Result<Option<String>> {
    Ok(store
        .previous(key)?
        .filter(|secret| !secret.trim().is_empty()))
}

fn duplicate_profile(
    c: &storage::Connection,
    store: &dyn SecretStore,
    profile_id: &str,
    name: Option<String>,
) -> storage::Result<Value> {
    let mut profile: LlmProfile = templates::get(c, ResourceKind::LlmProfile, profile_id)?;
    profile.id = id();
    profile.name = name
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| format!("{}（副本）", profile.name));
    profile.is_default = false;
    let mut changes = vec![];
    if let Some(key) = profile.secret_ref.take()
        && let Some(secret) = profile_secret(store, &key)?
    {
        let reference = format!("velaria.llm.{}", profile.id);
        changes.push((reference.clone(), Some(secret)));
        profile.secret_ref = Some(reference);
    }
    for (name, value) in std::mem::take(&mut profile.extra_headers) {
        let value = if LlmProfile::auth_header(&name) {
            let Some(secret) = profile_secret(store, &value)? else {
                continue;
            };
            let reference = templates::header_ref(&profile.id, &profile.base_url, &name);
            changes.push((reference.clone(), Some(secret)));
            reference
        } else {
            value
        };
        profile.extra_headers.insert(name, value);
    }
    let saved = templates::put(c, ResourceKind::LlmProfile, profile)?;
    update_secrets(store, changes)?;
    Ok(public_profile(saved))
}

fn model_credentials(
    store: &dyn SecretStore,
    saved: Option<&LlmProfile>,
    same_origin: bool,
    mut headers: BTreeMap<String, String>,
    api_key: Option<String>,
) -> Result<(BTreeMap<String, String>, Option<String>)> {
    let changed = || {
        Error::new(
            "model.credential",
            "服务地址已变更，请重新填写密钥后再拉取模型。",
        )
    };
    let missing = || Error::new("model.credential", "请重新填写鉴权请求头。");
    let mut custom_auth = false;
    for (name, value) in &mut headers {
        if name.eq_ignore_ascii_case("host") {
            return Err(Error::invalid("拉取模型时不能覆盖 Host 请求头。"));
        }
        if !LlmProfile::auth_header(name) {
            continue;
        }
        custom_auth = true;
        if value == MASKED_AUTH {
            let profile = saved.ok_or_else(missing)?;
            if !same_origin {
                return Err(changed());
            }
            let (_, key) = profile
                .extra_headers
                .iter()
                .find(|(key, _)| name.eq_ignore_ascii_case(key))
                .ok_or_else(missing)?;
            *value = profile_secret(store, key)?.ok_or_else(missing)?;
        } else if value.trim().is_empty() {
            return Err(missing());
        }
    }
    let mut key = api_key.filter(|s| !s.trim().is_empty());
    if !custom_auth
        && key.is_none()
        && let Some(profile) = saved
    {
        if !same_origin && (profile.secret_ref.is_some() || profile.has_custom_auth()) {
            return Err(changed());
        }
        if let Some(reference) = &profile.secret_ref {
            key = profile_secret(store, reference)?;
        }
    }
    Ok((headers, key))
}

fn save_profile(
    c: &storage::Connection,
    store: &dyn SecretStore,
    mut profile: LlmProfile,
    api_key: Option<String>,
) -> storage::Result<Value> {
    profile.validate_sampling().map_err(Error::invalid)?;
    if profile.id.is_empty() {
        profile.id = id();
    }
    let old = match templates::get::<LlmProfile>(c, ResourceKind::LlmProfile, &profile.id) {
        Ok(old) => Some(old),
        Err(e) if e.0.code == "record.missing" => None,
        Err(e) => return Err(e),
    };
    let mut remaining = old
        .iter()
        .flat_map(auth_refs)
        .collect::<std::collections::HashSet<_>>();
    let mut changes = vec![];
    let mut names = std::collections::HashSet::new();
    for (name, value) in &mut profile.extra_headers {
        if !LlmProfile::auth_header(name) {
            continue;
        }
        let key = templates::header_ref(&profile.id, &profile.base_url, name);
        if !names.insert(key.clone()) || value.trim().is_empty() {
            return Err(Error::invalid("鉴权请求头不能重复或留空。").into());
        }
        let existed = remaining.remove(&key);
        let input = std::mem::replace(value, key.clone());
        if input != MASKED_AUTH {
            changes.push((key, Some(input)));
        } else if !existed {
            return Err(Error::invalid("地址或鉴权头已变更，请重新填写凭据。").into());
        }
    }
    changes.extend(remaining.into_iter().map(|key| (key, None)));
    if let Some(secret) = api_key {
        if secret.trim().is_empty() {
            return Err(Error::invalid("请填写密钥。").into());
        }
        let key = profile
            .secret_ref
            .get_or_insert_with(|| format!("velaria.llm.{}", id()));
        changes.push((key.clone(), Some(secret)));
    }
    // The surrounding SQLite transaction performs all remaining validation and
    // records only references. A keyring error rolls back these staged rows.
    let saved = templates::put(c, ResourceKind::LlmProfile, profile)?;
    update_secrets(store, changes)?;
    Ok(public_profile(saved))
}

fn update_secrets(
    store: &dyn SecretStore,
    changes: impl IntoIterator<Item = (String, Option<String>)>,
) -> Result<()> {
    let apply = |key: &str, value: Option<&str>| match value {
        Some(v) => store.put(key, v),
        None => store.remove(key),
    };
    let mut previous = vec![];
    for (key, value) in changes {
        let result = store.previous(&key).and_then(|old| {
            previous.push((key.clone(), old));
            apply(&key, value.as_deref())
        });
        if let Err(error) = result {
            for (key, old) in previous.into_iter().rev() {
                let _ = apply(&key, old.as_deref());
            }
            return Err(error);
        }
    }
    Ok(())
}
