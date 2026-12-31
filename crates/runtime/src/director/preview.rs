use super::*;
use chat::ReplyKind;
use std::sync::Mutex;

pub(crate) struct PreviewRequest {
    pub session_id: String,
    pub content: Option<String>,
    pub guidance: Option<String>,
    pub profile_id: Option<String>,
    pub regenerate: bool,
    pub retry_pending_user: bool,
    pub avoid_summary: Option<String>,
}

#[derive(PartialEq)]
struct Target {
    parent: String,
    head: String,
    version: i64,
    branch: String,
    kind: ReplyKind,
    content: Option<String>,
    view: EpistemicMode,
    guidance: String,
    director_mode: DirectorMode,
    notes: Vec<String>,
    player_name: String,
    player_override_mode: PlayerOverrideMode,
    style_id: Option<String>,
    pace: NarrativePace,
    length: NarrativeLength,
    tools: bool,
    safe_mode: bool,
    hooks: Vec<script_host::HookVersion>,
}

impl Target {
    fn read(
        c: &storage::Connection,
        s: &Session,
        kind: ReplyKind,
        content: Option<&str>,
        guidance: &str,
    ) -> storage::Result<(Self, Vec<script_host::Hook>)> {
        let head = story::before_plans(c, &story::head(c, s)?)?;
        let app: AppSettings = providers::settings(c, "app")?;
        let (pace, length) = pace_and_length(s);
        let mut hooks = Vec::new();
        if !app.safe_mode {
            for event in [HookEvent::BeforeDirector, HookEvent::AfterDirector] {
                hooks.extend(script_host::load(c, s, Some(event))?);
            }
        }
        Ok((
            Self {
                safe_mode: app.safe_mode,
                hooks: hooks.iter().map(|h| h.version.clone()).collect(),
                parent: if kind == ReplyKind::Regenerate {
                    story::reply_parent(c, s)?
                } else {
                    head.clone()
                },
                head,
                version: story::edit_version(c, s)?,
                branch: s.active_branch_ref_id.clone(),
                kind,
                content: content.map(str::to_owned),
                view: s.epistemic_mode,
                guidance: guidance.to_owned(),
                director_mode: s.director_mode,
                notes: super::effective_notes(&app, s),
                player_name: s.player_name.clone(),
                player_override_mode: s.player_override_mode,
                style_id: s.style_id.clone(),
                pace,
                length,
                tools: app.agent_tools_enabled(s),
            },
            hooks,
        ))
    }
}

struct PendingDirectorPreview {
    id: String,
    ready: Option<(Target, DirectorTurnPlan)>,
    cancel: CancellationToken,
}

// Also clean up when the caller drops the preview future during a database read.
struct PreviewGuard<'a> {
    state: &'a State,
    sid: &'a str,
    id: &'a str,
}

impl Drop for PreviewGuard<'_> {
    fn drop(&mut self) {
        let mut pending = self.state.pending_previews.lock().unwrap();
        if let Some(entry) = pending.get(self.sid)
            && entry.id == self.id
            && entry.ready.is_none()
        {
            entry.cancel.cancel();
            pending.remove(self.sid);
        }
    }
}

const WINDOW: Duration = Duration::from_secs(600);
struct RegenStreak {
    count: u32,
    started: Instant,
}
pub(crate) struct RecentDelete {
    depth: i64,
    summary: String,
    at: Instant,
}
#[derive(Default)]
pub(crate) struct State {
    pub(crate) backstage_errors: Mutex<HashMap<String, (String, String)>>,
    pending_previews: Mutex<HashMap<String, PendingDirectorPreview>>,
    regen_streaks: Mutex<HashMap<(String, i64), RegenStreak>>,
    recent_deletes: Mutex<HashMap<String, RecentDelete>>,
}

fn stale() -> Error {
    Error::new(
        "director.preview_stale",
        "试戏预审已过期或与本轮不符，请重新预审。",
    )
}

pub(crate) fn rewrite(text: &str) -> bool {
    text.chars()
        .filter(|c| c.is_alphanumeric())
        .take(12)
        .count()
        == 12
}

impl State {
    pub fn discard(&self, sid: &str, id: Option<&str>) -> bool {
        let mut pending = self.pending_previews.lock().unwrap();
        if let Some(entry) = pending.get(sid)
            && id.is_none_or(|v| v == entry.id)
        {
            entry.cancel.cancel();
            pending.remove(sid);
            return true;
        }
        false
    }
    pub fn reset(&self, sid: &str, deleted: Option<RecentDelete>) {
        self.discard(sid, None);
        self.backstage_errors.lock().unwrap().remove(sid);
        self.regen_streaks
            .lock()
            .unwrap()
            .retain(|(key, _), _| key != sid);
        let mut deletes = self.recent_deletes.lock().unwrap();
        deletes.remove(sid);
        if let Some(delete) = deleted {
            deletes.insert(sid.to_owned(), delete);
        }
    }
    pub fn clear(&self) {
        self.backstage_errors.lock().unwrap().clear();
        self.pending_previews.lock().unwrap().clear();
        self.regen_streaks.lock().unwrap().clear();
        self.recent_deletes.lock().unwrap().clear();
    }

    // Validate against the *pre-send* parent, before append_user moves the ref.
    pub fn consume(
        &self,
        c: &storage::Connection,
        s: &Session,
        kind: ReplyKind,
        content: Option<&str>,
        guidance: &str,
        id: Option<&str>,
    ) -> storage::Result<Option<DirectorTurnPlan>> {
        let Some(id) = id else {
            self.discard(&s.id, None);
            return Ok(None);
        };
        let pending = {
            let mut map = self.pending_previews.lock().unwrap();
            if map.get(&s.id).is_none_or(|v| v.id != id) {
                return Err(stale().into());
            }
            map.remove(&s.id).unwrap()
        };
        let (target, plan) = pending.ready.ok_or_else(stale)?;
        if !providers::settings::<AppSettings>(c, "app")?.director_enabled(s)
            || target
                != Target::read(c, s, kind, content, guidance)
                    .map_err(|_| stale())?
                    .0
        {
            return Err(stale().into());
        }
        Ok(Some(plan))
    }

    // A manual send does not advance the assistant-turn TTL.
    pub fn manual_send(
        &self,
        c: &storage::Connection,
        s: &mut Session,
        node: &StoryNode,
    ) -> storage::Result<Radar> {
        if !rewrite(&node.content)
            || !providers::settings::<AppSettings>(c, "app")?.director_enabled(s)
        {
            return Ok(Radar::default());
        }
        let radar = self.radar(c, s, ReplyKind::Send, true, node.depth)?;
        if radar.anchor.is_some() {
            story::update(c, s)?;
        }
        Ok(radar)
    }

    pub fn deleted(
        c: &storage::Connection,
        s: &Session,
        node: &str,
    ) -> storage::Result<Option<RecentDelete>> {
        if !providers::settings::<AppSettings>(c, "app")?.director_enabled(s) {
            return Ok(None);
        }
        let n = story::latest(c, s, Some(node))?;
        Ok(summary(c, s, n)?.map(|(depth, summary)| RecentDelete {
            depth,
            summary,
            at: Instant::now(),
        }))
    }
    pub fn radar(
        &self,
        c: &storage::Connection,
        s: &mut Session,
        kind: ReplyKind,
        rewrite: bool,
        depth: i64,
    ) -> storage::Result<Radar> {
        let mut radar = Radar::default();
        let candidate = match kind {
            ReplyKind::Regenerate => {
                let depth = depth + 1;
                radar.regen = Some(depth);
                let repeated = self
                    .regen_streaks
                    .lock()
                    .unwrap()
                    .get(&(s.id.clone(), depth))
                    .is_some_and(|v| v.started.elapsed() < WINDOW && v.count >= 1);
                if repeated {
                    summary(c, s, story::latest(c, s, None)?)?
                        .map(|(d, text)| (d, text, "regenerate"))
                } else {
                    None
                }
            }
            ReplyKind::Send if rewrite => self
                .recent_deletes
                .lock()
                .unwrap()
                .get(&s.id)
                .filter(|v| v.at.elapsed() < WINDOW && depth.abs_diff(v.depth) <= 2)
                .map(|v| (v.depth, v.summary.clone(), "rewrite")),
            _ => None,
        };
        if let Some((depth, summary, reason)) = candidate {
            let anchor = AvoidanceAnchor {
                id: id(),
                depth,
                reason: reason.into(),
                summary,
                ttl_turns: 6,
                turns_elapsed: 0,
            };
            radar.anchor = Some(anchor);
            radar.attach(s);
        }
        Ok(radar)
    }
    pub fn settled(&self, sid: &str, radar: Radar) {
        let mut streaks = self.regen_streaks.lock().unwrap();
        streaks.retain(|(key, d), v| {
            v.started.elapsed() < WINDOW && (key != sid || Some(*d) == radar.regen)
        });
        if let Some(depth) = radar.regen {
            let row = streaks
                .entry((sid.to_owned(), depth))
                .or_insert_with(|| RegenStreak {
                    count: 0,
                    started: Instant::now(),
                });
            row.count += 1;
        }
        let rewrite = radar.anchor.is_some_and(|a| a.reason == "rewrite");
        self.recent_deletes
            .lock()
            .unwrap()
            .retain(|key, v| v.at.elapsed() < WINDOW && !(rewrite && key == sid));
    }
}

// Clip before taking the summary, while the removed node is still on its original path.
fn summary(
    c: &storage::Connection,
    s: &Session,
    n: StoryNode,
) -> storage::Result<Option<(i64, String)>> {
    let (_, hidden) =
        projection::with_hidden(c, s, projection::actor_view(s), &story::head(c, s)?)?;
    Ok(hidden
        .clip(&n.id, n.content, false)
        .map(|v| (n.depth, v.trim().chars().take(120).collect())))
}

#[derive(Default, Clone)]
pub(crate) struct Radar {
    regen: Option<i64>,
    anchor: Option<AvoidanceAnchor>,
}
impl Radar {
    fn attach(&self, s: &mut Session) {
        if let Some(anchor) = &self.anchor {
            s.avoidance_anchors.push(anchor.clone());
            let excess = s.avoidance_anchors.len().saturating_sub(8);
            s.avoidance_anchors.drain(..excess);
        }
    }

    pub fn save(&self, c: &storage::Connection, s: &mut Session) -> storage::Result<()> {
        self.attach(s);
        if s.avoidance_anchors.is_empty() {
            return Ok(());
        }
        for a in &mut s.avoidance_anchors {
            a.turns_elapsed = a.turns_elapsed.saturating_add(1);
        }
        s.avoidance_anchors
            .retain(|a| a.turns_elapsed < a.ttl_turns);
        story::update(c, s)
    }
}

impl Engine {
    pub(crate) async fn preview_director(&self, request: PreviewRequest) -> Result<Value> {
        let PreviewRequest {
            session_id,
            content,
            guidance,
            profile_id,
            regenerate,
            retry_pending_user,
            avoid_summary,
        } = request;
        let task = self.task().await;
        let preview_id = id();
        let trace = self.trace(Category::Llm, preview_id.clone());
        let _registration = {
            let mut pending = self.director.pending_previews.lock().unwrap();
            let registration = self.register(
                &task,
                session_id.clone(),
                ActiveTask {
                    task_id: preview_id.clone(),
                    kind: TaskKind::Chat,
                    session_id: Some(session_id.clone()),
                    subject_id: None,
                    label: "试戏预审".into(),
                },
            )?;
            pending.insert(
                session_id.clone(),
                PendingDirectorPreview {
                    id: preview_id.clone(),
                    ready: None,
                    cancel: task.cancel.clone(),
                },
            );
            registration
        };
        let _guard = PreviewGuard {
            state: &self.director,
            sid: &session_id,
            id: &preview_id,
        };
        let content = content.filter(|s| !regenerate && !s.trim().is_empty());
        let kind = if regenerate {
            ReplyKind::Regenerate
        } else if content.is_some() {
            ReplyKind::Send
        } else {
            ReplyKind::next(retry_pending_user)
        };
        let sid = session_id.clone();
        let state = self.director.clone();
        let work = async {
            let (s, mut plan, target, hooks, profile) = task
                .db
                .read(move |c| {
                    let mut s = story::get(c, &sid)?;
                    let head = story::head(c, &s)?;
                    let kind = kind.resolve(c, &head)?;
                    let guidance = chat::direction(kind, guidance);
                    let (target, hooks) = Target::read(c, &s, kind, content.as_deref(), &guidance)?;
                    let profile = providers::pick_optional(c, "llm", profile_id.as_deref())?
                        .unwrap_or_default();
                    let parent = if regenerate { &target.parent } else { &head };
                    let mut plan = memory::prepare(
                        c,
                        &s,
                        &profile,
                        projection::actor_view(&s),
                        String::new(),
                        parent,
                        kind.prompt_input(None),
                    )?;
                    if plan.director.is_none() {
                        return Err(Error::new("director.disabled", "请先开启片场导演。").into());
                    }
                    if let Some(text) = &content {
                        if let Some(index) = parse_choice_index(text)
                            && let Ok(node) = story::latest(c, &s, None)
                            && node.role != StoryRole::User
                            && let Some(choice) = node.meta.suggestions.get(index)
                            && plan.hidden.visible(&node.id, choice)
                        {
                            plan.preview_input(&s.player_name, choice);
                        } else {
                            plan.preview_input(&s.player_name, text);
                        }
                    }
                    state.radar(
                        c,
                        &mut s,
                        kind,
                        content.as_deref().is_some_and(rewrite),
                        plan.state.depth + i64::from(content.is_some()),
                    )?;
                    Ok((s, plan, target, hooks, profile))
                })
                .await?;
            plan.recall(&task.db).await?;
            let (ranked, _) = self.ranked(&plan, &task, true, &trace).await?;
            let scene = Scene {
                plan: &plan,
                ranked: &ranked,
                session: &s,
                guidance: &target.guidance,
                is_preview: true,
                depth: plan.state.depth + i64::from(target.content.is_some()),
                avoid_summary: avoid_summary.as_deref(),
            };
            let ctx = hooks::Context {
                attempt: 0,
                hooks: &hooks,
                task: &task,
                head: &plan.state.head_commit_id,
                session: &s.id,
                character: s.protagonist_character_id.as_deref(),
                regenerate,
                profile: &profile,
                trace: &trace,
            };
            // Preview state is shared only between the two director stages.
            let turn = prepare(
                &ctx,
                scene,
                &mut hooks::States::new(),
                &mut script_host::Pending::default(),
            )
            .await?;
            Ok((target, turn))
        };
        let (target, turn) = tokio::select! {biased;
            _=task.cancel.cancelled()=>Err(ai::cancelled()),
            result=trace.scope(work)=>result,
        }?;
        let result = json!(DirectorPreviewResult {
            preview_id: preview_id.clone(),
            brief: turn.brief.clone(),
            dice: turn.dice.clone(),
            tools: turn.tools.clone(),
            pending_trackers: turn.brief.tracker_summary.clone(),
            matched_skills: turn.brief.preloaded_skills.clone()
        });
        let mut pending = self.director.pending_previews.lock().unwrap();
        task.current()?;
        let entry = pending
            .get_mut(&session_id)
            .filter(|p| p.id == preview_id)
            .ok_or_else(stale)?;
        if task.cancel.is_cancelled() {
            return Err(ai::cancelled());
        }
        entry.ready = Some((target, turn));
        Ok(result)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::sync::oneshot;

    #[tokio::test]
    async fn cancellation_is_registered_before_read_and_cleanup_survives_dropped_future() {
        let engine = Engine::open(":memory:".into()).await.unwrap();
        let db = engine.db.clone();
        let (started, ready) = oneshot::channel();
        let (release, wait) = oneshot::channel();
        // In-memory reads share the writer. Keep the very first read queued.
        let blocker = tokio::spawn(async move {
            db.exclusive(move |_| {
                started.send(()).unwrap();
                let _ = wait.blocking_recv();
                Ok(())
            })
            .await
        });
        ready.await.unwrap();
        let preview = || {
            engine.preview_director(PreviewRequest {
                session_id: "missing".into(),
                content: None,
                guidance: None,
                profile_id: None,
                regenerate: false,
                retry_pending_user: false,
                avoid_summary: None,
            })
        };
        for cancel in [true, false] {
            let mut pending = Box::pin(preview());
            tokio::select! { biased;
                _ = &mut pending => panic!("first read should be queued"),
                _ = std::future::ready(()) => {}
            }
            assert!(
                engine
                    .director
                    .pending_previews
                    .lock()
                    .unwrap()
                    .contains_key("missing")
            );
            if cancel {
                assert!(engine.director.discard("missing", None));
                assert_eq!(pending.await.unwrap_err().code, "job.cancelled");
            } else {
                drop(pending);
            }
            assert!(!engine.director.discard("missing", None));
        }
        release.send(()).unwrap();
        blocker.await.unwrap().unwrap();
        assert!(preview().await.is_err());
        assert!(!engine.director.discard("missing", None));
    }
}
