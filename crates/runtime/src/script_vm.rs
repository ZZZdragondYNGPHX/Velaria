//! Boa's GC is thread-local. One worker owns a context and parsed program,
//! while the async caller owns the deadline, cancellation and storage.
use super::*;
use boa_engine::{
    Context, JsNativeError, JsResult, JsString, JsValue, NativeFunction, Script,
    context::HostHooks, js_string, module::IdleModuleLoader, property::Attribute, realm::Realm,
};
use hooks::{HookError, HookResult};
use script_host::Output;
use std::{cell::RefCell, rc::Rc, time::Instant};
#[cfg(test)]
use storage::script::check;
use storage::script::{SCRIPT_STACK_SIZE, parse};
use tokio::sync::oneshot;

struct Sandbox;
impl HostHooks for Sandbox {
    fn max_buffer_size(&self, _: &mut Context) -> u64 {
        HOOK_LIMIT as u64
    }
    fn ensure_can_compile_strings(
        &self,
        _: Realm,
        _: &[JsString],
        _: &JsString,
        _: bool,
        _: &mut Context,
    ) -> JsResult<()> {
        Err(JsNativeError::typ()
            .with_message("dynamic code disabled")
            .into())
    }
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Options {
    url: String,
    method: Option<String>,
    #[serde(default)]
    headers: std::collections::BTreeMap<String, String>,
    body: Option<String>,
    timeout_ms: Option<u64>,
}
pub(super) type Deadline = tokio::sync::watch::Sender<Instant>;
struct Invocation {
    streaming: bool,
    input: String,
    remaining: u8,
    deadline: Deadline,
    host: Option<(tokio::runtime::Handle, Task, script_host::HookVersion)>,
}
thread_local! {
    static CALL:RefCell<Option<Invocation>>=const { RefCell::new(None) };
}
fn input(_: &JsValue, _: &[JsValue], _: &mut Context) -> JsResult<JsValue> {
    Ok(CALL.with_borrow(|slot| JsString::from(slot.as_ref().unwrap().input.as_str()).into()))
}
fn data(_: &JsValue, args: &[JsValue], _: &mut Context) -> JsResult<JsValue> {
    let fail = || JsNativeError::typ().with_message("无法读取本局剧本数据");
    let name = args
        .first()
        .and_then(JsValue::as_string)
        .ok_or_else(fail)?
        .to_std_string()
        .map_err(|_| fail())?;
    CALL.with_borrow(|slot| {
        let call = slot.as_ref().ok_or_else(fail)?;
        let (runtime, task, version) = call.host.as_ref().ok_or_else(fail)?;
        let sid = version.scenario_session().ok_or_else(fail)?.to_owned();
        if task.cancel.is_cancelled() || Instant::now() >= *call.deadline.borrow() {
            return Err(fail().into());
        }
        let task = task.clone();
        let db = task.db.clone();
        let text = runtime
            .block_on(db.read(move |c| {
                task.current()?;
                plugin_kv::authorize(c)?;
                storage::scenario::read_data(c, &sid, &name)
            }))
            .map_err(|_| fail())?;
        Ok(JsString::from(text.as_str()).into())
    })
}

fn http(_: &JsValue, args: &[JsValue], _: &mut Context) -> JsResult<JsValue> {
    let fail = || JsNativeError::typ().with_message("HTTP request failed or blocked");
    let raw = args
        .first()
        .and_then(JsValue::as_string)
        .ok_or_else(fail)?
        .to_std_string()
        .map_err(|_| fail())?;
    let options: Options = serde_json::from_str(&raw).map_err(|_| fail())?;
    CALL.with_borrow_mut(|slot| {
        let call=slot.as_mut().ok_or_else(fail)?;
        call.remaining=call.remaining.checked_sub(1).ok_or_else(fail)?;
        let (runtime,task,version)=call.host.as_ref().ok_or_else(fail)?;
        let end=*call.deadline.borrow();
        let response=runtime.block_on(async {
            tokio::select!{
                biased;
                _=task.cancel.cancelled()=>Err(ai::cancelled()),
                _=tokio::time::sleep_until(end.into())=>Err(ai::cancelled()),
                value=async {
                    task.current()?;
                    let version = version.clone();
                    task.db.read(move |c| version.authorize(c)).await?;
                    request_url::send_limited(options.url,options.method,options.headers,options.body,
                        Some(options.timeout_ms.unwrap_or(5000).min(5000)),4<<20).await
                }=>value
            }
        }).map_err(|_|fail())?;
        let json=json!({"status":response.status,"headers":response.headers,"body":response.body,
            "isBase64":response.encoding=="base64"}).to_string();
        Ok(JsString::from(json.as_str()).into())
    })
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Completion {
    slot: Option<String>,
    profile_id: Option<String>,
    system: Option<String>,
    prompt: Option<String>,
    messages: Option<Vec<TextMessage>>,
    max_tokens: Option<u32>,
    temperature: Option<f32>,
    timeout_ms: Option<i64>,
}
#[derive(serde::Deserialize)]
#[serde(deny_unknown_fields)]
struct TextMessage {
    role: String,
    content: String,
}

impl Completion {
    async fn complete(self, task: &Task, version: script_host::HookVersion) -> Result<Value> {
        task.current()?;
        let invalid = || Error::invalid("模型调用参数无效");
        let mut messages = vec![];
        if let Some(items) = self.messages {
            if self.system.is_some() || self.prompt.is_some() || items.is_empty() {
                return Err(invalid());
            }
            for item in items {
                if item.content.trim().is_empty() {
                    return Err(invalid());
                }
                let role = match item.role.as_str() {
                    "system" => "system",
                    "user" => "user",
                    "assistant" => "assistant",
                    _ => return Err(invalid()),
                };
                messages.push(Message::text(role, item.content));
            }
        } else {
            if let Some(system) = self.system.filter(|s| !s.trim().is_empty()) {
                messages.push(Message::text("system", system));
            }
            messages.push(Message::text(
                "user",
                self.prompt
                    .filter(|s| !s.trim().is_empty())
                    .ok_or_else(invalid)?,
            ));
        }
        if self.slot.is_some() && self.profile_id.is_some() {
            return Err(invalid());
        }
        let mut profile = task
            .db
            .read(move |c| {
                version.authorize(c)?;
                if let Some(slot) = self.slot {
                    let key = version.model_slot(c, &slot)?;
                    return providers::auxiliary(c, &key, None);
                }
                Ok(providers::chat(c, self.profile_id.as_deref())?.for_auxiliary())
            })
            .await?;
        profile.max_output_tokens = self.max_tokens.or(profile.max_output_tokens);
        profile.temperature = self.temperature.or(profile.temperature);
        let provider = task.engine.chat_provider(profile).await?;
        let p = provider.profile();
        let (model, patch) = provider.completion_patch(self.max_tokens, self.temperature)?;
        let patches = [patch];
        if provider.patched_input_chars(&messages, None, &patches)?
            > (p.context_window - p.output_limit()) as usize
        {
            return Err(Error::new("model.context", "输入超出模型窗口"));
        }
        let mut stream = provider
            .start_custom(
                &messages,
                None,
                &task.cancel,
                &patches,
                false,
                None::<fn(String) -> std::future::Ready<Result<String>>>,
            )
            .await?;
        let mut thinking = String::new();
        while let Some(part) = stream.next(&task.cancel).await.map_err(|e| e.error)? {
            thinking.push_str(&part.thinking);
        }
        let reason = stream.finish_reason();
        let usage = stream.usage();
        Ok(
            json!({"content":stream.into_message().content,"thinking":thinking,"finishReason":reason,"model":model,"usage":usage}),
        )
    }
}
fn llm(_: &JsValue, args: &[JsValue], _: &mut Context) -> JsResult<JsValue> {
    let fail = |msg: &'static str| JsNativeError::typ().with_message(msg);
    CALL.with_borrow(|slot| {
        let call = slot.as_ref().ok_or_else(|| fail("模型调用不可用"))?;
        if call.streaming {
            return Err(fail("流式增量 Hook 不允许调用 api.llm.complete").into());
        }
        let (runtime, task, version) = call.host.as_ref().ok_or_else(|| fail("模型调用不可用"))?;
        if task.cancel.is_cancelled() || Instant::now() >= *call.deadline.borrow() {
            return Err(fail("调用已取消").into());
        }
        if task.llm_calls.fetch_add(1, Ordering::Relaxed) >= 3 {
            return Err(fail("单轮 api.llm.complete 调用次数已达上限").into());
        }
        let opts: Completion = args
            .first()
            .and_then(JsValue::as_string)
            .and_then(|s| s.to_std_string().ok())
            .and_then(|s| serde_json::from_str(&s).ok())
            .ok_or_else(|| fail("模型调用参数无效"))?;
        let timeout = std::time::Duration::from_millis(
            opts.timeout_ms.unwrap_or(120_000).clamp(1_000, 300_000) as u64,
        );
        // Model I/O has a separate budget. Restore the unused allowance before resuming JS.
        let start = Instant::now();
        let end = *call.deadline.borrow();
        call.deadline.send_replace(end + timeout);
        let result = runtime.block_on(async {
            tokio::select! {biased;
                _=task.cancel.cancelled()=>Err(fail("调用已取消")),
                _=tokio::time::sleep(timeout)=>Err(fail("模型调用超时")),
                r=opts.complete(task,version.clone())=>r.map_err(|e|fail(match e.code.as_str(){
                    "record.missing"|"model.missing"=>"模型方案不存在",
                    "model.context"=>"输入超出模型窗口",
                    "plugin.slot_missing"=>"插件未声明该模型槽位",
                    "input.invalid"=>"模型调用参数无效",
                    _=>"模型调用失败或参数无效",
                }))
            }
        });
        call.deadline.send_replace(end + start.elapsed());
        Ok(JsString::from(result?.to_string().as_str()).into())
    })
}

fn sandbox_context() -> std::result::Result<Context, &'static str> {
    Context::builder()
        .host_hooks(Rc::new(Sandbox))
        .module_loader(Rc::new(IdleModuleLoader))
        .build()
        .map_err(|_| "脚本引擎初始化失败")
}

struct Vm {
    context: Context,
    script: Script,
    limit: usize,
    event: HookEvent,
}
impl Vm {
    fn new(source: &str, event: HookEvent, scenario: bool) -> HookResult<Self> {
        let limit = hooks::output_limit(event);
        let init = |_| "脚本引擎初始化失败";
        let mut context = sandbox_context()?;
        let limits = context.runtime_limits_mut();
        limits.set_loop_iteration_limit(100_000);
        limits.set_recursion_limit(64);
        limits.set_stack_size_limit(4096);
        if scenario {
            context
                .register_global_builtin_callable(
                    js_string!("__data"),
                    1,
                    NativeFunction::from_fn_ptr(data),
                )
                .map_err(init)?;
        } else {
            context
                .register_global_builtin_callable(
                    js_string!("__llm"),
                    1,
                    NativeFunction::from_fn_ptr(llm),
                )
                .map_err(init)?;
            context
                .register_global_builtin_callable(
                    js_string!("__http"),
                    1,
                    NativeFunction::from_fn_ptr(http),
                )
                .map_err(init)?;
        }
        context
            .register_global_builtin_callable(
                js_string!("__input"),
                0,
                NativeFunction::from_fn_ptr(input),
            )
            .map_err(init)?;
        context
            .register_global_property(js_string!("__limit"), limit as u32, Attribute::empty())
            .map_err(init)?;
        context
            .register_global_property(
                js_string!("__onError"),
                event == HookEvent::OnError,
                Attribute::empty(),
            )
            .map_err(init)?;
        let script = parse(source, &mut context).map_err(|e| diagnostic(e, true))?;
        Ok(Self {
            context,
            script,
            limit,
            event,
        })
    }
    fn evaluate(
        &mut self,
        call: Invocation,
        tx: &oneshot::Sender<HookResult<Output>>,
    ) -> HookResult<Output> {
        use std::task::{Context as PollContext, Waker};
        let deadline = call.deadline.clone();
        CALL.set(Some(call));
        let mut eval = std::pin::pin!(
            self.script
                .evaluate_async_with_budget(&mut self.context, 1024)
        );
        let mut cx = PollContext::from_waker(Waker::noop());
        let result = loop {
            if tx.is_closed() || Instant::now() >= *deadline.borrow() {
                return Err("执行超时".into());
            }
            if let std::task::Poll::Ready(value) = eval.as_mut().poll(&mut cx) {
                break value.map_err(|e| diagnostic(e, false))?;
            }
        };
        let output = result.as_string().ok_or("输出需要 JSON 对象")?;
        if output.len() > self.limit {
            return Err("脚本输出超限".into());
        }
        let output = output.to_std_string().map_err(|_| "输出编码无效")?;
        if output.len() > self.limit {
            return Err("脚本输出超限".into());
        }
        if self.event == HookEvent::OnStreamDelta && output.starts_with('"') {
            let emit: String = serde_json::from_str(&output).map_err(|_| "增量编码无效")?;
            return Ok(Output::delta(emit));
        }
        let result: Output = serde_json::from_str(&output).map_err(|_| "脚本输出无效")?;
        hooks::check_output(self.event, &result.result, output.len())?;
        Ok(result)
    }
}
fn diagnostic(error: boa_engine::JsError, syntax: bool) -> HookError {
    // Do not include stack frames, absolute paths or credentials in diagnostics.
    static PATH: std::sync::LazyLock<regex::Regex> = std::sync::LazyLock::new(|| {
        regex::Regex::new(r#"(?:[A-Za-z]:[\\/]|/|\\\\)[^\s"'<>]+"#).unwrap()
    });
    let message = error.to_string();
    let line = message.lines().next().unwrap_or_default();
    // The thrown value, including an Error's name, is controlled by the script.
    let reason = if syntax {
        "脚本语法错误"
    } else {
        match line.split(':').next().unwrap_or_default() {
            "RuntimeLimitError" => "脚本超过运行限制",
            "TypeError" => "脚本异常 · TypeError",
            "RangeError" => "脚本异常 · RangeError",
            "ReferenceError" => "脚本异常 · ReferenceError",
            "SyntaxError" => "脚本异常 · SyntaxError",
            "EvalError" => "脚本异常 · EvalError",
            "URIError" => "脚本异常 · URIError",
            _ => "脚本异常",
        }
    };
    let text = dev_log::redact(line, 160);
    let detail = PATH
        .replace_all(&text, "[path]")
        .chars()
        .take(160)
        .collect();
    HookError {
        reason,
        detail: Some(detail),
    }
}

struct Job {
    call: Invocation,
    tx: oneshot::Sender<HookResult<Output>>,
}
pub(super) struct Worker {
    pub(super) session_id: String,
    sender: std::sync::mpsc::Sender<Job>,
    version: script_host::HookVersion,
}
impl Worker {
    pub fn matches(&self, hook: &script_host::Hook, session_id: &str) -> bool {
        self.session_id == session_id && self.version == hook.version
    }
    pub fn new(hook: &script_host::Hook, session_id: &str, source: String) -> HookResult<Self> {
        let scenario = hook.version.scenario_session().is_some();
        let event = hook.event;
        let (send, recv) = std::sync::mpsc::channel::<Job>();
        std::thread::Builder::new()
            .stack_size(SCRIPT_STACK_SIZE)
            .spawn(move || {
                let mut vm = Vm::new(&source, event, scenario);
                for Job { call, tx } in recv {
                    let result = match &mut vm {
                        Ok(vm) => vm.evaluate(call, &tx),
                        Err(msg) => Err(msg.clone()),
                    };
                    CALL.set(None);
                    if tx.send(result).is_err() {
                        break;
                    }
                }
            })
            .map_err(|_| "无法启动脚本线程")?;
        Ok(Self {
            session_id: session_id.to_owned(),
            sender: send,
            version: hook.version.clone(),
        })
    }
    pub async fn call(&self, task: &Task, input: String, deadline: Deadline) -> HookResult<Output> {
        let (tx, rx) = oneshot::channel();
        let call = Invocation {
            streaming: self.version.event == HookEvent::OnStreamDelta,
            input,
            deadline,
            remaining: 5,
            host: Some((
                tokio::runtime::Handle::current(),
                task.clone(),
                self.version.clone(),
            )),
        };
        self.sender
            .send(Job { call, tx })
            .map_err(|_| "脚本线程异常退出")?;
        rx.await.map_err(|_| "脚本线程异常退出")?
    }
}
#[test]
fn js_value_supports_tagged_heap_pointers() {
    assert!(std::mem::size_of::<boa_engine::JsValue>() > std::mem::size_of::<u64>());
}

#[test]
fn check_before_llm_request_with_nested_tool_on_small_stack() {
    let source = r#"function handle(event) {
        return {tools: [...event.tools, {type: "function", function: {
            name: "lookup", description: "Look up a city",
            parameters: {
                type: "object",
                properties: {city: {type: "string", description: "City name"}},
                required: ["city"], additionalProperties: false
            }
        }}]};
    }"#;
    std::thread::Builder::new()
        .stack_size(1 << 20)
        .spawn(move || check(source))
        .unwrap()
        .join()
        .unwrap()
        .unwrap();
}

#[test]
fn declarations_and_expression_forms_share_json_and_resource_limits() {
    let (tx, _receiver) = oneshot::channel();
    let run = |source: &str| {
        Vm::new(source, HookEvent::AfterLlmReply, false)?.evaluate(
            Invocation {
                input: r#"[{"n":3},{},{},null,null]"#.into(),
                streaming: false,
                deadline: tokio::sync::watch::channel(
                    Instant::now() + std::time::Duration::from_secs(2),
                )
                .0,
                remaining: 0,
                host: None,
            },
            &tx,
        )
    };
    let declaration = "const k = 1; function handle(e){return {n:e.n+k}}";
    for source in [
        declaration,
        "/* header */ ({n:event.n+1})",
        "Object.assign({}, {n:event.n+1})",
        "event.n ? {n:event.n+1} : {}",
        "function transform(e){return {n:e.n+1}}",
        "module.exports = e => ({n:e.n+1});",
        "({n:event.n+1})",
        "  // header\n/* banner */ (e) => ({n:e.n+1});",
        "/* banner */ e /* arg */ => ({n:e.n+1})",
        "function handle(e) {return {n:e.n+1}}",
    ] {
        assert_eq!(run(source).unwrap().result, json!({"n":4}));
    }
    for source in [
        r#"({content:"ok"}); // tail"#,
        r#"({content:"ok"}); /* tail */"#,
        r#"module.exports ? {} : {content:"ok"}"#,
        r#""use strict" ? {content:"ok"} : {}"#,
    ] {
        assert_eq!(run(source).unwrap().result, json!({"content":"ok"}));
    }
    assert_eq!(
        run(r#"({url:"https://example.com"});"#).unwrap().result,
        json!({"url":"https://example.com"})
    );
    assert!(run("({rows:Array(1024).fill('s'.repeat(8192))})").is_err());
    assert!(run("({value:eval('3')})").is_err());
    assert_eq!(check("const broken = ;").unwrap_err(), "脚本语法错误");
    let error = run("e=>{throw new TypeError('文'.repeat(200))}")
        .err()
        .unwrap();
    assert_eq!(error.reason, "脚本异常 · TypeError");
    assert_eq!(error.detail.unwrap().chars().count(), 160);
}
