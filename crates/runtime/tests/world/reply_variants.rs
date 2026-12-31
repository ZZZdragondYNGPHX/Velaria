use super::*;
use base64::{Engine as _, engine::general_purpose::STANDARD};

fn list(sid: &Value) -> Value {
    json!({"type":"list_reply_variants","sessionId":sid})
}

fn select(sid: &Value, node: &Value) -> Value {
    json!({"type":"select_reply_variant","sessionId":sid,"nodeId":node["id"]})
}

#[tokio::test]
async fn deleted_followup_allows_round_trips_but_manual_edit_blocks_stale_selection() {
    let f = Fixture::new().await;
    let s = wave8_session(&f).await;
    let sid = &s["id"];
    let (url, log) = server(vec![
        sse(json!({"content":"初稿"})),
        sse(json!({"content":"次稿"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    let mut drafts = vec![];
    for action in ["next_turn", "regenerate_last"] {
        let g = f.cmd(json!({"type":action,"sessionId":sid})).await;
        wait(&f, &g, "finished").await;
        drafts.push(f.story(&s).await[0].clone());
    }
    log.await.unwrap();
    let followup = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"继续","skipReply":true}))
        .await;
    f.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":followup["id"]}))
        .await;
    for target in &drafts {
        assert_eq!(
            f.q(list(sid)).await["variants"].as_array().unwrap().len(),
            2
        );
        assert_eq!(f.cmd(select(sid, target)).await["id"], target["id"]);
    }
    let edited = f
        .cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":drafts[1]["id"],"content":"手改定稿"}))
        .await;
    assert_eq!(
        f.q(list(sid)).await,
        json!({"parentCommitId":null,"activeNodeId":null,"activeIndex":0,"variants":[]})
    );
    assert_eq!(
        f.request("command", select(sid, &drafts[0])).await["error"]["code"],
        "input.invalid"
    );
    assert_eq!(f.story(&s).await[0], edited);
}

#[tokio::test]
async fn rerolls_restore_the_reply_world_director_and_scenario_before_continuing() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false,"enableHistorian":true,"enableDirector":true}})).await;
    let source = "(e,a)=>{a.commitKv.set('route',e.content);return {}}";
    let asset = f.cmd(json!({"type":"upload_asset","mimeType":"text/javascript","base64":STANDARD.encode(source)})).await;
    let s = f.cmd(json!({"type":"create_session","directorMode":"gentle","inlineScenario":{
        "workId":"routes","openings":["出发。"],"cast":[{"name":"小岚"}],
        "trackers":[{"key":"gold","initialValue":0}],
        "scripts":[{"id":"route","name":"行程","event":"after_llm_reply","scriptAssetId":asset["id"]}]
    }})).await;
    let sid = &s["id"];
    let empty = json!({"parentCommitId":null,"activeNodeId":null,"activeIndex":0,"variants":[]});
    assert_eq!(f.q(list(sid)).await, empty);
    let opening = &f.story(&s).await[0];
    assert_eq!(
        f.request("command", select(sid, opening)).await["error"]["code"],
        "input.invalid"
    );
    let places = ["东门", "南桥", "西山", "北岸"];
    let mut responses = vec![];
    for (i, place) in places.iter().enumerate() {
        responses.push(sse(json!({"content":format!("我到了{place}，捡到金币。")})));
        responses.push(extraction(json!({"claims":[
            {"subjectEntityId":"我","predicate":"location","value":place,"quote":place},
            {"subjectEntityId":"我","predicate":"tracker:gold","value":(i+1).to_string(),"quote":"捡到金币"}
        ]})));
    }
    let (url, log) = server(responses).await;
    for role in ["chat", "historian"] {
        profile(&f, &url, role).await;
    }
    let mut replies = vec![];
    let mut snapshots = vec![];
    let stage = json!({"type":"stage_state","sessionId":sid});
    let director = json!({"type":"director_state","sessionId":sid});
    let kv = json!({"type":"list_scenario_kv","sessionId":sid});
    for (i, place) in places[..3].iter().enumerate() {
        let cmd = if i == 0 {
            json!({"type":"send_message","sessionId":sid,"content":"去哪？"})
        } else {
            json!({"type":"regenerate_last","sessionId":sid})
        };
        let g = f.cmd(cmd).await;
        wait(&f, &g, "node_evolved").await;
        let story = f.story(&s).await;
        let reply = &story[2];
        let state = f.q(stage.clone()).await;
        assert_eq!(state["trackers"][0]["value"], i + 1, "{state}");
        assert!(
            state["claims"]
                .as_array()
                .unwrap()
                .iter()
                .any(|c| c["value"] == *place)
        );
        let track = f
            .cmd(json!({"type":"apply_directed_track","sessionId":sid,"track":{"steps":[place]}}))
            .await;
        assert_eq!(track["backstage"]["sourceCommitId"], reply["commitId"]);
        let local = f.q(kv.clone()).await;
        assert_eq!(local, json!([{"key":"route","value":reply["content"]}]));
        snapshots.push((state, track, local));
        replies.push(reply.clone());
        let result = f.q(list(sid)).await;
        assert_eq!(result["parentCommitId"], story[1]["commitId"]);
        assert_eq!(result["activeNodeId"], reply["id"]);
        assert_eq!(result["activeIndex"], i);
        assert_eq!(result["variants"].as_array().unwrap().len(), i + 1);
        for (v, n) in result["variants"].as_array().unwrap().iter().zip(&replies) {
            assert_eq!(
                *v,
                json!({"nodeId":n["id"],"commitId":n["commitId"],"modelName":"test",
                "preview":n["content"],"finishReason":"stop","createdAt":n["createdAt"]})
            );
        }
    }
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"advanceMinutes":15}}))
        .await;
    assert_eq!(f.q(list(sid)).await["activeNodeId"], replies[2]["id"]);
    for i in [0, 1, 2, 0] {
        let node = f.cmd(select(sid, &replies[i])).await;
        assert_eq!(node, replies[i]);
        assert_eq!(node, f.story(&s).await[2]);
        assert_eq!(f.q(list(sid)).await["activeIndex"], i);
        assert_eq!(f.q(stage.clone()).await, snapshots[i].0);
        assert_eq!(f.q(director.clone()).await, snapshots[i].1);
        assert_eq!(f.q(kv.clone()).await, snapshots[i].2);
    }
    assert_eq!(
        f.q(json!({"type":"refs","sessionId":sid}))
            .await
            .as_array()
            .unwrap()
            .len(),
        1
    );
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"然后呢？"}))
        .await;
    wait(&f, &g, "node_evolved").await;
    let requests = log.await.unwrap();
    assert!(requests[6].contains("东门") && !requests[6].contains("西山"));
    let story = f.story(&s).await;
    let result = f.q(list(sid)).await;
    assert_eq!(result["variants"].as_array().unwrap().len(), 1);
    assert_eq!(result["activeNodeId"], story[4]["id"]);
    let other = f.session().await;
    let foreign = f.cmd(json!({"type":"append_message","sessionId":other["id"],"role":"character","content":"别局"})).await;
    for invalid in [&foreign, &replies[0], &replies[2], &story[3]] {
        assert_eq!(
            f.request("command", select(sid, invalid)).await["error"]["code"],
            "input.invalid"
        );
    }
    f.cmd(json!({"type":"append_message","sessionId":sid,"role":"user","content":"停下。"}))
        .await;
    assert_eq!(f.q(list(sid)).await, empty);
    assert_eq!(
        f.request("command", select(sid, &story[4])).await["error"]["code"],
        "input.invalid"
    );
}

#[tokio::test]
async fn busy_tasks_preview_lifetime_and_late_historian_after_round_trip() {
    let f = Fixture::new().await;
    f.cmd(
        json!({"type":"put_app_settings","value":{"enableDirector":true,"enableHistorian":true}}),
    )
    .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"autoExtractMemory":false}))
        .await;
    let sid = &s["id"];
    let http = http::Http::new().await;
    for role in ["chat", "historian"] {
        profile(&f, &http.url, role).await;
    }
    let read = || timeout(Duration::from_secs(5), http.read());
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    read()
        .await
        .unwrap()
        .reply(
            "text/event-stream",
            sse(json!({"content":"初稿"})).as_bytes(),
        )
        .await;
    wait(&f, &g, "finished").await;
    let first = &f.story(&s).await[0];
    f.cmd(json!({"type":"update_session","sessionId":sid,"autoExtractMemory":true}))
        .await;
    let g = f
        .cmd(json!({"type":"regenerate_last","sessionId":sid}))
        .await;
    let actor = read().await.unwrap();
    assert_eq!(
        f.request("command", select(sid, first)).await["error"]["code"],
        "generation.busy"
    );
    actor
        .reply(
            "text/event-stream",
            sse(json!({"content":"次稿"})).as_bytes(),
        )
        .await;
    let delayed = read().await.unwrap();
    let second = &f.story(&s).await[0];
    assert_eq!(second["meta"]["chronicleStatus"], "pending");
    let preview = json!({"type":"preview_director","sessionId":sid});
    let discard = |p: &Value| json!({"type":"discard_director_preview","sessionId":sid,"previewId":p["previewId"]});
    let p = f.cmd(preview.clone()).await;
    assert_eq!(f.cmd(select(sid, second)).await, *second);
    assert_eq!(f.cmd(discard(&p)).await, true);
    let p = f.cmd(preview.clone()).await;
    assert_eq!(f.cmd(select(sid, first)).await, *first);
    assert_eq!(f.cmd(discard(&p)).await, false);
    f.cmd(select(sid, second)).await;
    delayed
        .reply(
            "text/event-stream",
            extraction(json!({"advanceMinutes":90})).as_bytes(),
        )
        .await;
    let events = wait(&f, &g, "evolution_failed").await;
    assert_eq!(events.last().unwrap()["error"]["code"], "generation.stale");
    for n in [first, second] {
        let selected = f.cmd(select(sid, n)).await;
        assert_eq!(selected, f.story(&s).await[0]);
        assert_ne!(selected["meta"]["chronicleStatus"], "pending");
        assert_eq!(
            f.q(json!({"type":"stage_state","sessionId":sid})).await["clock"]["elapsedMinutes"],
            0
        );
    }
    profile(&f, &http.url, "director").await;
    let engine = f.engine.clone();
    let pending = tokio::spawn(async move {
        engine
            .dispatch_json(json!({"type":"command","command":preview}).to_string())
            .await
    });
    let request = read().await.unwrap();
    assert_eq!(
        f.request("command", select(sid, first)).await["error"]["code"],
        "generation.busy"
    );
    f.cmd(json!({"type":"discard_director_preview","sessionId":sid}))
        .await;
    let result = pending.await.unwrap();
    assert_eq!(
        serde_json::from_str::<Value>(&result).unwrap()["error"]["code"],
        "job.cancelled"
    );
    drop(request);
}

#[tokio::test]
async fn selection_projects_strict_metadata_and_notifies_rewind_at_destination() {
    let f = Fixture::new().await;
    let s = wave8_session(&f).await;
    let sid = &s["id"];
    let (url, log) = server(vec![
        sse(json!({"content":"原稿"})),
        sse(json!({"content":"改稿"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "finished").await;
    let first = &f.story(&s).await[0];
    let g = f
        .cmd(json!({"type":"regenerate_last","sessionId":sid}))
        .await;
    wait(&f, &g, "finished").await;
    log.await.unwrap();
    // Simulate a session reopened after a pending extraction, now in strict view.
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    db.execute(r#"UPDATE story_nodes SET meta_json=json_set(meta_json,'$.chronicleStatus','pending',
        '$.director',json('{"fromOmniscient":true}'),'$.cards',json('[{"title":"私密场记"}]')) WHERE id=?"#,
        [first["id"].as_str().unwrap()]).unwrap();
    wave8_hook(
        &f,
        "rewind",
        "on_rewind",
        "(e,a)=>{a.kv.set(e.reason,e.headCommitId);return {}}",
    )
    .await;
    let selected = f.cmd(select(sid, first)).await;
    assert_eq!(selected, f.story(&s).await[0]);
    assert_eq!(selected["meta"]["chronicleStatus"], "stale");
    assert!(selected["meta"]["director"].is_null());
    assert_eq!(selected["meta"]["cards"], json!([]));
    timeout(Duration::from_secs(5), async {
        loop {
            let head = f
                .q(json!({"type":"get_plugin_kv","pluginId":"notes","key":"select_reply_variant"}))
                .await;
            if !head.is_null() {
                assert_eq!(head, first["commitId"]);
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    })
    .await
    .unwrap();
}
