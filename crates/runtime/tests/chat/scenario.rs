use super::*;
use base64::{Engine as _, engine::general_purpose::STANDARD};

async fn asset(f: &Fixture, mime: &str, source: &str) -> Value {
    f.cmd(json!({"type":"upload_asset","mimeType":mime,"base64":STANDARD.encode(source)}))
        .await["id"]
        .clone()
}

async fn play(f: &Fixture, command: Value) -> Value {
    let req = mock(f, "open_ai_compat", OPENAI, false).await;
    let g = f.cmd(command).await;
    let log = events(f, &g, false).await;
    assert_eq!(log.last().unwrap()["type"], "finished", "{log:?}");
    let raw = req.await.unwrap();
    serde_json::from_str(raw.split_once("\r\n\r\n").unwrap().1).unwrap()
}

async fn local(f: &Fixture, sid: &Value) -> Value {
    f.q(json!({"type":"list_scenario_kv","sessionId":sid}))
        .await
}

#[tokio::test]
async fn snapshot_scripts_read_only_declared_assets_and_inject_filtered_input_after_upgrade() {
    let author = Fixture::new().await;
    let f = Fixture::new().await;
    let audio = asset(&author, "audio/ogg", "sound").await;
    let source = r#"(e,api)=>{
        let denied=0;
        for (const call of [()=>api.kv.get('x'),()=>api.http.request({}),()=>api.llm.complete({})]) {
            try { call(); } catch (err) { if (String(err).includes("剧本脚本")) denied++; }
        }
        if(typeof __http !== "undefined" || typeof __llm !== "undefined") throw Error();
        const data=api.data.get("设定/角色");
        if (data!==api.data.get("设定/角色") || api.data.get("other")!==undefined) throw Error();
        if (data.hero.modified) throw Error();
        data.hero.modified=true;
        const count=(api.commitKv.get("log")?.count || 0)+1;
        api.commitKv.set("log",{count,denied,input:e.userInput,recent:e.recentMessages,
            names:api.data.list(),assets:api.assets.list(),id:e.scenarioId,work:e.workId});
        return {contributions:[{tier:"dynamic_tail",content:e.userInput==="查找" ? data.hero.note : "无匹配"}]};
    }"#;
    let mut sessions = vec![];
    for (version, note) in [("1", "旧设定"), ("2", "新设定")] {
        let script = asset(
            &author,
            "text/javascript",
            &format!("{source} // {version}"),
        )
        .await;
        let data = asset(
            &author,
            "application/json",
            &json!({"hero":{"note":note}}).to_string(),
        )
        .await;
        let draft = json!({"title":"自带脚本","workId":"quest","version":version,"openings":["开场"],
            "scripts":[{"id":"lookup","name":"匹配","order":-5,"event":"before_prompt_assemble","scriptAssetId":script}],
            "dataAssets":[{"name":"设定/角色","dataAssetId":data}],"uiAssets":[{"name":"music","imageAssetId":audio}]});
        let path = author.dir.join("card.vela");
        author
            .cmd(json!({"type":"export_scenario_package","outputPath":path,"scenario":draft}))
            .await;
        let p = f
            .q(json!({"type":"inspect_scenario_package","path":path}))
            .await;
        assert_eq!(p["hasScripts"], true);
        assert_eq!(p["hasUi"], false);
        assert_eq!(p["scriptCount"], 1);
        assert_eq!(p["dataAssetCount"], 1);
        let card=f.cmd(json!({"type":"import_scenario_package","mode":if version=="1" {"copy"} else {"upgrade"},"path":path})).await;
        sessions.push(
            f.cmd(json!({"type":"create_session","scenarioId":card["id"]}))
                .await,
        );
    }
    assert_eq!(sessions[0]["scenarioId"], sessions[1]["scenarioId"]);
    assert_eq!(f.q(json!({"type":"list_lifecycle_hooks"})).await, json!([]));
    f.cmd(json!({"type":"garbage_collect_assets"})).await;
    let send = |s: &Value| json!({"type":"send_message","sessionId":s["id"],"content":"查找"});
    assert!(
        !play(&f, send(&sessions[0]))
            .await
            .to_string()
            .contains("旧设定")
    );
    assert_eq!(local(&f, &sessions[0]["id"]).await, json!([]));
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(
        &f,
        "lookup",
        "before_prompt_assemble",
        "({contributions:[{tier:'dynamic_tail',content:'全局脚本'}]})",
    )
    .await;
    for (i, s) in sessions.iter().enumerate() {
        let sid = &s["id"];
        f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"文".repeat(700)})).await;
        let body = play(&f, send(s)).await;
        let messages = body["messages"].as_array().unwrap();
        let tail = messages.last().unwrap()["content"].as_str().unwrap();
        let note = ["旧设定", "新设定"][i];
        assert!(!messages[0].to_string().contains(note));
        assert!(tail.contains(&format!("{note}\n全局脚本")), "{tail}");
        let kv = local(&f, sid).await;
        let log = &kv[0]["value"];
        assert_eq!(log["denied"], 3, "{log}");
        assert_eq!(log["count"], 1);
        assert_eq!(log["input"], "查找");
        assert_eq!(log["names"], json!(["设定/角色"]));
        assert_eq!(log["assets"], json!([audio]));
        assert_eq!(log["id"], s["scenarioId"]);
        assert_eq!(log["work"], "quest");
        assert_eq!(log["recent"].as_array().unwrap().len(), 2);
        assert_eq!(
            log["recent"][1]["content"]
                .as_str()
                .unwrap()
                .chars()
                .count(),
            600
        );
        play(&f, json!({"type":"next_turn","sessionId":sid})).await;
        let next = local(&f, sid).await;
        assert_eq!(next[0]["value"]["count"], 2);
        assert_eq!(next[0]["value"]["input"], "");
    }
}

async fn game(f: &Fixture) -> Value {
    f.cmd(json!({"type":"create_session","inlineScenario":{"workId":"quest","title":"冒险","openings":["启程"],
        "trackers":[{"key":"hp","label":"HP","kind":"bar","min":0,"max":10,"initialValue":10}]}})).await
}
fn damage() -> Value {
    json!({"advanceMinutes":10,"claims":[{"subjectEntityId":"我","predicate":"tracker:hp","value":"7"}]})
}

#[tokio::test]
async fn local_state_writes_are_atomic_and_follow_active_branch() {
    let f = Fixture::new().await;
    let s = game(&f).await;
    let sid = &s["id"];
    let stage = json!({"type":"stage_state","sessionId":sid});
    let initial = f.q(stage.clone()).await;
    let set = |patch: Value, kv: Value| json!({"type":"commit_scenario_state","sessionId":sid,"patch":patch,"kvPatch":kv});
    assert_eq!(f.cmd(set(json!({}), json!([]))).await, initial);
    let bad = set(
        damage(),
        json!([{"key":"first","value":1},{"key":"large","value":"x".repeat(256*1024)}]),
    );
    assert_eq!(
        f.request("command", bad).await["error"]["code"],
        "input.invalid"
    );
    assert_eq!(f.q(stage.clone()).await, initial);
    assert_eq!(local(&f, sid).await, json!([]));
    let node = &f.story(&s).await[0];
    let branch = f
        .cmd(json!({"type":"fork_branch","nodeId":node["id"],"sessionId":sid,"name":"支线"}))
        .await;
    let state = f
        .cmd(set(Value::Null, json!([{"key":"bag","value":[1,2]}])))
        .await;
    assert_ne!(state["headCommitId"], initial["headCommitId"]);
    let updated = f
        .cmd(set(
            damage(),
            json!([{"key":"bag"},{"key":"score","value":4}]),
        ))
        .await;
    assert_eq!(updated["trackers"][0]["value"], 7);
    assert_eq!(updated["clock"]["elapsedMinutes"], 10);
    assert_eq!(local(&f, sid).await, json!([{"key":"score","value":4}]));
    assert_eq!(f.story(&s).await.as_array().unwrap().len(), 1);
    let switch = |session: &Value| json!({"type":"switch_branch","sessionId":sid,"refId":session["activeBranchRefId"]});
    f.cmd(switch(&s)).await;
    assert_eq!(local(&f, sid).await, json!([]));
    assert_eq!(f.q(stage.clone()).await, initial);
    f.cmd(switch(&branch)).await;
    assert_eq!(local(&f, sid).await, json!([{"key":"score","value":4}]));
    assert_eq!(f.q(stage).await, updated);
    let rows = f.q(json!({"type":"events","after":0})).await;
    assert_eq!(
        rows.as_array()
            .unwrap()
            .iter()
            .filter(|r| r["event"]
                == json!({"type":"plugin_kv_changed","pluginId":"scenario:quest","sessionId":sid}))
            .count(),
        2
    );
}

#[tokio::test]
async fn outcome_is_attached_to_user_commit_for_retry_rollback_and_regeneration() {
    let f = Fixture::new().await;
    let s = game(&f).await;
    let sid = &s["id"];
    let stage = json!({"type":"stage_state","sessionId":sid});
    let initial = f.q(stage.clone()).await;
    let send = json!({"type":"send_message","sessionId":sid,"content":"战斗","prePatch":damage(),
        "scenarioKvPatch":[{"key":"loot","value":"刀"}],"outcomeBrief":"已获胜"});
    let mut invalid = send.clone();
    invalid["prePatch"] = Value::Null;
    invalid["directorPreviewId"] = "preview".into();
    assert_eq!(
        f.request("command", invalid).await["error"]["code"],
        "input.invalid"
    );
    let fail = mock(&f, "open_ai_compat", "data: broken\n\n", false).await;
    let mut invalid = send.clone();
    invalid["scenarioKvPatch"][0]["key"] = " ".into();
    assert_eq!(
        f.request("command", invalid).await["error"]["code"],
        "input.invalid"
    );
    assert_eq!(f.q(stage.clone()).await, initial);
    let g = f.cmd(send.clone()).await;
    assert_eq!(
        events(&f, &g, false).await.last().unwrap()["userReverted"],
        true
    );
    fail.await.unwrap();
    assert_eq!(local(&f, sid).await, json!([]));
    assert_eq!(f.q(stage.clone()).await, initial);
    assert_eq!(f.story(&s).await.as_array().unwrap().len(), 1);
    let body = play(&f, send).await;
    assert!(body.to_string().contains("已获胜"));
    play(&f, json!({"type":"regenerate_last","sessionId":sid})).await;
    assert_eq!(local(&f, sid).await, json!([{"key":"loot","value":"刀"}]));
    let changes = f.q(json!({"type":"events","after":0})).await;
    assert_eq!(
        changes
            .as_array()
            .unwrap()
            .iter()
            .filter(|r| r["event"]
                == json!({
                    "type":"plugin_kv_changed","sessionId":sid,"pluginId":"scenario:quest"
                }))
            .count(),
        3
    ); // first send, rollback, successful send
    let state = f.q(stage).await;
    assert_eq!(state["trackers"][0]["value"], 7);
    assert_eq!(state["clock"]["elapsedMinutes"], 10);
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    f.cmd(json!({"type":"put_llm_profile","value":{"id":"test","name":"test","model":"demo","baseUrl":format!("http://{}", listener.local_addr().unwrap())}})).await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    let busy = f
        .request(
            "command",
            json!({"type":"commit_scenario_state","sessionId":sid,"kvPatch":[{"key":"loot"}]}),
        )
        .await;
    assert_eq!(busy["error"]["code"], "generation.busy");
    for patch in [
        json!({"prePatch":damage()}),
        json!({"scenarioKvPatch":[{"key":"loot"}]}),
    ] {
        let mut cmd =
            json!({"type":"send_message","skipReply":true,"content":"战斗","sessionId":sid});
        cmd.as_object_mut()
            .unwrap()
            .extend(patch.as_object().unwrap().clone());
        assert_eq!(
            f.request("command", cmd).await["error"]["code"],
            "generation.busy"
        );
    }
    assert_eq!(local(&f, sid).await, json!([{"key":"loot","value":"刀"}]));
    f.cmd(json!({"type":"stop_generation","sessionId":sid}))
        .await;
    events(&f, &g, false).await;
}

#[tokio::test]
async fn plugins_cannot_claim_the_reserved_namespace() {
    let f = Fixture::new().await;
    let s = game(&f).await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let id = "scenario:quest";
    let manifest = json!({"format":"velaria-plugin-v2","pluginId":id,"name":"x","hooks":[{"id":"h","transport":"script","script":"({})"}]});
    std::fs::write(f.dir.join("manifest.json"), manifest.to_string()).unwrap();
    for cmd in [
        f.plugin_import(&manifest),
        json!({"type":"reload_plugin_from_dir","dir":f.dir}),
        json!({"type":"put_lifecycle_hook","value":{"id":id,"name":"x","transport":"script","script":"({})"}}),
        json!({"type":"put_lifecycle_hook","value":{"pluginId":id,"name":"x","transport":"script","script":"({})"}}),
        json!({"type":"put_extension","value":{"pluginId":id,"name":"x","entryHtml":"x"}}),
        json!({"type":"put_plugin_kv","pluginId":id,"sessionId":s["id"],"key":"k","value":1}),
        json!({"type":"delete_plugin_kv","pluginId":id,"key":"k"}),
    ] {
        let result = f.request("command", cmd.clone()).await;
        assert_eq!(result["error"]["code"], "input.invalid", "{cmd} {result}");
    }
    for query in [
        json!({"type":"list_plugin_kv","sessionId":s["id"],"pluginId":id}),
        json!({"type":"get_plugin_kv","pluginId":id,"key":"k"}),
    ] {
        assert_eq!(
            f.request("query", query).await["error"]["code"],
            "input.invalid"
        );
    }
}

#[tokio::test]
async fn saving_health_and_inline_play_validate_runtime_assets() {
    let f = Fixture::new().await;
    let js = asset(&f, "text/javascript", "({})").await;
    let data = asset(&f, "application/json", "{}").await;
    let broken_js = asset(&f, "text/javascript", "const broken = ;").await;
    let broken_data = asset(&f, "application/json", "{broken}").await;
    let hook =
        json!({"id":"lookup","name":"选材","event":"before_prompt_assemble","scriptAssetId":js});
    let table = json!({"name":"lore","dataAssetId":data});
    let draft = json!({"title":"校验","openings":["开始"],"scripts":[hook],"dataAssets":[table]});
    f.cmd(json!({"type":"put_scenario","value":draft})).await;
    for (pointer, value, field) in [
        (
            "/scripts/0/scriptAssetId",
            broken_js,
            "scripts[0].scriptAssetId",
        ),
        (
            "/scripts/0/scriptAssetId",
            data.clone(),
            "scripts[0].scriptAssetId",
        ),
        (
            "/scripts/0/event",
            json!("on_quick_action"),
            "scripts[0].event",
        ),
        ("/scripts/0/id", json!("../x"), "scripts[0].id"),
        ("/scripts/0/id", json!("a".repeat(65)), "scripts[0].id"),
        ("/scripts", json!([hook, hook]), "scripts[1].id"),
        (
            "/scripts",
            {
                let mut pair = json!([hook, hook]);
                pair[0]["id"] = json!("Pick");
                pair[1]["id"] = json!("pick");
                pair
            },
            "scripts[1].id",
        ),
        ("/dataAssets", json!([table, table]), "dataAssets[1].name"),
        (
            "/dataAssets",
            json!([{"name":"Items","dataAssetId":data},{"name":"items","dataAssetId":data}]),
            "dataAssets[1].name",
        ),
        (
            "/dataAssets/0/dataAssetId",
            broken_data,
            "dataAssets[0].dataAssetId",
        ),
        ("/dataAssets/0/dataAssetId", js, "dataAssets[0].dataAssetId"),
    ] {
        let mut invalid = draft.clone();
        *invalid.pointer_mut(pointer).unwrap() = value;
        let issues = f
            .q(json!({"type":"check_scenario_health","scenario":invalid}))
            .await;
        assert!(
            issues
                .as_array()
                .unwrap()
                .iter()
                .any(|i| i["path"] == field),
            "{issues}"
        );
        for command in [
            json!({"type":"put_scenario","value":invalid}),
            json!({"type":"create_session","inlineScenario":invalid}),
        ] {
            assert!(
                f.request("command", command).await["error"].is_object(),
                "{field}"
            );
        }
    }
    let result=f.request("command",json!({"type":"put_scenario","value":{"title":"界面","uiAssets":[{"name":"bad","imageAssetId":data}]}})).await;
    assert_eq!(result["error"]["code"], "input.invalid");
}

#[tokio::test]
async fn pooled_game_workers_do_not_cross_sessions_or_branch_switches() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let source = asset(
        &f,
        "text/javascript",
        r#"(e,a)=>{
        globalThis.calls=(globalThis.calls || 0)+1;
        a.commitKv.set('calls',globalThis.calls);
        return {};
    }"#,
    )
    .await;
    let create = json!({"type":"create_session","inlineScenario":{"workId":"quest","title":"试验","openings":["开始"],
        "scripts":[{"id":"test","name":"计数","event":"before_prompt_assemble","scriptAssetId":source}]}});
    let first = f.cmd(create.clone()).await;
    let second = f.cmd(create).await;
    let opening = &f.story(&first).await[0];
    for s in [&first, &second] {
        play(&f, json!({"type":"next_turn","sessionId":s["id"]})).await;
        assert_eq!(
            local(&f, &s["id"]).await,
            json!([{"key":"calls","value":1}])
        );
    }
    f.cmd(
        json!({"type":"fork_branch","sessionId":first["id"],"nodeId":opening["id"],"name":"岔路"}),
    )
    .await;
    assert_eq!(local(&f, &first["id"]).await, json!([]));
    play(&f, json!({"type":"next_turn","sessionId":first["id"]})).await;
    assert_eq!(
        local(&f, &first["id"]).await,
        json!([{"key":"calls","value":1}])
    );
}

#[tokio::test]
async fn prompt_hook_uses_filtered_history_and_does_not_replay_previous_user_on_next_turn() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f.session().await;
    let sid = &s["id"];
    js_hook(
        &f,
        "context",
        "before_prompt_assemble",
        "(e,a)=>{a.kv.set('seen',e);return {}}",
    )
    .await;
    f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"桥就在前面。柜底藏有密银。",
        "prePatch":{"claims":[{"subjectEntityId":"我","predicate":"secret","value":"密银","spanIds":["u2"]}]}})).await;
    play(&f, json!({"type":"next_turn","sessionId":sid})).await;
    let seen = f
        .q(json!({"type":"get_plugin_kv","pluginId":"context","key":"seen"}))
        .await;
    assert_eq!(seen["userInput"], "");
    assert!(seen["recentMessages"].to_string().contains("桥就在前面"));
    assert!(!seen.to_string().contains("密银"));
}

#[tokio::test]
async fn fully_hidden_input_keeps_the_prior_action_in_history_on_send_and_regenerate() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f.session().await;
    let sid = &s["id"];
    js_hook(
        &f,
        "context",
        "before_prompt_assemble",
        "(e,a)=>{a.kv.set('seen',e);return {}}",
    )
    .await;
    f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"走到桥边。"}))
        .await;
    for command in [
        json!({"type":"send_message","sessionId":sid,"content":"柜底藏有密银。",
            "prePatch":{"claims":[{"subjectEntityId":"我","predicate":"secret","value":"密银","spanIds":["u1"]}]}}),
        json!({"type":"regenerate_last","sessionId":sid}),
    ] {
        f.cmd(json!({"type":"delete_plugin_kv","pluginId":"context","key":"seen"}))
            .await;
        play(&f, command).await;
        let seen = f
            .q(json!({"type":"get_plugin_kv","pluginId":"context","key":"seen"}))
            .await;
        assert_eq!(seen["userInput"], "", "{seen}");
        assert!(
            seen["recentMessages"].to_string().contains("走到桥边"),
            "{seen}"
        );
        assert!(!seen.to_string().contains("密银"));
    }
}

#[tokio::test]
async fn large_json_table_is_available_within_the_default_hook_deadline() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let table = json!(vec![json!({"id":123,"name":"potion","value":777}); 16_000]).to_string();
    assert!(table.len() >= 500 * 1024);
    let data = asset(&f, "application/json", &table).await;
    let script = asset(
        &f,
        "text/javascript",
        r#"(e,a)=>{
        const start=Date.now();
        const rows=a.data.get("items");
        const elapsed=Date.now()-start;
        a.commitKv.set("read",{elapsed,rows:rows.length,value:rows[15999].value});
        return {};
    }"#,
    )
    .await;
    let s = f.cmd(json!({"type":"create_session","inlineScenario":{"title":"查表","openings":["开场"],
        "scripts":[{"id":"read","name":"读取","event":"before_prompt_assemble","scriptAssetId":script}],
        "dataAssets":[{"name":"items","dataAssetId":data}]}})).await;
    play(&f, json!({"type":"next_turn","sessionId":s["id"]})).await;
    let read = &local(&f, &s["id"]).await[0]["value"];
    assert_eq!(read["rows"], 16000, "{read}");
    assert_eq!(read["value"], 777);
    eprintln!(
        "api.data.get: {} bytes, {} ms",
        table.len(),
        read["elapsed"]
    );
    assert!(read["elapsed"].as_u64().unwrap() < 2000);
}

#[tokio::test]
async fn rejected_hook_outputs_discard_global_and_branch_writes() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f.session().await;
    for (id, event, output) in [
        (
            "large",
            "before_prompt_assemble",
            "hookState:'x'.repeat(65537)",
        ),
        ("request", "before_llm_request", "messages:[]"),
        ("delta", "on_stream_delta", "emit:false"),
    ] {
        js_hook(
            &f,
            id,
            event,
            &format!("(e,a)=>{{a.kv.set('bad',1);a.commitKv.set('bad',1);return {{{output}}}}}"),
        )
        .await;
    }
    play(&f, json!({"type":"next_turn","sessionId":s["id"]})).await;
    for id in ["large", "request", "delta"] {
        assert_eq!(
            f.q(json!({"type":"list_plugin_kv","pluginId":id})).await,
            json!({}),
            "{id}"
        );
        assert_eq!(
            f.q(json!({"type":"list_plugin_kv","sessionId":s["id"],"pluginId":id}))
                .await,
            json!({}),
            "{id}"
        );
    }
    let logs = f
        .q(json!({"type":"list_dev_logs","search":"跳过 Hook","level":"warn"}))
        .await;
    for reason in ["hookState 超过 64 KiB", "消息数组无效", "增量需要字符串"] {
        assert!(logs.to_string().contains(reason), "{logs}");
    }
}

#[tokio::test]
async fn rewind_freezes_scenario_kv_before_a_slow_plugin() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    js_hook(
        &f,
        "first",
        "on_rewind",
        &format!(
            "(e,a)=>{{a.http.request({{url:'{url}',method:'POST',body:'probe'}});return {{}}}}"
        ),
    )
    .await;
    let script = asset(&f,"text/javascript","(e,a)=>{if(a.commitKv.get('bag')!==1) throw Error();a.commitKv.set('bag',2);a.commitKv.set('marker',true);return {}}").await;
    let s = f.cmd(json!({"type":"create_session","inlineScenario":{"title":"回退","openings":["开始"],
        "scripts":[{"id":"later","name":"回退","order":1,"event":"on_rewind","scriptAssetId":script}]}})).await;
    let sid = &s["id"];
    let set = |value| json!({"type":"commit_scenario_state","sessionId":sid,"kvPatch":[{"key":"bag","value":value}]});
    let before = f.cmd(set(1)).await;
    let node = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"下一步","skipReply":true}))
        .await;
    f.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":node["id"]}))
        .await;
    tokio::time::timeout(std::time::Duration::from_secs(5),async {
        let (mut socket,_) = listener.accept().await.unwrap();
        read_request(&mut socket).await;
        assert_eq!(f.cmd(set(20)).await["headCommitId"],before["headCommitId"]);
        socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}").await.unwrap();
        loop {
            let logs = f.q(json!({"type":"list_dev_logs","level":"warn","search":"on_rewind 局内存储已变更"})).await;
            if !logs.as_array().unwrap().is_empty() {break;}
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
    }).await.unwrap();
    assert_eq!(local(&f, sid).await, json!([{"key":"bag","value":20}]));
}
