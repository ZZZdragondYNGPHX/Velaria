use super::*;
use std::time::{Duration, Instant};

pub(super) fn output_limit(event: HookEvent) -> usize {
    match event {
        HookEvent::BeforeHttpBody | HookEvent::BeforeLlmRequest => 32 << 20,
        _ => HOOK_LIMIT,
    }
}

// Keep the 2 MiB envelope for ordinary hooks. Only encoded image data
// and the separately bounded raw HTTP body can exceed it.
pub(super) fn check_output(event: HookEvent, output: &Value, bytes: usize) -> HookResult<()> {
    if bytes <= HOOK_LIMIT || event == HookEvent::BeforeHttpBody {
        return Ok(());
    }
    let image_bytes: usize = output["messages"]
        .as_array()
        .into_iter()
        .flatten()
        .flat_map(|m| m["images"].as_array().into_iter().flatten())
        .filter_map(|image| image["base64"].as_str())
        .map(str::len)
        .sum();
    if event == HookEvent::BeforeLlmRequest && bytes.saturating_sub(image_bytes) <= HOOK_LIMIT {
        Ok(())
    } else {
        Err("输出超过 2 MiB".into())
    }
}

#[derive(Clone, Debug)]
pub(super) struct HookError {
    pub reason: &'static str,
    pub detail: Option<String>,
}

impl From<&'static str> for HookError {
    fn from(reason: &'static str) -> Self {
        Self {
            reason,
            detail: None,
        }
    }
}

pub(super) type HookResult<T> = std::result::Result<T, HookError>;

#[cfg(not(target_os = "android"))]
async fn command(hook: &script_host::Hook, input: &Value) -> HookResult<Vec<u8>> {
    use std::process::Stdio;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    let mut command = tokio::process::Command::new(&hook.command);
    command
        .args(&hook.args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    let mut owner = ai::OwnedChild::spawn(&mut command).map_err(|_| "无法启动命令")?;
    let child = owner.child_mut();
    let mut stdin = child.stdin.take().unwrap();
    let stdout = child.stdout.take().unwrap();
    let write = async move {
        stdin
            .write_all(input.to_string().as_bytes())
            .await
            .map_err(|_| "写入命令输入失败")
    };
    let read = async move {
        let mut bytes = Vec::new();
        stdout
            .take(output_limit(hook.event) as u64 + 1)
            .read_to_end(&mut bytes)
            .await
            .map_err(|_| "读取命令输出失败")?;
        if bytes.len() > output_limit(hook.event) {
            return Err(if output_limit(hook.event) == HOOK_LIMIT {
                "输出超过 2 MiB"
            } else {
                "输出超过 32 MiB"
            });
        }
        Ok(bytes)
    };
    // Drain stdout while writing so neither end can fill its pipe and stall the other.
    let (_, bytes) = tokio::try_join!(write, read)?;
    if !child.wait().await.is_ok_and(|status| status.success()) {
        return Err("命令异常退出".into());
    }
    Ok(bytes)
}

async fn http(hook: &script_host::Hook, input: &Value) -> HookResult<Vec<u8>> {
    let client = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .map_err(|_| "无法初始化 HTTP 客户端")?;
    let mut response = client
        .post(&hook.url)
        .json(input)
        .send()
        .await
        .map_err(|_| "HTTP 请求失败")?;
    if !response.status().is_success() {
        return Err("HTTP 状态异常".into());
    }
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(|_| "读取 HTTP 响应失败")? {
        if bytes.len() + chunk.len() > output_limit(hook.event) {
            return Err(if output_limit(hook.event) == HOOK_LIMIT {
                "输出超过 2 MiB"
            } else {
                "输出超过 32 MiB"
            }
            .into());
        }
        bytes.extend_from_slice(&chunk);
    }
    Ok(bytes)
}

async fn execute(
    hook: &script_host::Hook,
    input: &Value,
    task: &Task,
    target: (&str, &str),
    pending: &mut script_host::Pending,
    deadline: script_vm::Deadline,
) -> HookResult<script_host::Staged> {
    let bytes = match hook.transport {
        HookTransport::Script => {
            return script_host::run_once(task, target, hook, input, pending, deadline).await;
        }
        HookTransport::Http => http(hook, input).await?,
        #[cfg(not(target_os = "android"))]
        HookTransport::Command => command(hook, input).await?,
        #[cfg(target_os = "android")]
        HookTransport::Command => return Err("Android 不支持本地命令".into()),
    };
    if bytes.is_empty() {
        return Err("输出为空".into());
    }
    let output: Value = serde_json::from_slice(&bytes).map_err(|_| {
        if bytes.len() > HOOK_LIMIT {
            "输出超过 2 MiB，且不是有效 JSON"
        } else {
            "输出不是有效 JSON"
        }
    })?;
    check_output(hook.event, &output, bytes.len())?;
    if !output.is_object() {
        return Err("输出需要 JSON 对象".into());
    }
    check_result(hook.event, &output)?;
    Ok(script_host::Staged::external(output))
}

fn warn(hook: &script_host::Hook, trace: &Trace, error: impl Into<HookError>) {
    let HookError { reason, detail } = error.into();
    trace.child(Category::System).record_redacted(
        DevLogLevel::Warn,
        &format!("跳过 Hook「{}」 · {reason}", hook.name),
        detail,
    );
}

pub(super) async fn run(
    hook: &script_host::Hook,
    input: Value,
    trace: &Trace,
    task: &Task,
    target: (&str, &str),
    pending: &mut script_host::Pending,
) -> Result<Option<script_host::Staged>> {
    let version = hook.version.clone();
    let skip = task
        .db
        .read(move |c| {
            Ok(if providers::settings::<AppSettings>(c, "app")?.safe_mode {
                Some("安全模式已跳过生命周期 Hook")
            } else if !version.active(c)? {
                Some("已跳过停用或变更的生命周期 Hook")
            } else {
                None
            })
        })
        .await?;
    if let Some(reason) = skip {
        trace.info(reason);
        return Ok(None);
    }
    let timeout = Duration::from_millis(hook.effective_timeout_ms().into());
    let (deadline, mut clock) = tokio::sync::watch::channel(Instant::now() + timeout);
    let expired = async {
        loop {
            let end = *clock.borrow_and_update();
            tokio::select! {
                _=tokio::time::sleep_until(end.into())=>break,
                result=clock.changed()=>if result.is_err(){break},
            }
        }
    };
    let result = tokio::select! {
        biased;
        _ = task.cancel.cancelled() => return Err(ai::cancelled()),
        _ = expired => Err("执行超时".into()),
        value = execute(hook, &input, task, target, pending, deadline) => value,
    };
    match result {
        Ok(value) => Ok(Some(value)),
        Err(reason) => {
            warn(hook, trace, reason);
            Ok(None)
        }
    }
}

fn replacement(value: &Value) -> Option<Vec<Message>> {
    value
        .as_array()?
        .iter()
        .map(|item| {
            let role = match item["role"].as_str()? {
                "system" => "system",
                "user" => "user",
                "assistant" => "assistant",
                "tool" => "tool",
                _ => return None,
            };
            let mut message = Message::text(role, item["content"].as_str().unwrap_or_default());
            if let Some(images) = item.get("images") {
                message.images = serde_json::from_value(images.clone()).ok()?;
            }
            if role == "tool" {
                message.tool_call_id = Some(item["toolCallId"].as_str()?.into());
                message.name = item["name"].as_str().map(str::to_owned);
            } else if role == "assistant" {
                if let Some(calls) = item.get("toolCalls") {
                    message.tool_calls = serde_json::from_value(calls.clone()).ok()?;
                }
                message.reasoning_content = item["reasoningContent"].as_str().map(str::to_owned);
                if let Some(blocks) = item.get("reasoningBlocks") {
                    message.reasoning_blocks = serde_json::from_value(blocks.clone()).ok()?;
                }
            }
            (!message.content.is_empty()
                || !message.images.is_empty()
                || !message.tool_calls.is_empty())
            .then_some(message)
        })
        .collect::<Option<Vec<_>>>()
        .filter(|items| !items.is_empty())
}

pub(super) struct Terminal {
    pub content: String,
    pub thinking: String,
    pub output: Value,
    pub plugin_id: Option<String>,
}

pub(super) fn metadata(meta: &mut NodeMeta, output: &Value, plugin: Option<&str>) {
    if let Some(items) = output["suggestions"].as_array() {
        meta.suggestions = items
            .iter()
            .filter_map(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .take(6)
            .map(|s| s.chars().take(256).collect())
            .collect();
    }
    cards(&mut meta.cards, output, plugin);
}

pub(super) fn cards(cards: &mut Vec<PassageCard>, output: &Value, plugin: Option<&str>) {
    for item in output["cards"].as_array().into_iter().flatten() {
        let text = |key: &str, n| {
            item[key]
                .as_str()
                .unwrap_or_default()
                .trim()
                .chars()
                .take(n)
                .collect::<String>()
        };
        let title = text("title", 64);
        let body = text("body", 4000);
        if title.is_empty() || body.is_empty() {
            continue;
        }
        let mut key = item["id"].as_str().unwrap_or_default().trim().to_owned();
        if key.is_empty() {
            key = id();
        }
        let card = PassageCard {
            id: key,
            plugin_id: plugin.filter(|s| !s.trim().is_empty()).map(str::to_owned),
            title,
            body,
            badge: text("badge", 24),
            collapsed: item["collapsed"] == true,
        };
        merge_card(cards, card);
    }
}

pub(super) fn merge_card(cards: &mut Vec<PassageCard>, card: PassageCard) {
    if let Some(current) = cards
        .iter_mut()
        .find(|c| c.id == card.id && c.plugin_id == card.plugin_id)
    {
        *current = card;
    } else if cards.len() < 8 {
        cards.push(card);
    }
}

pub(super) enum Control {
    Retry {
        profile: Option<String>,
        delay: u64,
        patch: Option<serde_json::Map<String, Value>>,
        guidance: Option<String>,
    },
    Continue(String),
}

fn retry(output: &Value, recovery: bool) -> Result<Control> {
    let profile = output
        .get("profileId")
        .filter(|v| !v.is_null())
        .map(|v| {
            v.as_str()
                .map(str::to_owned)
                .ok_or_else(|| Error::invalid("模型标识无效。"))
        })
        .transpose()?;
    Ok(Control::Retry {
        profile,
        delay: if recovery {
            output["delayMs"].as_u64().unwrap_or_default().min(5000)
        } else {
            0
        },
        patch: output["bodyPatch"]
            .as_object()
            .filter(|_| recovery)
            .cloned(),
        guidance: output["guidance"]
            .as_str()
            .filter(|_| !recovery)
            .map(str::to_owned),
    })
}

pub(super) struct Context<'a> {
    pub attempt: u8,
    pub hooks: &'a [script_host::Hook],
    pub task: &'a Task,
    pub head: &'a str,
    pub session: &'a str,
    pub character: Option<&'a str>,
    pub regenerate: bool,
    pub profile: &'a LlmProfile,
    pub trace: &'a Trace,
}

impl Context<'_> {
    async fn stage(
        &self,
        hook: &script_host::Hook,
        mut input: Value,
        states: &States,
        pending: &mut script_host::Pending,
    ) -> Result<Option<script_host::Staged>> {
        input["hookState"] = json!(states.get(hook.namespace()));
        run(
            hook,
            input,
            self.trace,
            self.task,
            (self.session, self.head),
            pending,
        )
        .await
    }

    pub(super) async fn invoke(
        &self,
        hook: &script_host::Hook,
        input: Value,
        states: &mut States,
        pending: &mut script_host::Pending,
    ) -> Result<Option<Value>> {
        Ok(self
            .stage(hook, input, states, pending)
            .await?
            .map(|staged| {
                save_state(states, hook, &staged.result);
                staged.accept(hook, pending)
            }))
    }

    pub(super) async fn contributions(
        &self,
        plan: &memory::Plan,
        session: &Session,
        states: &mut States,
        pending: &mut script_host::Pending,
    ) -> Result<Contributions> {
        let mut contributions = Contributions::default();
        if !self
            .hooks
            .iter()
            .any(|h| h.event == HookEvent::BeforePromptAssemble)
        {
            return Ok(contributions);
        }
        // Reuse the projected history, excluding system instructions and the current input.
        let mut history = plan.messages.iter().skip(1).rev().peekable();
        let user_input = history.next_if(|_| plan.visible_input()).map_or("", |m| {
            m.content
                .strip_prefix(&session.player_name)
                .and_then(|s| s.strip_prefix('：'))
                .unwrap_or(&m.content)
        });
        let mut recent: Vec<_> = history.take(2).map(|m| {
            json!({"role":m.role,"content":m.content.chars().take(600).collect::<String>()})
        }).collect();
        recent.reverse();
        let scenario = &session.scenario_snapshot;
        for hook in self
            .hooks
            .iter()
            .filter(|h| h.event == HookEvent::BeforePromptAssemble)
        {
            let input = json!({"event":hook.event,"sessionId":self.session,"model":self.profile.model,
                "provider":self.profile.provider_kind,"turnDepth":plan.state.depth,
                "scenarioId":scenario.id,"workId":scenario.work_id,
                "userInput":user_input,"recentMessages":recent});
            let Some(output) = self.invoke(hook, input, states, pending).await? else {
                continue;
            };
            for item in output["contributions"].as_array().into_iter().flatten() {
                let Some(content) = item["content"].as_str().filter(|s| !s.trim().is_empty())
                else {
                    continue;
                };
                let dest = match item
                    .get("tier")
                    .or_else(|| item.get("cacheTier"))
                    .and_then(Value::as_str)
                {
                    Some("static_prefix") => &mut contributions.prefix,
                    Some("dynamic_tail") => &mut contributions.tail,
                    _ => continue,
                };
                dest.push_str(content);
                dest.push('\n');
            }
        }
        Ok(contributions)
    }

    pub(super) async fn before(
        &self,
        step: usize,
        allow_tools: bool,
        request: &mut Request<'_>,
        states: &mut States,
        pending: &mut script_host::Pending,
    ) -> Result<()> {
        for hook in self
            .hooks
            .iter()
            .filter(|h| h.event == HookEvent::BeforeLlmRequest)
        {
            let input = json!({"event":hook.event,"sessionId":self.session,"model":self.profile.model,
            "provider":self.profile.provider_kind,"attempt":self.attempt,"step":step,"messages":request.messages,
            "traceId":self.trace.id(),"generationId":self.trace.id(),"characterId":self.character,
            "regenerate":self.regenerate,"tools":request.tools});
            let Some(mut staged) = self.stage(hook, input, states, pending).await? else {
                continue;
            };
            let output = &staged.result;
            let abort = output["abort"] == true;
            let mut messages = None;
            if !abort {
                let tools = output.get("tools").filter(|_| allow_tools);
                if tools
                    .is_some_and(|v| v.as_array().is_none_or(|a| !a.iter().all(Value::is_object)))
                {
                    warn(hook, self.trace, "工具数组无效");
                    continue;
                }
                if output.get("bodyPatch").is_some_and(|v| !v.is_object()) {
                    warn(hook, self.trace, "请求体补丁无效");
                    continue;
                }
                if let Some(items) = output.get("messages") {
                    let Some(next) = replacement(items) else {
                        warn(hook, self.trace, "消息数组无效");
                        continue;
                    };
                    messages = Some(next);
                }
            }
            if let Err(reason) = staged.save_global(self.task, hook).await {
                warn(hook, self.trace, reason);
                continue;
            }
            let output = &staged.result;
            if abort {
                save_state(states, hook, output);
                return Err(Error::new(
                    "hook.aborted",
                    output["reason"]
                        .as_str()
                        .filter(|s| !s.trim().is_empty())
                        .unwrap_or("Hook 已中止生成。"),
                ));
            }
            if let Some(mut next) = messages {
                for (old, new) in request.messages.iter().zip(&mut next) {
                    if old.role != new.role
                        || old.content != new.content
                        || old.images != new.images
                    {
                        break;
                    }
                    new.cache_control = old.cache_control;
                }
                request.replaced_messages = true;
                request.messages = next;
            }
            if let Some(tools) = output
                .get("tools")
                .filter(|_| allow_tools)
                .and_then(Value::as_array)
            {
                request.tools_cleared = tools.is_empty();
                request.tools = std::borrow::Cow::Owned(tools.clone());
            }
            if let Some(patch) = output["bodyPatch"].as_object() {
                request.patches.push(patch.clone());
            }
            save_state(states, hook, output);
            staged.accept(hook, pending);
        }
        Ok(())
    }

    pub(super) async fn wire(
        &self,
        step: usize,
        mut body: String,
        states: &mut States,
        pending: &mut script_host::Pending,
    ) -> Result<String> {
        for hook in self
            .hooks
            .iter()
            .filter(|h| h.event == HookEvent::BeforeHttpBody)
        {
            let input = json!({"event":hook.event,"sessionId":self.session,"generationId":self.trace.id(),
                "model":self.profile.model,"provider":self.profile.provider_kind,"step":step,"body":body});
            let Some(output) = self.invoke(hook, input, states, pending).await? else {
                continue;
            };
            if let Some(raw) = output["body"].as_str() {
                body = raw.to_owned();
            }
        }
        Ok(body)
    }

    pub(super) async fn tool_call(
        &self,
        step: usize,
        name: &str,
        arguments: &Value,
        terminal: &mut Option<Terminal>,
        states: &mut States,
        pending: &mut script_host::Pending,
    ) -> Result<(String, Value)> {
        for hook in self
            .hooks
            .iter()
            .filter(|h| h.event == HookEvent::OnToolCall && h.transport == HookTransport::Script)
        {
            let input = json!({"event":hook.event,"sessionId":self.session,"generationId":self.trace.id(),
                "step":step,"toolName":name,"arguments":arguments});
            let Some(mut output) = self.invoke(hook, input, states, pending).await? else {
                continue;
            };
            if output["handled"] != true {
                continue;
            }
            let summary = output["summary"]
                .as_str()
                .filter(|s| !s.trim().is_empty())
                .map_or_else(|| format!("调用 {name}"), str::to_owned);
            if output["finishTurn"] == true {
                let content = output["content"].as_str().unwrap();
                *terminal = Some(Terminal {
                    content: content.into(),
                    thinking: output["thinking"].as_str().unwrap_or_default().into(),
                    output,
                    plugin_id: hook.plugin_id.clone(),
                });
                return Ok((summary, Value::Null));
            }
            let result = output["result"].take();
            return Ok((summary, result));
        }
        Err(Error::invalid("未启用此工具。"))
    }

    pub(super) async fn recover(
        &self,
        error: &Error,
        partial: &str,
        states: &mut States,
        pending: &mut script_host::Pending,
    ) -> Result<Option<Control>> {
        if self.attempt >= 2
            || error.code == "provider.auth"
            || !error.code.starts_with("provider.")
        {
            return Ok(None);
        }
        for hook in self
            .hooks
            .iter()
            .filter(|h| h.event == HookEvent::OnRecoverableError)
        {
            let input = json!({"event":hook.event,"sessionId":self.session,"model":self.profile.model,
                "provider":self.profile.provider_kind,"attempt":self.attempt,"partialContent":partial,
                "error":{"code":error.code,"message":error.message}});
            if let Some(output) = self.invoke(hook, input, states, pending).await?
                && output["retry"] == true
            {
                return retry(&output, true).map(Some);
            }
        }
        Ok(None)
    }

    pub(super) async fn after(
        &self,
        content: &mut String,
        thinking: &mut String,
        meta: &mut NodeMeta,
        states: &mut States,
        pending: &mut script_host::Pending,
    ) -> Result<Option<Control>> {
        let mut next = None;
        for hook in self
            .hooks
            .iter()
            .filter(|h| h.event == HookEvent::AfterLlmReply)
        {
            let input = json!({"event":hook.event,"sessionId":self.session,"model":self.profile.model,
            "attempt":self.attempt,
            "content":content,"thinking":thinking,"finishReason":meta.finish_reason});
            let Some(output) = self.invoke(hook, input, states, pending).await? else {
                continue;
            };
            if let Some(text) = output["content"].as_str() {
                *content = text.to_owned();
            }
            if let Some(text) = output["thinking"].as_str() {
                *thinking = text.to_owned();
            }
            metadata(meta, &output, hook.plugin_id.as_deref());
            if self.attempt < 2 && next.is_none() {
                if output["retry"] == true {
                    next = Some(retry(&output, false)?);
                } else if output["continueTurn"] == true && !content.trim().is_empty() {
                    next = Some(Control::Continue(
                        output["prompt"]
                            .as_str()
                            .filter(|s| !s.trim().is_empty())
                            .unwrap_or("紧接上文末尾无缝续写，不重复前文。")
                            .to_owned(),
                    ));
                }
            }
        }
        Ok(next)
    }
}

#[derive(Default)]
pub(super) struct Contributions {
    pub prefix: String,
    pub tail: String,
}

pub(super) struct Notice {
    hooks: Vec<script_host::Hook>,
    pending: script_host::Pending,
    input: Value,
    states: States,
    session: String,
    branch: String,
    head: String,
}

impl Notice {
    pub fn rewind(
        c: &storage::Connection,
        session: &Session,
        reason: &str,
    ) -> storage::Result<Option<Self>> {
        let hooks = script_host::load(c, session, Some(HookEvent::OnRewind))?;
        if hooks.is_empty() {
            return Ok(None);
        }
        let head = story::head(c, session)?;
        let input = json!({"event":HookEvent::OnRewind, "sessionId":session.id,
            "branchRefId":session.active_branch_ref_id, "headCommitId":head,"reason":reason});
        Ok(Some(Self {
            pending: script_host::Pending::rewind(c, &head, &hooks)?,
            hooks,
            input,
            states: States::new(),
            session: session.id.clone(),
            branch: session.active_branch_ref_id.clone(),
            head,
        }))
    }
    pub fn send(self, task: Task, trace: Trace) {
        tokio::spawn(async move {
            let mut pending = self.pending;
            for hook in self.hooks {
                let mut input = self.input.clone();
                if hook.event == HookEvent::OnError {
                    input["hookState"] = json!(self.states.get(hook.namespace()));
                }
                match run(
                    &hook,
                    input,
                    &trace,
                    &task,
                    (&self.session, &self.head),
                    &mut pending,
                )
                .await
                {
                    Ok(Some(staged)) if hook.event == HookEvent::OnRewind => {
                        staged.accept(&hook, &mut pending);
                    }
                    Ok(_) => {}
                    Err(_) => return,
                }
            }
            let result = pending
                .save_notice(&task, &trace, self.session, self.branch, self.head)
                .await;
            if result.is_err() {
                trace.finish("通知脚本存储", &result);
            }
        });
    }
}

// Only the stable code crosses the hook boundary. Provider diagnostics can
// contain request URLs, headers and response bodies.
pub(super) fn on_error(
    task: Task,
    trace: Trace,
    session: String,
    (branch, head): (String, String),
    code: String,
    states: States,
) {
    if code == "job.cancelled" || task.cancel.is_cancelled() {
        return;
    }
    tokio::spawn(async move {
        let notice = task
            .db
            .read(move |c| {
                let hooks =
                    script_host::load(c, &story::get(c, &session)?, Some(HookEvent::OnError))?;
                if hooks.is_empty() {
                    return Ok(None);
                }
                let input =
                    json!({"event":HookEvent::OnError,"sessionId":session,"error":{"code":code}});
                Ok(Some(Notice {
                    pending: Default::default(),
                    hooks,
                    input,
                    states,
                    session,
                    branch,
                    head,
                }))
            })
            .await;
        if let Ok(Some(notice)) = notice {
            notice.send(task, trace);
        }
    });
}

pub(super) struct Request<'a> {
    pub replaced_messages: bool,
    pub messages: Vec<Message>,
    pub tools: std::borrow::Cow<'a, [Value]>,
    pub tools_cleared: bool,
    pub patches: Vec<serde_json::Map<String, Value>>,
}
pub(super) type States = HashMap<String, Value>;
pub(super) fn check_result(event: HookEvent, output: &Value) -> HookResult<()> {
    if output
        .get("hookState")
        .is_some_and(|value| value.to_string().len() > 64 << 10)
    {
        return Err("hookState 超过 64 KiB".into());
    }
    match event {
        HookEvent::OnStreamDelta
            if ["emit", "emitThinking"]
                .iter()
                .any(|key| output.get(key).is_some_and(|v| !v.is_string())) =>
        {
            Err("增量需要字符串".into())
        }
        HookEvent::BeforeHttpBody
            if output.get("body").is_some_and(|v| {
                v.as_str()
                    .is_none_or(|s| s.trim().is_empty() || s.len() > 20 << 20)
            }) =>
        {
            Err("请求体为空或超过 20 MiB".into())
        }
        HookEvent::AfterLlmReply
            if output
                .get("content")
                .is_some_and(|v| v.as_str().is_none_or(|s| s.trim().is_empty())) =>
        {
            Err("正文无效".into())
        }
        HookEvent::OnToolCall if output["handled"] == true => {
            if output["finishTurn"] == true {
                if output["content"]
                    .as_str()
                    .is_none_or(|s| s.trim().is_empty())
                {
                    return Err("终端工具缺少非空正文".into());
                }
            } else if output.get("result").is_none() {
                return Err("工具缺少返回结果".into());
            }
            Ok(())
        }
        _ => Ok(()),
    }
}

fn save_state(states: &mut States, hook: &script_host::Hook, output: &Value) {
    if let Some(value) = output.get("hookState") {
        states.insert(hook.namespace().to_owned(), value.clone());
    }
}

struct Listener<'a> {
    hook: &'a script_host::Hook,
    script: script_host::Script,
    held: ai::ChatDelta,
    remaining: Duration,
}
pub(super) struct Streams<'a>(Vec<Listener<'a>>);
impl<'a> Streams<'a> {
    pub fn new(hooks: &'a [script_host::Hook]) -> Option<Self> {
        let listeners: Vec<_> = hooks
            .iter()
            .filter(|h| h.event == HookEvent::OnStreamDelta && h.transport == HookTransport::Script)
            .map(|hook| Listener {
                hook,
                script: Default::default(),
                held: Default::default(),
                remaining: Duration::from_millis(hook.effective_timeout_ms().into()),
            })
            .collect();
        (!listeners.is_empty()).then_some(Self(listeners))
    }
    pub fn recover(&self, content: &mut String, thinking: &mut String) {
        for listener in self.0.iter().rev() {
            content.push_str(&listener.held.content);
            thinking.push_str(&listener.held.thinking);
        }
    }
    pub async fn apply(
        &mut self,
        ctx: &Context<'_>,
        mut part: ai::ChatDelta,
        done: bool,
        states: &mut States,
        pending: &mut script_host::Pending,
    ) -> Result<ai::ChatDelta> {
        for listener in &mut self.0 {
            if listener.remaining.is_zero() {
                continue;
            }
            let hook = listener.hook;
            let start = Instant::now();
            let deadline = start + listener.remaining;
            let input = json!({"event":hook.event,"sessionId":ctx.session,"generationId":ctx.trace.id(),
                "delta":part.content,"thinkingDelta":part.thinking,"done":done,"hookState":states.get(hook.namespace())});
            let invoke = script_host::run(
                ctx.task,
                (ctx.session, ctx.head),
                hook,
                &input,
                pending,
                tokio::sync::watch::channel(deadline).0,
                &mut listener.script,
            );
            let result = tokio::select! {
                biased;
                _=ctx.task.cancel.cancelled()=>return Err(ai::cancelled()),
                _=tokio::time::sleep_until(deadline.into())=>Err("执行超时".into()),
                output=invoke=>output,
            };
            listener.remaining = listener.remaining.saturating_sub(start.elapsed());
            let result = if listener.remaining.is_zero() {
                Err("执行超时".into())
            } else {
                result
            };
            match result {
                Ok(staged) => {
                    let output = staged.accept(hook, pending);
                    save_state(states, hook, &output);
                    // Retain suppressed input until the next emission. A later
                    // failure (including a failed flush) must not swallow it.
                    for (key, text, held) in [
                        ("emit", &mut part.content, &mut listener.held.content),
                        (
                            "emitThinking",
                            &mut part.thinking,
                            &mut listener.held.thinking,
                        ),
                    ] {
                        if let Some(replacement) = output[key].as_str() {
                            held.push_str(text);
                            // A sentence can end halfway through the newest delta.
                            // A rewritten emission replaces the buffered input.
                            if held.starts_with(replacement) {
                                held.drain(..replacement.len());
                            } else {
                                held.clear();
                            }
                            *text = replacement.into();
                        }
                        if done {
                            held.clear();
                        }
                    }
                }
                Err(reason) => {
                    listener.remaining = Duration::ZERO;
                    listener.script = Default::default();
                    part.content
                        .insert_str(0, &std::mem::take(&mut listener.held.content));
                    part.thinking
                        .insert_str(0, &std::mem::take(&mut listener.held.thinking));
                    warn(hook, ctx.trace, reason);
                }
            }
        }
        Ok(part)
    }
}

#[test]
fn replacement_round_trips_signed_tool_exchanges() {
    let messages = json!([{
        "role":"assistant","content":"","reasoningContent":"选择工具",
        "reasoningBlocks":[{"type":"thinking","signature":"signed"}],
        "toolCalls":[{"id":"a","name":"lookup","argumentsRaw":"{}","thoughtSignature":"opaque"}]
    },{"role":"tool","name":"lookup","toolCallId":"a","content":"42"}]);
    assert_eq!(json!(replacement(&messages).unwrap()), messages);
    assert!(replacement(&json!([{"role":"user","images":[]}])).is_none());
}
