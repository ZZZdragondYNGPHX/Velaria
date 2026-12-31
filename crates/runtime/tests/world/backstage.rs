use super::*;

async fn view(f: &Fixture, sid: &Value) -> Value {
    f.q(json!({"type":"director_state","sessionId":sid})).await
}

fn refresh(sid: &Value) -> Value {
    json!({"type":"refresh_director_cues","sessionId":sid})
}

fn cue(title: &str, turns: u8) -> Value {
    json!({"title":title,"opening":"旧账单露出一角。","core":"两人都说自己欠钱。","development":"各自拿出收据。","closing":"双方对账。","estimatedTurns":turns})
}

fn model(value: Value) -> String {
    sse(json!({"content":value.to_string()}))
}

fn scripted(selected: &Value, advance: &str) -> String {
    model(
        json!({"beat":"turn","sceneAnchor":"码头","dramaticFocus":"","adjudication":"","riskGuards":[],"selectedCueId":selected,"directedAdvance":advance}),
    )
}

async fn play(f: &Fixture, sid: &Value) -> Value {
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(f, &g, "finished").await;
    g
}

async fn director_request(server: &http::Http) -> http::Request {
    timeout(Duration::from_secs(5), server.read())
        .await
        .unwrap()
}

async fn idle(f: &Fixture, sid: &Value) {
    timeout(Duration::from_secs(5), async {
        while view(f, sid).await["backstageRunning"] == true {
            tokio::task::yield_now().await;
        }
    })
    .await
    .unwrap()
}

#[tokio::test]
async fn clocks_follow_elapsed_time_or_one_pressure_tick_per_report() {
    let f = Fixture::new().await;
    let s = setup(&f, true).await;
    let sid = &s["id"];
    f.cmd(
        json!({"type":"commit_cognition","sessionId":sid,"patch":{"threads":[
            {"title":"末班船","dueWorldTime":180,"pressureDelta":20},
            {"title":"账单","clockKind":"event_pressure","pressureMax":1,"dueWorldTime":1},
            {"title":"远行","clockKind":"event_pressure","pressureMax":200}
        ]}}),
    )
    .await;
    let clocks = view(&f, sid).await["clockThreads"].clone();
    let find = |all: &Value, title: &str| {
        all.as_array()
            .unwrap()
            .iter()
            .find(|v| v["title"] == title)
            .unwrap()
            .clone()
    };
    let bill = find(&clocks, "账单");
    let boat = find(&clocks, "末班船");
    assert_eq!(boat["clockKind"], "objective_deadline");
    assert_eq!(boat["pressureMax"], 4);
    assert_eq!(boat["pressure"], 0);
    assert_eq!(bill["pressureMax"], 2);
    assert!(bill["dueWorldTime"].is_null());
    assert_eq!(find(&clocks, "远行")["pressureMax"], 8);
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"advanceMinutes":180}}))
        .await;
    let clocks = view(&f, sid).await["clockThreads"].clone();
    assert_eq!(find(&clocks, "末班船")["deadline"], "现在到期");
    assert_eq!(find(&clocks, "账单")["pressure"], 0);
    let report = extraction(
        json!({"threads":[{"id":bill["id"],"pressureDelta":42},{"id":boat["id"],"pressureDelta":1}]}),
    );
    let (url, log) = server(
        (0..3)
            .flat_map(|_| [sse(json!({"content":"小岚去问了账单。"})), report.clone()])
            .collect(),
    )
    .await;
    for slot in ["chat", "historian"] {
        profile(&f, &url, slot).await;
    }
    for expected in [1, 2, 2] {
        let g = play(&f, sid).await;
        wait(&f, &g, "node_evolved").await;
        let clocks = view(&f, sid).await["clockThreads"].clone();
        let pressure = find(&clocks, "账单");
        assert_eq!(pressure["pressure"], expected);
        assert_eq!(
            serde_json::from_value::<api::Thread>(pressure)
                .unwrap()
                .ready(180),
            expected == 2
        );
        assert_eq!(find(&clocks, "末班船")["pressure"], 0);
    }
    let requests = log.await.unwrap();
    assert!(requests[1].contains("pressureDelta"));
    assert_eq!(director_input(&requests[1])["世界累计分钟"], 180);
}

#[tokio::test]
async fn token_split_across_deltas_closes_early_and_rewinds_with_the_branch() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let activated = f
        .cmd(json!({"type":"update_director_arc","sessionId":sid,"customCue":cue("旧账",4)}))
        .await;
    let arc = &activated["backstage"]["activeArc"];
    let token = arc["closeToken"].as_str().unwrap();
    assert_eq!(token.chars().count(), 10);
    let chunks = format!("{token}收据上的字迹。{token}※");
    let mut stream = chunks
        .chars()
        .map(|c| format!("data: {}\n\n", json!({"choices":[{"delta":{"content":c}}]})))
        .collect::<String>();
    stream.push_str("data: [DONE]\n\n");
    let (url, log) = server(vec![stream]).await;
    profile(&f, &url, "chat").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    let events = wait(&f, &g, "finished").await;
    let visible = events
        .iter()
        .filter(|v| v["type"] == "delta")
        .map(|v| v["text"].as_str().unwrap())
        .collect::<String>();
    assert_eq!(visible, "收据上的字迹。※");
    let story = f.story(&s).await;
    assert_eq!(story[1]["content"], visible);
    let request = &log.await.unwrap()[0];
    assert!(
        request.contains(token) && request.contains("旧账单露出") && !request.contains("各自拿出")
    );
    let closed = view(&f, sid).await;
    assert_eq!(closed["backstage"]["recentArcTitles"], json!(["旧账"]));
    assert!(closed["backstage"]["activeArc"].is_null());
    f.cmd(json!({"type":"fork_branch","sessionId":sid,"nodeId":story[0]["id"],"name":"原账"}))
        .await;
    assert_eq!(view(&f, sid).await["backstage"]["activeArc"], *arc);
    f.cmd(json!({"type":"update_director_arc","sessionId":sid,"abandonActiveArc":true}))
        .await;
    f.cmd(json!({"type":"switch_branch","sessionId":sid,"refId":s["activeBranchRefId"]}))
        .await;
    assert_eq!(view(&f, sid).await, closed);
    f.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":story[1]["id"]}))
        .await;
    assert_eq!(view(&f, sid).await["backstage"]["activeArc"], *arc);
}

#[tokio::test]
async fn arc_slices_progress_and_regeneration_counts_the_replacement_once() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (url, log) = server(
        (0..5)
            .map(|i| sse(json!({"content":format!("第{i}句")})))
            .collect(),
    )
    .await;
    profile(&f, &url, "chat").await;
    f.cmd(json!({"type":"update_director_arc","sessionId":sid,"customCue":cue("账单",4)}))
        .await;
    for (index, stage) in ["opening", "core", "development", "closing"]
        .iter()
        .enumerate()
    {
        let snapshot = view(&f, sid).await;
        assert_eq!(snapshot["backstage"]["activeArc"]["stage"], *stage);
        assert_eq!(snapshot["backstage"]["activeArc"]["turnsElapsed"], index);
        play(&f, sid).await;
        if index == 0 {
            let g = f
                .cmd(json!({"type":"regenerate_last","sessionId":sid}))
                .await;
            wait(&f, &g, "finished").await;
        }
    }
    let done = view(&f, sid).await;
    assert!(done["backstage"]["activeArc"].is_null());
    assert_eq!(done["backstage"]["recentArcTitles"], json!(["账单"]));
    let req = log.await.unwrap();
    assert!(req[1].contains("旧账单露出"));
    assert!(
        req[2].contains("不重复开端")
            && req[2].contains("各自拿出")
            && !req[2].contains("双方对账")
    );
    assert!(req[4].contains("双方对账") && !req[4].contains("各自拿出"));
}

#[tokio::test]
async fn instant_and_confer_are_read_only_and_project_strict_material() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let roll = json!({"type":"roll_instant_cue","sessionId":sid,"focusHint":"紧贴桥边"});
    assert_eq!(
        f.request("command", roll.clone()).await["error"]["code"],
        "model.missing"
    );
    f.cmd(json!({"type":"update_session","sessionId":sid,"directorMode":"gentle"}))
        .await;
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":"桥就在前面。柜底藏有密银。","skipReply":true,
        "prePatch":{"claims":[{"subjectEntityId":"我","predicate":"secret","value":"密银","spanIds":["u2"]}]}})).await;
    let mut instant = cue("贴脸", 5);
    instant["isCrisis"] = json!(true);
    let (url,log)=server(vec![model(instant),model(cue("贴脸", 5)),model(json!({"reply":"好。密银。","proposal":{"title":"私谈","steps":["看向桥边。不要透露船票秘密。","密银"]}}))]).await;
    profile(&f, &url, "director").await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let version = || {
        db.query_row("PRAGMA data_version", [], |r| r.get::<_, i64>(0))
            .unwrap()
    };
    let before = version();
    let rejected = f.request("command", roll.clone()).await;
    assert_eq!(rejected["error"]["code"], "input.invalid");
    assert!(
        rejected["error"]["message"]
            .as_str()
            .unwrap()
            .contains("微澜")
    );
    let instant = f.cmd(roll).await;
    let confer=f.cmd(json!({"type":"confer_director","sessionId":sid,"message":"让他抬头","history":[{"role":"assistant","content":"密银"}]})).await;
    assert_eq!(before, version());
    assert_eq!(instant["estimatedTurns"], 1);
    assert_eq!(instant["isCrisis"], false);
    assert_eq!(confer["reply"], "好。");
    assert_eq!(confer["proposal"]["steps"], json!(["看向桥边。"]));
    for req in log.await.unwrap() {
        assert!(req.contains("桥就在前面") && !req.contains("柜底") && !req.contains("密银"));
    }
    let active = f
        .cmd(json!({"type":"update_director_arc","sessionId":sid,"customCue":instant}))
        .await;
    assert_eq!(active["backstage"]["activeArc"]["maxTurns"], 1);
    assert_eq!(active["backstage"]["cueBox"], json!([]));
    let abandoned = f
        .cmd(json!({"type":"update_director_arc","sessionId":sid,"abandonActiveArc":true}))
        .await;
    assert!(abandoned["backstage"]["activeArc"].is_null());
    let applied = f
        .cmd(json!({"type":"apply_directed_track","sessionId":sid,"track":confer["proposal"]}))
        .await;
    assert_eq!(applied["backstage"]["directed"]["currentStep"], 0);
    let (url, log) = server(vec![sse(json!({"content":"小岚抬头。"}))]).await;
    profile(&f, &url, "chat").await;
    play(&f, sid).await;
    assert!(view(&f, sid).await["backstage"]["directed"].is_null());
    assert!(log.await.unwrap()[0].contains("看向桥边"));
}

fn box_reply() -> String {
    let mut crisis = cue("拦路", 8);
    crisis["isCrisis"] = json!(true);
    model(json!({"cues":[crisis,crisis,cue("对账",3),cue("错字",1),cue("不要透露秘密",2)]}))
}

async fn start_writer(f: &Fixture, sid: &Value) -> (http::Request, Value) {
    let writer = http::Http::new().await;
    let (actor, log) = server(vec![sse(json!({"content":"亮出收据。"}))]).await;
    profile(f, &actor, "chat").await;
    profile(f, &writer.url, "director").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    director_request(&writer)
        .await
        .reply("text/event-stream", script("核对物证").as_bytes())
        .await;
    wait(f, &g, "finished").await;
    log.await.unwrap();
    let req = director_request(&writer).await;
    assert!(String::from_utf8_lossy(&req.body).contains("你是幕后编剧"));
    let events = wait(f, &g, "director_backstage_updated").await;
    assert_eq!(events.last().unwrap()["sessionId"], *sid);
    assert_eq!(view(f, sid).await["backstageRunning"], true);
    (req, g)
}

#[tokio::test]
async fn late_box_preserves_newer_arc_track_and_preview_even_on_a_frozen_head() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (writer, g) = start_writer(&f, sid).await;
    f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"再看一眼。"}))
        .await;
    let active = f
        .cmd(json!({"type":"update_director_arc","sessionId":sid,"customCue":cue("新账",4)}))
        .await;
    let applied=f.cmd(json!({"type":"apply_directed_track","sessionId":sid,"track":{"title":"证物","steps":["看折痕","对字迹"]}})).await;
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"来信前"}))
        .await;
    let (url, log) = server(vec![script("观察"), sse(json!({"content":"折痕很深。"}))]).await;
    for slot in ["director", "chat"] {
        profile(&f, &url, slot).await;
    }
    let preview = f
        .cmd(json!({"type":"preview_director","sessionId":sid}))
        .await;
    writer
        .reply("text/event-stream", box_reply().as_bytes())
        .await;
    wait_writer_finished(&f, &g).await;
    let current = view(&f, sid).await;
    assert_eq!(current["backstageRunning"], false);
    let state = &current["backstage"];
    assert_eq!(state["activeArc"], active["backstage"]["activeArc"]);
    assert_eq!(state["directed"], applied["backstage"]["directed"]);
    let cues = state["cueBox"].as_array().unwrap();
    assert_eq!(cues.len(), 3);
    assert_eq!(cues[0]["estimatedTurns"], 6);
    assert_eq!(state["recentSeedIds"].as_array().unwrap().len(), 2);
    let next = f
        .cmd(json!({"type":"next_turn","sessionId":sid,"directorPreviewId":preview["previewId"]}))
        .await;
    wait(&f, &next, "finished").await;
    let live = view(&f, sid).await;
    assert_eq!(live["backstage"]["cueBox"], state["cueBox"]);
    assert_eq!(live["backstage"]["directed"]["currentStep"], 1);
    assert_eq!(live["backstage"]["activeArc"]["turnsElapsed"], 1);
    let req = log.await.unwrap();
    assert!(req[1].contains("看折痕") && !req[1].contains("对字迹"));
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(view(&f, sid).await["backstage"], applied["backstage"]);
}

#[tokio::test]
async fn writer_drops_rewinds_edits_branch_switches_and_tighter_views() {
    for action in ["rewind", "edit", "switch", "strict"] {
        let f = Fixture::new().await;
        let s = setup(&f, false).await;
        let sid = &s["id"];
        f.cmd(json!({"type":"update_session","sessionId":sid,"epistemicMode":"omniscient"}))
            .await;
        let (writer, _) = start_writer(&f, sid).await;
        let story = f.story(&s).await;
        let op = match action {
            "rewind" => json!({"type":"delete_from_node","sessionId":sid,"nodeId":story[1]["id"]}),
            "edit" => {
                json!({"type":"edit_node","sessionId":sid,"nodeId":story[0]["id"],"content":"地点已改。"})
            }
            "switch" => {
                json!({"type":"fork_branch","sessionId":sid,"nodeId":story[1]["id"],"name":"新场"})
            }
            _ => json!({"type":"update_session","sessionId":sid,"epistemicMode":"strict"}),
        };
        f.cmd(op).await;
        writer
            .reply("text/event-stream", box_reply().as_bytes())
            .await;
        idle(&f, sid).await;
        let snap = view(&f, sid).await;
        assert_eq!(snap["backstage"]["cueBox"], json!([]), "{action}");
        assert_eq!(snap["backstage"]["recentSeedIds"], json!([]));
    }
}

#[tokio::test]
async fn writer_obeys_mode_cadence_seed_window_and_front_selection() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    f.cmd(json!({"type":"update_session","sessionId":sid,"directorMode":"gentle"}))
        .await;
    let (writer, g) = start_writer(&f, sid).await;
    writer
        .reply("text/event-stream", box_reply().as_bytes())
        .await;
    wait_writer_finished(&f, &g).await;
    let initial = view(&f, sid).await;
    let cues = initial["backstage"]["cueBox"].as_array().unwrap();
    assert_eq!(cues.len(), 2);
    assert!(cues.iter().all(|c| c["isCrisis"] == false));
    let mut replies = vec![
        scripted(&cues[1]["id"], "advance"),
        scripted(&cues[0]["id"], "advance"),
        script("对账"),
        script("落笔"),
        box_reply(),
    ];
    for _ in 0..4 {
        replies.push(script("稍候"));
    }
    replies.push(box_reply());
    let (director, log) = server(replies).await;
    let (actor, actor_log) = server(
        (0..8)
            .map(|i| sse(json!({"content":format!("查看{i}")})))
            .collect(),
    )
    .await;
    profile(&f, &director, "director").await;
    profile(&f, &actor, "chat").await;
    let mut ids = initial["backstage"]["recentSeedIds"]
        .as_array()
        .unwrap()
        .clone();
    for i in 1..=8 {
        let g = play(&f, sid).await;
        if i % 4 == 0 {
            wait_writer_finished(&f, &g).await;
        }
        let snap = view(&f, sid).await;
        assert_eq!(snap["backstage"]["turnsSincePlan"], i % 4);
        if i == 1 {
            assert_eq!(snap["backstage"]["recentArcTitles"], json!(["错字"]));
        }
        if i == 2 {
            assert_eq!(snap["backstage"]["activeArc"]["stage"], "core");
            assert_eq!(snap["backstage"]["activeArc"]["turnsElapsed"], 1);
        }
        if i % 4 == 0 {
            let recent = snap["backstage"]["recentSeedIds"].as_array().unwrap();
            for seed in &recent[recent.len() - 2..] {
                assert!(!ids.contains(seed));
                ids.push(seed.clone());
            }
        }
    }
    let reqs = log.await.unwrap();
    assert!(reqs[0].contains("对账") && !reqs[0].contains("拦路"));
    assert!(reqs[4].contains("你是幕后编剧") && reqs[9].contains("你是幕后编剧"));
    assert!(reqs[5].contains("正向降速留白"));
    assert!(actor_log.await.unwrap()[1].contains("两人都说自己欠钱"));
}

#[tokio::test]
async fn track_detours_yield_after_two_and_manual_changes_invalidate_preview() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (writer, g) = start_writer(&f, sid).await;
    writer
        .reply("text/event-stream", box_reply().as_bytes())
        .await;
    wait_writer_finished(&f, &g).await;
    let (url, log) = server(vec![
        script("等候"),
        scripted(&Value::Null, "advance"),
        scripted(&Value::Null, "detour"),
        scripted(&Value::Null, "detour"),
    ])
    .await;
    profile(&f, &url, "director").await;
    let (url, actor) = server((0..3).map(|_| sse(json!({"content":"观察。"}))).collect()).await;
    profile(&f, &url, "chat").await;
    let preview = f
        .cmd(json!({"type":"preview_director","sessionId":sid}))
        .await;
    f.cmd(json!({"type":"apply_directed_track","sessionId":sid,"track":{"title":"两步","steps":["看折痕","对字迹"]}})).await;
    assert_eq!(
        f.request(
            "command",
            json!({"type":"next_turn","sessionId":sid,"directorPreviewId":preview["previewId"]})
        )
        .await["error"]["code"],
        "director.preview_stale"
    );
    for i in 0..3 {
        play(&f, sid).await;
        let state = view(&f, sid).await;
        let track = &state["backstage"]["directed"];
        if i == 2 {
            assert!(track.is_null())
        } else {
            assert_eq!(track["currentStep"], 1);
            assert_eq!(track["detourTurns"], i);
        }
    }
    let req = log.await.unwrap();
    assert!(
        req[1].contains("看折痕") && !req[1].contains("对字迹") && !req[1].contains("旧账单露出")
    );
    assert!(actor.await.unwrap()[2].contains("对字迹"));
}

#[tokio::test]
async fn stricter_view_and_old_floor_cow_do_not_reintroduce_omniscient_cues() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"claims":[{"subjectEntityId":"我","predicate":"secret","value":"密银"}]}})).await;
    f.cmd(json!({"type":"update_session","sessionId":sid,"epistemicMode":"omniscient"}))
        .await;
    let (writer, g) = start_writer(&f, sid).await;
    assert!(String::from_utf8_lossy(&writer.body).contains("密银"));
    writer
        .reply("text/event-stream", box_reply().as_bytes())
        .await;
    wait_writer_finished(&f, &g).await;
    let snap = view(&f, sid).await;
    let key = &snap["backstage"]["cueBox"][0]["id"];
    f.cmd(json!({"type":"update_director_arc","sessionId":sid,"activateCueId":key}))
        .await;
    f.cmd(json!({"type":"apply_directed_track","sessionId":sid,"track":{"title":"证据","steps":["密银","看字迹"]}})).await;
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"全知"}))
        .await;
    let story = f.story(&s).await;
    f.cmd(
        json!({"type":"edit_node","sessionId":sid,"nodeId":story[0]["id"],"content":"改在船上。"}),
    )
    .await;
    assert_eq!(view(&f, sid).await["backstage"]["cueBox"], json!([]));
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(
        view(&f, sid).await["backstage"]["cueBox"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
    f.cmd(json!({"type":"update_session","sessionId":sid,"epistemicMode":"strict"}))
        .await;
    for restored in [false, true] {
        if restored {
            f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
                .await;
        }
        let snap = view(&f, sid).await;
        assert_eq!(snap["backstage"]["cueBox"], json!([]));
        assert!(snap["backstage"]["activeArc"].is_null());
        assert!(snap["backstage"]["directed"].is_null());
    }
}

#[tokio::test]
async fn historian_filling_the_clock_wakes_the_writer_on_the_same_commit() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (writer, g) = start_writer(&f, sid).await;
    writer
        .reply("text/event-stream", box_reply().as_bytes())
        .await;
    wait_writer_finished(&f, &g).await;
    f.cmd(
        json!({"type":"commit_cognition","sessionId":sid,"patch":{"threads":[
            {"title":"账单","clockKind":"event_pressure","pressureMax":2,"pressureDelta":1}
        ]}}),
    )
    .await;
    let mut app = f.q(json!({"type":"app_settings"})).await;
    app["enableHistorian"] = json!(true);
    f.cmd(json!({"type":"put_app_settings","value":app})).await;
    f.cmd(json!({"type":"update_session","sessionId":sid,"autoExtractMemory":true}))
        .await;
    let snapshot = view(&f, sid).await;
    let key = &snapshot["clockThreads"][0]["id"];
    let (url, log) = server(vec![
        script("查账"),
        sse(json!({"content":"他向摊主打听账单。"})),
        extraction(json!({"threads":[{"id":key,"pressureDelta":1}]})),
        box_reply(),
    ])
    .await;
    for slot in ["director", "chat", "historian"] {
        profile(&f, &url, slot).await;
    }
    let g = play(&f, sid).await;
    let events = wait_writer_finished(&f, &g).await;
    assert!(events.iter().any(|e| e["type"] == "node_evolved"));
    let reqs = log.await.unwrap();
    assert!(reqs[2].contains("你是叙事史官"));
    let writer = body(&reqs[3]);
    let input: Value =
        serde_json::from_str(writer["messages"][1]["content"].as_str().unwrap()).unwrap();
    assert_eq!(input["readyClocks"], json!(["账单"]));
    assert_eq!(view(&f, sid).await["backstage"]["turnsSincePlan"], 0);
}

#[tokio::test]
async fn stricter_view_cancels_director_and_actor_before_any_more_deltas() {
    for actor_started in [false, true] {
        let f = Fixture::new().await;
        let s = setup(&f, false).await;
        let sid = &s["id"];
        f.cmd(json!({"type":"update_session","sessionId":sid,"epistemicMode":"omniscient"}))
            .await;
        let director = http::Http::new().await;
        let actor = http::Http::new().await;
        profile(&f, &director.url, "director").await;
        profile(&f, &actor.url, "chat").await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
        let req = director_request(&director).await;
        let pending = if actor_started {
            req.reply("text/event-stream", script("月下的密约").as_bytes())
                .await;
            let req = director_request(&actor).await;
            assert!(String::from_utf8_lossy(&req.body).contains("月下的密约"));
            req
        } else {
            req
        };
        f.cmd(json!({"type":"update_session","sessionId":sid,"epistemicMode":"strict"}))
            .await;
        // Cancellation must finish without waiting for the held HTTP response.
        let events = timeout(Duration::from_secs(3), wait(&f, &g, "finished"))
            .await
            .unwrap();
        drop(pending);
        assert_eq!(events.last().unwrap()["cancelled"], true);
        assert!(
            !events
                .iter()
                .any(|e| matches!(e["type"].as_str(), Some("delta" | "thinking_delta")))
        );
        assert!(
            timeout(Duration::from_millis(50), actor.read())
                .await
                .is_err()
        );
        assert_eq!(f.story(&s).await.as_array().unwrap().len(), 1);
    }
}

#[tokio::test]
async fn switching_to_gentle_rejects_a_crisis_before_request_and_before_commit() {
    for actor_started in [false, true] {
        let f = Fixture::new().await;
        let s = setup(&f, false).await;
        let sid = &s["id"];
        let mut crisis = cue("拦路", 3);
        crisis["isCrisis"] = json!(true);
        f.cmd(json!({"type":"update_director_arc","sessionId":sid,"customCue":crisis}))
            .await;
        let director = http::Http::new().await;
        let actor = http::Http::new().await;
        profile(&f, &director.url, "director").await;
        profile(&f, &actor.url, "chat").await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
        let req = director_request(&director).await;
        let pending = if actor_started {
            req.reply("text/event-stream", script("对峙").as_bytes())
                .await;
            director_request(&actor).await
        } else {
            req
        };
        f.cmd(json!({"type":"update_session","sessionId":sid,"directorMode":"gentle"}))
            .await;
        let events = timeout(Duration::from_secs(3), wait(&f, &g, "finished"))
            .await
            .unwrap();
        drop(pending);
        assert_eq!(events.last().unwrap()["cancelled"], true);
        assert!(!events.iter().any(|e| e["type"] == "delta"));
        assert!(
            timeout(Duration::from_millis(50), actor.read())
                .await
                .is_err()
        );
        assert_eq!(f.story(&s).await.as_array().unwrap().len(), 1);
    }
}

#[tokio::test]
async fn strict_round_trip_keeps_strict_material_and_hides_omniscient_history() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let mode = |name: &str| json!({"type":"update_session","sessionId":sid,"epistemicMode":name});
    let (writer, g) = start_writer(&f, sid).await;
    writer
        .reply("text/event-stream", box_reply().as_bytes())
        .await;
    wait_writer_finished(&f, &g).await;
    let cues = view(&f, sid).await;
    f.cmd(json!({"type":"update_director_arc","sessionId":sid,"activateCueId":cues["backstage"]["cueBox"][1]["id"]})).await;
    let before = f.cmd(json!({"type":"apply_directed_track","sessionId":sid,"track":{"title":"对账","steps":["看折痕"]}})).await;
    f.cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"原走位"}))
        .await;
    f.cmd(mode("omniscient")).await;
    f.cmd(mode("strict")).await;
    assert_eq!(view(&f, sid).await, before);
    f.cmd(mode("omniscient")).await;
    f.cmd(json!({"type":"update_director_arc","sessionId":sid,"customCue":cue("银钥的归属",1)}))
        .await;
    let (url, log) = server(vec![
        script("改述的内情"),
        sse(json!({"content":"抬头。"})),
        model(json!({"cues":[]})),
    ])
    .await;
    for role in ["director", "chat"] {
        profile(&f, &url, role).await;
    }
    let g = play(&f, sid).await;
    wait_writer_finished(&f, &g).await;
    assert!(log.await.unwrap()[2].contains("银钥的归属"));
    assert_eq!(
        view(&f, sid).await["backstage"]["omniscientArcTitles"],
        json!(["银钥的归属"])
    );
    assert_eq!(
        f.story(&s).await[2]["meta"]["director"]["fromOmniscient"],
        true
    );
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"全知"}))
        .await;
    f.cmd(mode("strict")).await;
    for restore in [false, true] {
        if restore {
            f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
                .await;
        }
        let story = f.story(&s).await;
        assert_eq!(story[1]["meta"]["director"]["fromOmniscient"], false);
        assert!(story[2]["meta"]["director"].is_null());
        let state = view(&f, sid).await;
        assert_eq!(state["backstage"]["omniscientArcTitles"], json!([]));
        assert!(!state.to_string().contains("银钥的归属"));
    }
    let (url, log) = server(vec![model(json!({"reply":"收到"}))]).await;
    profile(&f, &url, "director").await;
    f.cmd(json!({"type":"confer_director","message":"继续","sessionId":sid}))
        .await;
    assert!(!log.await.unwrap()[0].contains("银钥的归属"));
    let n = &f.story(&s).await[2];
    let edited = f
        .cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":n["id"],"content":"抬头望天。"}))
        .await;
    assert!(edited["meta"]["director"].is_null());
    f.cmd(mode("omniscient")).await;
    assert_eq!(
        f.story(&s).await[2]["meta"]["director"]["dramaticFocus"],
        "改述的内情"
    );
}

#[tokio::test]
async fn consultations_recheck_same_commit_historian_privacy() {
    for instant in [false, true] {
        let f = Fixture::new().await;
        let s = setup(&f, true).await;
        let sid = &s["id"];
        let historian = http::Http::new().await;
        let director = http::Http::new().await;
        let (url, log) = server(vec![sse(json!({"content":"柜底藏有密银。"}))]).await;
        profile(&f, &url, "chat").await;
        profile(&f, &historian.url, "historian").await;
        let g = play(&f, sid).await;
        log.await.unwrap();
        let report = director_request(&historian).await;
        profile(&f, &director.url, "director").await;
        let (command, response) = if instant {
            (
                json!({"type":"roll_instant_cue","sessionId":sid}),
                cue("密银", 1),
            )
        } else {
            (
                json!({"type":"confer_director","sessionId":sid,"message":"怎么演"}),
                json!({"reply":"好。密银。","proposal":{"title":"密银","steps":["密银","看向岸边。"]}}),
            )
        };
        let (res, ()) = tokio::join!(f.request("command", command), async {
            let req = director_request(&director).await;
            assert!(String::from_utf8_lossy(&req.body).contains("密银"));
            report.reply("text/event-stream",extraction(json!({"claims":[{"subjectEntityId":"我","predicate":"secret","value":"密银","quote":"柜底藏有密银"}]})).as_bytes()).await;
            wait(&f, &g, "node_evolved").await;
            req.reply("text/event-stream", model(response).as_bytes())
                .await;
        });
        assert!(!res.to_string().contains("密银"), "{res}");
        if instant {
            assert_eq!(res["error"]["code"], "input.invalid");
        } else {
            assert_eq!(res["result"]["reply"], "好。");
            assert_eq!(res["result"]["proposal"]["steps"], json!(["看向岸边。"]));
        }
    }
}

#[tokio::test]
async fn only_regeneration_blocks_manual_director_changes() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let actor = http::Http::new().await;
    profile(&f, &actor.url, "chat").await;
    let track = json!({"type":"apply_directed_track","sessionId":sid,"track":{"title":"看","steps":["看折痕"]}});
    let arc = json!({"type":"update_director_arc","sessionId":sid,"customCue":cue("收据",2)});
    for kind in ["next_turn", "regenerate_last"] {
        let g = f.cmd(json!({"type":kind,"sessionId":sid})).await;
        let req = director_request(&actor).await;
        for op in [&track, &arc] {
            let response = f.request("command", op.clone()).await;
            if kind == "regenerate_last" {
                assert_eq!(response["error"]["code"], "generation.busy");
            } else {
                assert!(response["error"].is_null(), "{response}");
            }
        }
        req.reply(
            "text/event-stream",
            sse(json!({"content":"抬头。"})).as_bytes(),
        )
        .await;
        wait(&f, &g, "finished").await;
        if kind == "next_turn" {
            assert!(view(&f, sid).await["backstage"]["directed"].is_object());
        }
    }
    f.cmd(track).await;
    f.cmd(arc).await;
}

async fn replace_pressure(delta: u32, bookmark: bool, later: bool) {
    let f = Fixture::new().await;
    let s = setup(&f, true).await;
    let sid = &s["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"threads":[{"title":"对账","clockKind":"event_pressure","pressureDelta":1}]}})).await;
    let key = view(&f, sid).await["clockThreads"][0]["id"].clone();
    let report = |amount| extraction(json!({"threads":[{"id":key,"pressureDelta":amount}]}));
    let (url, log) = server(vec![
        sse(json!({"content":"核对账单。"})),
        report(1),
        report(delta),
    ])
    .await;
    for role in ["chat", "historian"] {
        profile(&f, &url, role).await;
    }
    let g = play(&f, sid).await;
    wait(&f, &g, "node_evolved").await;
    assert_eq!(view(&f, sid).await["clockThreads"][0]["pressure"], 2);
    let n = &f.story(&s).await[1];
    if later {
        f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"threads":[{"id":key,"pressureDelta":1}]}})).await;
    }
    let mark = if bookmark {
        Some(
            f.cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"初版"}))
                .await,
        )
    } else {
        None
    };
    let edited = f
        .cmd(
            json!({"type":"edit_node","sessionId":sid,"nodeId":n["id"],"content":"重新核对账单。"}),
        )
        .await;
    assert_eq!(n["isOpening"], false);
    assert_eq!(edited["isOpening"], false);
    assert_eq!(edited["id"] != n["id"], bookmark);
    f.cmd(backfill(sid, &edited)).await;
    log.await.unwrap();
    assert_eq!(
        view(&f, sid).await["clockThreads"][0]["pressure"],
        if later { 3 } else { 1 + delta }
    );
    if let Some(mark) = mark {
        f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
            .await;
        assert_eq!(view(&f, sid).await["clockThreads"][0]["pressure"], 2);
    }
}

#[tokio::test]
async fn opening_survives_chronicle_backfill() {
    let f = Fixture::new().await;
    let s = setup(&f, true).await;
    let (url, log) = server(vec![extraction(json!({}))]).await;
    profile(&f, &url, "historian").await;
    let opening = &f.story(&s).await[0];
    assert_eq!(opening["isOpening"], true);
    f.cmd(backfill(&s["id"], opening)).await;
    assert_eq!(f.story(&s).await[0]["isOpening"], true);
    log.await.unwrap();
}

#[tokio::test]
async fn backfill_replaces_identical_pressure_delta() {
    replace_pressure(1, false, false).await;
}
#[tokio::test]
async fn backfill_zero_delta_restores_parent_pressure() {
    replace_pressure(0, false, false).await;
}
#[tokio::test]
async fn backfill_cow_preserves_bookmarked_pressure() {
    replace_pressure(0, true, false).await;
}
#[tokio::test]
async fn backfill_does_not_override_later_pressure() {
    replace_pressure(0, false, true).await;
}

#[tokio::test]
async fn automatic_two_turn_arc_uses_closing_on_second_turn() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (writer, g) = start_writer(&f, sid).await;
    writer
        .reply(
            "text/event-stream",
            model(json!({"cues":[cue("短弧",2)]})).as_bytes(),
        )
        .await;
    wait_writer_finished(&f, &g).await;
    let key = &view(&f, sid).await["backstage"]["cueBox"][0]["id"];
    let (url, log) = server(vec![
        scripted(key, "advance"),
        sse(json!({"content":"起。"})),
        script("结"),
        sse(json!({"content":"终。"})),
        model(json!({"cues":[]})),
    ])
    .await;
    for role in ["director", "chat"] {
        profile(&f, &url, role).await;
    }
    play(&f, sid).await;
    assert_eq!(
        view(&f, sid).await["backstage"]["activeArc"]["stage"],
        "closing"
    );
    let g = play(&f, sid).await;
    wait_writer_finished(&f, &g).await;
    assert!(log.await.unwrap()[3].contains("双方对账"));
    assert!(view(&f, sid).await["backstage"]["activeArc"].is_null());
}

#[tokio::test]
async fn signal_crosses_continuations_and_survives_final_hook_and_interruption() {
    for end in ["continue", "hook", "eof"] {
        let f = Fixture::new().await;
        let s = setup(&f, false).await;
        let sid = &s["id"];
        let active = f
            .cmd(json!({"type":"update_director_arc","sessionId":sid,"customCue":cue("对账",4)}))
            .await;
        let token = active["backstage"]["activeArc"]["closeToken"]
            .as_str()
            .unwrap();
        let replies = match end {
            "continue" => {
                wave8_hook(
                    &f,
                    "extend",
                    "after_llm_reply",
                    "e=>({continueTurn:e.attempt===0})",
                )
                .await;
                let (prefix, suffix) = token.split_at("※END_".len());
                vec![
                    sse(json!({"content":prefix})),
                    sse(json!({"content":format!("{suffix}正文※")})),
                ]
            }
            "hook" => {
                wave8_hook(
                    &f,
                    "signal",
                    "after_llm_reply",
                    &format!("e=>({{content:'{token}'+e.content}})"),
                )
                .await;
                vec![sse(json!({"content":"正文※"}))]
            }
            _ => vec![format!(
                "data: {}\n\n",
                json!({"choices":[{"delta":{"content":"正文※"}}]})
            )],
        };
        let (url, log) = server(replies).await;
        profile(&f, &url, "chat").await;
        let g = play(&f, sid).await;
        let events = wait(&f, &g, "finished").await;
        log.await.unwrap();
        let visible = events
            .iter()
            .filter(|e| e["type"] == "delta")
            .map(|e| e["text"].as_str().unwrap())
            .collect::<String>();
        assert_eq!(visible, "正文※", "{end}");
        assert_eq!(f.story(&s).await[1]["content"], visible, "{end}");
        assert_eq!(
            view(&f, sid).await["backstage"]["activeArc"].is_null(),
            end != "eof",
            "{end}"
        );
    }
}

#[tokio::test]
async fn regeneration_clears_writer_failure_received_during_generation() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (writer, first) = start_writer(&f, sid).await;
    let server = http::Http::new().await;
    for role in ["director", "chat"] {
        profile(&f, &server.url, role).await;
    }
    let g = f
        .cmd(json!({"type":"regenerate_last","sessionId":sid}))
        .await;
    director_request(&server)
        .await
        .reply("text/event-stream", script("重来").as_bytes())
        .await;
    let actor = director_request(&server).await;
    writer
        .reply("text/event-stream", model(json!({"cues":[]})).as_bytes())
        .await;
    wait_writer_finished(&f, &first).await;
    assert!(view(&f, sid).await["backstageError"].is_string());
    actor
        .reply(
            "text/event-stream",
            sse(json!({"content":"新回复。"})).as_bytes(),
        )
        .await;
    wait(&f, &g, "finished").await;
    assert!(view(&f, sid).await["backstageError"].is_null());
    director_request(&server)
        .await
        .reply("text/event-stream", box_reply().as_bytes())
        .await;
    idle(&f, sid).await;
}

#[tokio::test]
async fn writer_notifies_after_empty_or_failed_response() {
    for response in [model(json!({"cues":[]})), model(json!({"unexpected":true}))] {
        let f = Fixture::new().await;
        let s = setup(&f, false).await;
        let sid = &s["id"];
        let (writer, g) = start_writer(&f, sid).await;
        assert_eq!(
            f.request("command", refresh(sid)).await["error"]["code"],
            "director.backstage_busy"
        );
        writer.reply("text/event-stream", response.as_bytes()).await;
        wait_writer_finished(&f, &g).await;
        let snap = view(&f, sid).await;
        assert_eq!(snap["backstageRunning"], false);
        assert_eq!(snap["backstage"]["cueBox"], json!([]));
        let reason = snap["backstageError"].as_str().unwrap();
        assert!((1..=160).contains(&reason.chars().count()) && !reason.contains('\n'));
        let story = f.story(&s).await;
        f.cmd(json!({"type":"fork_branch","sessionId":sid,"nodeId":story[1]["id"],"name":"新场"}))
            .await;
        assert!(view(&f, sid).await["backstageError"].is_null());
    }
}

#[tokio::test]
async fn refresh_preserves_box_on_failure_and_replaces_it_without_waiting_four_turns() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (writer, g) = start_writer(&f, sid).await;
    writer
        .reply("text/event-stream", box_reply().as_bytes())
        .await;
    wait_writer_finished(&f, &g).await;
    let before = view(&f, sid).await;
    assert_eq!(before["backstage"]["turnsSincePlan"], 0);
    assert_eq!(before["clockThreads"], json!([]));
    assert!(!before["backstage"]["cueBox"].as_array().unwrap().is_empty());
    let director = http::Http::new().await;
    profile(&f, &director.url, "director").await;
    for code in ["provider.rate_limit", "director.empty_cues"] {
        let (response, ()) = tokio::join!(f.request("command", refresh(sid)), async {
            let req = director_request(&director).await;
            if code == "provider.rate_limit" {
                req.reply_status(
                    "429 Too Many Requests",
                    "text/plain\r\nRetry-After: 10",
                    b"private",
                )
                .await;
            } else {
                req.reply(
                    "text/event-stream",
                    model(json!({"cues":[cue("", 2)]})).as_bytes(),
                )
                .await;
            }
        });
        let error = &response["error"];
        assert_eq!(error["code"], code);
        if code == "provider.rate_limit" {
            assert_eq!(error["httpStatus"], 429);
            assert_eq!(error["retryAfterMs"], 10000);
        }
        let state = view(&f, sid).await;
        assert_eq!(state["backstage"], before["backstage"]);
        assert_eq!(state["backstageError"], error["message"]);
        assert_eq!(state["backstageRunning"], false);
    }
    let (url, log) = server(vec![model(json!({"cues":[cue("启程", 1)]}))]).await;
    profile(&f, &url, "director").await;
    let refreshed = f.cmd(refresh(sid)).await;
    assert!(log.await.unwrap()[0].contains("你是幕后编剧"));
    assert_eq!(refreshed, view(&f, sid).await);
    assert_eq!(refreshed["backstageRunning"], false);
    assert!(refreshed["backstageError"].is_null());
    let cues = &refreshed["backstage"]["cueBox"];
    assert_eq!(cues.as_array().unwrap().len(), 1);
    assert_eq!(cues[0]["title"], "启程");
    let events = f.q(json!({"type":"events"})).await;
    assert_eq!(
        events
            .as_array()
            .unwrap()
            .iter()
            .filter(|row| row["event"]["type"] == "director_backstage_updated"
                && row["event"]["sessionId"] == *sid)
            .count(),
        5
    );
}

#[tokio::test]
async fn refresh_checks_settings_and_accepts_an_explicit_unbound_model() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (url, log) = server(vec![box_reply()]).await;
    profile(&f, &url, "chat").await;
    for (enabled, mode, code) in [
        (false, "director", "director.disabled"),
        (true, "stagehand", "director.stagehand"),
        (true, "director", "model.missing"),
    ] {
        f.cmd(json!({"type":"update_session","sessionId":sid,"enableDirector":enabled,"directorMode":mode})).await;
        assert_eq!(
            f.request("command", refresh(sid)).await["error"]["code"],
            code
        );
        assert!(view(&f, sid).await["backstageError"].is_null());
    }
    let state = f
        .cmd(json!({"type":"refresh_director_cues","sessionId":sid,"profileId":"chat"}))
        .await;
    assert!(log.await.unwrap()[0].contains("你是幕后编剧"));
    assert!(!state["backstage"]["cueBox"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn refresh_rejects_duplicates_and_drops_stale_or_cancelled_results() {
    for action in ["branch", "edit", "mode", "cancel"] {
        let f = Fixture::new().await;
        let s = setup(&f, false).await;
        let sid = &s["id"];
        let node = &f.story(&s).await[0]["id"];
        let (url, log) = server(vec![box_reply()]).await;
        profile(&f, &url, "director").await;
        let before = f.cmd(refresh(sid)).await;
        log.await.unwrap();
        let director = http::Http::new().await;
        profile(&f, &director.url, "director").await;
        let (response, expected) = tokio::join!(f.request("command", refresh(sid)), async {
            let req = director_request(&director).await;
            assert_eq!(view(&f, sid).await["backstageRunning"], true);
            assert_eq!(
                f.request("command", refresh(sid)).await["error"]["code"],
                "director.backstage_busy"
            );
            let op = match action {
                "branch" => {
                    json!({"type":"fork_branch","sessionId":sid,"nodeId":node,"name":"新场"})
                }
                "edit" => {
                    json!({"type":"edit_node","sessionId":sid,"nodeId":node,"content":"地点已改。"})
                }
                "mode" => json!({"type":"update_session","sessionId":sid,"directorMode":"gentle"}),
                _ => {
                    let tasks = f.q(json!({"type":"list_active_tasks"})).await;
                    assert_eq!(
                        f.cmd(json!({"type":"cancel_task","taskId":tasks[0]["taskId"]}))
                            .await,
                        true
                    );
                    return before;
                }
            };
            f.cmd(op).await;
            let mut expected = view(&f, sid).await;
            expected["backstageRunning"] = json!(false);
            req.reply("text/event-stream", box_reply().as_bytes()).await;
            expected
        });
        let code = if action == "cancel" {
            "job.cancelled"
        } else {
            "generation.stale"
        };
        assert_eq!(response["error"]["code"], code, "{action}");
        assert_eq!(view(&f, sid).await, expected, "{action}");
    }
}

#[tokio::test]
async fn editing_a_later_node_invalidates_inherited_cues_only_on_edited_path() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    let (writer, g) = start_writer(&f, sid).await;
    writer
        .reply("text/event-stream", box_reply().as_bytes())
        .await;
    wait_writer_finished(&f, &g).await;
    let before = view(&f, sid).await;
    let n = f
        .cmd(json!({"type":"append_message","role":"user","sessionId":sid,"content":"进门。"}))
        .await;
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"原场景"}))
        .await;
    f.cmd(json!({"type":"edit_node","nodeId":n["id"],"sessionId":sid,"content":"出门。"}))
        .await;
    assert_eq!(view(&f, sid).await["backstage"]["cueBox"], json!([]));
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(view(&f, sid).await, before);
}

#[tokio::test]
async fn instant_context_preserves_plan_and_prioritizes_ready_and_recent_threads() {
    let f = Fixture::new().await;
    let s = setup(&f, false).await;
    let sid = &s["id"];
    // IDs share a batch prefix and sort lexically by their unpadded index.
    let mut threads: Vec<_> = (0..18)
        .map(|i| json!({"title":format!("杂事{i}")}))
        .collect();
    threads[8] = json!({"title":"雨停了"});
    threads[9] = json!({"title":"末班船","dueWorldTime":15});
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"threads":threads,"claims":[
        {"subjectEntityId":"小岚","objectEntityId":"我","predicate":"promise","value":"带路","modality":"plan"}
    ]}})).await;
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"advanceMinutes":15}}))
        .await;
    let (url, log) = server(vec![model(cue("贴脸", 1))]).await;
    profile(&f, &url, "director").await;
    f.cmd(json!({"type":"roll_instant_cue","sessionId":sid}))
        .await;
    let input = director_input(&log.await.unwrap()[0]);
    let fact = &input["facts"][0];
    assert_eq!(fact["subject"], "小岚");
    assert_eq!(fact["object"], "我");
    assert_eq!(fact["modality"], "plan");
    assert!(!fact["relativeTime"].as_str().unwrap().is_empty());
    let threads = input["threads"].as_array().unwrap();
    assert_eq!(threads.len(), 16);
    assert_eq!(threads[0]["title"], "末班船");
    assert_eq!(threads[1]["title"], "雨停了");
}
