use super::*;
use ai::mcp::McpClient;
use rand::Rng;
use std::collections::BTreeMap;

pub fn roll(expression: &str, mode: &str) -> Result<DiceRoll> {
    let bad = || Error::invalid("骰子格式应为 NdM±K，可选 advantage 或 disadvantage。");
    let lower = expression.trim().to_lowercase().replace('−', "-");
    let (n, tail) = lower.split_once('d').ok_or_else(bad)?;
    let n = n.parse::<usize>().map_err(|_| bad())?;
    let (faces, modifier) = tail.split_at(tail.find(['-', '+']).unwrap_or(tail.len()));
    let faces = faces.parse::<i64>().map_err(|_| bad())?;
    let modifier = if modifier.is_empty() {
        0
    } else {
        modifier.parse::<i32>().map_err(|_| bad())?
    };
    if !(1..=100).contains(&n) || !(2..=1000000).contains(&faces) {
        return Err(bad());
    }
    let draw = || {
        (0..n)
            .map(|_| rand::thread_rng().gen_range(1..=faces))
            .collect::<Vec<_>>()
    };
    let rolls = draw();
    let mut alternative = vec![];
    let initial = rolls.iter().sum::<i64>();
    let total = match mode {
        "normal" | "" => initial,
        "advantage" | "disadvantage" => {
            alternative = draw();
            let other = alternative.iter().sum();
            if mode == "advantage" {
                initial.max(other)
            } else {
                initial.min(other)
            }
        }
        _ => return Err(bad()),
    } + i64::from(modifier);
    Ok(DiceRoll {
        expression: expression.into(),
        mode: mode.into(),
        rolls,
        alternative,
        total,
        ..Default::default()
    })
}

#[derive(Default)]
pub(super) struct Tools {
    clients: Vec<(Transport, McpClient)>,
    routes: HashMap<String, (usize, String)>,
    pub specs: Vec<Value>,
    pub updates: BTreeMap<(String, String), Claim>,
    pub meta: NodeMeta,
}
pub(super) fn read_skill<'a>(skills: &'a [Skill], args: &Value) -> Result<&'a Skill> {
    let key = ["id", "name"]
        .into_iter()
        .filter_map(|field| args[field].as_str())
        .map(str::trim)
        .find(|s| !s.is_empty())
        .unwrap_or_default();
    if !key.is_empty() {
        if let Some(skill) = skills.iter().find(|s| s.id == key).or_else(|| {
            skills
                .iter()
                .find(|s| s.name.trim().eq_ignore_ascii_case(key))
        }) {
            return Ok(skill);
        }
        let keyword = key.to_ascii_lowercase();
        let mut matches = skills.iter().filter(|s| {
            s.name.to_ascii_lowercase().contains(&keyword)
                || s.trigger_hint.to_ascii_lowercase().contains(&keyword)
        });
        if let (Some(skill), None) = (matches.next(), matches.next()) {
            return Ok(skill);
        }
    }
    let names = skills
        .iter()
        .map(|s| s.name.as_str())
        .collect::<Vec<_>>()
        .join("、");
    Err(Error::invalid(format!(
        "找不到唯一匹配的技艺，请传入目录中的 id 或名称。当前可用：{}",
        if names.is_empty() { "无" } else { &names }
    )))
}

fn dice_outcome(total: i64, dc: i64) -> &'static str {
    match total.saturating_sub(dc) {
        10.. => "critical_success",
        0.. => "success",
        -9.. => "failure",
        _ => "critical_failure",
    }
}

fn coerce_tracker_value(kind: TrackerKind, op: &str, raw: &Value) -> Option<Value> {
    let Value::String(s) = raw else {
        return Some(raw.clone());
    };
    match kind {
        TrackerKind::Counter | TrackerKind::Bar => s.trim().parse::<i64>().ok().map(Value::from),
        TrackerKind::Bool => match s.trim().to_ascii_lowercase().as_str() {
            "true" => Some(Value::Bool(true)),
            "false" => Some(Value::Bool(false)),
            _ => None,
        },
        TrackerKind::List if op == "set" => serde_json::from_str::<Vec<String>>(s.trim())
            .ok()
            .map(Value::from),
        TrackerKind::Text | TrackerKind::Enum | TrackerKind::List => Some(raw.clone()),
    }
}

fn update_tracker(
    plan: &memory::Plan,
    updates: &mut BTreeMap<(String, String), Claim>,
    args: &Value,
) -> Result<(String, Value)> {
    let key = args["key"]
        .as_str()
        .ok_or_else(|| Error::invalid("缺少轨道 key。"))?;
    let mut tracker = plan
        .state
        .trackers
        .iter()
        .find(|t| t.definition.key == key && t.definition.inject_in_prompt)
        .cloned()
        .ok_or_else(|| Error::invalid("轨道不存在。"))?;
    let predicate = format!("tracker:{key}");
    let subject = args["subjectEntityId"].as_str();
    let old = if let Some(subject) = subject {
        if !plan.state.entities.iter().any(|e| e.id == subject) {
            return Err(Error::invalid("找不到该轨道主体。"));
        }
        plan.state
            .claims
            .iter()
            .find(|c| c.predicate == predicate && c.subject_entity_id == subject)
    } else {
        let selected = tracker_claim(&plan.state.claims, key, plan.viewer.as_deref());
        if selected.is_none() && plan.state.claims.iter().any(|c| c.predicate == predicate) {
            return Err(Error::invalid("请指定轨道主体 subjectEntityId。"));
        }
        selected
    };
    let mut change = old.cloned().unwrap_or_else(|| Claim {
        subject_entity_id: subject.unwrap_or(&plan.player).to_owned(),
        predicate,
        value: tracker
            .definition
            .normalize(&tracker.definition.initial_value)
            .unwrap_or_else(|| tracker.value.clone())
            .to_string(),
        ..Default::default()
    });
    let slot = (change.subject_entity_id.clone(), key.to_owned());
    tracker.value = serde_json::from_str(&updates.get(&slot).unwrap_or(&change).value)?;
    let op = args["op"]
        .as_str()
        .ok_or_else(|| Error::invalid("缺少轨道操作 op。"))?;
    coerce_tracker_value(tracker.definition.kind, op, &args["value"])
        .and_then(|value| tracker.apply(op, &value))
        .ok_or_else(|| Error::invalid("轨道更新无效。"))?;
    if old.is_some_and(|v| v.confirmed) {
        return Err(Error::invalid("轨道已确认，请手动编辑。"));
    }
    tracker.value = tracker
        .definition
        .limit_step(tracker.value, Some(&change.value))
        .ok_or_else(|| Error::invalid("轨道类型错误。"))?;
    change.value = tracker.value.to_string();
    updates.insert(slot, change);
    Ok((format!("更新{}", tracker.definition.label), tracker.value))
}

fn spec(name: &str, description: &str, properties: Value) -> Value {
    json!({"type":"function","function":{"name":name,"description":description,"parameters":{"type":"object","properties":properties}}})
}
async fn check_mcp(engine: &Engine, transport: Transport) -> Result<()> {
    if transport == Transport::Stdio
        && engine
            .db
            .read(|c| Ok(providers::settings::<AppSettings>(c, "app")?.safe_mode))
            .await?
    {
        return Err(Error::new(
            "safe_mode.blocked",
            "安全模式下禁止调用本地 MCP。",
        ));
    }
    Ok(())
}

impl Tools {
    pub fn builtins(plan: &memory::Plan) -> Self {
        let mut tools = Self::default();
        let string = json!({"type":"string"});
        let update = json!({"key":string,"subjectEntityId":string,"op":string,"value":{
            "type":"string","description":"新值、变化量或物品名（数字/布尔可传字符串，列表 set 可传 JSON 数组字符串）"
        }});
        let mut props = update.clone();
        props["updates"] = json!({"type":"array","items":{"type":"object","properties":update}});
        tools.specs = vec![
            spec(
                "recall_memory",
                "按 query 查可见事实与片段，按 nodeId 和 radius (0–3) 展开邻近正文",
                json!({"query":string,"nodeId":string,"radius":{"type":"integer"}}),
            ),
            spec(
                "check_world",
                "查当前时间、线索与轨道",
                json!({"section":{"type":"string","description":"可选备注（留空即可，始终返回当前全部可见世界状态）"}}),
            ),
            spec(
                "roll_dice",
                "NdM±K，可选 normal/advantage/disadvantage。填 dc 时达到即成功，差值达到 ±10 为大成功或大失败。",
                json!({"expression":string,"mode":string,"dc":{"type":"integer"}}),
            ),
            spec(
                "update_tracker",
                "按 key 更新轨道，多主体可指定 subjectEntityId，op 为 add/subtract/remove/set，value 是变化量或物品。可用 updates 数组批量更新",
                props,
            ),
            spec(
                "read_skill",
                "按 id 或名称读取技艺正文",
                json!({"id":string,"name":string}),
            ),
        ];
        if plan.search.is_some() {
            tools.specs.push(spec(
                "web_search",
                "只检索公开外部事实，禁止发送故事私密信息",
                json!({"query":string}),
            ));
        }
        tools
    }

    pub async fn available(
        engine: &Engine,
        plan: &memory::Plan,
        cancel: &CancellationToken,
        trace: &Trace,
    ) -> Result<Self> {
        let mut tools = Self::builtins(plan);
        for server in &plan.servers {
            let connected = trace
                .child(Category::AgentTool)
                .run(&format!("MCP {} 工具发现", server.name), async {
                    let secret = engine.secret(&server.secret_ref).await?;
                    check_mcp(engine, server.transport).await?;
                    let mut client = McpClient::connect(server, secret, cancel).await?;
                    let tools = client.list(cancel).await?;
                    Ok((client, tools))
                })
                .await;
            let Ok((client, external)) = connected else {
                continue;
            };
            for tool in external {
                let Some(name) = tool["name"].as_str() else {
                    continue;
                };
                let alias = format!("mcp_{}_{}", tools.clients.len(), tools.routes.len());
                tools
                    .routes
                    .insert(alias.clone(), (tools.clients.len(), name.into()));
                tools.specs.push(json!({"type":"function","function":{"name":alias,"description":format!("{} {} {}",server.name,name,tool["description"].as_str().unwrap_or_default()),"parameters":tool["inputSchema"]}}));
            }
            tools.clients.push((server.transport, client));
        }
        Ok(tools)
    }
    pub fn instructions(plan: &memory::Plan) -> String {
        let mut instructions = String::new();
        if !plan.skills.is_empty() {
            instructions.push_str("调 read_skill 传入目录中的 id 或名称。技艺目录：\n");
            for (i, skill) in plan.skills.iter().enumerate() {
                if i > 0 {
                    instructions.push('\n');
                }
                let hint = skill
                    .trigger_hint
                    .replace('\n', " ")
                    .chars()
                    .take(48)
                    .collect::<String>();
                instructions.push_str(&format!(
                    r#"- id="{}" 名称="{}" 提示：{hint}"#,
                    skill.id,
                    skill.name.replace('\n', " ")
                ));
            }
        }
        instructions
    }
    pub async fn execute(
        &mut self,
        engine: &Engine,
        plan: &memory::Plan,
        name: &str,
        args: &Value,
        (task, trace): (&Task, &Trace),
        custom: impl Future<Output = Result<(String, Value)>>,
    ) -> Result<(String, Value)> {
        let cancel = &task.cancel;
        let trace = trace.child(Category::AgentTool);
        let label = self
            .routes
            .get(name)
            .map_or_else(|| name.to_owned(), |(_, tool)| format!("{name} · {tool}"));
        trace.record(
            DevLogLevel::Info,
            &format!("调用 {label}"),
            Some(&args.to_string()),
        );
        let result = trace.scope(async {
            tokio::select! {biased;_=cancel.cancelled()=>Err(ai::cancelled()),r=self.invoke(engine,plan,name,args,cancel,custom)=>r}
        }).await;
        match &result {
            Ok((summary, value)) => {
                let (level, details) = if self.routes.contains_key(name) && value["isError"] == true
                {
                    (DevLogLevel::Error, "MCP 工具返回错误".into())
                } else {
                    let details = match name {
                        "recall_memory" => format!(
                            "事实 {} 条，历史 {} 条",
                            value["facts"].as_array().map_or(0, Vec::len),
                            value["story"].as_array().map_or(0, Vec::len)
                        ),
                        "web_search" => format!("来源 {} 条", value.as_array().map_or(0, Vec::len)),
                        "update_tracker" => format!("更新值 {value}"),
                        "check_world" => format!("当前时间 {}", value["time"]),
                        "read_skill" => format!(
                            "技艺正文 {} 字符",
                            value.as_str().unwrap_or_default().chars().count()
                        ),
                        "roll_dice" => format!("骰点 {}", value["rolls"]),
                        _ if self.routes.contains_key(name) => format!(
                            "MCP 返回 {} 项",
                            value["content"].as_array().map_or(0, Vec::len)
                        ),
                        _ => "自定义工具".into(),
                    };
                    (DevLogLevel::Info, details)
                };
                trace.record(level, &format!("{label} · {summary}"), Some(&details));
            }
            Err(_) => trace.finish(&label, &result),
        }
        result
    }

    async fn invoke(
        &mut self,
        engine: &Engine,
        plan: &memory::Plan,
        name: &str,
        args: &Value,
        cancel: &CancellationToken,
        custom: impl Future<Output = Result<(String, Value)>>,
    ) -> Result<(String, Value)> {
        let field = |key: &str| {
            args[key]
                .as_str()
                .ok_or_else(|| Error::invalid("工具参数缺失。"))
        };
        Ok(match name {
            "roll_dice" => {
                let mut d = roll(
                    field("expression")?,
                    args["mode"].as_str().unwrap_or("normal"),
                )?;
                if let Some(dc) = args.get("dc") {
                    let dc = dc.as_i64().ok_or_else(|| Error::invalid("dc 应为整数。"))?;
                    d.dc = Some(dc);
                    d.outcome = Some(dice_outcome(d.total, dc).into());
                }
                let line = format!("掷骰 {} → {}", d.expression, d.total);
                self.meta.dice.push(d.clone());
                (line, json!(d))
            }
            "read_skill" => {
                let skill = read_skill(&plan.skills, args)?;
                (
                    format!("查阅技艺 · {}", skill.name),
                    json!(skill.instructions),
                )
            }
            "update_tracker" => {
                let mut updates = self.updates.clone();
                let result = if let Some(batch) = args.get("updates") {
                    let batch = batch
                        .as_array()
                        .filter(|v| !v.is_empty())
                        .ok_or_else(|| Error::invalid("updates 应为非空数组。"))?;
                    let mut values = vec![];
                    for entry in batch {
                        let (_, value) = update_tracker(plan, &mut updates, entry)?;
                        values.push(json!({"key":entry["key"],"subjectEntityId":entry["subjectEntityId"],"value":value}));
                    }
                    (format!("更新 {} 条轨道", batch.len()), Value::Array(values))
                } else {
                    update_tracker(plan, &mut updates, args)?
                };
                self.updates = updates;
                result
            }
            "check_world" => {
                let slot = |c: &Claim| {
                    let key = c.predicate.strip_prefix("tracker:")?;
                    plan.state
                        .trackers
                        .iter()
                        .any(|t| t.definition.inject_in_prompt && t.definition.key == key)
                        .then(|| {
                            json!({"key":key,"subjectEntityId":c.subject_entity_id,
                        "value":c.value,"confirmed":c.confirmed})
                        })
                };
                (
                    "查看世界状态".into(),
                    json!({"time":plan.state.time,"threads":plan.state.threads,"trackers":plan.state.trackers.iter().filter(|t|t.definition.inject_in_prompt).collect::<Vec<_>>(),
                    "slots":plan.state.claims.iter().filter_map(slot).collect::<Vec<_>>(),
                    "changes":self.updates.values().filter_map(slot).collect::<Vec<_>>()}),
                )
            }
            "recall_memory" => {
                let node = args["nodeId"]
                    .as_str()
                    .or_else(|| args["node_id"].as_str())
                    .map(str::to_owned);
                let radius = args["radius"].as_u64().unwrap_or(1).min(3) as u32;
                let query = if node.is_none() {
                    field("query")?.to_string()
                } else {
                    String::new()
                };
                let hidden = plan.hidden.clone();
                let head = plan.state.head_commit_id.clone();
                let facts = plan.lookup(&query);
                let story = engine
                    .db
                    .read(move |c| {
                        search::history(c, &head, &hidden, &query, node.as_deref(), radius)
                    })
                    .await?;
                ("查阅过往记忆".into(), json!({"facts":facts,"story":story}))
            }
            "web_search" => {
                if field("query")?.chars().count() > 200 {
                    return Err(Error::invalid(
                        "搜索词不得超过 200 字符，请只提供公开关键词。",
                    ));
                }
                let p = plan
                    .search
                    .as_ref()
                    .ok_or_else(|| Error::invalid("未启用搜索。"))?;
                let hits =
                    ai::search::search(p, engine.secret(&p.secret_ref).await?, field("query")?)
                        .await?;
                ("查阅外部资料".into(), json!(hits))
            }
            _ => {
                let Some((index, tool)) = self.routes.get(name) else {
                    return custom.await;
                };
                let (transport, client) = &mut self.clients[*index];
                check_mcp(engine, *transport).await?;
                (
                    format!("调用 {tool}"),
                    client.call(tool, args.clone(), cancel).await?,
                )
            }
        })
    }
}

#[test]
fn dice_and_inventory() {
    let mut totals = std::collections::HashSet::new();
    for _ in 0..32 {
        let d = roll("2d100-3", "advantage").unwrap();
        assert_eq!(
            d.total,
            d.rolls.iter().sum::<i64>().max(d.alternative.iter().sum()) - 3
        );
        totals.insert(d.total);
    }
    assert!(totals.len() > 1);
    assert!(roll("0d0", "normal").is_err());
    let mut t = TrackerState {
        definition: TrackerDef {
            key: "bag".into(),
            kind: TrackerKind::List,
            ..Default::default()
        },
        value: json!([]),
    };
    t.apply("add", &json!("票")).unwrap();
    t.apply("add", &json!("票")).unwrap();
    t.apply("remove", &json!("票")).unwrap();
    assert_eq!(t.value, json!(["票"]));
}

#[test]
fn read_skill_matches_directory_and_reports_ambiguity() {
    let id = "42511388-438c-4e56-810b-70b4ba9528b0";
    let skills = [
        Skill {
            id: id.into(),
            name: "终端 AI".into(),
            trigger_hint: "玩法规则".into(),
            instructions: "正文".into(),
            enabled: true,
            ..Default::default()
        },
        Skill {
            name: "日常推演".into(),
            trigger_hint: "日常规则".into(),
            enabled: true,
            ..Default::default()
        },
    ];
    for args in [
        json!({"id":id}),
        json!({"name":" 终端 ai "}),
        json!({"id":"玩法"}),
        json!({"name":"终端"}),
    ] {
        assert_eq!(read_skill(&skills, &args).unwrap().instructions, "正文");
    }
    assert_eq!(
        read_skill(&skills, &json!({"id":"日常推演"})).unwrap().name,
        "日常推演"
    );
    for key in ["无匹配", "规则", " "] {
        assert!(
            read_skill(&skills, &json!({"id":key}))
                .unwrap_err()
                .message
                .contains("当前可用：终端 AI、日常推演")
        );
    }
}

#[test]
fn dice_outcomes_have_exact_ten_point_boundaries() {
    for (total, outcome) in [
        (0, "critical_failure"),
        (1, "failure"),
        (9, "failure"),
        (10, "success"),
        (19, "success"),
        (20, "critical_success"),
    ] {
        assert_eq!(dice_outcome(total, 10), outcome);
    }
}
