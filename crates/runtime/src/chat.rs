use super::*;
use std::sync::atomic::AtomicBool;

// Tool output is itself a JSON string inside the next request.
fn result_cost(text: &str) -> usize {
    json!(text).to_string().chars().count() - 2
}

/// Keep structured results parseable, trimming entire entries before encoding.
pub(super) fn bounded_result(mut value: Value, limit: usize) -> String {
    let encoded = value.to_string();
    if result_cost(&encoded) <= limit {
        return encoded;
    }
    // Prefer complete story fragments over lower-priority fact matches.
    let mut remaining = limit.saturating_sub(128);
    let mut trim = |entries: &mut Vec<Value>| {
        entries.retain(|item| {
            let cost = result_cost(&item.to_string()) + 1;
            if cost > remaining {
                return false;
            }
            remaining -= cost;
            true
        });
    };
    match &mut value {
        Value::Array(entries) => trim(entries),
        Value::Object(obj) => {
            if let Some(story) = obj.get_mut("story").and_then(Value::as_array_mut) {
                trim(story);
            }
            for (name, value) in obj {
                if name != "story"
                    && let Some(entries) = value.as_array_mut()
                {
                    trim(entries);
                }
            }
        }
        Value::String(text) => {
            let mut end = text
                .char_indices()
                .nth(limit.saturating_sub(4))
                .map_or(text.len(), |(i, _)| i);
            loop {
                text.truncate(text.floor_char_boundary(end));
                let encoded = json!(text).to_string();
                if result_cost(&encoded) <= limit || end == 0 {
                    return encoded;
                }
                end /= 2;
            }
        }
        _ => (),
    }
    let encoded = value.to_string();
    if result_cost(&encoded) <= limit {
        encoded
    } else {
        json!({"error":"结果过长，请缩小查询范围。"}).to_string()
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum ReplyKind {
    Send,
    NextTurn,
    RetryPendingUser,
    Regenerate,
}

impl ReplyKind {
    pub(super) fn next(retry_pending_user: bool) -> Self {
        if retry_pending_user {
            Self::RetryPendingUser
        } else {
            Self::NextTurn
        }
    }

    pub(super) fn resolve(self, c: &storage::Connection, head: &str) -> storage::Result<Self> {
        if self == Self::RetryPendingUser && !story::last_is_user(c, head)? {
            return Ok(Self::NextTurn);
        }
        Ok(self)
    }

    pub(super) fn prompt_input(self, new_id: Option<&str>) -> story::PromptInput<'_> {
        match new_id {
            Some(id) => story::PromptInput::New(id),
            None if matches!(self, Self::Regenerate | Self::RetryPendingUser) => {
                story::PromptInput::Existing
            }
            None => story::PromptInput::None,
        }
    }
}

pub(super) struct Reply {
    pub kind: ReplyKind,
    pub content: Option<String>,
    pub pre_patch: Option<CognitivePatch>,
    pub scenario_kv_patch: Vec<KvPatchItem>,
    pub guidance: Option<String>,
    pub director_preview_id: Option<String>,
    pub director_brief_override: Option<DirectorBriefPatch>,
}

pub(super) fn direction(kind: ReplyKind, guidance: Option<String>) -> String {
    if kind == ReplyKind::RetryPendingUser {
        return String::new();
    }
    let guidance = guidance.as_deref().map(str::trim).filter(|s| !s.is_empty());
    if kind == ReplyKind::NextTurn {
        let mut text =
            "续写指引：紧接上一楼末尾自然推进，不重复前文已写内容，保留玩家决定权。".to_string();
        if let Some(guidance) = guidance {
            text.push_str(guidance);
        }
        return text;
    }
    guidance.map_or(String::new(), |v| {
        format!(
            "{}：{v}",
            if kind == ReplyKind::Regenerate {
                "重写指导"
            } else {
                "幕后导向"
            }
        )
    })
}

// Retain only a possible UTF-8 token prefix. Ordinary prose streams immediately.
fn strip_signal(text: &mut String, pending: &mut String, token: &str) -> bool {
    if token.is_empty() {
        return false;
    }
    if !pending.is_empty() {
        text.insert_str(0, pending);
        pending.clear();
    }
    let found = text.contains(token);
    if found {
        *text = text.replace(token, "");
    }
    if let Some(i) = text.rfind('※')
        && token.starts_with(&text[i..])
    {
        *pending = text.split_off(i);
    }
    found
}

struct Turn {
    director: Option<director::DirectorTurnPlan>,
    director_patch: Option<DirectorBriefPatch>,
    radar: director::Radar,
    safe_mode: bool,
    session: Session,
    head: String,
    edit_version: i64,
    regenerate: bool,
    brief: String,
    attempt: u8,
    continuation: Option<String>,
    patch: Option<serde_json::Map<String, Value>>,
    plan: memory::Plan,
    provider: ai::ChatProvider,
    hooks: Vec<script_host::Hook>,
}
impl Turn {
    fn signal(&self) -> &str {
        self.director
            .as_ref()
            .map_or("", |d| d.close_token.as_str())
    }
    fn hook_context<'a>(&'a self, trace: &'a Trace, task: &'a Task) -> hooks::Context<'a> {
        hooks::Context {
            attempt: self.attempt,
            hooks: &self.hooks,
            task,
            head: &self.plan.state.head_commit_id,
            session: &self.session.id,
            character: self.session.protagonist_character_id.as_deref(),
            regenerate: self.regenerate,
            profile: self.provider.profile(),
            trace,
        }
    }
}
#[derive(Default)]
struct Output {
    signal_prefix: ai::ChatDelta,
    arc_closed_by_signal: bool,
    director_injected: bool,
    skills_injected: bool,
    recall: Option<RecallXRay>,
    // Cancellation during post-processing must discard partial Hook edits.
    raw_pseudo: Option<ai::ChatDelta>,
    interruption: Option<Error>,
    content: String,
    thinking: String,
    tools: agent_tools::Tools,
    pending: script_host::Pending,
}

impl Engine {
    pub(super) async fn chat_provider(&self, mut profile: LlmProfile) -> Result<ai::ChatProvider> {
        let secret = if profile.has_custom_auth() {
            let store = self.secrets.clone();
            profile = tokio::task::spawn_blocking(move || -> Result<_> {
                for (key, value) in &mut profile.extra_headers {
                    if LlmProfile::auth_header(key) {
                        *value = store.get(value)?;
                    }
                }
                Ok(profile)
            })
            .await
            .map_err(|_| secret_error())??;
            None
        } else {
            self.secret(&profile.secret_ref).await?
        };
        ai::ChatProvider::new(profile, secret)
    }

    pub(super) async fn generate_reply(
        &self,
        sid: String,
        profile_id: Option<String>,
        reply: Reply,
    ) -> Result<Value> {
        if reply.content.is_none() && !reply.scenario_kv_patch.is_empty() {
            return Err(Error::invalid("提交剧本战果需要玩家输入。"));
        }
        if reply.director_preview_id.is_some()
            && (reply.pre_patch.is_some() || !reply.scenario_kv_patch.is_empty())
        {
            return Err(Error::invalid(
                "试戏预审不可与手动状态补丁同时提交，请重新预审。",
            ));
        }
        let task = self.task().await;
        let busy = || Error::new("generation.busy", "本局正在生成。");
        if self.jobs.lock().unwrap().contains_key(&sid) {
            return Err(busy());
        }
        let session_id = sid.clone();
        let (profile, expected, previous, hooks) = self
            .db
            .read(move |c| {
                let session = story::get(c, &session_id)?;
                let head = story::head(c, &session)?;
                let profile = providers::chat(c, profile_id.as_deref());
                let hooks = script_host::load(c, &session, None)?;
                Ok((profile, session, head, hooks))
            })
            .await?;
        let error_target = hooks
            .iter()
            .any(|h| h.event == HookEvent::OnError)
            .then(|| (expected.active_branch_ref_id.clone(), previous.clone()));
        self.start_reply(task.clone(), (expected, previous), (profile, hooks), reply)
            .await
            .inspect_err(|error| {
                if error.code != "generation.busy"
                    && let Some(target) = error_target
                {
                    hooks::on_error(
                        task,
                        self.trace(Category::System, id()),
                        sid,
                        target,
                        error.code.clone(),
                        hooks::States::new(),
                    );
                }
            })
    }

    async fn start_reply(
        &self,
        task: Task,
        (expected, previous): (Session, String),
        (profile, hooks): (storage::Result<LlmProfile>, Vec<script_host::Hook>),
        reply: Reply,
    ) -> Result<Value> {
        let Reply {
            kind,
            content,
            pre_patch,
            scenario_kv_patch,
            guidance,
            director_preview_id,
            director_brief_override,
        } = reply;
        let namespace =
            (!scenario_kv_patch.is_empty()).then(|| expected.scenario_snapshot.namespace());
        // A standalone manual pre-patch survives a failed reply. A game outcome
        // belongs to the user node and reverts as one unit with its scenario KV.
        let can_revert = kind == ReplyKind::Send
            && content.is_some()
            && (pre_patch.is_none() || namespace.is_some());
        let sid = expected.id.clone();
        let mut provider = self.chat_provider(profile?).await?;
        let generation_id = id();
        let trace = self.trace(Category::Llm, generation_id.clone());
        let registration = self.register_job(
            &task,
            sid.clone(),
            ActiveTask {
                task_id: generation_id.clone(),
                kind: TaskKind::Chat,
                session_id: Some(sid.clone()),
                subject_id: None,
                label: "生成回复".into(),
            },
            kind == ReplyKind::Regenerate,
        )?;
        let hook_log = trace.clone();
        let director_state = self.director.clone();
        let mut turn = task
            .write(move |c| {
                let (mut session, head) = story::current_reply(c, &expected, &previous)?;
                let kind = kind.resolve(c, &head)?;
                let brief = direction(kind, guidance);
                let director = director_state.consume(
                    c,
                    &session,
                    kind,
                    content.as_deref(),
                    &brief,
                    director_preview_id.as_deref(),
                )?;
                let regenerate = kind == ReplyKind::Regenerate;
                let rewrite = content.as_deref().is_some_and(director::rewrite);
                let current_input = if let Some(text) = content {
                    Some(story::append_user(c, &session, text, pre_patch, &scenario_kv_patch)?.id)
                } else {
                    if let Some(patch) = pre_patch {
                        cognition::revise(c, &session.id, patch, None)?;
                    }
                    None
                };
                let head = story::head(c, &session)?;
                let edit_version = story::edit_version(c, &session)?;
                let parent = if regenerate {
                    story::reply_parent(c, &session)?
                } else {
                    head.clone()
                };
                let plan = memory::prepare(
                    c,
                    &session,
                    provider.profile(),
                    projection::actor_view(&session),
                    String::new(),
                    &parent,
                    kind.prompt_input(current_input.as_deref()),
                )?;
                let radar = if plan.director.is_some() {
                    provider.clear_profile_tools()?;
                    director_state.radar(c, &mut session, kind, rewrite, plan.state.depth)?
                } else {
                    director::Radar::default()
                };
                if !brief.is_empty() {
                    // A zero optional budget leaves only system, latest turn and direction.
                    let (required, _) = plan.assemble(RecallXRay::default(), "", &brief);
                    let p = provider.profile();
                    if provider.input_chars(&required, &[])?
                        > (p.context_window - p.output_limit()) as usize
                    {
                        return Err(Error::new("model.context", "本轮导向超过上下文预算。").into());
                    }
                }
                let mut hooks = hooks;
                let safe_mode = providers::settings::<AppSettings>(c, "app")?.safe_mode;
                if !hooks.is_empty() && safe_mode {
                    hook_log.info("安全模式已跳过生命周期 Hook");
                    hooks.clear();
                }
                Ok(Turn {
                    director,
                    director_patch: director_brief_override,
                    radar,
                    safe_mode,
                    attempt: 0,
                    continuation: None,
                    patch: None,
                    edit_version,
                    session,
                    head,
                    regenerate,
                    brief,
                    plan,
                    provider,
                    hooks,
                })
            })
            .await?;
        if let Some(plugin_id) = &namespace {
            self.bus.publish(Event::PluginKvChanged {
                plugin_id: plugin_id.clone(),
                session_id: Some(sid.clone()),
            });
        }
        if let Err(e) = turn.plan.recall(&task.db).await {
            trace.child(Category::Cognition).record(
                DevLogLevel::Warn,
                "全文检索失败，跳过召回",
                Some(&e.to_string()),
            );
        }
        let jobs = self.jobs.lock().unwrap();
        if jobs
            .get(&sid)
            .is_none_or(|j| j.info.task_id != generation_id)
        {
            return Err(ai::cancelled());
        }
        self.director.backstage_errors.lock().unwrap().remove(&sid);
        let cursor = self.bus.publish(Event::Started {
            pseudo_stream: turn.provider.profile().stream_mode == StreamMode::PseudoStream,
            session_id: sid.clone(),
            generation_id: generation_id.clone(),
            character_id: turn.session.protagonist_character_id.clone(),
        }) - 1;
        drop(jobs);
        let response = json!(Generation {
            generation_id: generation_id.clone(),
            session_id: sid.clone(),
            cursor
        });
        let engine = self.clone();
        tokio::spawn(async move {
            let mut out = Output::default();
            let mut states = hooks::States::new();
            let result = trace
                .scope(engine.stream(&mut turn, &trace, &task, &mut out, &mut states))
                .await;
            let branch = turn.session.active_branch_ref_id.clone();
            let notify_error = turn.hooks.iter().any(|h| h.event == HookEvent::OnError);
            let head = turn.head.clone();
            let edit_version = turn.edit_version;
            let mut cancelled =
                task.cancel.is_cancelled() || matches!(&result,Err(e) if e.code=="job.cancelled");
            let interruption = out.interruption.as_ref().map(|e| e.code.clone());
            let mut finish_reason = out.tools.meta.finish_reason;
            let (result, had_prose) = match result {
                Err(e) if !cancelled => (Err(e), !out.content.trim().is_empty()),
                _ => {
                    // Only allow rollback if the writer actually confirmed empty prose.
                    let had_prose = Arc::new(AtomicBool::new(true));
                    let result = engine
                        .finish(turn, out, &mut cancelled, &task, &trace, had_prose.clone())
                        .await;
                    (result, had_prose.load(Ordering::Relaxed))
                }
            };
            // Keep the job registered until the rollback transaction has committed.
            let mut restored_head = None;
            if can_revert && !had_prose {
                let sid = sid.clone();
                let branch = branch.clone();
                let user_commit = head.clone();
                match task
                    .write(move |c| {
                        story::revert_orphan_user(c, &sid, &branch, &user_commit, edit_version)
                    })
                    .await
                {
                    Ok(parent) => restored_head = parent,
                    Err(e) => trace.record(
                        DevLogLevel::Warn,
                        &format!("未能撤销本次发送 · {e}"),
                        e.details.as_deref(),
                    ),
                }
            }
            let user_reverted = restored_head.is_some();
            if user_reverted && let Some(plugin_id) = namespace {
                engine.bus.publish(Event::PluginKvChanged {
                    plugin_id,
                    session_id: Some(sid.clone()),
                });
            }
            if cancelled {
                finish_reason = Some(FinishReason::Cancelled);
            }
            if result.is_ok() || cancelled {
                trace.info(&format!("finish_reason = {}", json!(finish_reason)));
            }
            if cancelled {
                trace.record(DevLogLevel::Warn, "生成取消", None);
            }
            if !cancelled || result.is_err() {
                trace.finish("生成", &result);
            }
            let jobs = engine.jobs.lock().unwrap();
            if jobs
                .get(&sid)
                .is_none_or(|j| j.info.task_id != generation_id)
            {
                return;
            }
            drop(jobs);
            drop(registration);
            if !cancelled
                && notify_error
                && let Some(code) = result
                    .as_ref()
                    .err()
                    .map(|error| error.code.clone())
                    .or(interruption)
            {
                hooks::on_error(
                    task.clone(),
                    trace.clone(),
                    sid.clone(),
                    (branch.clone(), restored_head.unwrap_or(head)),
                    code,
                    states,
                );
            }
            match result {
                Ok(node) => {
                    let node_id = node.as_ref().map(|n| n.node.clone());
                    engine.bus.publish(Event::Finished {
                        session_id: sid.clone(),
                        generation_id,
                        node_id,
                        cancelled,
                        user_reverted,
                        finish_reason,
                    });
                    if let Some(node) = node
                        && !cancelled
                        && (node.historian || node.writer)
                    {
                        engine.after_reply(
                            sid,
                            node,
                            branch,
                            task,
                            trace.child(Category::Cognition),
                        );
                    }
                }
                Err(error) => {
                    engine.bus.publish(Event::Failed {
                        session_id: sid,
                        generation_id,
                        user_reverted,
                        error,
                    });
                }
            }
        });
        Ok(response)
    }

    async fn stream(
        &self,
        turn: &mut Turn,
        trace: &Trace,
        task: &Task,
        out: &mut Output,
        states: &mut hooks::States,
    ) -> Result<()> {
        let original = turn.brief.clone();
        loop {
            let result = Box::pin(self.stream_attempt(turn, trace, task, out, states)).await;
            if task.cancel.is_cancelled() {
                return Err(ai::cancelled());
            }
            if result.is_err() || out.interruption.is_some() {
                self.flush_signal(trace.id(), turn, out).await?;
            }
            if turn.continuation.is_some()
                && !out.content.is_empty()
                && let Some(error) = result.as_ref().err().or(out.interruption.as_ref())
                && (error.code.starts_with("provider.") || error.code.starts_with("model."))
            {
                trace.record(
                    DevLogLevel::Warn,
                    &format!("续写未完成，保留已有正文 · {error}"),
                    error.details.as_deref(),
                );
                if turn.director.is_some() {
                    out.interruption = Some(error.clone());
                }
                out.tools.meta.finish_reason = Some(FinishReason::Length);
                return Ok(());
            }
            let ctx = turn.hook_context(trace, task);
            let control = if let Some(error) = result.as_ref().err().or(out.interruption.as_ref()) {
                ctx.recover(error, &out.content, states, &mut out.pending)
                    .await?
            } else if out.tools.meta.finish_reason == Some(FinishReason::ContentFilter) {
                None
            } else {
                let previous = turn
                    .hooks
                    .iter()
                    .any(|h| h.event == HookEvent::AfterLlmReply)
                    .then(|| out.content.clone());
                // Hooks need the complete text, including a reply made up of
                // only a prefix. Keep that suffix off the public stream.
                let token = turn.signal();
                if previous.is_some() && !token.is_empty() {
                    out.content.push_str(&out.signal_prefix.content);
                    out.thinking.push_str(&out.signal_prefix.thinking);
                    out.signal_prefix = Default::default();
                }
                let control = ctx
                    .after(
                        &mut out.content,
                        &mut out.thinking,
                        &mut out.tools.meta,
                        states,
                        &mut out.pending,
                    )
                    .await?;
                if previous.is_some() && !token.is_empty() {
                    out.arc_closed_by_signal |=
                        strip_signal(&mut out.content, &mut out.signal_prefix.content, token);
                    strip_signal(&mut out.thinking, &mut out.signal_prefix.thinking, token);
                }
                if matches!(control, Some(hooks::Control::Continue(_)))
                    && previous.as_ref() != Some(&out.content)
                {
                    self.reset_draft(trace.id(), turn, out).await?;
                }
                control
            };
            let Some(control) = control else {
                self.flush_signal(trace.id(), turn, out).await?;
                return result;
            };
            turn.attempt += 1;
            turn.brief.clone_from(&original);
            turn.patch = None;
            match control {
                hooks::Control::Continue(prompt) => {
                    out.raw_pseudo = None;
                    turn.continuation = Some(prompt);
                    out.tools.meta.finish_reason = None;
                }
                hooks::Control::Retry {
                    profile,
                    delay,
                    patch,
                    guidance,
                } => {
                    if let Some(key) = profile {
                        let profile = task
                            .db
                            .read(move |c| providers::chat(c, Some(&key)))
                            .await?;
                        turn.provider = self.chat_provider(profile).await?;
                        if turn.plan.director.is_some() {
                            turn.provider.clear_profile_tools()?;
                        }
                    }
                    if let Some(text) = guidance.filter(|s| !s.trim().is_empty()) {
                        turn.brief.push('\n');
                        turn.brief.push_str(&text);
                    }
                    turn.patch = patch;
                    turn.continuation = None;
                    out.pending.retain_director();
                    *out = Output {
                        pending: std::mem::take(&mut out.pending),
                        ..Default::default()
                    };
                    self.reset_draft(trace.id(), turn, out).await?;
                    if delay > 0 {
                        tokio::select! {biased;
                            _=task.cancel.cancelled()=>return Err(ai::cancelled()),
                            _=tokio::time::sleep(std::time::Duration::from_millis(delay))=>{}
                        }
                    }
                }
            }
        }
    }

    // A provider EOF can be followed by a Hook continuation. Only release
    // unmatched characters when the entire chain ends or is interrupted.
    async fn flush_signal(&self, gid: &str, turn: &Turn, out: &mut Output) -> Result<()> {
        let tail = std::mem::take(&mut out.signal_prefix);
        self.append_delta(gid, &turn.session.id, out, tail).await
    }

    async fn append_delta(
        &self,
        gid: &str,
        sid: &str,
        out: &mut Output,
        part: ai::ChatDelta,
    ) -> Result<()> {
        if out.thinking.len() + out.content.len() + part.content.len() + part.thinking.len()
            > 2 * 1024 * 1024
        {
            return Err(Error::new("generation.size", "本次回应过长。"));
        }
        if !part.thinking.is_empty() {
            out.thinking.push_str(&part.thinking);
            self.emit(
                gid,
                sid,
                Event::ThinkingDelta {
                    session_id: sid.into(),
                    generation_id: gid.into(),
                    text: part.thinking,
                },
            )
            .await?;
        }
        if !part.content.is_empty() {
            out.content.push_str(&part.content);
            self.emit(
                gid,
                sid,
                Event::Delta {
                    session_id: sid.into(),
                    generation_id: gid.into(),
                    text: part.content,
                },
            )
            .await?;
        }
        Ok(())
    }

    async fn reset_draft(&self, gid: &str, turn: &Turn, out: &Output) -> Result<()> {
        let sid = turn.session.id.as_str();
        self.emit(
            gid,
            sid,
            Event::ResetDraft {
                pseudo_stream: turn.provider.profile().stream_mode == StreamMode::PseudoStream,
                session_id: sid.into(),
                generation_id: gid.into(),
            },
        )
        .await?;
        if !out.content.is_empty() {
            self.emit(
                gid,
                sid,
                Event::Delta {
                    session_id: sid.into(),
                    generation_id: gid.into(),
                    text: out.content.clone(),
                },
            )
            .await?;
        }
        if !out.thinking.is_empty() {
            self.emit(
                gid,
                sid,
                Event::ThinkingDelta {
                    session_id: sid.into(),
                    generation_id: gid.into(),
                    text: out.thinking.clone(),
                },
            )
            .await?;
        }
        Ok(())
    }

    async fn stream_attempt(
        &self,
        turn: &mut Turn,
        trace: &Trace,
        task: &Task,
        out: &mut Output,
        states: &mut hooks::States,
    ) -> Result<()> {
        let cancel = &task.cancel;
        let gid = trace.id();
        let plan = &turn.plan;
        let enabled = plan.agent_tools && plan.director.is_none();
        if enabled && turn.continuation.is_none() {
            out.tools = tokio::select! {biased;_=cancel.cancelled()=>return Err(ai::cancelled()),v=agent_tools::Tools::available(self,plan,cancel,trace)=>v?};
        }
        let recall = trace.child(Category::Cognition);
        let (mut ranked, cache) = tokio::select! {biased;_=cancel.cancelled()=>return Err(ai::cancelled()),r=recall.scope(self.ranked(plan, task, false, &recall))=>r?};
        let recall_duration = recall.elapsed();
        if plan.director.is_some() {
            if turn.director.is_none() {
                let scene = director::Scene {
                    plan,
                    ranked: &ranked,
                    session: &turn.session,
                    guidance: &turn.brief,
                    is_preview: false,
                    depth: plan.state.depth,
                    avoid_summary: None,
                };
                turn.director = Some(
                    Box::pin(director::prepare(
                        &turn.hook_context(trace, task),
                        scene,
                        states,
                        &mut out.pending,
                    ))
                    .await?,
                );
            }
            if let (Some(director), Some(patch)) = (&mut turn.director, turn.director_patch.take())
            {
                director.apply(patch, plan);
            }
        }
        let curated = turn
            .director
            .as_ref()
            .and_then(|d| d.curated_memories.as_deref());
        if let Some(ids) = curated {
            ranked = plan.curate_recall(ranked, ids);
        }
        let direct = Message::text("user", "工具已结束，请直接写正文。");
        let p = turn.provider.profile();
        let limit = (p.context_window - p.output_limit()) as usize;
        let ctx = turn.hook_context(trace, task);
        let mut contributions = ctx
            .contributions(plan, &turn.session, states, &mut out.pending)
            .await?;
        let prefix_len = out.content.len();
        let mut tail = vec![];
        if let Some(prompt) = &turn.continuation {
            tail.push(Message::text("assistant", out.content.clone()));
            tail.push(Message::text("user", prompt.clone()));
        }
        // Freeze the static hook once. The fixed reservation includes the scene
        // envelope and the maximum anchor, independent of this turn's axes.
        if !contributions.prefix.is_empty() {
            let (mut reserved, _) = plan.assemble(
                RecallXRay::default(),
                &"x".repeat(STYLE_TAIL_ANCHOR_MAX_CHARS),
                &turn.brief,
            );
            reserved.extend_from_slice(&tail);
            let room = limit.saturating_sub(turn.provider.input_chars(&reserved, &[])? + 2);
            let prefix = &mut contributions.prefix;
            let mut used = 0;
            if let Some((end, _)) = prefix.char_indices().find(|(_, ch)| {
                used += match ch {
                    '\n' | '\r' | '\t' | '"' | '\\' => 2,
                    '\x00'..='\x1f' => 6,
                    _ => 1,
                };
                used > room
            }) {
                prefix.truncate(end);
            }
        }
        let mut director_tail = turn
            .director
            .as_ref()
            .map_or_else(String::new, |d| d.render(true));
        let fixed_cost =
            |director_tail: &str, instructions: &str, direction: &str, specs: &[Value]| {
                let (mut messages, _) = plan.assemble_with(
                    RecallXRay::default(),
                    instructions,
                    direction,
                    &contributions,
                    director_tail,
                    false,
                );
                messages.extend_from_slice(&tail);
                turn.provider.input_chars(&messages, specs)
            };
        let mut direction = turn.brief.clone();
        if let Some(d) = &turn.director
            && fixed_cost(&director_tail, "", &direction, &[])? > limit
        {
            director_tail = d.render(false);
            if fixed_cost(&director_tail, "", &direction, &[])? > limit
                && d.updates.is_empty()
                && d.dice.is_empty()
            {
                director_tail.clear();
            } else {
                out.director_injected = true;
            }
        } else if turn.director.is_some() {
            out.director_injected = true;
            out.skills_injected = true;
        }
        if !plan.style_tail.is_empty() {
            let anchored = if direction.is_empty() {
                plan.style_tail.clone()
            } else {
                format!("{}\n{direction}", plan.style_tail)
            };
            if fixed_cost(&director_tail, "", &anchored, &[])? <= limit {
                direction = anchored;
            }
        }
        let mut instructions = String::new();
        let mut specs: &[Value] = &[];
        let mut tools = false;
        if enabled {
            let candidate = agent_tools::Tools::instructions(plan);
            let available = out.tools.specs.as_slice();
            if fixed_cost(&director_tail, &candidate, &direction, available)?
                + direct.content.chars().count()
                + 4
                <= limit
            {
                instructions = candidate;
                specs = available;
                tools = true;
            }
        }
        let mut ray = ranked.clone();
        if tools {
            let reserve = json!(specs).to_string().chars().count();
            ray.budget = ray.budget.saturating_sub(reserve as u32);
        }
        // Only optional tail, memories and older turns shrink on wire retries.
        let (base, selected) = loop {
            let (mut base, selected) = plan.assemble_with(
                ray,
                &instructions,
                &direction,
                &contributions,
                &director_tail,
                curated.is_some(),
            );
            base.extend_from_slice(&tail);
            let used = turn.provider.input_chars(&base, specs)?;
            if used <= limit || selected.budget == 0 {
                break (base, selected);
            }
            ray = ranked.clone();
            ray.budget = (selected.used as usize).saturating_sub(used - limit) as u32;
        };
        recall.info_with_duration(&plan.recall_summary(&selected, cache), recall_duration);
        out.recall = Some(selected);
        let mut exchanges = vec![];
        let mut seen = std::collections::HashSet::new();
        let mut streams = hooks::Streams::new(&turn.hooks);
        let wire = turn
            .hooks
            .iter()
            .any(|h| h.event == HookEvent::BeforeHttpBody);
        let mut plugin_tools = turn
            .hooks
            .iter()
            .any(|h| matches!(h.event, HookEvent::BeforeLlmRequest | HookEvent::OnToolCall))
            || turn.patch.as_ref().is_some_and(|p| p.contains_key("tools"));
        for step in 0..=3 {
            let mut allow = (tools || plugin_tools) && step < 3;
            let specs = if allow && tools {
                out.tools.specs.as_slice()
            } else {
                &[]
            };
            let mut request = hooks::Request {
                replaced_messages: false,
                messages: base.clone(),
                tools: specs.into(),
                tools_cleared: false,
                patches: vec![],
            };
            request.messages.extend_from_slice(&exchanges);
            if !turn.hooks.is_empty() {
                ctx.before(step, allow, &mut request, states, &mut out.pending)
                    .await?;
            }
            let hooks::Request {
                replaced_messages,
                mut messages,
                tools: overrides,
                tools_cleared,
                mut patches,
            } = request;
            if step == 0
                && let Some(patch) = &turn.patch
            {
                patches.push(patch.clone());
            }
            if tools_cleared
                || (plan.director.is_some()
                    && overrides.is_empty()
                    && !patches.iter().any(|patch| {
                        patch
                            .get("tools")
                            .and_then(Value::as_array)
                            .is_some_and(|a| !a.is_empty())
                    }))
            {
                allow = false;
            }
            let mut specs = allow.then_some(overrides.as_ref());
            if messages.iter().any(|m| !m.images.is_empty()) {
                messages = task.db.read(move |c| resolve_images(c, messages)).await?;
            }
            let mut used = turn
                .provider
                .patched_input_chars(&messages, specs, &patches)?;
            if allow && used > limit {
                allow = false;
                specs = None;
                used = turn
                    .provider
                    .patched_input_chars(&messages, specs, &patches)?;
            }
            if !allow && step > 0 {
                messages.push(direct.clone());
                used = turn
                    .provider
                    .patched_input_chars(&messages, specs, &patches)?;
            }
            if used > limit {
                return Err(Error::new("model.context", "本次输入超出模型窗口。"));
            }
            let request = trace.child(Category::Llm);
            let sink = request.clone();
            let log = ai::RequestLog {
                used,
                step,
                attempt: turn.attempt,
                safe_mode: turn.safe_mode,
                hooks: format!(
                    "prefix={}c, tail={}c, before=replacedMsgs:{replaced_messages}/patchKeys:{}/tools:{}",
                    contributions.prefix.chars().count(),
                    contributions.tail.chars().count(),
                    patches.iter().map(|p| p.len()).sum::<usize>(),
                    matches!(overrides, std::borrow::Cow::Owned(_))
                ),
                record: Box::new(move |summary, details| {
                    sink.record(DevLogLevel::Info, summary, Some(details))
                }),
            };
            let (context, state, pending) = (&ctx, &mut *states, &mut out.pending);
            let input = &messages;
            let transform = wire.then_some(move |body| async move {
                let raw = context.wire(step, body, state, pending).await?;
                let mut parsed: Value = serde_json::from_str(&raw)?;
                let removed = !allow && ai::ChatProvider::strip_tools(&mut parsed);
                if ai::ChatProvider::wire_input_chars(input, &parsed) > limit {
                    return Err(Error::new("model.context", "本次输入超出模型窗口。"));
                }
                Ok(if removed { parsed.to_string() } else { raw })
            });
            if cancel.is_cancelled() {
                return Err(ai::cancelled());
            }
            if turn.director.is_some() {
                let session = turn.session.clone();
                let head = turn.head.clone();
                task.db
                    .read(move |c| {
                        story::current_reply(c, &session, &head)?;
                        Ok(())
                    })
                    .await?;
            }
            let mut stream = ai::REQUEST_DIAGNOSTIC
                .scope(
                    log,
                    turn.provider.start_custom(
                        &messages,
                        specs,
                        cancel,
                        &patches,
                        !turn
                            .hooks
                            .iter()
                            .any(|h| h.event == HookEvent::OnRecoverableError),
                        transform,
                    ),
                )
                .await?;
            let token = turn.signal();
            let mut received = (0, 0);
            loop {
                let pending = &mut out.signal_prefix;
                let (mut part, done) = match stream.next(cancel).await {
                    Ok(Some(part)) => {
                        if p.stream_mode == StreamMode::PseudoStream
                            && stream
                                .finish_reason()
                                .is_some_and(|r| r != FinishReason::ToolCalls)
                        {
                            let raw = out.raw_pseudo.get_or_insert_with(|| ai::ChatDelta {
                                content: out.content.clone(),
                                thinking: out.thinking.clone(),
                            });
                            raw.content.push_str(&part.content);
                            raw.thinking.push_str(&part.thinking);
                        }
                        received.0 += part.content.len();
                        received.1 += part.thinking.len();
                        (part, false)
                    }
                    Ok(None)
                        if streams.is_some()
                            && stream.finish_reason() != Some(FinishReason::ToolCalls) =>
                    {
                        (ai::ChatDelta::default(), true)
                    }
                    Ok(None) => break,
                    Err(error) => {
                        request.usage(stream.usage());
                        if error.error.code == "job.cancelled" || cancel.is_cancelled() {
                            return Err(ai::cancelled());
                        }
                        if turn.regenerate
                            || (error.partial_content.trim().is_empty()
                                && out.content.trim().is_empty())
                        {
                            return Err(error.error);
                        }
                        request.record(
                            DevLogLevel::Warn,
                            &format!("流式中断，保留已接收正文 · {}", error.error),
                            error.error.details.as_deref(),
                        );
                        // Downstream listeners hold the oldest unconsumed text.
                        // The provider can also retain a partial inline thinking tag.
                        if let Some(streams) = &streams {
                            streams.recover(&mut out.content, &mut out.thinking);
                        }
                        pending
                            .content
                            .push_str(&error.partial_content[received.0..]);
                        pending
                            .thinking
                            .push_str(&error.partial_thinking[received.1..]);
                        out.interruption = Some(error.error);
                        out.tools.meta.finish_reason = Some(FinishReason::Length);
                        return Ok(());
                    }
                };
                if !token.is_empty() {
                    out.arc_closed_by_signal |=
                        strip_signal(&mut part.content, &mut pending.content, token);
                    strip_signal(&mut part.thinking, &mut pending.thinking, token);
                }
                if let Some(streams) = &mut streams {
                    part = streams
                        .apply(&ctx, part, done, states, &mut out.pending)
                        .await?;
                }
                if out.content.is_empty() && !part.content.is_empty() {
                    request.info("TTFT · 首字");
                }
                self.append_delta(gid, &turn.session.id, out, part).await?;
                if done {
                    break;
                }
            }
            request.usage(stream.usage());
            let reason = stream.finish_reason();
            let mut assistant = stream.into_message();
            if matches!(
                reason,
                Some(FinishReason::ContentFilter | FinishReason::Length)
            ) || assistant.tool_calls.is_empty()
            {
                out.tools.meta.finish_reason = reason;
                return Ok(());
            }
            if !allow {
                return Err(Error::invalid("本轮工具步骤已用尽。"));
            }
            out.signal_prefix.content.clear();
            // Text alongside tool calls belongs to the assistant exchange.
            if out.content.len() > prefix_len {
                out.content.truncate(prefix_len);
                self.reset_draft(gid, turn, out).await?;
            }
            let mut calls = std::mem::take(&mut assistant.tool_calls);
            let mut arguments = Vec::with_capacity(calls.len());
            for (index, call) in calls.iter_mut().enumerate() {
                if call.id.is_empty() {
                    call.id = format!("call_{step}_{index}");
                }
                let args = serde_json::from_str::<Value>(&call.arguments_raw)
                    .ok()
                    .filter(Value::is_object);
                if args.is_none() {
                    call.arguments_raw = "{}".into();
                }
                arguments.push(args);
            }
            let mut results = Vec::with_capacity(calls.len());
            for (call, args) in calls.iter().zip(arguments) {
                let name = call.name.clone();
                let readonly = matches!(
                    name.as_str(),
                    "recall_memory" | "check_world" | "web_search" | "read_skill"
                );
                let mut terminal = None;
                let result = match args {
                    Some(args)
                        if tools && readonly && !seen.insert((name.clone(), args.to_string())) =>
                    {
                        Err(Error::invalid(
                            "本轮已调用过相同工具和参数，请使用已有结果或修改参数。",
                        ))
                    }
                    Some(args) => {
                        let custom = ctx.tool_call(
                            step,
                            &name,
                            &args,
                            &mut terminal,
                            states,
                            &mut out.pending,
                        );
                        if !tools {
                            custom.await
                        } else {
                            out.tools
                                .execute(self, plan, &name, &args, (task, trace), custom)
                                .await
                        }
                    }
                    None => Err(Error::invalid(
                        "工具参数必须是有效的 JSON 对象，请修正后重试。",
                    )),
                };
                if cancel.is_cancelled() {
                    return Err(ai::cancelled());
                }
                let (summary, value) =
                    result.unwrap_or_else(|e| ("工具未完成".into(), json!({"error":e.message})));
                out.tools.meta.tools.push(ToolTrace {
                    name,
                    summary: summary.clone(),
                });
                self.emit(
                    gid,
                    &turn.session.id,
                    Event::ToolStatus {
                        session_id: turn.session.id.clone(),
                        generation_id: gid.into(),
                        summary,
                    },
                )
                .await?;
                if let Some(mut reply) = terminal {
                    if !token.is_empty() {
                        out.arc_closed_by_signal |= reply.content.contains(token);
                        reply.content = reply.content.replace(token, "");
                        reply.thinking = reply.thinking.replace(token, "");
                    }
                    hooks::metadata(
                        &mut out.tools.meta,
                        &reply.output,
                        reply.plugin_id.as_deref(),
                    );
                    out.tools.meta.finish_reason = Some(FinishReason::Stop);
                    if !reply.thinking.is_empty() {
                        out.thinking.push_str(&reply.thinking);
                        self.emit(
                            gid,
                            &turn.session.id,
                            Event::ThinkingDelta {
                                session_id: turn.session.id.clone(),
                                generation_id: gid.into(),
                                text: reply.thinking,
                            },
                        )
                        .await?;
                    }
                    out.content.push_str(&reply.content);
                    self.emit(
                        gid,
                        &turn.session.id,
                        Event::Delta {
                            session_id: turn.session.id.clone(),
                            generation_id: gid.into(),
                            text: reply.content,
                        },
                    )
                    .await?;
                    return Ok(());
                }
                results.push(value);
            }
            assistant.tool_calls.clone_from(&calls);
            // Only nonterminal tools need a complete exchange for the next request.
            let start = messages.len();
            messages.push(assistant);
            messages.extend(calls.iter().map(|call| Message::tool(call, String::new())));
            messages.push(direct.clone());
            let mut remaining =
                limit.saturating_sub(turn.provider.patched_input_chars(&messages, None, &[])?);
            messages.pop();
            if remaining < calls.len() * 40 {
                tools = false;
                plugin_tools = false;
                continue;
            }
            for (index, value) in results.into_iter().enumerate() {
                let budget = (remaining / (calls.len() - index)).min(3000);
                let reply = bounded_result(value, budget);
                remaining -= result_cost(&reply);
                messages[start + 1 + index].content.push_str(&reply);
            }
            exchanges.extend(messages.into_iter().skip(start));
        }
        Ok(())
    }
    async fn emit(&self, gid: &str, sid: &str, event: Event) -> Result<()> {
        let jobs = self.jobs.lock().unwrap();
        if jobs
            .get(sid)
            .is_none_or(|j| j.info.task_id != gid || j.cancel.is_cancelled())
        {
            return Err(ai::cancelled());
        }
        self.bus.publish(event);
        Ok(())
    }
    async fn finish(
        &self,
        turn: Turn,
        mut out: Output,
        cancelled: &mut bool,
        task: &Task,
        trace: &Trace,
        had_prose: Arc<AtomicBool>,
    ) -> Result<Option<world::AfterReply>> {
        let cancel = task.cancel.clone();
        let stopped = *cancelled;
        let rewound_session = turn.regenerate.then(|| turn.session.id.clone());
        let session = turn.session.clone();
        let version = turn.edit_version;
        let radar = turn.radar.clone();
        let interrupted = out.interruption.is_some()
            || out.tools.meta.finish_reason == Some(FinishReason::ContentFilter);
        let recall = out.recall.take().map(|ray| {
            let window = turn.plan.window(&ray);
            (ray, window)
        });
        let (node, stopped, rewind, plugins) = task
            .write(move |c| {
                let stopped = stopped || cancel.is_cancelled();
                if stopped {
                    if let Some(raw) = out.raw_pseudo {
                        out.content = raw.content;
                        out.thinking = raw.thinking;
                        out.tools.meta = Default::default();
                    } else if turn.regenerate {
                        return Ok((None, true, None, Vec::new()));
                    } else {
                        out.content.push_str(&out.signal_prefix.content);
                        out.thinking.push_str(&out.signal_prefix.thinking);
                    }
                    out.tools.meta.finish_reason = Some(FinishReason::Cancelled);
                }
                let token = turn.signal();
                if !token.is_empty() {
                    out.arc_closed_by_signal |= out.content.contains(token);
                    out.content = out.content.replace(token, "");
                    out.thinking = out.thinking.replace(token, "");
                }
                if out.content.trim().is_empty() {
                    had_prose.store(false, Ordering::Relaxed);
                    if stopped {
                        return Ok((None, true, None, Vec::new()));
                    }
                    if out.tools.meta.finish_reason == Some(FinishReason::ContentFilter) {
                        return Err(Error::new(
                            "provider.content_filter",
                            "服务商的内容策略拦截了本次回应，未返回正文。",
                        )
                        .into());
                    }
                    return Err(Error::new("generation.empty", "模型没有返回正文。").into());
                }
                let settle = !stopped && !interrupted;
                let (mut s, live_head) = story::current_reply(c, &turn.session, &turn.head)?;
                if story::edit_version(c, &s)? != turn.edit_version {
                    return Err(
                        Error::new("generation.stale", "正文已变化，已跳过这次回复。").into(),
                    );
                }
                let parent = if turn.regenerate {
                    &turn.plan.state.head_commit_id
                } else {
                    &live_head
                };
                let n = story::reply(
                    c,
                    &s,
                    parent,
                    out.content,
                    (!out.thinking.is_empty()).then_some(out.thinking),
                    turn.provider.profile().model.clone(),
                )?;
                let plugins = if settle {
                    out.pending.save(c, &n.commit_id)?
                } else {
                    Vec::new()
                };
                let mut closed = false;
                let mut meta = out.tools.meta;
                if settle {
                    turn.radar.save(c, &mut s)?;
                    if let Some(mut director) = turn.director {
                        if !out.skills_injected {
                            director.brief.preloaded_skills.clear();
                        }
                        if !out.director_injected {
                            director.brief.dramatic_focus.clear();
                            director.brief.adjudication.clear();
                            director.brief.risk_guards.clear();
                            director.brief.degraded = true;
                        }
                        if out.director_injected {
                            closed = director.settle(
                                c,
                                &s,
                                parent,
                                &turn.plan,
                                out.arc_closed_by_signal,
                            )?;
                        }
                        let mut cards = director.cards;
                        for card in meta.cards {
                            hooks::merge_card(&mut cards, card);
                        }
                        meta.cards = cards;
                        meta.director = Some(director.brief);
                        director.dice.append(&mut meta.dice);
                        meta.dice = director.dice;
                        director.tools.append(&mut meta.tools);
                        meta.tools = director.tools;
                        out.tools.updates = director.updates;
                    }
                }
                if settle && !out.tools.updates.is_empty() {
                    meta.settled_trackers = out
                        .tools
                        .updates
                        .keys()
                        .map(|(subject, key)| SettledTrackerKey {
                            subject_entity_id: subject.clone(),
                            key: key.clone(),
                        })
                        .collect();
                    let state = projection::at(c, &s, Perspective::Director, parent)?;
                    let mut patch = CognitivePatch::default();
                    for change in out.tools.updates.into_values() {
                        let old = state.claims.iter().find(|c| {
                            c.predicate == change.predicate
                                && c.subject_entity_id == change.subject_entity_id
                        });
                        match old {
                            Some(old) if old.id == change.id => {
                                // A tool settles a new value. Its caller observes the
                                // result, other holders keep their previous reading.
                                let key = id();
                                if old.visibility == Visibility::Secret
                                    && let Some(viewer) = &turn.plan.viewer
                                {
                                    patch.knowledge.push(KnowledgePatch {
                                        entity_id: viewer.clone(),
                                        claim_id: key.clone(),
                                        via: Some(Via::Witnessed),
                                        ..Default::default()
                                    });
                                }
                                patch.claims.push(Claim {
                                    id: key,
                                    subject_entity_id: old.subject_entity_id.clone(),
                                    predicate: old.predicate.clone(),
                                    value: change.value,
                                    visibility: old.visibility,
                                    ..Default::default()
                                });
                            }
                            None if change.id.is_empty() => patch.claims.push(change),
                            _ => {
                                return Err(
                                    Error::new("generation.stale", "轨道已变化或不可见。").into()
                                );
                            }
                        }
                    }
                    meta.trackers =
                        cognition::apply(c, &s, &state, &n.commit_id, patch, Some(&n))?.trackers;
                }
                let app: AppSettings = providers::settings(c, "app")?;
                if settle
                    && app.historian_enabled(&s)
                    && providers::bound(c, &app, model_slot::HISTORIAN)?.is_some()
                {
                    meta.chronicle_status = Some("pending".into());
                }
                if meta.director.is_some()
                    || meta.chronicle_status.is_some()
                    || app.agent_tools_enabled(&s)
                    || meta.finish_reason.is_some()
                    || !meta.cards.is_empty()
                    || !meta.suggestions.is_empty()
                    || !meta.tools.is_empty()
                {
                    cognition::save_meta(c, &n.id, &meta)?;
                }
                Ok((
                    Some(world::AfterReply {
                        node: n.id,
                        commit: n.commit_id,
                        closed,
                        historian: settle && app.historian_enabled(&s),
                        writer: settle
                            && app.director_enabled(&s)
                            && s.director_mode != DirectorMode::Stagehand
                            && app.model_bindings.contains_key(model_slot::DIRECTOR),
                    }),
                    stopped,
                    if turn.regenerate {
                        hooks::Notice::rewind(c, &s, "regenerate_last")?
                    } else {
                        None
                    },
                    plugins,
                ))
            })
            .await?;
        if node.is_some() {
            let mut errors = self.director.backstage_errors.lock().unwrap();
            if errors
                .get(&session.id)
                .is_some_and(|(branch, _)| *branch == session.active_branch_ref_id)
            {
                errors.remove(&session.id);
            }
        }
        task.bus.commit_kv_changed(&session.id, plugins);
        if !stopped && !interrupted && node.is_some() {
            self.director.settled(&session.id, radar);
        }
        if let Some(session_id) = rewound_session
            && node.is_some()
        {
            task.workers.clear_session(&session_id);
        }
        if let Some(notice) = rewind {
            notice.send(task.clone(), trace.clone());
        }
        if !stopped
            && let Some(reply) = &node
            && let Some((ray, window)) = recall
        {
            self.recall
                .remember(&session, &reply.commit, version, ray, window)
                .await;
        }
        *cancelled = stopped;
        Ok(node)
    }
}

fn resolve_images(
    c: &storage::Connection,
    mut messages: Vec<Message>,
) -> storage::Result<Vec<Message>> {
    let mut total = 0;
    for image in messages.iter_mut().flat_map(|m| &mut m.images) {
        if let Some(id) = image.asset_id.take() {
            let info = assets::info(c, &id)?;
            total += info.byte_length;
            if info.mime_type != image.mime_type || info.byte_length > 8 << 20 || total > 20 << 20 {
                return Err(Error::invalid("图片资产类型不符或超过大小上限。").into());
            }
            image.base64 = Some(STANDARD.encode(assets::bytes(c, &id)?.1));
        }
    }
    ai::validate_images(&messages)?;
    Ok(messages)
}

#[test]
fn inline_images_obey_both_decoded_size_limits() {
    let db = storage::Connection::open_in_memory().unwrap();
    let image = |bytes| {
        let mut msg = Message::text("user", "");
        msg.images.push(MessageImage {
            mime_type: "image/jpeg".into(),
            base64: Some(STANDARD.encode(vec![0; bytes])),
            asset_id: None,
        });
        msg
    };
    assert!(resolve_images(&db, vec![image((8 << 20) + 1)]).is_err());
    assert!(
        resolve_images(
            &db,
            vec![image(8 << 20), image(8 << 20), image((4 << 20) + 1)]
        )
        .is_err()
    );
}
