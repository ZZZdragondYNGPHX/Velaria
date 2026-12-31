use super::*;

async fn wait_writer_finished(f: &Fixture, g: &Value) -> Vec<Value> {
    wait_n(f, g, "director_backstage_updated", 2).await
}

async fn setup(f: &Fixture, historian: bool) -> Value {
    f.cmd(json!({"type":"put_app_settings","value":{
        "safeMode":false,"enableDirector":true,"enableAgentTools":true,"enableHistorian":historian,
        "directorNotes":[{"text":"  人物有分寸  ","enabled":true}]
    }}))
    .await;
    f.cmd(json!({"type":"create_session","inlineScenario":{
        "openings":["雨停了。"],"cast":[{"name":"小岚"}],
        "directorNotes":[{"text":"人物有分寸","enabled":true},{"text":"语气克制","enabled":true}],
        "skills":[{"id":"swim","name":"游泳","triggerHint":"尝试渡河时","instructions":"按水流判定难度","enabled":true},
            {"id":"map","name":"海图","triggerHint":"辨别航向","instructions":"以北斗为准","enabled":true},
            {"name":"渡河","instructions":"禁止装入","enabled":false}],
        "trackers":[{"key":"hp","label":"体力","initialValue":8,"maxStep":2},{"key":"gold","label":"金币","initialValue":0}]
    },"directorPreview":true,"directorNotes":[{"text":"保留细节","enabled":true}]})).await
}

fn script(focus: &str) -> String {
    let script = json!({"beat":"turn","sceneAnchor":"码头","dramaticFocus":focus,"adjudication":"横渡成功。切勿泄露暗号。","riskGuards":["小岚留在岸边","隐瞒宝箱秘密"]});
    sse(json!({"content":script.to_string()}))
}

fn curated_script(keys: Value) -> String {
    let script = json!({"beat":"live_scene","sceneAnchor":"码头","dramaticFocus":"",
        "adjudication":"","riskGuards":[],"keepMemoryIds":keys});
    sse(json!({"content":script.to_string()}))
}

fn director_input(request: &str) -> Value {
    serde_json::from_str(body(request)["messages"][1]["content"].as_str().unwrap()).unwrap()
}

async fn memory_scene(f: &Fixture, count: usize) -> Value {
    let s = setup(f, false).await;
    let mut claims: Vec<_> = (0..count)
        .map(|i| json!({"kind":"event","subjectEntityId":"小岚","value":format!("岸上见闻{i:02}")}))
        .collect();
    // A recent event with no lexical hit or graph path to the query.
    claims.push(json!({"kind":"event","subjectEntityId":"我","value":"曾经许诺归还铜铃"}));
    f.cmd(
        json!({"type":"commit_cognition","sessionId":s["id"],"patch":{
            "claims":claims,"threads":[{"title":"等候摆渡","ownerEntityId":"小岚"}]
        }}),
    )
    .await;
    s
}

fn assert_fixed_memories(request: &str) {
    for text in ["当前时间：", "体力=8", "未决：等候摆渡"] {
        assert!(request.contains(text), "{text}");
    }
}

#[tokio::test]
async fn curated_preview_recovers_tail_and_unranked_memories_across_retry_and_continuation() {
    let f = Fixture::new().await;
    let s = memory_scene(&f, 14).await;
    let sid = &s["id"];
    let (url, log) = server(vec![
        curated_script(json!(["m15", "m15", "m99", "m14"])),
        sse(json!({"content":"初稿"})),
        sse(json!({"content":"上半"})),
        sse(json!({"content":"下半"})),
    ])
    .await;
    for role in ["chat", "director"] {
        profile(&f, &url, role).await;
    }
    wave8_hook(
        &f,
        "after",
        "after_llm_reply",
        "e=>({retry:e.attempt===0,continueTurn:e.attempt===1})",
    )
    .await;
    let baseline = f
        .q(json!({"type":"recall_x_ray","sessionId":sid,"perspective":"actor","text":"小岚"}))
        .await;
    let preview = f
        .cmd(json!({"type":"preview_director","sessionId":sid,"content":"小岚"}))
        .await;
    let trace = json!([{"name":"curate_memory","summary":"精选记忆 2/15 条"}]);
    assert_eq!(preview["tools"], trace);
    let g = f
        .cmd(
            json!({"type":"send_message","sessionId":sid,"content":"小岚",
                "directorPreviewId":preview["previewId"]}),
        )
        .await;
    wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    let input = director_input(&requests[0]);
    assert!(input.get("evidence").is_none());
    let candidates = &input["memoryCandidates"];
    let noise = candidates[0]["text"].as_str().unwrap();
    let tail = candidates[13]["text"].as_str().unwrap();
    let recent = candidates[14]["text"].as_str().unwrap();
    assert!(recent.contains("归还铜铃"));
    let baseline = baseline["items"].as_array().unwrap();
    assert_eq!(
        baseline
            .iter()
            .filter(|v| v["included"] == true && v["kind"] == "event")
            .count(),
        12
    );
    assert!(
        baseline
            .iter()
            .any(|v| v["text"] == noise && v["included"] == true)
    );
    assert!(
        baseline
            .iter()
            .any(|v| v["text"] == tail && v["included"] == false)
    );
    assert!(!baseline.iter().any(|v| v["text"] == recent));
    for req in &requests[1..] {
        assert_fixed_memories(req);
        assert!(!req.contains(noise));
        assert!(req.find(recent).unwrap() < req.find(tail).unwrap());
    }
    let ray = f
        .q(json!({"type":"recall_x_ray","sessionId":sid,"perspective":"actor"}))
        .await;
    assert_eq!(ray["mode"], "last_generation");
    let items = ray["items"].as_array().unwrap();
    assert!(
        items
            .iter()
            .any(|v| v["text"] == noise && v["included"] == false)
    );
    let kept: Vec<_> = items
        .iter()
        .filter(|v| v["kind"] == "event" && v["included"] == true)
        .map(|v| {
            assert!(
                v["sources"]
                    .as_array()
                    .unwrap()
                    .contains(&json!("director"))
            );
            v["text"].as_str().unwrap()
        })
        .collect();
    assert_eq!(kept, [recent, tail]);
    let history = f.story(&s).await;
    let last = history.as_array().unwrap().last().unwrap();
    assert_eq!(last["meta"]["tools"], trace);
    assert_eq!(last["content"], "上半下半");
}

#[tokio::test]
async fn curated_empty_selection_and_fallbacks_distinguish_omission_from_rejection() {
    for (reply, empty, degraded) in [
        (None, false, false),
        (Some(sse(json!({"content":"oops"}))), false, true),
        (Some(script("听雨")), false, false),
        (Some(curated_script(json!([]))), true, false),
    ] {
        let f = Fixture::new().await;
        let s = memory_scene(&f, 2).await;
        let sid = &s["id"];
        let bound = reply.is_some();
        let mut replies: Vec<_> = reply.into_iter().collect();
        replies.push(sse(json!({"content":"开船。"})));
        let (url, log) = server(replies).await;
        profile(&f, &url, "chat").await;
        if bound {
            profile(&f, &url, "director").await;
        }
        let g = f
            .cmd(json!({"type":"send_message","sessionId":sid,"content":"小岚"}))
            .await;
        wait(&f, &g, "finished").await;
        let requests = log.await.unwrap();
        let actor = requests.last().unwrap();
        assert_fixed_memories(actor);
        assert_eq!(actor.contains("岸上见闻00"), !empty);
        assert_eq!(actor.contains("岸上见闻01"), !empty);
        assert!(!actor.contains("归还铜铃"));
        let history = f.story(&s).await;
        let meta = &history.as_array().unwrap().last().unwrap()["meta"];
        assert_eq!(meta["director"]["degraded"], degraded);
        assert_eq!(meta["tools"].as_array().unwrap().len(), usize::from(empty));
        let ray = f
            .q(json!({"type":"recall_x_ray","sessionId":sid,"perspective":"actor"}))
            .await;
        let events: Vec<_> = ray["items"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|i| i["kind"] == "event")
            .collect();
        assert_eq!(events.len(), 2);
        assert!(
            events
                .iter()
                .all(|v| v["included"] == !empty && !v["sources"].to_string().contains("director"))
        );
    }
}

#[tokio::test]
async fn curated_stagehand_limits_short_keys_to_strict_projected_candidates() {
    let f = Fixture::new().await;
    let s = memory_scene(&f, 30).await;
    let sid = &s["id"];
    f.cmd(json!({"type":"update_session","sessionId":sid,"directorMode":"stagehand"}))
        .await;
    f.cmd(
        json!({"type":"commit_cognition","sessionId":sid,"patch":{"claims":[
            {"subjectEntityId":"小岚","predicate":"secret","value":"柜底密银"},
            {"subjectEntityId":"小岚","kind":"event","value":"远航".repeat(120)}
        ]}}),
    )
    .await;
    let full = f
        .q(json!({"type":"export_cognition","sessionId":sid,"perspective":"director"}))
        .await;
    let secret = full["claims"]
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["value"] == "柜底密银")
        .unwrap()["id"]
        .as_str()
        .unwrap();
    let (url, log) = server(vec![
        curated_script(json!([
            secret, "m29", "m2", "m2", "m1", "m3", "m4", "m5", "m6", "m7", "m8", "m9", "m10", "m11"
        ])),
        sse(json!({"content":"起航。"})),
    ])
    .await;
    for role in ["chat", "director"] {
        profile(&f, &url, role).await;
    }
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"小岚远航"}))
        .await;
    wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    for req in &requests {
        assert!(!req.contains(secret) && !req.contains("柜底密银"));
    }
    let input = director_input(&requests[0]);
    let candidates = input["memoryCandidates"].as_array().unwrap();
    assert_eq!(candidates.len(), 28);
    assert_eq!(candidates[0]["text"].as_str().unwrap().chars().count(), 180);
    for (i, v) in candidates.iter().enumerate() {
        assert_eq!(v["id"], format!("m{}", i + 1));
        assert_eq!(requests[1].contains(v["text"].as_str().unwrap()), i < 10);
    }
    let ray = f
        .q(json!({"type":"recall_x_ray","sessionId":sid,"perspective":"actor"}))
        .await;
    assert!(!ray.to_string().contains(secret));
    assert_eq!(
        ray["items"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|v| v["included"] == true && v["kind"] == "event")
            .count(),
        10
    );
}

fn checks() -> Vec<String> {
    vec![
        sse(json!({"tool_calls":[
            {"index":0,"id":"dice","function":{"name":"roll_dice","arguments":json!({"expression":"2d6+1","dc":8}).to_string()}},
            {"index":1,"id":"read","function":{"name":"read_skill","arguments":json!({"name":"海图"}).to_string()}}
        ]})),
        call(
            "update_tracker",
            json!({"key":"hp","op":"subtract","value":7}),
        ),
        script("观察水位。不要透露箱中秘密。"),
    ]
}

async fn hp(f: &Fixture, s: &Value) -> Value {
    f.q(json!({"type":"stage_state","sessionId":s["id"]})).await["trackers"][0]["value"].clone()
}

#[tokio::test]
async fn rules_preload_without_model_and_preserve_prefix_on_regeneration() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let mut app = f.q(json!({"type":"app_settings"})).await;
    app["directorNotes"]
        .as_array_mut()
        .unwrap()
        .extend((1..=8).map(|i| json!({"text":format!("全局{i}"),"enabled":true})));
    f.cmd(json!({"type":"put_app_settings","value":app})).await;
    let (url, log) = server(vec![
        sse(json!({"content":"初稿"})),
        sse(json!({"content":"重写"})),
    ])
    .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"演员","baseUrl":url,"model":"test","extraBodyJson":json!({"tools":[{"name":"leftover"}],"tool_choice":"auto"}).to_string()}})).await;
    for (command, focus) in [("send_message", "听雨"), ("regenerate_last", "听风")] {
        let mut cmd = json!({"type":command,"sessionId":s["id"],"directorBriefOverride":{"dramaticFocus":focus}});
        if command == "send_message" {
            cmd["content"] = json!("我决定渡河。");
        }
        let g = f.cmd(cmd).await;
        wait(&f, &g, "finished").await;
    }
    let reqs = log.await.unwrap();
    let mut prefix = None;
    for (req, focus) in reqs.iter().zip(["听雨", "听风"]) {
        let wire = body(req);
        assert!(wire.get("tools").is_none() && wire.get("tool_choice").is_none());
        assert!(
            !req.contains("按需使用工具")
                && !req.contains("read_skill")
                && !req.contains("禁止装入")
        );
        let (last, before) = wire["messages"].as_array().unwrap().split_last().unwrap();
        assert!(before.len() >= 2);
        assert_eq!(prefix.get_or_insert(before.to_vec()), before);
        assert!(!json!(before).to_string().contains("director"));
        let text = last["content"].as_str().unwrap();
        assert!(
            text.contains("按水流判定难度") && text.contains(focus) && !text.contains("以北斗")
        );
        assert!(
            text.contains("保留细节\n人物有分寸\n语气克制\n全局1\n全局2\n全局3\n全局4\n全局5\n</director_notes>")
                && text.contains("</director_notes>\n</scene_context>")
        );
    }
    let history = f.story(&s).await;
    let meta = &history[2]["meta"];
    assert_eq!(meta["director"]["preloadedSkills"], json!(["游泳"]));
    assert_eq!(meta["director"]["degraded"], false);
    assert_eq!(meta["tools"], json!([]));
}

#[tokio::test]
async fn two_tool_rounds_survive_actor_retry_and_historian_only_skips_the_settled_slot() {
    let f = Fixture::new().await;
    let s = setup(&f, true).await;
    let mut replies = checks();
    replies.extend([sse(json!({"content":"初稿"})),sse(json!({"content":"我上岸捡到金币，小岚也累了。"})),
        extraction(json!({"claims":[
            {"subjectEntityId":"我","predicate":"tracker:hp","value":"4","quote":"我上岸"},
            {"subjectEntityId":"我","predicate":"tracker:gold","value":"1","quote":"捡到金币"},
            {"subjectEntityId":"小岚","predicate":"tracker:hp","value":"7","quote":"小岚也累了"}]}))]);
    let (url, log) = server(replies).await;
    for role in ["chat", "director", "historian"] {
        profile(&f, &url, role).await;
    }
    wave8_hook(&f, "after", "after_llm_reply", "e=>({retry:e.attempt===0})").await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"渡河"}))
        .await;
    wait(&f, &g, "node_evolved").await;
    let requests = log.await.unwrap();
    assert_eq!(requests.len(), 6);
    assert!(!requests[0].contains("check_world") && requests[0].contains("roll_dice"));
    assert!(requests[0].contains("海图") && !requests[0].contains("以北斗为准"));
    assert!(requests[1].contains("以北斗为准"));
    assert!(body(&requests[2]).get("tools").is_none());
    let history = f.story(&s).await;
    let meta = &history[2]["meta"];
    assert_eq!(history[2]["content"], "我上岸捡到金币，小岚也累了。");
    assert_eq!(meta["tools"].as_array().unwrap().len(), 3);
    assert_eq!(meta["dice"].as_array().unwrap().len(), 1);
    assert_eq!(meta["director"]["preloadedSkills"], json!(["游泳", "海图"]));
    assert_eq!(meta["director"]["riskGuards"], json!(["小岚留在岸边"]));
    assert_eq!(meta["director"]["dramaticFocus"], "观察水位。");
    for req in &requests[3..5] {
        assert!(body(req).get("tools").is_none());
        assert!(
            req.contains(&format!("2d6+1 → {}", meta["dice"][0]["total"]))
                && req.contains("以北斗为准")
        );
        assert!(!req.contains("箱中秘密") && !req.contains("暗号") && !req.contains("宝箱秘密"));
    }
    assert_eq!(meta["trackers"], 3);
    assert_eq!(meta["settledTrackers"].as_array().unwrap().len(), 1);
    let player = &meta["settledTrackers"][0]["subjectEntityId"];
    let state = f.q(json!({"type":"stage_state","sessionId":s["id"]})).await;
    let slots = state["claims"].as_array().unwrap();
    assert!(slots.iter().any(|c| c["predicate"] == "tracker:hp"
        && c["subjectEntityId"] == *player
        && c["value"] == "6"));
    assert!(slots.iter().any(|c| c["predicate"] == "tracker:hp"
        && c["subjectEntityId"] != *player
        && c["value"] == "7"));
    assert!(
        slots
            .iter()
            .any(|c| c["predicate"] == "tracker:gold" && c["value"] == "1")
    );
}

#[tokio::test]
async fn preview_is_read_only_consumed_once_and_rejects_stale_or_discarded_targets() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let mut replies = checks();
    replies.extend(checks());
    replies.extend([
        sse(json!({"content":"抵岸"})),
        sse(json!({"content":json!({"cues":[]}).to_string()})),
        script("散场"),
    ]);
    let (url, log) = server(replies).await;
    for role in ["chat", "director"] {
        profile(&f, &url, role).await;
    }
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let version = || {
        db.query_row("PRAGMA data_version", [], |r| r.get::<_, i64>(0))
            .unwrap()
    };
    let before = version();
    let preview =
        json!({"type":"preview_director","sessionId":sid,"content":"渡河","avoidSummary":"旧版"});
    let send = |id: &Value| {
        json!({"type":"send_message","sessionId":sid,"content":"渡河","directorPreviewId":id,
        "directorBriefOverride":{"beat":"decelerate","dramaticFocus":"脚下泥沙。不要透露禁言。","riskGuards":["留白","隐瞒真实身份"]}})
    };
    let a = f.cmd(preview.clone()).await;
    assert_eq!(
        f.cmd(
            json!({"type":"discard_director_preview","sessionId":sid,"previewId":a["previewId"]})
        )
        .await,
        true
    );
    assert_eq!(
        f.request("command", send(&a["previewId"])).await["error"]["code"],
        "director.preview_stale"
    );
    let b = f.cmd(preview).await;
    assert_eq!(version(), before);
    assert_eq!(hp(&f, &s).await, 8);
    assert_eq!(b["pendingTrackers"], b["brief"]["trackerSummary"]);
    assert_eq!(b["matchedSkills"], json!(["游泳", "海图"]));
    let g = f.cmd(send(&b["previewId"])).await;
    wait_writer_finished(&f, &g).await;
    assert_eq!(hp(&f, &s).await, 6);
    let history = f.story(&s).await;
    let meta = &history[2]["meta"];
    assert_eq!(meta["dice"], b["dice"]);
    assert_eq!(meta["tools"], b["tools"]);
    assert_eq!(meta["director"]["dramaticFocus"], "脚下泥沙。");
    assert_eq!(meta["director"]["riskGuards"], json!(["留白"]));
    assert_eq!(meta["director"]["beat"], "decelerate");
    assert_eq!(
        f.request("command", send(&b["previewId"])).await["error"]["code"],
        "director.preview_stale"
    );
    let next = f
        .cmd(json!({"type":"preview_director","sessionId":sid}))
        .await;
    assert_eq!(next["brief"]["dramaticFocus"], "散场");
    f.cmd(json!({"type":"append_message","role":"user","sessionId":sid,"content":"新方向"}))
        .await;
    assert_eq!(
        f.request(
            "command",
            json!({"type":"next_turn","sessionId":sid,"directorPreviewId":next["previewId"]})
        )
        .await["error"]["code"],
        "director.preview_stale"
    );
    let requests = log.await.unwrap();
    assert!(
        requests[0].contains("旧版")
            && requests[6].contains("正向降速")
            && !requests[6].contains("禁言")
    );
}

#[tokio::test]
async fn preview_and_send_agree_on_retrying_the_last_user_turn() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    f.cmd(json!({"type":"update_session","sessionId":sid,"directorMode":"stagehand"}))
        .await;
    let (url, log) = server(vec![
        script("应答"),
        sse(json!({"content":"开船。"})),
        script("续演"),
        sse(json!({"content":"到岸。"})),
    ])
    .await;
    for role in ["chat", "director"] {
        profile(&f, &url, role).await;
    }
    f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"渡河。"}))
        .await;
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"advanceMinutes":1}}))
        .await;
    for _ in 0..2 {
        let preview = f
            .cmd(json!({"type":"preview_director","sessionId":sid,"retryPendingUser":true}))
            .await;
        let g = f
            .cmd(
                json!({"type":"next_turn","sessionId":sid,"retryPendingUser":true,
            "directorPreviewId":preview["previewId"]}),
            )
            .await;
        wait(&f, &g, "finished").await;
    }
    let requests = log.await.unwrap();
    assert_eq!(director_input(&requests[0])["input"], "渡河。");
    assert_eq!(director_input(&requests[0])["guidance"], "");
    assert!(requests[1].contains("渡河。") && !requests[1].contains("续写指引"));
    assert!(requests[2].contains("续写指引") && requests[3].contains("续写指引"));
    assert_eq!(f.story(&s).await.as_array().unwrap().len(), 4);
}

#[tokio::test]
async fn explicit_preview_returns_provider_and_script_errors_then_can_retry() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let director = http::Http::new().await;
    profile(&f, &director.url, "director").await;
    let preview = json!({"type":"preview_director","sessionId":s["id"]});
    let serve = async {
        for _ in 0..2 {
            director
                .read()
                .await
                .reply_status("503 Unavailable", "text/plain", b"busy")
                .await;
        }
        for response in [
            "data: {\"choices\":[{\"delta\":{\"content\":\"{}\"},\"finish_reason\":\"content_filter\"}]}\n\n".into(),
            sse(json!({"content":"oops"})),
            script("重抽成功"),
        ] {
            director.read().await.reply("text/event-stream", response.as_bytes()).await;
        }
    };
    let run = async {
        for code in [
            "provider.uncertain",
            "provider.content_filter",
            "json.invalid",
        ] {
            let response = f.request("command", preview.clone()).await;
            assert_eq!(response["error"]["code"], code, "{response}");
            if code == "provider.uncertain" {
                assert_eq!(response["error"]["httpStatus"], 503);
            }
        }
        assert_eq!(f.cmd(preview).await["brief"]["dramaticFocus"], "重抽成功");
    };
    timeout(Duration::from_secs(8), async { tokio::join!(run, serve) })
        .await
        .unwrap();
}

#[tokio::test]
async fn only_explicit_preview_retries_a_transient_director_failure() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let director = http::Http::new().await;
    let actor = http::Http::new().await;
    profile(&f, &actor.url, "chat").await;
    profile(&f, &director.url, "director").await;
    let preview = json!({"type":"preview_director","sessionId":s["id"]});
    let serve = async {
        director
            .read()
            .await
            .reply_status("503 Unavailable", "text/plain", b"busy")
            .await;
        director
            .read()
            .await
            .reply("text/event-stream", script("重试成功").as_bytes())
            .await;
    };
    let (preview, ()) = timeout(Duration::from_secs(5), async {
        tokio::join!(f.cmd(preview), serve)
    })
    .await
    .unwrap();
    assert_eq!(preview["brief"]["dramaticFocus"], "重试成功");
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    director
        .read()
        .await
        .reply_status("503 Unavailable", "text/plain", b"busy")
        .await;
    tokio::select! {
        request = actor.read() => request.reply("text/event-stream", sse(json!({"content":"起航。"})).as_bytes()).await,
        _ = director.read() => panic!("live director retried"),
        _ = tokio::time::sleep(Duration::from_secs(5)) => panic!("missing actor request"),
    }
    wait(&f, &g, "finished").await;
    assert_eq!(f.story(&s).await[1]["meta"]["director"]["degraded"], true);
}

#[tokio::test]
async fn cancel_failure_and_partial_stream_never_settle_director_results() {
    for end in ["cancel", "failure", "eof", "filter"] {
        let f = Fixture::new().await;
        let s = setup(&f, true).await;
        let historian = http::Http::new().await;
        profile(&f, &historian.url, "historian").await;
        if end == "filter" {
            wave8_hook(
                &f,
                "continue",
                "after_llm_reply",
                "e=>({continueTurn:e.attempt===0})",
            )
            .await;
        }
        wave8_hook(
            &f,
            "pending",
            "after_director",
            r#"(e,a)=>{
            a.commitKv.set('draft',true);
            return {cards:[{title:'草稿',body:'待结算'}],appendNotes:['待结算']};
        }"#,
        )
        .await;
        let before = f
            .cmd(
                json!({"type":"update_director_arc","sessionId":s["id"],"customCue":{
                    "title":"河道","opening":"河道变窄。","core":"两船交会。","estimatedTurns":3
                }}),
            )
            .await;
        let actor = http::Http::new().await;
        let (url, log) = server(checks()).await;
        profile(&f, &actor.url, "chat").await;
        profile(&f, &url, "director").await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let request = timeout(Duration::from_secs(5), actor.read()).await.unwrap();
        assert!(String::from_utf8_lossy(&request.body).contains("2d6+1 →"));
        assert!(String::from_utf8_lossy(&request.body).contains("待结算"));
        assert_eq!(hp(&f, &s).await, 8);
        match end {
            "cancel" => {
                f.cmd(json!({"type":"stop_generation","sessionId":s["id"]}))
                    .await;
            }
            "failure" => {
                request
                    .reply_status("400 Bad Request", "application/json", b"{}")
                    .await
            }
            "filter" => {
                request.reply("text/event-stream", "data: {\"choices\":[{\"delta\":{\"content\":\"未完\"},\"finish_reason\":\"content_filter\"}]}\n\n".as_bytes()).await
            }
            _ => {
                request
                    .reply(
                        "text/event-stream",
                        "data: {\"choices\":[{\"delta\":{\"content\":\"未完\"}}]}\n\n".as_bytes(),
                    )
                    .await
            }
        }
        let event = if end == "failure" {
            "failed"
        } else {
            "finished"
        };
        tokio::select! {
            _ = wait(&f, &g, event) => (),
            _ = actor.read() => panic!("unexpected continuation after {end}"),
        }
        log.await.unwrap();
        assert_eq!(hp(&f, &s).await, 8);
        assert_eq!(
            f.q(json!({"type":"director_state","sessionId":s["id"]}))
                .await,
            before
        );
        let history = f.story(&s).await;
        assert_eq!(
            history.as_array().unwrap().len(),
            if matches!(end, "eof" | "filter") {
                2
            } else {
                1
            }
        );
        if end == "filter" {
            assert_eq!(history[1]["content"], "未完");
            assert_eq!(history[1]["meta"]["finishReason"], "content_filter");
            assert!(history[1]["meta"]["chronicleStatus"].is_null());
            assert!(
                timeout(Duration::from_millis(100), historian.read())
                    .await
                    .is_err()
            );
        }
        assert_eq!(
            f.q(json!({"type":"list_plugin_kv","pluginId":"notes","sessionId":s["id"]}))
                .await,
            json!({})
        );
        for n in history.as_array().unwrap() {
            assert_eq!(n["meta"]["cards"], json!([]));
            assert_eq!(n["meta"]["dice"], json!([]));
            assert_eq!(n["meta"]["settledTrackers"], json!([]));
            assert!(n["meta"]["director"].is_null());
        }
    }
}

#[tokio::test]
async fn strict_stagehand_filters_private_evidence_and_enforces_the_tool_switch() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    f.cmd(json!({"type":"update_session","sessionId":sid,"directorMode":"stagehand","enableAgentTools":false})).await;
    f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"桥就在前面。柜底藏有密银。",
        "prePatch":{"claims":[{"subjectEntityId":"我","predicate":"secret","value":"密银","spanIds":["u2"]}]}})).await;
    wave8_hook(
        &f,
        "stagehand",
        "after_director",
        r#"e=>({
        briefPatch:{beat:'turn',dramaticFocus:'扭转局面',riskGuards:['站位不变']}
    })"#,
    )
    .await;
    let (url, log) = server(vec![
        script("暗中策划"),
        sse(json!({"content":"走到桥边。"})),
    ])
    .await;
    for role in ["chat", "director"] {
        profile(&f, &url, role).await;
    }
    let preview = f
        .cmd(
            json!({"type":"preview_director","sessionId":sid,"content":"渡河",
        "avoidSummary":"上次划船。柜底藏有密银。不要透露暗号。"}),
        )
        .await;
    let send = json!({"type":"send_message","sessionId":sid,"content":"渡河","directorPreviewId":preview["previewId"]});
    let mut patched = send.clone();
    patched["prePatch"] = json!({"advanceMinutes":5});
    let error = f.request("command", patched).await;
    assert_eq!(error["error"]["code"], "input.invalid");
    assert!(
        error["error"]["message"]
            .as_str()
            .unwrap()
            .contains("手动状态补丁")
    );
    let g = f.cmd(send).await;
    wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    for req in &requests {
        assert!(req.contains("桥就在前面") && !req.contains("密银") && !req.contains("柜底"));
        assert!(body(req).get("tools").is_none());
    }
    assert!(requests[0].contains("当前为纯场记模式"));
    assert!(requests[0].contains("上次划船") && !requests[0].contains("暗号"));
    assert!(requests[1].contains("按水流判定难度") && !requests[1].contains("暗中策划"));
    let history = f.story(&s).await;
    let brief = &history[3]["meta"]["director"];
    assert_eq!(brief["dramaticFocus"], "");
    assert_eq!(brief["beat"], "live_scene");
    assert_eq!(brief["adjudication"], "横渡成功。");
    assert_eq!(brief["riskGuards"], json!(["站位不变"]));
}

#[tokio::test]
async fn invalid_final_script_discards_speculative_tools_and_preserves_plugin_tools() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let mut replies = checks();
    replies.pop();
    replies.extend([
        sse(json!({"content":"oops"})),
        call("cue", json!({})),
        sse(json!({"content":"新一幕"})),
    ]);
    let (url, log) = server(replies).await;
    for role in ["chat", "director"] {
        profile(&f, &url, role).await;
    }
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"演员","id":"chat","baseUrl":url,"model":"test","isDefault":true,
        "extraBodyJson":json!({"tools":[{"name":"leftover"}],"tool_choice":"auto"}).to_string()}})).await;
    wave8_hook(&f,"before","before_llm_request",r#"e=>({tools:[{type:"function",function:{name:"cue",parameters:{type:"object",properties:{}}}}]})"#).await;
    wave8_hook(
        &f,
        "custom",
        "on_tool_call",
        r#"e=>({handled:true,result:"自定义提示"})"#,
    )
    .await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"渡河"}))
        .await;
    wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    assert!(
        !body(&requests[0])["tools"]
            .as_array()
            .unwrap()
            .iter()
            .any(|tool| tool["function"]["name"] == "cue")
    );
    assert!(requests[3].contains("按水流判定难度") && !requests[3].contains("以北斗为准"));
    assert_eq!(body(&requests[3])["tools"].as_array().unwrap().len(), 1);
    assert_eq!(body(&requests[3])["tools"][0]["function"]["name"], "cue");
    assert!(requests[4].contains("自定义提示"));
    let history = f.story(&s).await;
    let meta = &history[2]["meta"];
    assert_eq!(meta["director"]["degraded"], true);
    assert_eq!(meta["dice"], json!([]));
    assert_eq!(meta["tools"][0]["name"], "cue");
    assert_eq!(hp(&f, &s).await, 8);
    let logs = f
        .q(json!({"type":"list_dev_logs","traceId":g["generationId"]}))
        .await;
    assert!(logs.to_string().contains("前置导演降级"));
}

#[tokio::test]
async fn repeated_regeneration_and_rewrite_create_local_anchors_that_expire_on_settlement() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (url, log) = server(
        (0..9)
            .map(|i| sse(json!({"content":format!("第{i}版")})))
            .collect(),
    )
    .await;
    profile(&f, &url, "chat").await;
    let get = json!({"type":"get_session","sessionId":sid});
    let next = json!({"type":"next_turn","sessionId":sid});
    let regen = json!({"type":"regenerate_last","sessionId":sid});
    for cmd in [next.clone(), regen.clone()] {
        let g = f.cmd(cmd).await;
        wait(&f, &g, "finished").await;
        assert_eq!(f.q(get.clone()).await["avoidanceAnchors"], json!([]));
    }
    let preview = f
        .cmd(json!({"type":"preview_director","sessionId":sid,"regenerate":true}))
        .await;
    assert_eq!(f.q(get.clone()).await["avoidanceAnchors"], json!([]));
    let g=f.cmd(json!({"type":"regenerate_last","sessionId":sid,"directorPreviewId":preview["previewId"]})).await;
    wait(&f, &g, "finished").await;
    let a = f.q(get.clone()).await;
    assert_eq!(a["avoidanceAnchors"][0]["summary"], "第1版");
    let history = f.story(&s).await;
    f.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":history[1]["id"]}))
        .await;
    let g=f.cmd(json!({"type":"send_message","sessionId":sid,"content":"这次我决定沿着河岸寻找另一条路"})).await;
    wait(&f, &g, "finished").await;
    let a = f.q(get.clone()).await;
    assert_eq!(a["avoidanceAnchors"][1]["summary"], "第2版");
    assert_eq!(a["avoidanceAnchors"][1]["ttlTurns"], 6);
    assert_eq!(a["avoidanceAnchors"][1]["turnsElapsed"], 1);
    for _ in 0..5 {
        let g = f.cmd(next.clone()).await;
        wait(&f, &g, "finished").await;
    }
    assert_eq!(f.q(get).await["avoidanceAnchors"], json!([]));
    let requests = log.await.unwrap();
    assert!(requests[2].contains("第1版") && requests[3].contains("第2版"));
}

#[tokio::test]
async fn note_limits_apply_after_trimming_in_every_scope() {
    let f = Fixture::new().await;
    let long = json!([{"text":"文".repeat(201)}]);
    let many = vec![json!({"text":"一条"}); 33];
    let s = setup(&f, false).await;
    for cmd in [
        json!({"type":"put_app_settings","value":{"directorNotes":many}}),
        json!({"type":"create_session","inlineScenario":{"directorNotes":long}}),
        json!({"type":"create_session","inlineScenario":{},"directorNotes":many}),
        json!({"type":"update_session","sessionId":s["id"],"directorNotes":long}),
    ] {
        assert_eq!(
            f.request("command", cmd).await["error"]["code"],
            "input.invalid"
        );
    }
    let notes=f.cmd(json!({"type":"update_session","sessionId":s["id"],"directorNotes":[{"text":format!("  {} ","文".repeat(200))}]})).await;
    assert_eq!(notes["directorNotes"][0]["text"], "文".repeat(200));
}

#[tokio::test]
async fn discard_cancels_an_inflight_preview_and_releases_the_session() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let http = http::Http::new().await;
    profile(&f, &http.url, "director").await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let version = || {
        db.query_row("PRAGMA data_version", [], |r| r.get::<_, i64>(0))
            .unwrap()
    };
    let before = version();
    let engine = f.engine.clone();
    let cmd = json!({"type":"command","command":{"type":"preview_director","sessionId":s["id"]}});
    let pending = tokio::spawn(async move { engine.dispatch_json(cmd.to_string()).await });
    let _request = timeout(Duration::from_secs(4), http.read()).await.unwrap();
    assert_eq!(
        f.cmd(json!({"type":"discard_director_preview","sessionId":s["id"]}))
            .await,
        true
    );
    let result = timeout(Duration::from_secs(2), pending)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(
        serde_json::from_str::<Value>(&result).unwrap()["error"]["code"],
        "job.cancelled"
    );
    assert_eq!(f.q(json!({"type":"list_active_tasks"})).await, json!([]));
    assert_eq!(before, version());
}

#[tokio::test]
async fn manual_rewrite_and_local_preview_do_not_require_an_actor_profile() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let node = f
        .cmd(
            json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"被删走向"}),
        )
        .await;
    f.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":node["id"]}))
        .await;
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":"我们今天沿着河岸寻找失踪的同伴","skipReply":true})).await;
    let session = f.q(json!({"type":"get_session","sessionId":sid})).await;
    assert_eq!(session["avoidanceAnchors"][0]["summary"], "被删走向");
    assert_eq!(session["avoidanceAnchors"][0]["turnsElapsed"], 0);
    f.cmd(json!({"type":"put_skill","value":{"id":"camp","name":"Camping","triggerHint":"set up a tent","instructions":"搭帐篷","enabled":true}})).await;
    let preview = f
        .cmd(json!({"type":"preview_director","sessionId":sid,"content":"Go CAMPING"}))
        .await;
    assert_eq!(preview["matchedSkills"], json!(["Camping"]));
    assert!(preview["brief"]["usedModel"].is_null());
}

#[tokio::test]
async fn preview_matches_normalized_direction_and_only_relevant_session_settings() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (url, log) = server(vec![sse(json!({"content":"靠岸。"}))]).await;
    profile(&f, &url, "chat").await;
    let preview =
        json!({"type":"preview_director","sessionId":sid,"content":"渡河","guidance":" 逆流 "});
    let send = |p: &Value, guidance: &str| {
        json!({"type":"send_message","sessionId":sid,
        "content":"渡河","outcomeBrief":guidance,"directorPreviewId":p["previewId"]})
    };
    let first = f.cmd(preview.clone()).await;
    assert_eq!(
        f.request("command", send(&first, "顺流")).await["error"]["code"],
        "director.preview_stale"
    );
    let second = f.cmd(preview.clone()).await;
    f.cmd(json!({"type":"update_session","sessionId":sid,"directorMode":"stagehand"}))
        .await;
    assert_eq!(
        f.request("command", send(&second, "逆流")).await["error"]["code"],
        "director.preview_stale"
    );
    let third = f.cmd(preview).await;
    f.cmd(json!({"type":"update_session","sessionId":sid,"title":"新标题","autoIllustrate":true,"directorPreview":false})).await;
    let g = f.cmd(send(&third, "逆流")).await;
    wait(&f, &g, "finished").await;
    assert!(log.await.unwrap()[0].contains("幕后导向：逆流"));
    let p = f.cmd(json!({"type":"preview_director","sessionId":sid,"regenerate":true,"guidance":"风平浪静"})).await;
    let regen = json!({"type":"regenerate_last","sessionId":sid,"guidance":"狂风暴雨","directorPreviewId":p["previewId"]});
    assert_eq!(
        f.request("command", regen).await["error"]["code"],
        "director.preview_stale"
    );
}

#[tokio::test]
async fn historian_invalidates_preview_only_for_persisted_world_changes() {
    for (patch, changed) in [
        (json!({}), false),
        (json!({"entities":[{"name":"小岚"}]}), false),
        (json!({"entities":[{"name":"船夫"}]}), true),
        (json!({"advanceMinutes":5}), true),
        (
            json!({"claims":[{"subjectEntityId":"我","predicate":"location","value":"码头","quote":"码头"}]}),
            true,
        ),
    ] {
        let f = Fixture::new().await;
        let s = setup(&f, true).await;
        let sid = &s["id"];
        let historian = http::Http::new().await;
        let (url, log) = server(vec![sse(json!({"content":"我走到码头。"}))]).await;
        profile(&f, &url, "chat").await;
        profile(&f, &historian.url, "historian").await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
        let request = timeout(Duration::from_secs(5), historian.read())
            .await
            .unwrap();
        let p = f
            .cmd(json!({"type":"preview_director","sessionId":sid}))
            .await;
        request
            .reply("text/event-stream", extraction(patch).as_bytes())
            .await;
        wait(&f, &g, "node_evolved").await;
        assert_eq!(f.cmd(json!({"type":"discard_director_preview","sessionId":sid,"previewId":p["previewId"]})).await, !changed);
        log.await.unwrap();
    }
}

#[tokio::test]
async fn branch_changes_and_strict_downgrade_clear_anchors_previews_and_recent_deletes() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let bookmark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"初始","note":""}))
        .await;
    f.cmd(json!({"type":"update_session","sessionId":sid,"epistemicMode":"omniscient"}))
        .await;
    let rewrite = json!({"type":"send_message","sessionId":sid,"content":"我们沿着河岸另找一条上山的小路","skipReply":true});
    let get = json!({"type":"get_session","sessionId":sid});
    for change in [
        json!({"type":"update_session","sessionId":sid,"epistemicMode":"strict"}),
        json!({"type":"restore_bookmark","refId":bookmark["id"]}),
        json!({"type":"switch_branch","sessionId":sid,"refId":s["activeBranchRefId"]}),
    ] {
        for i in 0..2 {
            let n = f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"旧分支秘密"})).await;
            f.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":n["id"]}))
                .await;
            if i == 0 {
                f.cmd(rewrite.clone()).await;
            }
        }
        assert_eq!(
            f.q(get.clone()).await["avoidanceAnchors"][0]["summary"],
            "旧分支秘密"
        );
        let p = f
            .cmd(json!({"type":"preview_director","sessionId":sid}))
            .await;
        assert_eq!(f.cmd(change).await["avoidanceAnchors"], json!([]));
        assert_eq!(f.cmd(json!({"type":"discard_director_preview","sessionId":sid,"previewId":p["previewId"]})).await,false);
        f.cmd(rewrite.clone()).await;
        assert_eq!(f.q(get.clone()).await["avoidanceAnchors"], json!([]));
    }
}

#[tokio::test]
async fn preview_skips_mcp_discovery_and_rejects_unsolicited_calls_but_live_director_can_call() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let (mcp, rpc) = server(vec![
        json!({"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}}}}).to_string(),
        String::new(),
        json!({"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"tides","description":"潮水","inputSchema":{"type":"object"}}]}}).to_string(),
        json!({"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"明日涨潮"}]}}).to_string(),
    ]).await;
    f.cmd(json!({"type":"put_mcp_server","value":{"name":"海洋","url":mcp,"enabled":true,"transport":"streamable_http"}})).await;
    let (url, log) = server(vec![
        call("mcp_0_0", json!({})),
        script("试戏"),
        call("mcp_0_0", json!({})),
        script("开拍"),
        sse(json!({"content":"靠岸。"})),
    ])
    .await;
    for role in ["chat", "director"] {
        profile(&f, &url, role).await;
    }
    f.cmd(json!({"type":"preview_director","sessionId":s["id"]}))
        .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    assert!(!requests[0].contains("mcp_") && requests[0].contains("roll_dice"));
    assert!(requests[1].contains("未授权的导演工具"));
    assert!(requests[2].contains("mcp_0_0"));
    assert!(requests[3].contains("明日涨潮"));
    assert!(rpc.await.unwrap()[3].contains("tools/call"));
}

#[tokio::test]
async fn budget_pruning_records_only_skills_sent_to_the_actor() {
    for drop_brief in [false, true] {
        let f = Fixture::new().await;
        let s = setup(&f, false).await;
        let sid = &s["id"];
        f.cmd(json!({"type":"update_session","sessionId":sid,"styleOverride":{"instructions":"简洁叙事。"}})).await;
        f.cmd(json!({"type":"put_skill","value":{"id":"sail","name":"扬帆","instructions":"调整帆索".repeat(950),"enabled":true}})).await;
        if drop_brief {
            let notes = (0..8)
                .map(|i| json!({"text":format!("{i}{}", "雨".repeat(199)), "enabled":true}))
                .collect::<Vec<_>>();
            f.cmd(json!({"type":"update_session","sessionId":sid,"directorNotes":notes}))
                .await;
        }
        let (url, log) = server(vec![sse(json!({"content":"出发。"}))]).await;
        f.cmd(json!({"type":"put_llm_profile","value":{"name":"演员","model":"test","baseUrl":url,"contextWindow":1800,"maxOutputTokens":300}})).await;
        let preview = f
            .cmd(json!({"type":"preview_director","sessionId":sid,"content":"扬帆"}))
            .await;
        assert_eq!(preview["matchedSkills"], json!(["扬帆"]));
        let g = f.cmd(json!({"type":"send_message","sessionId":sid,"content":"扬帆","directorPreviewId":preview["previewId"]})).await;
        wait(&f, &g, "finished").await;
        let req = &log.await.unwrap()[0];
        assert!(!req.contains("调整帆索"));
        assert_eq!(req.contains("<director_brief"), !drop_brief);
        assert_eq!(
            f.story(&s).await[2]["meta"]["director"]["preloadedSkills"],
            json!([])
        );
    }
}

#[path = "backstage.rs"]
mod backstage;

#[tokio::test]
async fn director_hooks_project_the_scene_and_settle_selected_temporary_cue_once_across_retry() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    f.cmd(json!({"type":"update_session","sessionId":sid,"directorMode":"gentle"}))
        .await;
    f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"桥就在前面。柜底藏有密银。",
        "prePatch":{"claims":[{"subjectEntityId":"我","predicate":"secret","value":"密银","spanIds":["u2"]}]}})).await;
    wave8_hook(&f, "before", "before_director", r#"(e,a)=>{
        if(e.isPreview!==false || e.mode!=='gentle' || e.epistemicMode!=='strict' ||
           e.input!=='渡河' || !e.world.trackers.length || !e.backstage.cueBox ||
           !Array.isArray(e.world.evidence) || 'memoryCandidates' in e.world ||
           !e.matchedSkills.includes('游泳') || !e.directorNotes.includes('保留细节') ||
           /密银|柜底/.test(JSON.stringify(e))) return {};
        a.kv.set('count',(a.kv.get('count')||0)+1);
        a.commitKv.set('start',1);
        return {hookState:'before',extraRules:['顺着水声。不要透露暗号。','密银','次要','三','超额'],
          extraNotes:['远景','远景','密银'],preloadSkillIds:['map','海图','渡河','missing'],
          extraCues:[{id:'danger',title:'洪水',isCrisis:true,opening:'警铃',core:'躲避'},
            {id:'tea',title:'茶摊',opening:'茶香。密银。',core:'水边闲谈。不要透露秘密。',estimatedTurns:3,premiseHash:'omniscient:fake'},
            {id:'unused',title:'长椅',opening:'坐下',core:'休息'}]};
    }"#).await;
    wave8_hook(&f, "after", "after_director", r#"(e,a)=>{
        if(e.hookState!=='before'||e.selectedCueId!=='tea'||e.brief.beat!=='turn'||
           !e.matchedSkills.includes('海图')||a.commitKv.get('start')!==1) return {};
        a.commitKv.set('end',2);
        return {hookState:'after',briefPatch:{dramaticFocus:'茶盏。密银。',riskGuards:['不要透露秘密。','慢斟']},
            appendNotes:['细听','密银'],cards:[{id:'cup',pluginId:'fake',title:' 茶 ',body:' 茶水 ',badge:'热'}]};
    }"#).await;
    wave8_hook(
        &f,
        "prompt",
        "before_prompt_assemble",
        r#"e=>({
        hookState:e.hookState==='after' || e.hookState==='retry' ? 'prompt':'bad'
    })"#,
    )
    .await;
    wave8_hook(
        &f,
        "request",
        "before_llm_request",
        "e=>({hookState:e.hookState==='prompt'?'request':'bad'})",
    )
    .await;
    wave8_hook(
        &f,
        "reply",
        "after_llm_reply",
        r#"(e,a)=>{
        if(e.hookState!=='request' || a.commitKv.get('end')!==2) return {content:'断链'};
        if(!e.attempt){a.commitKv.set('discard',true);return {retry:true,hookState:'retry'};}
        return {content:e.content+'已核对'};
    }"#,
    )
    .await;
    let script = json!({"beat":"turn","sceneAnchor":"码头","dramaticFocus":"闲聊","adjudication":"","riskGuards":[],"selectedCueId":"tea"});
    let (url, log) = server(vec![
        sse(json!({"content":script.to_string()})),
        sse(json!({"content":"初稿"})),
        sse(json!({"content":"二稿"})),
    ])
    .await;
    for role in ["chat", "director"] {
        profile(&f, &url, role).await;
    }
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"渡河"}))
        .await;
    wait(&f, &g, "finished").await;
    let reqs = log.await.unwrap();
    let data: Value =
        serde_json::from_str(body(&reqs[0])["messages"][1]["content"].as_str().unwrap()).unwrap();
    assert_eq!(data["pluginRules"], json!(["顺着水声。", "次要", "三"]));
    assert_eq!(data["directorNotes"].to_string().matches("远景").count(), 1);
    let cues = &data["schedule"]["cueBox"];
    assert_eq!(cues.as_array().unwrap().len(), 2);
    assert_eq!(
        cues[0]["premiseHash"],
        data["schedule"]["currentPremiseHash"]
    );
    assert!(
        cues[0]["premiseHash"]
            .as_str()
            .unwrap()
            .starts_with("strict:")
    );
    for req in &reqs {
        for hidden in ["密银", "柜底", "暗号", "洪水", "禁止装入", "超额"] {
            assert!(!req.contains(hidden), "{hidden}");
        }
    }
    for req in &reqs[1..] {
        for text in ["茶香", "茶盏", "慢斟", "细听", "以北斗为准", "远景"] {
            assert!(req.contains(text), "{text}");
        }
        assert!(!req.contains("顺着水声"));
    }
    let history = f.story(&s).await;
    let node = &history[3];
    assert_eq!(node["content"], "二稿已核对");
    assert_eq!(
        node["meta"]["director"]["preloadedSkills"],
        json!(["游泳", "海图"])
    );
    assert_eq!(
        node["meta"]["cards"],
        json!([{"id":"cup","title":"茶","body":"茶水","badge":"热","collapsed":false,"pluginId":"notes"}])
    );
    let state = f.q(json!({"type":"director_state","sessionId":sid})).await;
    assert_eq!(state["backstage"]["cueBox"], json!([]));
    assert_eq!(state["backstage"]["activeArc"]["cue"]["id"], "tea");
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"notes","sessionId":sid}))
            .await,
        json!({"start":1,"end":2})
    );
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"notes"}))
            .await,
        json!({"count":1})
    );
}

#[tokio::test]
async fn preview_hooks_are_read_only_and_only_the_plan_crosses_into_the_send() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (url, log) = server(vec![sse(json!({"content":"正文"}))]).await;
    profile(&f, &url, "chat").await;
    wave8_hook(
        &f,
        "before",
        "before_director",
        r#"(e,a)=>{
        if(!e.isPreview) {a.kv.set('unexpected',true);return {};}
        let denied=0;
        for (const store of [a.kv,a.commitKv]) {
            try {store.set('bad',1)} catch (_) {denied++}
            try {store.delete('bad')} catch (_) {denied++}
        }
        return {hookState:denied,extraRules:['细雨','微风','烈日']};
    }"#,
    )
    .await;
    wave8_hook(&f,"after","after_director",r#"(e,a)=>{
        if(!e.isPreview) {a.kv.set('unexpected',true);return {};}
        if(e.hookState!==4 || e.selectedCueId!==null) return {};
        return {hookState:'preview',briefPatch:{dramaticFocus:'预审台本'},cards:[{title:'试戏',body:'演员'}]};
    }"#).await;
    wave8_hook(
        &f,
        "reply",
        "after_llm_reply",
        r#"e=>({
        content:e.hookState===null?'独立正文':'串线',
        cards:Array.from({length:7},(_,i)=>({title:'正文',body:String(i)}))
    })"#,
    )
    .await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let version = || {
        db.query_row("PRAGMA data_version", [], |r| r.get::<_, i64>(0))
            .unwrap()
    };
    let before = version();
    let preview = f
        .cmd(json!({"type":"preview_director","sessionId":sid,"content":"走吧"}))
        .await;
    assert_eq!(version(), before);
    assert_eq!(preview["brief"]["dramaticFocus"], "预审台本");
    let g=f.cmd(json!({"type":"send_message","sessionId":sid,"content":"走吧","directorPreviewId":preview["previewId"]})).await;
    wait(&f, &g, "finished").await;
    let req = &log.await.unwrap()[0];
    assert!(
        req.contains("细雨")
            && req.contains("微风")
            && !req.contains("烈日")
            && req.contains("预审台本")
    );
    let history = f.story(&s).await;
    let node = &history[2];
    assert_eq!(node["content"], "独立正文");
    assert_eq!(node["meta"]["cards"].as_array().unwrap().len(), 8);
    assert_eq!(node["meta"]["cards"][0]["title"], "试戏");
    assert_eq!(node["meta"]["cards"][7]["title"], "正文");
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"notes"}))
            .await,
        json!({})
    );
}

#[tokio::test]
async fn director_preview_tracks_enabled_hooks_revisions_and_safe_mode() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (url, log) = server(vec![sse(json!({"content":"正文"}))]).await;
    profile(&f, &url, "chat").await;
    let preview = json!({"type":"preview_director","sessionId":sid,"content":"走吧"});
    let send = |id: &Value| json!({"type":"send_message","sessionId":sid,"content":"走吧","directorPreviewId":id});
    let mut hook = json!({"id":"before","name":"before","event":"before_director","enabled":true,"transport":"script","script":"e=>({extraNotes:['前置']})"});
    for change in [
        "safe", "unsafe", "add", "edit", "disable", "enable", "after", "safe",
    ] {
        let p = f.cmd(preview.clone()).await;
        match change {
            "safe" | "unsafe" => {
                let mut app = f.q(json!({"type":"app_settings"})).await;
                app["safeMode"] = json!(change == "safe");
                f.cmd(json!({"type":"put_app_settings","value":app})).await;
            }
            "after" => {
                wave8_hook(
                    &f,
                    "after",
                    "after_director",
                    "e=>({briefPatch:{dramaticFocus:'后置'}})",
                )
                .await
            }
            _ => {
                hook["enabled"] = json!(change != "disable");
                if change == "edit" {
                    hook["script"] = json!("e=>({extraNotes:['前置修改']})");
                }
                f.cmd(json!({"type":"put_lifecycle_hook","value":hook}))
                    .await;
            }
        }
        assert_eq!(
            f.request("command", send(&p["previewId"])).await["error"]["code"],
            "director.preview_stale",
            "{change}"
        );
    }
    let p = f.cmd(preview).await;
    assert_eq!(p["brief"]["dramaticFocus"], "");
    let g = f.cmd(send(&Value::Null)).await;
    wait(&f, &g, "finished").await;
    let req = &log.await.unwrap()[0];
    assert!(!req.contains("前置修改") && !req.contains("后置"));
}

#[cfg(all(unix, not(target_os = "android")))]
#[tokio::test]
async fn imported_director_hooks_share_state_across_transports_and_run_once_on_continuation() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let (url, log) = server(vec![
        sse(json!({"content":"上半"})),
        sse(json!({"content":"下半"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    let (endpoint, calls) = server(vec![
        json!({"briefPatch":{"dramaticFocus":"接续现场"},"hookState":"done"}).to_string(),
    ])
    .await;
    let pack = json!({"format":"velaria-plugin-v2","pluginId":"mixed","name":"接戏","version":"1",
    "hooks":[
        {"id":"a","event":"before_director","transport":"script","order":2,
         "script":"(e,a)=>{a.kv.set('calls',(a.kv.get('calls')||0)+1);return {hookState:e.hookState+'-script'}}"},
        {"id":"z","event":"before_director","transport":"command","order":1,"command":"sh",
         "args":["-c",r#"cat >/dev/null && printf '%s' '{"hookState":"command","extraNotes":["顺叙"]}'"#]},
        {"id":"post","event":"after_director","transport":"http","url":endpoint},
        {"id":"reply","event":"after_llm_reply","transport":"script",
         "script":"e=>({continueTurn:e.hookState==='done'&&e.attempt===0})"}
    ]});
    let imported = f.cmd(f.plugin_import(&pack)).await;
    assert_eq!(imported["enabled"], false);
    f.cmd(json!({"type":"toggle_plugin","pluginId":"mixed","enabled":true}))
        .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    wait(&f, &g, "finished").await;
    let event = body(&calls.await.unwrap()[0]);
    assert_eq!(event["hookState"], "command-script");
    assert_eq!(event["event"], "after_director");
    for request in log.await.unwrap() {
        assert!(request.contains("接续现场") && request.contains("顺叙"));
    }
    assert_eq!(f.story(&s).await[1]["content"], "上半下半");
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"mixed"}))
            .await,
        json!({"calls":1})
    );
}

#[tokio::test]
async fn preview_tracks_style_overrides_and_renders_the_current_length() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let mut style = s["scenarioSnapshot"]["style"].clone();
    let cases = [
        ("adaptive", "让现场事务与时间真实前移"),
        ("concise", "利落收束单拍"),
        ("medium", "按本轮字数充分展开人物交锋"),
        ("detailed", "按本轮字数纵深展开互动交锋"),
    ];
    let (url, log) = server(vec![sse(json!({"content":"船到了。"})); cases.len()]).await;
    profile(&f, &url, "chat").await;
    let preview = json!({"type":"preview_director","sessionId":sid});
    let send =
        |p: &Value| json!({"type":"next_turn","sessionId":sid,"directorPreviewId":p["previewId"]});
    style["axes"][1]["selected"] = json!("slow");
    style["axes"][2]["selected"] = json!("adaptive");
    f.cmd(json!({"type":"update_session","sessionId":sid,"styleOverride":style}))
        .await;
    for (length, _) in cases {
        let old = f.cmd(preview.clone()).await;
        // First change only pace, then only length, keeping the same style ID.
        style["axes"][1]["selected"] = json!("fast");
        style["axes"][2]["selected"] = json!(length);
        f.cmd(json!({"type":"update_session","sessionId":sid,"styleOverride":style}))
            .await;
        assert_eq!(
            f.request("command", send(&old)).await["error"]["code"],
            "director.preview_stale"
        );
        let current = f.cmd(preview.clone()).await;
        let g = f.cmd(send(&current)).await;
        wait(&f, &g, "finished").await;
    }
    for (request, (_, clause)) in log.await.unwrap().iter().zip(cases) {
        assert!(request.contains("[演绎契约]") && request.contains(clause));
    }
}

#[tokio::test]
async fn loose_skill_matches_only_use_the_current_player_input() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    f.cmd(json!({"type":"put_skill","value":{"id":"combat","name":"战斗","triggerHint":"冷兵器交锋、秘术对抗","instructions":"战斗判定","enabled":true}})).await;
    f.cmd(
        json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"星律秘术师"}),
    )
    .await;
    let (url, log) = server(vec![script("拆信"), script("渡河")]).await;
    profile(&f, &url, "director").await;
    let preview = |text: &str| json!({"type":"preview_director","sessionId":sid,"content":text});
    assert_eq!(f.cmd(preview("查看信封")).await["matchedSkills"], json!([]));
    assert_eq!(
        f.cmd(preview("渡河")).await["matchedSkills"],
        json!(["游泳"])
    );
    let requests = log.await.unwrap();
    let input = director_input(&requests[0]);
    assert!(input["recent"].to_string().contains("星律秘术师"));
    assert!(input["skills"].to_string().contains("冷兵器交锋、秘术对抗"));
}

#[tokio::test]
async fn recall_excludes_director_wait_and_truncated_auxiliary_usage_is_logged() {
    let f = Fixture::new().await;
    let s = setup(&f, true).await;
    let sid = &s["id"];
    f.cmd(json!({"type":"update_session","sessionId":sid,"directorMode":"stagehand","autoExtractMemory":true})).await;
    let http = http::Http::new().await;
    for role in ["director", "chat", "historian"] {
        profile(&f, &http.url, role).await;
    }
    let truncated = format!(
        "data: {}\n\ndata: {}\n\ndata: [DONE]\n\n",
        json!({"choices":[{"delta":{"reasoning_content":"思考中"},"finish_reason":"length"}]}),
        json!({"choices":[],"usage":{"prompt_tokens":80,"prompt_tokens_details":{"cached_tokens":20},
            "cache_creation_input_tokens":5,"completion_tokens":100,"completion_tokens_details":{"reasoning_tokens":100}}})
    );
    let start = std::time::Instant::now();
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    let director = timeout(Duration::from_secs(5), http.read()).await.unwrap();
    // Ensure the director wait exceeds all preceding work, even on a busy runner.
    tokio::time::sleep(start.elapsed() + Duration::from_millis(30)).await;
    director
        .reply("text/event-stream", truncated.as_bytes())
        .await;
    let replies = http.serve(vec![
        (
            "text/event-stream",
            sse(json!({"content":"船到了。"})).into_bytes(),
        ),
        ("text/event-stream", truncated.into_bytes()),
    ]);
    let events = wait(&f, &g, "evolution_failed").await;
    assert_eq!(
        events.last().unwrap()["error"]["code"],
        "generation.incomplete"
    );
    replies.await.unwrap();
    let logs = f
        .q(json!({"type":"list_dev_logs","traceId":g["generationId"],"category":"cognition"}))
        .await;
    let row = |prefix: &str| {
        logs.as_array()
            .unwrap()
            .iter()
            .find(|r| r["summary"].as_str().unwrap().starts_with(prefix))
            .unwrap()
    };
    for role in ["导演", "史官"] {
        let entry = row(&format!("{role} TokenUsage"));
        assert_eq!(
            entry["summary"],
            format!(
                "{role} TokenUsage model=test input=80 cached=20 cache_write=5 output=100 thinking=100 命中率=25.0% finish=length"
            )
        );
        assert!(entry["details"].is_null());
    }
    assert!(
        row("召回候选")["durationMs"].as_u64().unwrap()
            < row("导演 TokenUsage")["durationMs"].as_u64().unwrap(),
        "{logs}"
    );
}

#[tokio::test]
async fn session_pace_and_length_reach_director_writer_and_instant_cue() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let mut style = s["scenarioSnapshot"]["style"].clone();
    style["axes"][1]["selected"] = json!("fast");
    style["axes"][2]["selected"] = json!("detailed");
    f.cmd(json!({"type":"update_session","sessionId":sid,"styleOverride":style,"directorMode":"director"})).await;
    let cue = json!({"title":"渡船","opening":"船靠岸了。","core":"船夫招手。","estimatedTurns":1});
    let (url, log) = server(vec![
        sse(json!({"content":cue.to_string()})),
        script("上船"),
        sse(json!({"content":"船离岸了。"})),
        sse(json!({"content":json!({"cues":[cue]}).to_string()})),
    ])
    .await;
    for slot in ["director", "chat"] {
        profile(&f, &url, slot).await;
    }
    f.cmd(json!({"type":"roll_instant_cue","sessionId":sid}))
        .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait_writer_finished(&f, &g).await;
    let requests = log.await.unwrap();
    for i in [0, 1, 3] {
        let input = director_input(&requests[i]);
        assert_eq!(input["pace"], "fast");
        assert_eq!(input["length"], "detailed");
    }
    assert!(requests[2].contains("按本轮字数纵深展开互动交锋"));
    let logs = f
        .q(json!({"type":"list_dev_logs","category":"cognition","search":"TokenUsage"}))
        .await;
    let logs = logs.as_array().unwrap();
    assert_eq!(logs.len(), 3);
    for (row, role) in logs.iter().zip(["编剧", "导演", "编剧"]) {
        assert!(
            row["summary"]
                .as_str()
                .unwrap()
                .starts_with(&format!("{role} TokenUsage model=test "))
        );
        assert!(row["summary"].as_str().unwrap().ends_with("finish=stop"));
    }
    assert_eq!(logs[0]["traceId"], g["generationId"]);
    assert_eq!(logs[1]["traceId"], g["generationId"]);
    assert!(
        director_input(&requests[1])["schedule"]["policy"]
            .as_str()
            .unwrap()
            .contains("变奏：顺势推演一拍")
    );
}

#[tokio::test]
async fn strict_candidates_reserve_visible_thread_evidence_beyond_cutoff() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "claims":[
            {"id":"proof","kind":"event","subjectEntityId":"我","value":"曾经许诺归还铜铃"},
            {"id":"hidden","subjectEntityId":"小岚","predicate":"secret","value":"柜底密银"}
        ],
        "threads":[
            {"title":"等候摆渡","evidenceClaimIds":["proof"]},
            {"title":"等候摆渡暗线","evidenceClaimIds":["hidden"]}
        ]
    }}))
    .await;
    let claims: Vec<_> = (0..32)
        .map(|i| json!({"kind":"event","subjectEntityId":"小岚","value":format!("岸上见闻{i:02}")}))
        .collect();
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"claims":claims}}))
        .await;
    let (url, log) = server(vec![curated_script(json!([])); 2]).await;
    profile(&f, &url, "director").await;
    for content in ["小岚", "小岚等候摆渡"] {
        f.cmd(json!({"type":"preview_director","sessionId":sid,"content":content}))
            .await;
    }
    let requests = log.await.unwrap();
    let baseline = director_input(&requests[0]);
    assert!(
        !baseline["memoryCandidates"]
            .to_string()
            .contains("归还铜铃")
    );
    let input = director_input(&requests[1]);
    let candidates = input["memoryCandidates"].as_array().unwrap();
    assert_eq!(candidates.len(), 28);
    assert_eq!(
        candidates
            .iter()
            .filter(|v| v["text"].as_str().unwrap().contains("归还铜铃"))
            .count(),
        1
    );
    assert!(!input.to_string().contains("柜底密银"));
}
