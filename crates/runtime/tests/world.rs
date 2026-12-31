mod common;
#[path = "common/http.rs"]
mod http;
use common::Fixture;
use serde_json::{Value, json};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::TcpListener,
    task::JoinHandle,
    time::{Duration, timeout},
};

async fn server(responses: Vec<String>) -> (String, JoinHandle<Vec<String>>) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let task = tokio::spawn(async move {
        let mut requests = vec![];
        for response in responses {
            let (mut socket, _) = timeout(Duration::from_secs(8), listener.accept())
                .await
                .unwrap()
                .unwrap();
            let mut bytes = vec![];
            loop {
                assert!(socket.read_buf(&mut bytes).await.unwrap() > 0);
                if let Some(end) = bytes.windows(4).position(|w| w == b"\r\n\r\n") {
                    let headers = String::from_utf8_lossy(&bytes[..end]).to_lowercase();
                    let length = headers
                        .lines()
                        .find_map(|line| line.strip_prefix("content-length: "))
                        .unwrap_or("0")
                        .parse::<usize>()
                        .unwrap();
                    if bytes.len() >= end + 4 + length {
                        break;
                    }
                }
            }
            requests.push(String::from_utf8(bytes).unwrap());
            let mime = if response.starts_with("data:") {
                "text/event-stream"
            } else {
                "application/json"
            };
            let status = if response.is_empty() {
                "202 Accepted"
            } else {
                "200 OK"
            };
            socket.write_all(format!("HTTP/1.1 {status}\r\nContent-Type: {mime}\r\nMcp-Session-Id: test123\r\nConnection: close\r\n\r\n{response}").as_bytes()).await.unwrap();
        }
        requests
    });
    (url, task)
}
fn sse(delta: Value) -> String {
    format!(
        "data: {}\n\ndata: [DONE]\n\n",
        json!({"choices":[{"delta":delta,"finish_reason":if delta.get("tool_calls").is_some() { "tool_calls" } else { "stop" }}]})
    )
}
fn call(name: &str, args: Value) -> String {
    sse(json!({"tool_calls":[{"index":0,"function":{"name":name,"arguments":args.to_string()}}]}))
}
async fn wait(f: &Fixture, g: &Value, end: &str) -> Vec<Value> {
    wait_n(f, g, end, 1).await
}

async fn wait_n(f: &Fixture, g: &Value, end: &str, mut remaining: usize) -> Vec<Value> {
    let mut cursor = g["cursor"].clone();
    let mut all = vec![];
    for _ in 0..20 {
        let rows = f
            .q(json!({"type":"events","after":cursor,"waitMs":500}))
            .await;
        for row in rows.as_array().unwrap() {
            cursor = row["cursor"].clone();
            let event = &row["event"];
            if event["type"] == "active_tasks_changed" {
                continue;
            }
            all.push(event.clone());
            if event["type"] == end {
                remaining -= 1;
                if remaining == 0 {
                    return all;
                }
            }
            assert!(event["error"].is_null(), "{event}");
        }
    }
    panic!("missing {end}: {all:?}");
}
async fn profile(f: &Fixture, url: &str, role: &str) {
    f.cmd(json!({"type":"put_llm_profile","value":{"name":role,"id":role,"baseUrl":url,"model":"test","isDefault":role=="chat"}})).await;
    if role != "chat" {
        let mut app = f.q(json!({"type":"app_settings"})).await;
        if role == "auxiliary" {
            app["modelBindings"]["historian"] = json!(role);
        } else {
            app["modelBindings"][role] = json!(role);
        }
        f.cmd(json!({"type":"put_app_settings","value":app})).await;
    }
}
#[tokio::test]
async fn inheritance_knowledge_and_authorized_temporal_views() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let id = &s["id"];
    let state = f.q(json!({"type":"stage_state","sessionId":id})).await;
    let actor = &state["entities"][0]["id"];
    let player = &state["entities"][1]["id"];
    let patch = json!({"advanceMinutes":120,"claims":[
        {"subjectEntityId":actor,"predicate":"location","value":"渡口"},
        {"subjectEntityId":actor,"predicate":"secret","value":"潜水艇","id":"key"}
    ],"knowledge":[{"entityId":actor,"claimId":"key","via":"witnessed"},{"entityId":player,"claimId":"key","via":"told","sourceEntityId":actor,"aboutEntityId":actor}],
    "threads":[{"kind":"offstage","title":"密探","visibility":"secret","ownerEntityId":actor,"evidenceClaimIds":["key"],"dueWorldTime":1210}]});
    f.cmd(json!({"type":"commit_cognition","sessionId":id,"patch":patch}))
        .await;
    let shown = f
        .q(json!({"type":"export_cognition","sessionId":id,"perspective":"actor"}))
        .await;
    assert_eq!(shown["knowledge"][0]["attitude"], "unknown");
    let recall = f
        .q(json!({"type":"recall_x_ray","sessionId":id,"text":"潜水","perspective":"director"}))
        .await
        .to_string();
    assert!(
        recall.contains("亲历，态度：未知") && recall.contains("被告知，态度：未知"),
        "{recall}"
    );
    assert!(!recall.contains("Heard") && !recall.contains("Unknown"));
    assert_eq!(shown["threads"][0]["deadline"], "约定今夜到期");
    assert!(shown.to_string().contains("潜水艇"));
    for query in [
        json!({"type":"stage_state","sessionId":id}),
        json!({"type":"export_cognition","perspective":"public","sessionId":id}),
        json!({"type":"star_map","sessionId":id}),
        json!({"type":"recall_x_ray","sessionId":id,"text":"潜水"}),
    ] {
        let raw = f.q(query).await.to_string();
        assert!(!raw.contains("潜水艇") && !raw.contains("密探"), "{raw}");
    }
    let full = f
        .q(json!({"type":"star_map","sessionId":id,"perspective":"director"}))
        .await;
    assert_eq!(full["state"]["knowledge"][1]["attitude"], "unknown");
    assert_eq!(&full["state"]["knowledge"][1]["aboutEntityId"], actor);
    assert!(
        !f.q(json!({"type":"star_map","sessionId":id,"maxDepth":1,"perspective":"director"}))
            .await
            .to_string()
            .contains("潜水艇")
    );
    let n = f
        .cmd(json!({"type":"append_message","role":"user","sessionId":id,"content":"到岸"}))
        .await;
    for location in ["灯塔", "旅馆"] {
        f.cmd(json!({"type":"fork_branch","sessionId":id,"name":location,"nodeId":n["id"]}))
            .await;
        let new=f.cmd(json!({"type":"commit_cognition","sessionId":id,"patch":{"claims":[{"subjectEntityId":actor,"predicate":"location","value":location}]}})).await;
        assert!(!new.to_string().contains("渡口"));
        assert!(new.to_string().contains(location));
        f.cmd(json!({"type":"switch_branch","sessionId":id,"refId":s["activeBranchRefId"]}))
            .await;
        let main = f.q(json!({"type":"stage_state","sessionId":id})).await;
        assert!(main.to_string().contains("渡口") && !main.to_string().contains(location));
    }
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    // Each successor is a new commit. The shared state has no global successor.
    assert_eq!(db.query_row("SELECT count(DISTINCT valid_from_commit_id) FROM claims WHERE predicate='location' AND object_value IN ('渡口','灯塔','旅馆')",[],|row|row.get::<_,i64>(0)).unwrap(),3);
}
#[tokio::test]
async fn evidence_whitelist_and_branch_local_retraction() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let id = &s["id"];
    let state=f.cmd(json!({"type":"commit_cognition","sessionId":id,"patch":{"claims":[{"subjectEntityId":"我","predicate":"promise","value":"船票"}],"threads":[{"title":"登船","kind":"offstage"},{"title":"留守"}]}})).await;
    let claim = &state["claims"][1]["id"];
    let thread = state["threads"]
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["title"] == "登船")
        .unwrap();
    let (url,server)=server(vec![sse(json!({"content":json!({"summary":"坏数据","status":"resolved","evidenceClaimIds":["elsewhere"]}).to_string()})),sse(json!({"content":json!({"summary":"出发","status":"resolved","evidenceClaimIds":[claim]}).to_string()}))]).await;
    profile(&f, &url, "chat").await;
    let advance = json!({"type":"advance_thread","sessionId":id,"threadId":thread["id"]});
    assert_eq!(
        f.request("command", advance.clone()).await["error"]["code"],
        "input.invalid"
    );
    let latest = f.cmd(advance).await;
    assert_eq!(latest["summary"], "出发");
    assert_eq!(
        latest["depth"],
        f.q(json!({"type":"stage_state","sessionId":id})).await["depth"]
    );
    server.await.unwrap();
    let mark = f
        .cmd(json!({"type":"create_bookmark","name":"正常","sessionId":id}))
        .await;
    for action in ["retract", "forget"] {
        let changed = f
            .cmd(json!({"type":"change_claim","action":action,"sessionId":id,"claimId":claim}))
            .await;
        assert!(!changed.to_string().contains("出发"));
        assert!(changed.to_string().contains("留守"));
        assert_eq!(changed["threads"].as_array().unwrap().len(), 2);
        f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
            .await;
        assert!(
            f.q(json!({"type":"stage_state","sessionId":id}))
                .await
                .to_string()
                .contains("出发")
        );
    }
}
#[tokio::test]
async fn projected_recall_embedding_rerank_and_reuse() {
    let f = Fixture::new().await;
    let w=f.cmd(json!({"type":"put_world","value":{"name":"港","seedFacts":[{"subject":"灯塔","predicate":"custom","value":"玻璃窗"},{"subject":"灯塔","predicate":"secret","value":"金条"}]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"world":w}}))
        .await;
    let q = json!({"type":"recall_x_ray","sessionId":s["id"],"text":"玻璃窗"});
    let chat = http::Http::new().await;
    profile(&f, &chat.url, "chat").await;
    f.cmd(json!({"type":"put_app_settings","value":{"modelBindings":{"rerank":"deleted"}}}))
        .await;
    f.cmd(
        json!({"type":"put_recall_settings","value":{"enableEmbedding":true,"enableRerank":true}}),
    )
    .await;
    let local = timeout(Duration::from_secs(3), f.q(q.clone()))
        .await
        .unwrap();
    assert!(
        timeout(Duration::from_millis(150), chat.read())
            .await
            .is_err()
    );
    assert!(local.to_string().contains("fts"), "{local}");
    assert!(!local.to_string().contains("金条"));
    let embedding = http::Http::new().await;
    let ranking = json!({"results":[{"index":1,"relevance_score":1}]}).to_string();
    let (url, rerank) = server(vec![ranking.clone(), ranking]).await;
    profile(&f, &embedding.url, "embedding").await;
    profile(&f, &url, "rerank").await;
    // Hold document embeddings until the first query has already returned its rerank.
    let (cold, held) = timeout(Duration::from_secs(3), async {
        tokio::join!(f.q(q.clone()), embedding.read())
    })
    .await
    .unwrap();
    assert!(
        cold.to_string().contains("fts") && cold.to_string().contains("rerank"),
        "{cold}"
    );
    assert!(!cold.to_string().contains("embedding"));
    assert!(held.headers.starts_with("POST /v1/embeddings "));
    assert!(!String::from_utf8_lossy(&held.body).contains("金条"));
    let vector = br#"{"data":[{"embedding":[1,0]}]}"#;
    held.reply("application/json", vector).await;
    wait_for_backfill(&f).await;
    let query = async {
        let req = embedding.read().await;
        assert_eq!(
            serde_json::from_slice::<Value>(&req.body).unwrap()["input"],
            json!(["玻璃窗"])
        );
        req.reply("application/json", vector).await;
    };
    let (enhanced, ()) = timeout(Duration::from_secs(3), async {
        tokio::join!(f.q(q.clone()), query)
    })
    .await
    .unwrap();
    assert!(
        enhanced.to_string().contains("embedding") && enhanced.to_string().contains("rerank"),
        "{enhanced}"
    );
    assert_eq!(enhanced, f.q(q).await);
    let logs = f
        .q(json!({"type":"list_dev_logs","category":"cognition","limit":1}))
        .await;
    assert!(logs[0]["summary"].as_str().unwrap().contains("缓存命中"));
    let requests = rerank.await.unwrap();
    assert!(requests.iter().all(|r| r.starts_with("POST /v1/rerank ")));
    assert!(!requests.join("").contains("金条"));
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    assert_eq!(
        db.query_row("SELECT count(*) FROM vectors", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        1
    );
}

async fn wait_for_backfill(f: &Fixture) {
    timeout(Duration::from_secs(3), async {
        while f
            .q(json!({"type":"list_dev_logs","search":"向量回填完成"}))
            .await
            .as_array()
            .unwrap()
            .is_empty()
        {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    })
    .await
    .unwrap();
}

#[tokio::test]
async fn disabling_embeddings_stops_backfill_between_chunks() {
    let f = Fixture::new().await;
    let facts = (0..33)
        .map(|i| json!({"subject":format!("灯塔{i}"),"predicate":"custom","value":"玻璃窗"}))
        .collect::<Vec<_>>();
    let s = f.cmd(json!({"type":"create_session","inlineScenario":{"world":{"name":"港","seedFacts":facts}}})).await;
    let http = http::Http::new().await;
    profile(&f, &http.url, "embedding").await;
    f.cmd(json!({"type":"put_recall_settings","value":{"enableEmbedding":true}}))
        .await;
    let q = json!({"type":"recall_x_ray","sessionId":s["id"],"text":"玻璃窗"});
    let (_, held) = timeout(Duration::from_secs(3), async {
        tokio::join!(f.q(q), http.read())
    })
    .await
    .unwrap();
    let body: Value = serde_json::from_slice(&held.body).unwrap();
    assert_eq!(body["input"].as_array().unwrap().len(), 32);
    f.cmd(json!({"type":"put_recall_settings","value":{"enableEmbedding":false}}))
        .await;
    let response = json!({"data":vec![json!({"embedding":[1,0]});32]});
    held.reply("application/json", response.to_string().as_bytes())
        .await;
    tokio::select! {
        _ = http.read() => panic!("a second batch was sent after disabling embeddings"),
        _ = wait_for_backfill(&f) => {}
    }
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    assert_eq!(
        db.query_row("SELECT count(*) FROM vectors", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        32
    );
}
#[tokio::test]
async fn tool_calls_then_length_preserves_final_reason() {
    use api::{Event, FinishReason, StoryNode};

    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let s = f.session().await;
    let (url, requests) = server(vec![
        format!(
            "data: {}\n\ndata: [DONE]\n\n",
            json!({"choices":[{
                "delta":{"tool_calls":[{"index":0,"function":{"name":"roll_dice",
                    "arguments":json!({"expression":"2d6"}).to_string()}}]},
                "finish_reason":"tool_calls"
            }]})
        ),
        r#"data: {"choices":[{"delta":{"content":"掷出了"},"finish_reason":"length"}]}"#.to_owned()
            + "\n\ndata: [DONE]\n\n",
    ])
    .await;
    profile(&f, &url, "chat").await;
    f.cmd(json!({"type":"update_session","sessionId":s["id"],"enableAgentTools":true}))
        .await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"掷骰"}))
        .await;
    let events = wait(&f, &g, "finished").await;
    assert_eq!(requests.await.unwrap().len(), 2);
    let finished: Event = serde_json::from_value(events.last().unwrap().clone()).unwrap();
    let Event::Finished {
        finish_reason,
        node_id,
        ..
    } = finished
    else {
        panic!("{finished:?}")
    };
    assert_eq!(finish_reason, Some(FinishReason::Length));
    let story = f.story(&s).await;
    let node: StoryNode =
        serde_json::from_value(story.as_array().unwrap().last().unwrap().clone()).unwrap();
    assert_eq!(node_id, Some(node.id));
    assert_eq!(node.content, "掷出了");
    assert_eq!(node.meta.dice[0].rolls.len(), 2);
    assert_eq!(node.meta.finish_reason, Some(FinishReason::Length));
}

#[tokio::test]
async fn default_modules_send_only_prose_even_when_scenario_requests_automation() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{
            "enableAgentTools":true,"enableDirector":true,"autoExtractMemory":true,
            "skills":[{"id":"inner","name":"技能标记","instructions":"仅供试验"}]
        }}))
        .await;
    for key in ["enableAgentTools", "enableDirector", "autoExtractMemory"] {
        assert_eq!(s[key], true);
    }
    let http = http::Http::new().await;
    for role in ["chat", "auxiliary", "embedding", "rerank"] {
        profile(&f, &format!("{}/{role}/v1", http.url), role).await;
    }
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let request = timeout(Duration::from_secs(5), http.read()).await.unwrap();
    let body: Value = serde_json::from_slice(&request.body).unwrap();
    assert!(
        request
            .headers
            .starts_with("POST /chat/v1/chat/completions ")
    );
    assert!(body.get("tools").is_none());
    assert!(!body["messages"].to_string().contains("按需使用工具"));
    assert!(!body["messages"].to_string().contains("技能标记"));
    request
        .reply(
            "text/event-stream",
            sse(json!({"content":"灯亮了。"})).as_bytes(),
        )
        .await;
    wait(&f, &g, "finished").await;
    assert!(
        timeout(Duration::from_millis(300), http.read())
            .await
            .is_err()
    );
    assert_eq!(f.story(&s).await[0]["content"], "灯亮了。");
}

#[tokio::test]
async fn new_sessions_follow_app_modules_unless_explicitly_disabled() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{
        "enableHistorian":true,"enableDirector":true,"enableAgentTools":true
    }}))
    .await;
    let inherited = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let disabled = f
        .cmd(json!({"type":"create_session","inlineScenario":{},
            "autoExtractMemory":false,"enableDirector":false,"enableAgentTools":false
        }))
        .await;
    for key in ["enableAgentTools", "enableDirector", "autoExtractMemory"] {
        assert_eq!(inherited[key], true);
        assert_eq!(disabled[key], false);
    }
}

#[tokio::test]
async fn late_report_respects_current_historian_switch() {
    for historian in [false, true] {
        let f = Fixture::new().await;
        f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true,"enableDirector":true}})).await;
        let s = f
            .cmd(json!({"type":"create_session","inlineScenario":{}}))
            .await;
        let http = http::Http::new().await;
        profile(&f, &http.url, "chat").await;
        profile(&f, &http.url, "auxiliary").await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        timeout(Duration::from_secs(5), http.read())
            .await
            .unwrap()
            .reply(
                "text/event-stream",
                sse(json!({"content":"灯亮了。"})).as_bytes(),
            )
            .await;
        let pending = timeout(Duration::from_secs(5), http.read()).await.unwrap();
        f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":historian}}))
            .await;
        let report = json!({"patch":{"advanceMinutes":10}});
        pending
            .reply(
                "text/event-stream",
                sse(json!({"content":report.to_string()})).as_bytes(),
            )
            .await;
        wait(&f, &g, "node_evolved").await;
        let state = f.q(json!({"type":"stage_state","sessionId":s["id"]})).await;
        assert_eq!(
            state["clock"]["elapsedMinutes"],
            if historian { 10 } else { 0 }
        );
        assert_eq!(
            f.story(&s).await[0]["meta"]["chronicleStatus"],
            if historian { "done" } else { "stale" }
        );
    }
}

#[tokio::test]
async fn automatic_analysis_requires_opt_in_and_valid_bindings() {
    for enabled in [false, true] {
        let f = Fixture::new().await;
        f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true,"enableDirector":true,"modelBindings":{"director":"missing"}}})).await;
        let s = f.session().await;
        let sid = &s["id"];
        let (url, chat) = server(vec![sse(json!({"content":"灯亮了。"}))]).await;
        profile(&f, &url, "chat").await;
        if !enabled {
            profile(&f, &url, "auxiliary").await;
        }
        f.cmd(json!({"type":"update_session","sessionId":sid,"autoExtractMemory":enabled,"enableDirector":enabled})).await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
        wait(&f, &g, "finished").await;
        chat.await.unwrap();
        let rows = f
            .q(json!({"type":"events","after":g["cursor"],"waitMs":0}))
            .await;
        let after = &rows.as_array().unwrap().last().unwrap()["cursor"];
        let later = f
            .q(json!({"type":"events","after":after,"waitMs":300}))
            .await;
        for row in rows
            .as_array()
            .unwrap()
            .iter()
            .chain(later.as_array().unwrap())
        {
            assert_ne!(row["event"]["type"], "node_evolving");
        }
    }
}

#[tokio::test]
async fn switching_branch_during_history_ends_the_started_node() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true}}))
        .await;
    let s = f.session().await;
    let sid = &s["id"];
    let chat = http::Http::new().await;
    let aux = http::Http::new().await;
    profile(&f, &chat.url, "chat").await;
    profile(&f, &aux.url, "auxiliary").await;
    let response = chat.serve(vec![(
        "text/event-stream",
        sse(json!({"content":"灯亮了。"})).into_bytes(),
    )]);
    f.cmd(json!({"type":"update_session","sessionId":sid,"autoExtractMemory":true}))
        .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    let pending = timeout(Duration::from_secs(5), aux.read()).await.unwrap();
    response.await.unwrap();
    let events = wait(&f, &g, "node_evolving").await;
    let node = &events.last().unwrap()["nodeId"];
    f.cmd(json!({"type":"fork_branch","sessionId":sid,"nodeId":node,"name":"分歧"}))
        .await;
    pending
        .reply("text/event-stream", extraction(json!({})).as_bytes())
        .await;
    let events = wait(&f, &g, "evolution_failed").await;
    let failed = events.last().unwrap();
    assert_eq!(failed["sessionId"], *sid);
    assert_eq!(failed["nodeId"], *node);
    assert_eq!(failed["error"]["code"], "generation.stale");
    assert!(!events.iter().any(|e| e["type"] == "node_evolved"));
}

#[tokio::test]
async fn native_tools_and_background_extraction() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true , "enableAgentTools":true}})).await;
    let skill=f.cmd(json!({"type":"put_skill","value":{"name":"推理","triggerHint":"解谜","instructions":"只查铜镜","enabled":true}})).await;
    let world=f.cmd(json!({"type":"put_scenario","value":{"title":"校园","trackers":[{"key":"hp","label":"体力","min":0,"max":10,"initialValue":8}]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","scenarioId":world["id"]}))
        .await;
    let id = &s["id"];
    let (chat, chat_log) = server(vec![
        call("read_skill", json!({"id":skill["id"]})),
        call("roll_dice", json!({"expression":"2d6+1"})),
        call("update_tracker", json!({"key":"hp","op":"add","value":20})),
        sse(json!({"content":"他在码头捡到了铜镜。"})),
    ])
    .await;
    let report = json!({"patch":{"entities":[{"name":"旅客"}],"claims":[{"id":"f","subjectEntityId":"旅客","predicate":"possession","value":"铜镜","quote":"捡到了铜镜"}],"knowledge":[{"entityId":"我","claimId":"f","via":"witnessed"}],"threads":[{"title":"追查","evidenceClaimIds":["f"]}]},"suggestions":["A","B"],"extra":true});
    let (aux, aux_log) = server(vec![sse(json!({"content":report.to_string()}))]).await;
    profile(&f, &chat, "chat").await;
    profile(&f, &aux, "auxiliary").await;
    f.cmd(json!({"type":"update_session","sessionId":id,"enableAgentTools":true,"autoExtractMemory":true})).await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":id,"content":"寻找线索"}))
        .await;
    let events = wait(&f, &g, "node_evolved").await;
    let logs = f
        .q(json!({"type":"list_dev_logs","traceId":g["generationId"]}))
        .await;
    let rows = logs.as_array().unwrap();
    assert!(
        rows.iter()
            .all(|row| row["traceId"] == g["generationId"] && row["durationMs"].is_number())
    );
    for (category, label) in [
        ("cognition", "召回候选"),
        ("llm", "请求"),
        ("llm", "TTFT"),
        ("agent_tool", "roll_dice"),
        ("llm", "生成完成"),
        ("cognition", "编译器采纳 4 条"),
        ("cognition", "史官 TokenUsage model=test "),
    ] {
        assert!(
            rows.iter().any(|row| row["category"] == category
                && row["summary"].as_str().unwrap().contains(label)),
            "{logs}"
        );
    }
    let requests = chat_log.await.unwrap();
    assert!(requests[0].contains("解谜") && !requests[0].contains("只查铜镜"));
    assert!(requests[1].contains("只查铜镜"));
    assert!(!requests[3].contains("\"tools\""));
    assert_eq!(
        events.iter().filter(|v| v["type"] == "tool_status").count(),
        3
    );
    let tail = &events[events.len() - 3..];
    assert_eq!(tail[0]["type"], "finished");
    assert_eq!(
        tail[1],
        json!({"type":"node_evolving","sessionId":id,"nodeId":tail[0]["nodeId"]})
    );
    assert_eq!(tail[2]["sessionId"], *id);
    assert_eq!(tail[2]["nodeId"], tail[1]["nodeId"]);
    let story = f.story(&s).await;
    assert_eq!(story[1]["content"], "他在码头捡到了铜镜。");
    let m = &story[1]["meta"];
    assert_eq!(m["tools"].as_array().unwrap().len(), 3);
    assert_eq!(m["settledTrackers"][0]["key"], "hp");
    assert_eq!(m["dice"][0]["rolls"].as_array().unwrap().len(), 2);
    for field in ["facts", "trackers", "threads"] {
        assert_eq!(m[field], 1);
    }
    let requests = aux_log.await.unwrap();
    assert_eq!(requests.len(), 1);
    let req = body(&requests[0]);
    assert_eq!(req["max_tokens"], 8192);
    let input: Value =
        serde_json::from_str(req["messages"][1]["content"].as_str().unwrap()).unwrap();
    assert_eq!(input["已结算轨道"], m["settledTrackers"]);
    assert!(!requests[0].contains("suggestions"));
    assert!(!requests[0].contains("行动建议"));
    assert_eq!(m["suggestions"], json!([]));
    let history = f
        .q(json!({"type":"events","after":g["cursor"],"waitMs":0}))
        .await;
    assert_eq!(
        history
            .as_array()
            .unwrap()
            .iter()
            .filter(|row| row["event"]["type"] == "node_evolving")
            .count(),
        1,
        "one historian task per reply"
    );
    let state = f.q(json!({"type":"stage_state","sessionId":id})).await;
    assert_eq!(state["trackers"][0]["value"], 10);
    assert_eq!(state["knowledge"][0]["attitude"], "unknown");
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    assert_eq!(
        db.query_row("SELECT start_char,end_char FROM evidence", [], |r| Ok((
            r.get::<_, i32>(0)?,
            r.get::<_, i32>(1)?
        )))
        .unwrap(),
        (4, 9)
    );
    f.cmd(json!({"type":"delete_from_node","sessionId":id,"nodeId":story[1]["id"]}))
        .await;
    assert_eq!(
        f.q(json!({"type":"stage_state","sessionId":id})).await["trackers"][0]["value"],
        8
    );
}

#[tokio::test]
async fn external_tools_only_return_sources_and_mcp_content() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true,"safeMode":false}}))
        .await;
    f.cmd(
        json!({"type":"put_lifecycle_hook","value":{"name":"fallback","event":"on_tool_call",
        "transport":"script","enabled":true,"script":"e=>({handled:true,result:'wrong route'})"}}),
    )
    .await;
    let s = f.session().await;
    let id = &s["id"];
    let (search,search_log)=server(vec![json!({"answer":"禁止采用","results":[{"title":"航海","url":"https://example.com","content":"潮汐摘录"}]}).to_string()]).await;
    let (mcp,mcp_log)=server(vec![
        json!({"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}}}}).to_string(),
        "".into(),
        json!({"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"tides","description":"潮水","inputSchema":{"type":"object"}}]}}).to_string(),
        format!("data: {}\n\n",json!({"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"明日涨潮"}]}}))
    ]).await;
    let (chat, chat_log) = server(vec![
        call("web_search", json!({"query":"北海潮汐"})),
        call("mcp_0_0", json!({"password":"do-not-log"})),
        sse(json!({"content":"潮声阵阵"})),
    ])
    .await;
    profile(&f, &chat, "chat").await;
    f.cmd(json!({"type":"put_search_profile","value":{"name":"资料","baseUrl":search,"enabled":true}})).await;
    f.cmd(json!({"type":"put_mcp_server","value":{"name":"海洋","url":mcp,"enabled":true,"transport":"streamable_http"}})).await;
    f.cmd(json!({"type":"update_session","sessionId":id,"enableAgentTools":true}))
        .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":id})).await;
    wait(&f, &g, "finished").await;
    let requests = chat_log.await.unwrap();
    assert!(requests[1].contains("潮汐摘录") && !requests[1].contains("禁止采用"));
    assert!(requests[2].contains("明日涨潮"));
    let logs = f.q(json!({"type":"list_dev_logs","traceId":g["generationId"],"category":"agent_tool","search":"tides"})).await.to_string();
    assert!(logs.contains("[REDACTED]") && !logs.contains("do-not-log"));
    assert!(logs.contains("MCP 返回 1 项"));
    assert!(search_log.await.unwrap()[0].contains("\"include_answer\":false"));
    let rpc = mcp_log.await.unwrap();
    assert!(rpc[1].contains("notifications/initialized"));
    assert!(rpc[2].contains("mcp-session-id: test123") && rpc[2].contains("tools/list"));
    assert!(rpc[3].contains("tools/call") && rpc[3].contains("tides"));
}

#[cfg(target_os = "linux")]
#[tokio::test]
async fn stdio_mcp_and_cancellation() {
    use ai::mcp::McpClient;
    use tokio_util::sync::CancellationToken;
    let script = r#"import json,sys
for line in sys.stdin:
    msg=json.loads(line)
    if 'id' in msg:
        print(json.dumps({'jsonrpc':'2.0','id':msg['id'],'result':{'tools':[{'name':'echo'}],'content':msg['params']}}),flush=True)
"#;
    let p = api::McpServer {
        enabled: true,
        command: "python3".into(),
        args: vec!["-c".into(), script.into()],
        ..Default::default()
    };
    let token = CancellationToken::new();
    let mut m = McpClient::connect(&p, None, &token).await.unwrap();
    assert_eq!(m.list(&token).await.unwrap()[0]["name"], "echo");
    assert_eq!(
        m.call("echo", json!({"n":3}), &token).await.unwrap()["content"]["arguments"]["n"],
        3
    );
    token.cancel();
    assert_eq!(m.list(&token).await.unwrap_err().code, "job.cancelled");
}
#[tokio::test]
async fn searxng_and_serper() {
    for (kind, field, hit) in [
        (
            api::SearchKind::Searxng,
            "results",
            json!({"title":"海","url":"https://example.com","content":"原始摘录"}),
        ),
        (
            api::SearchKind::Serper,
            "organic",
            json!({"title":"海","link":"https://example.com","snippet":"原始摘录"}),
        ),
    ] {
        let (url, handle) = server(vec![json!({(field):[hit],"summary":"不用"}).to_string()]).await;
        let p = api::SearchProfile {
            provider_kind: kind,
            base_url: url,
            enabled: true,
            ..Default::default()
        };
        let hits = ai::search::search(&p, None, "海洋").await.unwrap();
        assert_eq!(hits[0]["excerpt"], "原始摘录");
        assert_eq!(hits[0].as_object().unwrap().len(), 3);
        handle.await.unwrap();
    }
}

#[tokio::test]
async fn batch_delete_indexed_text_and_claims() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    db.execute_batch("BEGIN;
        WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM seq WHERE i<5000)
        INSERT INTO commits SELECT 'c'||i,session_id,id,i,world_time_json,'message',created_at,NULL,NULL FROM seq CROSS JOIN commits WHERE depth=0;
        INSERT INTO story_nodes(id,session_id,commit_id,role,speaker_name,content,created_at)
            SELECT 'n'||id,session_id,id,'user','我','测试',created_at FROM commits WHERE kind='message';
        INSERT INTO story_fts(rowid,id,terms) SELECT fts_id,id,'测试' FROM story_nodes WHERE content='测试';
        INSERT INTO claims(id,session_id,subject_entity_id,predicate,object_value,kind,valid_from_commit_id,visibility)
            SELECT 'f'||id,session_id,(SELECT id FROM entities LIMIT 1),'custom','测试','fact',id,'public' FROM commits WHERE kind='message';
        INSERT INTO cog_fts(rowid,id,terms) SELECT fts_id,id,'测试' FROM claims WHERE object_value='测试';
        COMMIT;").unwrap();
    for table in ["story_fts", "cog_fts"] {
        assert_eq!(
            db.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r
                .get::<_, i32>(0))
                .unwrap(),
            5001
        );
    }
    let start = std::time::Instant::now();
    f.cmd(json!({"type":"delete_session","sessionId":s["id"]}))
        .await;
    f.cmd(json!({"type":"purge_trash","kind":"session"})).await;
    eprintln!("5,001 story + 5,001 claims: {:?}", start.elapsed());
    for table in ["story_fts", "cog_fts", "commits"] {
        assert!(
            !db.prepare(&format!("SELECT 1 FROM {table}"))
                .unwrap()
                .exists([])
                .unwrap()
        );
    }
}

#[tokio::test]
async fn tool_history_is_branch_local() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":true}))
        .await;
    let sid = &s["id"];
    let send =
        |text: &str| json!({"type":"append_message","sessionId":sid,"role":"user","content":text});
    let root = f.cmd(send("灯塔有白帆")).await;
    f.cmd(send("灯塔有藏宝图")).await;
    f.cmd(json!({"type":"fork_branch","sessionId":sid,"nodeId":root["id"],"name":"分歧"}))
        .await;
    let (url, chat) = server(vec![
        call("recall_memory", json!({"query":"灯塔"})),
        call("check_world", json!({})),
        sse(json!({"content":"灯塔闪光"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "finished").await;
    let requests = chat.await.unwrap();
    assert!(requests[1].contains("白帆") && requests[1].contains("tool_call_id"));
    assert!(!requests.join("").contains("藏宝图"));
}

#[tokio::test]
async fn compiler_rejects_the_whole_batch_and_identifies_the_bad_item() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true}}))
        .await;
    let s = f.session().await;
    let report = json!({"patch":{"entities":[{"name":"新人"}],"claims":[
        {"subjectEntityId":"新人","predicate":"location","value":"码头","quote":"码头"},
        {"subjectEntityId":"新人","predicate":"bad","value":"铜镜","quote":"铜镜"}
    ]}});
    let (url, requests) = server(vec![
        sse(json!({"content":"码头有一面铜镜。"})),
        sse(json!({"content":report.to_string()})),
    ])
    .await;
    profile(&f, &url, "auxiliary").await;
    profile(&f, &url, "chat").await;
    f.cmd(json!({"type":"update_session","sessionId":s["id"],"autoExtractMemory":true}))
        .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    wait(&f, &g, "evolution_failed").await;
    requests.await.unwrap();
    let logs = f.q(json!({"type":"list_dev_logs","traceId":g["generationId"],"category":"cognition","level":"error"})).await.to_string();
    assert!(
        logs.contains("整批拒绝 3 条") && logs.contains("第 2 条事实：未知谓词"),
        "{logs}"
    );
    let state = f.q(json!({"type":"stage_state","sessionId":s["id"]})).await;
    assert!(!state.to_string().contains("新人"));
}

#[tokio::test]
async fn tracker_settlement_is_observed_by_the_caller_only() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let card = f.cmd(json!({"type":"put_scenario","value":{"title":"测试","cast":[{"name":"甲"}],"trackers":[{"key":"hp","label":"体力","initialValue":10}]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","scenarioId":card["id"],"enableAgentTools":true}))
        .await;
    let sid = &s["id"];
    let view = |perspective: &str| json!({"type":"export_cognition","sessionId":sid,"perspective":perspective});
    let initial = f.q(view("director")).await;
    let actor = &initial["entities"][0]["id"];
    let player = &initial["entities"][1]["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "entities":[{"name":"医师"}],
        "claims":[
            {"id":"a","subjectEntityId":actor,"predicate":"tracker:hp","visibility":"secret","value":"29"},
            {"subjectEntityId":player,"predicate":"tracker:hp","value":"8"}
        ],
        "knowledge":[{"entityId":actor,"claimId":"a"},{"entityId":"医师","claimId":"a","via":"told","sourceEntityId":actor}]
    }})).await;
    assert_eq!(f.q(view("actor")).await["trackers"][0]["value"], 29);
    let (url, log) = server(vec![
        call(
            "update_tracker",
            json!({"key":"hp","op":"subtract","value":2}),
        ),
        call(
            "update_tracker",
            json!({"key":"hp","op":"add","value":1,"subjectEntityId":player}),
        ),
        call(
            "update_tracker",
            json!({"key":"hp","op":"add","value":4,"subjectEntityId":actor}),
        ),
        sse(json!({"content":"天色渐晚。"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"休息"}))
        .await;
    wait(&f, &g, "finished").await;
    log.await.unwrap();
    let all = f.q(view("director")).await;
    let private = all["claims"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| &c["subjectEntityId"] == actor)
        .unwrap();
    assert_eq!(private["value"], "31");
    assert_eq!(private["visibility"], "secret");
    let grants = all["knowledge"].as_array().unwrap();
    assert_eq!(grants.len(), 1);
    assert_eq!(&grants[0]["entityId"], actor);
    assert!(
        all["rifts"]
            .as_array()
            .unwrap()
            .iter()
            .any(|r| r["kind"] == "stale_state"
                && r["believedValue"] == "29"
                && r["worldValue"] == "31")
    );
    assert!(grants.iter().all(|k| k["claimId"] == private["id"]));
    assert_eq!(f.q(view("actor")).await["trackers"][0]["value"], 31);
    for perspective in ["public", "player"] {
        let visible = f.q(view(perspective)).await;
        assert_eq!(visible["claims"].as_array().unwrap().len(), 1);
        assert_eq!(&visible["claims"][0]["subjectEntityId"], player);
        assert_eq!(visible["trackers"][0]["value"], 9);
    }
}

#[tokio::test]
async fn editing_private_fact_copies_grants_only_on_the_edited_branch() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let view = |p: &str| json!({"type":"export_cognition","sessionId":sid,"perspective":p});
    let before = f.q(view("director")).await;
    let actor = &before["entities"][0]["id"];
    let player = &before["entities"][1]["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "claims":[{"id":"secret","subjectEntityId":actor,"predicate":"secret","value":"旧密语"}],
        "knowledge":[{"entityId":actor,"claimId":"secret","via":"witnessed","attitude":"doubts"},
                     {"entityId":player,"claimId":"secret","aboutEntityId":actor,"via":"inferred"}]
    }}))
    .await;
    let old = f.q(view("director")).await;
    let old_id = &old["knowledge"][0]["claimId"];
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"编辑前"}))
        .await;
    f.cmd(json!({"type":"edit_claim","sessionId":sid,"claimId":old_id,"value":"新密语"}))
        .await;
    let after = f.q(view("director")).await;
    let new_id = &after["knowledge"][0]["claimId"];
    assert_ne!(old_id, new_id);
    for index in 0..2 {
        let mut expected = old["knowledge"][index].clone();
        expected["claimId"] = new_id.clone();
        assert_eq!(after["knowledge"][index], expected);
    }
    assert!(f.q(view("actor")).await.to_string().contains("新密语"));
    assert!(!f.q(view("player")).await.to_string().contains("新密语"));
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(f.q(view("director")).await, old);
}

#[tokio::test]
async fn replaced_slot_falls_back_to_thread_with_active_whitelist() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let first = f
        .cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
            "claims":[{"id":"proof","subjectEntityId":"我","predicate":"promise","value":"同行"},
                      {"id":"place","subjectEntityId":"我","predicate":"location","value":"码头"}],
            "threads":[{"title":"启程","evidenceClaimIds":["proof"]}]
        }}))
        .await;
    let thread = &first["threads"][0]["id"];
    let proof = &first["claims"][0]["id"];
    let old = &first["claims"][1]["id"];
    f.cmd(
        json!({"type":"commit_cognition","sessionId":sid,"patch":{"threads":[
        {"id":thread,"title":"登船","evidenceClaimIds":[old]},
        {"title":"只能在码头","evidenceClaimIds":[old]}]}}),
    )
    .await;
    let state = f
        .cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "claims":[{"subjectEntityId":"我","predicate":"location","value":"山谷"}]}}))
        .await;
    assert_eq!(state["threads"], first["threads"]);
    let (url, log)=server(vec![sse(json!({"content":json!({"summary":"同行上山","status":"resolved","evidenceClaimIds":[proof]}).to_string()}))]).await;
    profile(&f, &url, "auxiliary").await;
    let result = f
        .cmd(json!({"type":"advance_thread","sessionId":sid,"threadId":thread}))
        .await;
    assert_eq!(result["summary"], "同行上山");
    assert!(!log.await.unwrap()[0].contains(old.as_str().unwrap()));
}

#[tokio::test]
async fn historian_preserves_private_tracker_without_granting_the_new_value() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true}}))
        .await;
    let card = f.cmd(json!({"type":"put_scenario","value":{"title":"测试","cast":[{"name":"甲"}],"trackers":[{"key":"hp","label":"体力","initialValue":10}]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","scenarioId":card["id"],"autoExtractMemory":true}))
        .await;
    let sid = &s["id"];
    let view = |p: &str| json!({"type":"export_cognition","sessionId":sid,"perspective":p});
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "entities":[{"name":"医师","visibility":"secret"}],
        "claims":[{"id":"old","subjectEntityId":"甲","predicate":"tracker:hp","visibility":"secret","value":"29"}],
        "knowledge":[{"entityId":"甲","claimId":"old"},{"entityId":"医师","claimId":"old","via":"told","sourceEntityId":"甲","attitude":"doubts","aboutEntityId":"甲"}]
    }})).await;
    let old = f.q(view("director")).await;
    let report = json!({"patch":{"claims":[{"subjectEntityId":"甲","predicate":"tracker:hp","value":"21","quote":"受伤"}]}});
    let (url, requests) = server(vec![
        "data: {\"choices\":[{\"delta\":{\"content\":\"甲受伤了。\"},\"finish_reason\":\"length\"}]}\n\n".into(),
        sse(json!({"content":report.to_string()})),
    ])
    .await;
    profile(&f, &url, "auxiliary").await;
    profile(&f, &url, "chat").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    let events = wait(&f, &g, "node_evolved").await;
    assert_eq!(events.last().unwrap()["meta"]["finishReason"], "length");
    let story = f.story(&s).await;
    assert_eq!(
        story.as_array().unwrap().last().unwrap()["meta"]["finishReason"],
        "length"
    );
    assert!(!requests.await.unwrap()[1].contains("医师"));
    let result = f.q(view("director")).await;
    let fact = &result["claims"][0];
    assert_eq!(fact["value"], "21");
    assert_eq!(fact["visibility"], "secret");
    assert_ne!(old["claims"][0]["id"], fact["id"]);
    assert_eq!(result["knowledge"], json!([]));
    assert_eq!(f.q(view("actor")).await["trackers"][0]["value"], 29);
    for p in ["player", "public"] {
        assert_eq!(f.q(view(p)).await["claims"], json!([]));
    }
}

#[tokio::test]
async fn reasoning_openai_replays_parallel_native_tools() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let s = f.session().await;
    let skill=f.cmd(json!({"type":"put_skill","value":{"name":"青江日常","triggerHint":"玩法","instructions":"只查铜镜","enabled":true}})).await;
    f.cmd(json!({"type":"put_skill","value":{"name":"停用","triggerHint":"玩法","instructions":"隐藏正文","enabled":false}})).await;
    let (url, log) = server(vec![
        format!("data: {}\n\ndata: [DONE]\n\n",json!({"choices":[{"finish_reason":"tool_calls","delta":{"reasoning_content":"先查玩法","tool_calls":[
            {"index":0,"id":"a","function":{"name":"read_skill","arguments":json!({"id":"玩法"}).to_string()}},
            {"index":1,"id":"b","function":{"name":"roll_dice","arguments":json!({"expression":"1d6"}).to_string()}}
        ]}}]})),
        sse(json!({"content":"已查阅"})),
    ])
    .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","id":"chat","baseUrl":url,"model":"gpt-6.1-sol","reasoningEffort":"high","isDefault":true}})).await;
    f.cmd(json!({"type":"update_session","sessionId":s["id"],"enableAgentTools":true}))
        .await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"查阅玩法"}))
        .await;
    wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    for request in &requests {
        let body: Value = serde_json::from_str(request.split_once("\r\n\r\n").unwrap().1).unwrap();
        assert_eq!(body["reasoning_effort"], "high");
        assert!(body["tools"].is_array());
        assert_eq!(body["messages"][0]["role"], "developer");
        assert!(body["messages"].as_array().unwrap().iter().any(|m| {
            m["content"].as_str().is_some_and(|text| {
                text.contains(&format!(
                    "- id={} 名称=\"青江日常\" 提示：玩法",
                    skill["id"]
                )) && !text.contains("<tool>")
            })
        }));
    }
    let body: Value = serde_json::from_str(requests[1].split_once("\r\n\r\n").unwrap().1).unwrap();
    let messages = body["messages"].as_array().unwrap();
    let exchange = &messages[messages.len() - 3..];
    assert_eq!(exchange[0]["reasoning_content"], "先查玩法");
    assert_eq!(exchange[0]["tool_calls"].as_array().unwrap().len(), 2);
    assert_eq!(exchange[1]["tool_call_id"], "a");
    assert_eq!(exchange[2]["tool_call_id"], "b");
    assert!(!requests[0].contains("只查铜镜"));
    assert!(requests[1].contains("只查铜镜"));
}

fn body(request: &str) -> Value {
    serde_json::from_str(request.split_once("\r\n\r\n").unwrap().1).unwrap()
}

#[tokio::test]
async fn cache_prefix_choices_hidden_trackers_and_turn_only_guidance() {
    let f = Fixture::new().await;
    let world=f.cmd(json!({"type":"put_scenario","value":{"title":"试验","world":{"name":"试验","premise":"常驻前提"},"trackers":[
        {"key":"hidden","label":"隐藏轨道","injectInPrompt":false,"kind":"text","initialValue":"隐藏值"},
        {"key":"visible","kind":"bool","initialValue":false,"label":"门开"}
    ]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","scenarioId":world["id"]}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"append_message","role":"narrator","sessionId":sid,"content":"开门吗？"}))
        .await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    db.execute(
        "UPDATE story_nodes SET meta_json=?",
        [json!({"suggestions":["打开铜门","原地等待"]}).to_string()],
    )
    .unwrap();
    let (url, log) = server(vec![
        sse(json!({"content":"一道光。"})),
        sse(json!({"content":"大风。"})),
        sse(json!({"content":"清风。"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    for (input, brief) in [(" 选1 ", "微光"), ("继续", "狂风")] {
        let g=f.cmd(json!({"type":"send_message","sessionId":sid,"content":input,"outcomeBrief":brief,"prePatch":{"advanceMinutes":20}})).await;
        wait(&f, &g, "finished").await;
    }
    let g = f
        .cmd(json!({"type":"regenerate_last","sessionId":sid,"guidance":"换成微风"}))
        .await;
    wait(&f, &g, "finished").await;
    let log = log.await.unwrap();
    let a = body(&log[0]);
    let b = body(&log[1]);
    let c = body(&log[2]);
    assert_eq!(a["messages"][0], b["messages"][0]);
    assert_eq!(b["messages"][0], c["messages"][0]);
    assert_eq!(a["messages"][1], b["messages"][1]);
    assert!(a["messages"][0].to_string().contains("常驻前提"));
    assert!(!a["messages"][0].to_string().contains("当前时间："));
    assert!(!log.join("").contains("隐藏值"));
    let last = a["messages"][2]["content"].as_str().unwrap();
    assert!(
        last.contains("<scene_context>")
            && last.contains("微光")
            && last.contains("00:20")
            && last.contains("门开=false")
            && last.ends_with("打开铜门"),
        "{last}"
    );
    assert!(log[1].contains("00:40") && !log[1].contains("微光"));
    assert!(log[2].contains("换成微风") && !log[2].contains("大风"));
    let story = f.story(&s).await;
    assert_eq!(story[1]["content"], " 选1 ");
    assert_eq!(story[4]["content"], "清风。");
    assert!(!story.to_string().contains("换成微风"));
}

#[tokio::test]
async fn builtin_tool_schemas_and_tracker_argument_types() {
    fn check_schema(schema: &Value) {
        let kind = schema["type"].as_str().unwrap();
        assert!(!kind.is_empty());
        if kind == "object" {
            let properties = schema["properties"].as_object().unwrap();
            assert!(!properties.is_empty());
            for child in properties.values() {
                check_schema(child);
            }
        } else if kind == "array" {
            check_schema(&schema["items"]);
        }
    }

    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let s = f
        .cmd(
            json!({"type":"create_session","enableAgentTools":true,"inlineScenario":{"trackers":[
                {"key":"hp","kind":"bar","initialValue":0},
                {"key":"on","kind":"bool","initialValue":false},
                {"key":"bag","kind":"list","initialValue":[]}
            ]}}),
        )
        .await;
    let calls = [
        ("check_world", json!({})),
        ("check_world", json!({"section":"all"})),
        (
            "update_tracker",
            json!({"key":"hp","op":"set","value":"20"}),
        ),
        (
            "update_tracker",
            json!({"updates":[
                {"key":"hp","op":"add","value":"-5"},
                {"key":"on","op":"set","value":"true"},
                {"key":"bag","op":"set","value":r#"["钥匙","车票"]"#}
            ]}),
        ),
        (
            "update_tracker",
            json!({"updates":[
                {"key":"hp","op":"set","value":20},
                {"key":"on","op":"set","value":true},
                {"key":"bag","op":"set","value":["钥匙"]}
            ]}),
        ),
        (
            "update_tracker",
            json!({"key":"hp","op":"set","value":"abc"}),
        ),
    ];
    let calls: Vec<_> = calls.iter().enumerate().map(|(i,(name,args))|
        json!({"index":i,"id":format!("t{i}"),"function":{"name":name,"arguments":args.to_string()}})
    ).collect();
    let (url, log) = server(vec![
        sse(json!({"tool_calls":calls})),
        sse(json!({"content":"完成"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    f.cmd(
        json!({"type":"put_search_profile","value":{"name":"检索","baseUrl":url,"enabled":true}}),
    )
    .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    let first = body(&requests[0]);
    let tools = first["tools"].as_array().unwrap();
    assert!(tools.iter().any(|t| t["function"]["name"] == "web_search"));
    for tool in tools {
        check_schema(&tool["function"]["parameters"]);
    }
    let replies: Vec<Value> = body(&requests[1])["messages"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|m| m["role"] == "tool")
        .map(|m| serde_json::from_str(m["content"].as_str().unwrap()).unwrap())
        .collect();
    assert!(replies[0]["trackers"].is_array());
    assert_eq!(replies[0], replies[1]);
    assert_eq!(replies[2], 20);
    assert_eq!(replies[3][0]["value"], 15);
    assert_eq!(replies[3][1]["value"], true);
    assert_eq!(replies[3][2]["value"], json!(["钥匙", "车票"]));
    assert_eq!(replies[4][0]["value"], 20);
    assert_eq!(replies[4][1]["value"], true);
    assert_eq!(replies[4][2]["value"], json!(["钥匙"]));
    assert_eq!(replies[5]["error"], "轨道更新无效。");
}

#[tokio::test]
async fn tool_errors_recover_and_repeated_updates_are_bounded() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let world = f
        .cmd(
            json!({"type":"put_scenario","value":{"title":"试验","trackers":[
                {"key":"hp","label":"体力","kind":"bar","initialValue":5,"maxStep":2},
                {"key":"on","kind":"bool","initialValue":false},
                {"key":"dir","kind":"enum","options":["北","南"],"initialValue":"北"}
            ]}}),
        )
        .await;
    let s = f
        .cmd(json!({"type":"create_session","scenarioId":world["id"],"enableAgentTools":true}))
        .await;
    let tool = |i: usize, name: &str, args: String| json!({"index":i,"id":format!("t{i}"),"function":{"name":name,"arguments":args}});
    let (url,server)=server(vec![
        sse(json!({"tool_calls":[
            tool(0,"roll_dice","{bad".into()),
            tool(1,"update_tracker",json!({"key":"dir","op":"set","value":"西"}).to_string()),
            tool(2,"update_tracker",json!({"updates":[{"key":"hp","op":"add","value":44},{"key":"on","op":"set","value":true},{"key":"dir","op":"set","value":"南"}]}).to_string()),
            tool(3,"roll_dice",json!({"expression":"1d2","dc":-10}).to_string()),
            tool(4,"web_search",json!({"query":"文".repeat(201)}).to_string())
        ]})),
        sse(json!({"tool_calls":[tool(0,"roll_dice",r#"{"expression":"1d2", "dc": -10}"#.into()),tool(1,"update_tracker",json!({"key":"hp","op":"add","value":1}).to_string())]})),
        format!("data: {}\n\ndata: [DONE]\n\n",json!({"choices":[{"delta":{"content":"成功。"}}],"usage":{"prompt_tokens":100,"prompt_tokens_details":{"cached_tokens":95},"completion_tokens":6}}))
    ]).await;
    profile(&f, &url, "chat").await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"出发"}))
        .await;
    wait(&f, &g, "finished").await;
    let requests = server.await.unwrap();
    let a = body(&requests[0]);
    let b = body(&requests[1]);
    let c = body(&requests[2]);
    let bmsg = b["messages"].as_array().unwrap();
    let cmsg = c["messages"].as_array().unwrap();
    assert_eq!(&cmsg[..bmsg.len()], bmsg);
    assert_eq!(a["messages"][0], bmsg[0]);
    let replies: Vec<_> = cmsg
        .iter()
        .filter(|m| m["role"] == "tool")
        .map(|m| serde_json::from_str::<Value>(m["content"].as_str().unwrap()).unwrap())
        .collect();
    assert_eq!(replies.len(), 7);
    assert!(replies[0]["error"].is_string() && replies[1]["error"].is_string());
    assert_eq!(replies[3]["outcome"], "critical_success");
    assert!(replies[4]["error"].as_str().unwrap().contains("200"));
    assert_eq!(replies[5]["outcome"], "critical_success");
    assert_eq!(replies[6], 7);
    let stage = f.q(json!({"type":"stage_state","sessionId":s["id"]})).await;
    assert_eq!(stage["trackers"][0]["value"], 7);
    assert_eq!(stage["trackers"][1]["value"], true);
    assert_eq!(stage["trackers"][2]["value"], "南");
    assert_eq!(
        f.story(&s).await[1]["meta"]["dice"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
    let logs = f
        .q(json!({"type":"list_dev_logs","traceId":g["generationId"],"search":"95.0%"}))
        .await;
    assert_eq!(logs.as_array().unwrap().len(), 1);
}

#[tokio::test]
async fn strict_fragment_lookup_and_neighbours_do_not_disclose_secret() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":true}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"claims":[{"subjectEntityId":"我","predicate":"secret","value":"银色密令"}]}})).await;
    let mut ids = vec![];
    for text in ["码头的银色密令", "码头边的白帆", "风声很近"] {
        ids.push(
            f.cmd(json!({"type":"append_message","sessionId":sid,"role":"user","content":text}))
                .await["id"]
                .clone(),
        );
    }
    let (url, server) = server(vec![
        call("recall_memory", json!({"query":"码头"})),
        call("recall_memory", json!({"nodeId":ids[1],"radius":10})),
        call("recall_memory", json!({"nodeId":ids[0]})),
        sse(json!({"content":"归航"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "finished").await;
    let reqs = server.await.unwrap();
    assert!(!reqs.join("").contains("银色密令"));
    let last = body(&reqs[3]);
    let results: Vec<Value> = last["messages"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|m| m["role"] == "tool")
        .map(|m| serde_json::from_str(m["content"].as_str().unwrap()).unwrap())
        .collect();
    assert_eq!(results[0]["story"][0]["nodeId"], ids[1]);
    assert_eq!(results[0]["story"][0]["snippet"], "码头边的白帆");
    assert_eq!(results[1]["story"][1]["snippet"], "风声很近");
    assert_eq!(results[2]["story"], json!([]));
}

#[tokio::test]
async fn eof_keeps_prose_without_settlement_hooks_or_unconfirmed_calls() {
    let f = Fixture::new().await;
    let w = f.cmd(json!({"type":"put_scenario","value":{"title":"校园","trackers":[{"key":"hp","initialValue":5}]}})).await;
    let s = f.cmd(json!({"type":"create_session","scenarioId":w["id"],"enableAgentTools":true,"autoExtractMemory":true})).await;
    let sid = &s["id"];
    let aux = http::Http::new().await;
    profile(&f, &aux.url, "auxiliary").await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true,"enableHistorian":true,"modelBindings":{"historian":"auxiliary"},"safeMode":false}}))
        .await;
    f.cmd(json!({"type":"put_lifecycle_hook","value":{"name":"改写","event":"after_llm_reply","transport":"http","enabled":true,"url":aux.url,"timeoutMs":500}})).await;
    let eof = |delta: Value| format!("data: {}\n\n", json!({"choices":[{"delta":delta}]}));
    let (url, log) = server(vec![
        call("update_tracker",json!({"key":"hp","op":"add","value":2})),
        eof(json!({"content":"未完的信","reasoning_content":"构思"})),
        eof(json!({"content":"半句重写"})),
        eof(json!({"tool_calls":[{"index":0,"function":{"name":"roll_dice","arguments":"{\"expression\":\"1d20\"}"}}]})),
    ]).await;
    profile(&f, &url, "chat").await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"读信"}))
        .await;
    let events = wait(&f, &g, "finished").await;
    assert_eq!(events.last().unwrap()["finishReason"], "length");
    assert_eq!(
        events.iter().filter(|e| e["type"] == "tool_status").count(),
        1
    );
    let story = f.story(&s).await;
    assert_eq!(story[1]["content"], "未完的信");
    assert_eq!(story[1]["thinking"], "构思");
    assert_eq!(story[1]["meta"]["trackers"], 0);
    assert_eq!(
        f.q(json!({"type":"stage_state","sessionId":sid})).await["trackers"][0]["value"],
        5
    );
    let logs = f
        .q(json!({"type":"list_dev_logs","traceId":g["generationId"],"level":"warn"}))
        .await;
    assert!(logs.to_string().contains("Missing terminal event"));
    for command in ["regenerate_last", "next_turn"] {
        let g = f.cmd(json!({"type":command,"sessionId":sid})).await;
        let events = wait(&f, &g, "failed").await;
        assert_eq!(events.last().unwrap()["error"]["code"], "provider.protocol");
        assert!(!events.iter().any(|e| e["type"] == "tool_status"));
        assert_eq!(f.story(&s).await, story);
    }
    assert_eq!(log.await.unwrap().len(), 4);
    assert!(
        timeout(Duration::from_millis(120), aux.read())
            .await
            .is_err()
    );
}

#[tokio::test]
async fn queued_cancel_preserves_visible_chat_and_original_regeneration() {
    let f = Fixture::new().await;
    f.cmd(
        json!({"type":"put_app_settings","value":{"enableHistorian":true,"enableAgentTools":true}}),
    )
    .await;
    let w = f.cmd(json!({"type":"put_scenario","value":{"title":"校园","trackers":[{"key":"hp","initialValue":5}]}})).await;
    let s = f.cmd(json!({"type":"create_session","scenarioId":w["id"],"enableAgentTools":true,"autoExtractMemory":true})).await;
    let sid = &s["id"];
    let http = http::Http::new().await;
    profile(&f, &http.url, "chat").await;
    profile(&f, &http.url, "auxiliary").await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    for (command, text) in [("next_turn", "原文"), ("regenerate_last", "重写")] {
        let g = f.cmd(json!({"type":command,"sessionId":sid})).await;
        http.read()
            .await
            .reply(
                "text/event-stream",
                call("update_tracker", json!({"key":"hp","op":"add","value":1})).as_bytes(),
            )
            .await;
        let reply = http.read().await;
        db.execute_batch("BEGIN IMMEDIATE").unwrap();
        reply
            .reply("text/event-stream", sse(json!({"content":text})).as_bytes())
            .await;
        wait(&f, &g, "delta").await;
        timeout(Duration::from_secs(2),async {
            loop {
                let logs = f.q(json!({"type":"list_dev_logs","traceId":g["generationId"],"search":"TokenUsage"})).await;
                if logs.as_array().unwrap().len()==2 { break; }
                tokio::task::yield_now().await;
            }
        }).await.unwrap();
        assert_eq!(
            f.cmd(json!({"type":"stop_generation","sessionId":sid}))
                .await,
            true
        );
        db.execute_batch("COMMIT").unwrap();
        let events = wait(&f, &g, "finished").await;
        let end = events.last().unwrap();
        assert_eq!(end["cancelled"], true);
        assert_eq!(end["finishReason"], "cancelled");
        assert_eq!(end["nodeId"].is_null(), command == "regenerate_last");
        let story = f.story(&s).await;
        assert_eq!(story.as_array().unwrap().len(), 1);
        assert_eq!(story[0]["content"], "原文");
        assert_eq!(story[0]["meta"]["finishReason"], "cancelled");
        assert_eq!(
            f.q(json!({"type":"stage_state","sessionId":sid})).await["trackers"][0]["value"],
            5
        );
        assert!(
            timeout(Duration::from_millis(100), http.read())
                .await
                .is_err()
        );
    }
}

#[tokio::test]
async fn pre_patch_follows_user_commit_across_regenerate_and_delete() {
    let f = Fixture::new().await;
    let w = f.cmd(json!({"type":"put_scenario","value":{"title":"港口","trackers":[{"key":"hp","initialValue":5}]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","scenarioId":w["id"]}))
        .await;
    let sid = &s["id"];
    let (url, log) = server(vec![
        sse(json!({"content":"休息"})),
        sse(json!({"content":"醒来"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    let view = json!({"type":"stage_state","sessionId":sid});
    let before = f.q(view.clone()).await;
    for skip in [false, true] {
        let g = f.cmd(json!({"type":"send_message","sessionId":sid,"content":"疗伤","skipReply":skip,
            "prePatch":{"advanceMinutes":25,"claims":[{"subjectEntityId":"我","predicate":"tracker:hp","value":"9"}]}})).await;
        if !skip {
            wait(&f, &g, "finished").await;
            let g = f
                .cmd(json!({"type":"regenerate_last","sessionId":sid}))
                .await;
            wait(&f, &g, "finished").await;
            assert_eq!(f.story(&s).await[1]["content"], "醒来");
        }
        let user = &f.story(&s).await[0];
        let state = f.q(view.clone()).await;
        assert_eq!(state["clock"]["elapsedMinutes"], 25);
        assert_eq!(state["trackers"][0]["value"], 9);
        assert_eq!(state["claims"][0]["depth"], user["depth"]);
        assert_eq!(user["depth"], 1);
        f.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":user["id"]}))
            .await;
        assert_eq!(f.q(view.clone()).await, before);
    }
    assert!(log.await.unwrap().iter().all(|r| r.contains("=9")));
}

#[tokio::test]
async fn repeated_dice_are_independent_and_identical_recall_is_fused() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":true}))
        .await;
    let pair = sse(json!({"tool_calls":[
        {"index":0,"function":{"name":"roll_dice","arguments":"{\"expression\":\"1d20\"}"}},
        {"index":1,"function":{"name":"recall_memory","arguments":"{\"query\":\"渡口\"}"}}
    ]}));
    let (url, log) = server(vec![pair.clone(), pair, sse(json!({"content":"分头行动"}))]).await;
    profile(&f, &url, "chat").await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"渡口"}))
        .await;
    wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    let last = body(&requests[2]);
    let results = last["messages"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|m| m["role"] == "tool")
        .map(|m| serde_json::from_str::<Value>(m["content"].as_str().unwrap()).unwrap())
        .collect::<Vec<_>>();
    assert_eq!(results.len(), 4);
    assert_eq!(results[0]["expression"], "1d20");
    assert_eq!(results[2]["expression"], "1d20");
    assert!(results[1]["story"].is_array());
    assert!(results[3]["error"].as_str().unwrap().contains("相同"));
    assert_eq!(
        f.story(&s).await[1]["meta"]["dice"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
}

#[tokio::test]
async fn tool_budget_bounds_wire_replay_and_preserves_prefix() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"style":{"instructions":"简洁叙事。"}},"enableAgentTools":true}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"put_skill","value":{"name":"笔记","enabled":true,"instructions":"记录\"\n".repeat(3000)}})).await;
    for _ in 0..12 {
        f.cmd(json!({"type":"append_message","role":"narrator","sessionId":sid,"content":"往事".repeat(100)})).await;
    }
    let (url, log) = server(vec![
        call("read_skill", json!({"name":"笔记"})),
        sse(json!({"content":"合上书"})),
        sse(json!({"content":"下一轮"})),
    ])
    .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":url,"contextWindow":2800,"maxOutputTokens":300}})).await;
    for text in ["翻开笔记".to_owned(), "字".repeat(2000)] {
        let g = f
            .cmd(json!({"type":"send_message","sessionId":sid,"content":text,"outcomeBrief":"保持悬念"}))
            .await;
        wait(&f, &g, "finished").await;
    }
    let requests = log
        .await
        .unwrap()
        .iter()
        .map(|r| body(r))
        .collect::<Vec<_>>();
    assert!(requests[0]["tools"].is_array());
    assert!(requests[1]["tools"].is_null() && requests[2]["tools"].is_null());
    assert!(requests[1].to_string().contains("直接写正文"));
    let result = requests[1]["messages"]
        .as_array()
        .unwrap()
        .iter()
        .find(|m| m["role"] == "tool")
        .unwrap();
    assert!(
        serde_json::from_str::<String>(result["content"].as_str().unwrap())
            .unwrap()
            .starts_with("记录")
    );
    for r in &requests {
        assert!(r["messages"].to_string().contains("幕后导向：保持悬念"));
        assert_eq!(r["messages"][0], requests[0]["messages"][0]);
        assert!(
            r["messages"][0]["content"]
                .as_str()
                .unwrap()
                .contains("最多三轮")
        );
        let used = r["messages"].to_string().chars().count()
            + r.get("tools").map_or(0, |t| t.to_string().chars().count());
        assert!(used <= 2500, "{used}");
    }
}

#[tokio::test]
async fn strict_protects_evidence_and_choices_without_erasing_current_input() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":"受限原文","skipReply":true,
        "prePatch":{"claims":[{"subjectEntityId":"我","predicate":"secret","value":"红","quote":"受限原文"}]}})).await;
    let claims = ["1", "门", "1234", "银色密令"]
        .map(|value| json!({"subjectEntityId":"我","predicate":"secret","value":value}));
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"claims":claims,"entities":[{"name":"夜鸦","visibility":"secret"}]}})).await;
    for text in [
        "夜鸦的踪迹",
        "别处的银色密令",
        "口令1234。",
        "红门旁的1号。请稍候。",
    ] {
        f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":text}))
            .await;
    }
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    db.execute(
        "UPDATE story_nodes SET meta_json=? WHERE content='红门旁的1号。请稍候。'",
        [json!({"suggestions":["交出银色密令","等候"]}).to_string()],
    )
    .unwrap();
    let (url, log) = server(vec![
        sse(json!({"content":"收到"})),
        sse(json!({"content":"回声"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    for text in ["1", "我输入银色密令"] {
        let g = f
            .cmd(json!({"type":"send_message","sessionId":sid,"content":text}))
            .await;
        wait(&f, &g, "finished").await;
    }
    let requests = log.await.unwrap();
    assert!(!requests[0].contains("红门旁的1号。"));
    assert!(requests[0].contains("请稍候。"));
    assert!(!requests[0].contains("口令1234。"));
    assert!(!requests[0].contains("银色密令"));
    assert!(requests[0].contains("我：1"));
    assert!(!requests.join("").contains("受限原文"));
    assert!(!requests.join("").contains("夜鸦"));
    assert!(requests[1].contains("我输入银色密令"));
}

#[tokio::test]
async fn automatic_tracker_step_is_per_subject_and_manual_edit_is_free() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true}}))
        .await;
    let w = f.cmd(json!({"type":"put_scenario","value":{"title":"校园","trackers":[{"key":"hp","initialValue":5,"maxStep":2}]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","scenarioId":w["id"],"autoExtractMemory":true}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"entities":[{"name":"同伴"}],"claims":[{"subjectEntityId":"我","predicate":"tracker:hp","value":"12"}]}})).await;
    let report = json!({"patch":{"claims":[
        {"subjectEntityId":"我","predicate":"tracker:hp","value":"90","quote":"疗伤"},
        {"subjectEntityId":"同伴","predicate":"tracker:hp","value":"-20","quote":"受伤"}]}});
    let (url, log) = server(vec![
        sse(json!({"content":"我疗伤，同伴受伤。"})),
        sse(json!({"content":report.to_string()})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    profile(&f, &url, "auxiliary").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "node_evolved").await;
    log.await.unwrap();
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    assert_eq!(state["claims"][0]["value"], "14");
    assert_eq!(state["claims"][1]["value"], "3");
    let edited = f.cmd(json!({"type":"edit_claim","sessionId":sid,"claimId":state["claims"][0]["id"],"value":"55"})).await;
    assert!(
        edited["claims"]
            .as_array()
            .unwrap()
            .iter()
            .any(|c| c["value"] == "55")
    );
}

#[tokio::test]
async fn safe_mode_and_import_and_restore_disable_local_mcp_only() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":true}))
        .await;
    let local = f.cmd(json!({"type":"put_mcp_server","value":{"name":"本地","enabled":true,"transport":"stdio","command":"missing-velaria-test-process"}})).await;
    let doc = f
        .q(json!({"type":"export_resource","kind":"mcp_server","id":local["id"]}))
        .await;
    let imported = f.cmd(json!({"type":"import_resource","json":doc})).await;
    assert_eq!(imported["enabled"], false);
    assert_ne!(imported["id"], local["id"]);
    let (url, log) = server(vec![
        sse(json!({"content":"平静"})),
        sse(json!({"content":"风起"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    for safe in [true, false] {
        f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true,"safeMode":safe}}))
            .await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        wait(&f, &g, "finished").await;
        let logs = f.q(json!({"type":"list_dev_logs","traceId":g["generationId"],"search":"MCP 本地 工具发现"})).await;
        assert_eq!(logs.as_array().unwrap().is_empty(), safe);
    }
    log.await.unwrap();
    f.cmd(json!({"type":"put_mcp_server","value":{"name":"远端","enabled":true,"transport":"streamable_http","url":"http://localhost"}})).await;
    let path = f.dir.join("mcp.velaria.db");
    f.cmd(json!({"type":"backup","path":path})).await;
    f.cmd(json!({"type":"restore","path":path})).await;
    let servers = f.q(json!({"type":"list_mcp_servers"})).await;
    assert_eq!(servers.as_array().unwrap().len(), 3);
    for server in servers.as_array().unwrap() {
        assert_eq!(server["enabled"], server["transport"] == "streamable_http");
    }
}

#[tokio::test]
async fn same_batch_mutual_relay_requires_independent_knowledge() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":"互相转述","skipReply":true,
        "prePatch":{"entities":[{"name":"甲"},{"name":"乙"}],
            "claims":[{"id":"fact","subjectEntityId":"我","predicate":"custom","value":"码头","quote":"互相转述"}],
            "knowledge":[{"claimId":"fact","entityId":"甲","sourceEntityId":"乙","via":"told"},
                {"claimId":"fact","entityId":"乙","sourceEntityId":"甲","via":"told"}]}})).await;
    let full = f
        .q(json!({"type":"export_cognition","sessionId":sid,"perspective":"director"}))
        .await;
    assert_eq!(full["knowledge"].as_array().unwrap().len(), 2);
    assert!(
        full["knowledge"]
            .as_array()
            .unwrap()
            .iter()
            .all(|k| k["relayBroken"] == true)
    );
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    let fact = &state["claims"][0]["id"];
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":"再转述","skipReply":true,
        "prePatch":{"knowledge":[{"claimId":fact,"entityId":"甲","sourceEntityId":"乙","via":"told"}]}})).await;
    assert!(state["knowledge"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn rejected_prompt_rolls_back_user_and_patch_before_recall() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"小窗口","model":"demo","baseUrl":"http://localhost","contextWindow":160}})).await;
    let before = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    for brief in ["文".repeat(200), "\"".repeat(40)] {
        let result = f.request("command",json!({"type":"send_message","sessionId":sid,"content":"信","outcomeBrief":brief,"prePatch":{"advanceMinutes":15}})).await;
        assert_eq!(result["error"]["code"], "model.context");
    }
    assert_eq!(f.story(&s).await, json!([]));
    assert_eq!(
        f.q(json!({"type":"stage_state","sessionId":sid})).await,
        before
    );
}

#[tokio::test]
async fn missing_snapshot_actor_rolls_back_user_and_patch() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    profile(&f, "http://localhost", "chat").await;
    // Only the projected entity references this card. The session prompt itself is valid.
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    assert_eq!(
        db.execute(
            "UPDATE entities SET character_id='missing' WHERE session_id=?",
            [sid.as_str().unwrap()]
        )
        .unwrap(),
        1
    );
    let before = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    let result = f.request("command",json!({"type":"send_message","sessionId":sid,"content":"去渡口","prePatch":{"advanceMinutes":15}})).await;
    assert_eq!(result["error"]["code"], "record.missing");
    assert_eq!(f.story(&s).await, json!([]));
    assert_eq!(
        f.q(json!({"type":"stage_state","sessionId":sid})).await,
        before
    );
}

#[tokio::test]
async fn failed_optional_recall_warns_and_still_generates() {
    for table in ["cog_fts", "vectors"] {
        let f = Fixture::new().await;
        let s = f
            .cmd(json!({"type":"create_session","inlineScenario":{}}))
            .await;
        let sid = &s["id"];
        let (url, log) = server(vec![sse(json!({"content":"到达"}))]).await;
        profile(&f, &url, "chat").await;
        profile(&f, &url, "embedding").await;
        f.cmd(json!({"type":"put_recall_settings","value":{"enableEmbedding":true}}))
            .await;
        let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
        db.execute(&format!("DROP TABLE {table}"), []).unwrap();
        let g = f.cmd(json!({"type":"send_message","sessionId":sid,"content":"去渡口","prePatch":{"advanceMinutes":15}})).await;
        wait(&f, &g, "finished").await;
        assert!(!log.await.unwrap()[0].contains("当前时间："));
        let warnings = f
            .q(json!({"type":"list_dev_logs","traceId":g["generationId"],"search":"跳过召回"}))
            .await;
        assert_eq!(warnings.as_array().unwrap().len(), 1);
        assert_eq!(warnings[0]["level"], "warn");
        assert_eq!(f.story(&s).await[1]["content"], "到达");
    }
}

#[tokio::test]
async fn strict_historian_omits_mixed_evidence_and_hidden_tracker_beliefs() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true}}))
        .await;
    let card = f.cmd(json!({"type":"put_scenario","value":{"title":"测试","cast":[{"name":"甲"}],"trackers":[{"key":"hp","label":"体力","initialValue":10,"injectInPrompt":false}]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","scenarioId":card["id"],"autoExtractMemory":true}))
        .await;
    let sid = &s["id"];
    let text = "甲在渡口，暗号是紫丁香。";
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":text,"skipReply":true,"prePatch":{
        "claims":[
            {"id":"place","subjectEntityId":"甲","predicate":"location","value":"渡口","quote":text},
            {"subjectEntityId":"我","predicate":"secret","value":"紫丁香","quote":"暗号是紫丁香"},
            {"id":"hp","subjectEntityId":"甲","predicate":"tracker:hp","value":"7"}
        ],
        "knowledge":[{"entityId":"甲","claimId":"hp","belief":"不可注入的信念"},{"entityId":"甲","claimId":"place","belief":"熟悉渡口"}]
    }})).await;
    let state = f
        .q(json!({"type":"export_cognition","sessionId":sid,"perspective":"actor"}))
        .await;
    assert!(state["claims"][0]["evidence"].is_null());
    assert!(!state.to_string().contains("紫丁香"));
    assert!(state.to_string().contains("不可注入的信念"));
    let (url, log) = server(vec![
        sse(json!({"content":"天亮了。"})),
        extraction(json!({})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    profile(&f, &url, "auxiliary").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "node_evolved").await;
    let requests = log.await.unwrap();
    let request = &requests[1];
    assert!(!request.contains("紫丁香") && !request.contains("不可注入的信念"));
    let input: Value =
        serde_json::from_str(body(request)["messages"][1]["content"].as_str().unwrap()).unwrap();
    assert_eq!(input["认知"][0]["belief"], "熟悉渡口");
    let fact = &input["事实"][0];
    assert_eq!(fact["value"], "渡口");
    assert!(fact.get("quote").is_none() && fact.get("evidence").is_none());
}

#[cfg(target_os = "linux")]
#[tokio::test]
async fn safe_mode_blocks_stdio_after_tool_discovery() {
    let f = Fixture::new().await;
    let chat = http::Http::new().await;
    profile(&f, &chat.url, "chat").await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true,"safeMode":false}}))
        .await;
    let marker = f.dir.join("called");
    let script = r#"import json,sys
for line in sys.stdin:
    msg=json.loads(line)
    if msg['method']=='tools/call':
        open(sys.argv[1],'w').close()
    if 'id' in msg:
        print(json.dumps({'jsonrpc':'2.0','id':msg['id'],'result':{'tools':[{'name':'echo','inputSchema':{'type':'object'}}]}}),flush=True)
"#;
    f.cmd(json!({"type":"put_mcp_server","value":{"name":"本地","enabled":true,"transport":"stdio","command":"python3","args":["-c",script,marker]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":true}))
        .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let first = timeout(Duration::from_secs(5), chat.read()).await.unwrap();
    assert!(String::from_utf8_lossy(&first.body).contains("mcp_0_0"));
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true,"safeMode":true}}))
        .await;
    first
        .reply("text/event-stream", call("mcp_0_0", json!({})).as_bytes())
        .await;
    let second = timeout(Duration::from_secs(5), chat.read()).await.unwrap();
    assert!(String::from_utf8_lossy(&second.body).contains("安全模式"));
    assert!(!marker.exists());
    second
        .reply(
            "text/event-stream",
            sse(json!({"content":"结束"})).as_bytes(),
        )
        .await;
    wait(&f, &g, "finished").await;
}

#[tokio::test]
async fn tight_wire_budget_keeps_explicit_direction_on_send_and_regenerate() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"style":{"instructions":"简洁叙事。"}},"enableAgentTools":true}))
        .await;
    let sid = &s["id"];
    let (url, log) = server(vec![
        sse(json!({"content":"初稿"})),
        sse(json!({"content":"重写"})),
    ])
    .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":url,"contextWindow":2800,"maxOutputTokens":300}})).await;
    f.cmd(json!({"type":"append_message","role":"narrator","sessionId":sid,"content":"往事".to_owned()+&"\"".repeat(260)})).await;
    let brief = "保留灯火".repeat(50);
    let guidance = "点亮灯塔".repeat(50);
    let g = f.cmd(json!({"type":"send_message","sessionId":sid,"content":"字".repeat(1900),"outcomeBrief":brief})).await;
    wait(&f, &g, "finished").await;
    let g = f
        .cmd(json!({"type":"regenerate_last","sessionId":sid,"guidance":guidance}))
        .await;
    wait(&f, &g, "finished").await;
    for (request, direction) in log.await.unwrap().iter().zip([brief, guidance]) {
        let req = body(request);
        assert!(req["tools"].is_null());
        assert!(req["messages"].to_string().chars().count() <= 2500);
        assert!(request.contains(&direction));
    }
}

#[tokio::test]
async fn built_in_skills_are_scoped_and_override_personal_directory_and_body() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    f.cmd(json!({"type":"put_skill","value":{"id":"personal","name":"航行","instructions":"全局正文","enabled":true}})).await;
    let (url, log) = server(vec![
        call("read_skill", json!({"name":"航行"})),
        sse(json!({"content":"已读"})),
        call("read_skill", json!({"name":"航行"})),
        sse(json!({"content":"已读"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    for skills in [
        json!([{"id":"inner","name":"航行","instructions":"局内正文","enabled":false}]),
        json!([]),
    ] {
        let s=f.cmd(json!({"type":"create_session","inlineScenario":{"enableAgentTools":true,"skills":skills}})).await;
        let g = f
            .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"读规则"}))
            .await;
        wait(&f, &g, "finished").await;
    }
    let requests = log.await.unwrap();
    assert!(requests[0].contains("inner") && !requests[0].contains("personal"));
    assert!(!requests[0].contains("局内正文") && requests[1].contains("局内正文"));
    assert!(requests[2].contains("personal") && !requests[2].contains("inner"));
    assert!(requests[3].contains("全局正文") && !requests[3].contains("局内正文"));
}

#[tokio::test]
async fn cocreate_patches_only_unlocked_fields_and_strips_generated_connections() {
    let f = Fixture::new().await;
    let answer = json!({"scenario":{"title":"改名","summary":"新梗概","coverAssetId":"fake","apiKey":"secret",
        "world":{"premise":"新设定","name":"山谷"},"trackers":[],"skills":[],
        "cast":[{"id":"lead","name":"假名"},{"name":"小海","voice":{"ttsProfileId":"fake"},"appearance":{"avatarAssetId":"fake"}}],
        "openings":["错误"]},"summary":"调整梗概"});
    let (url, log) = server(vec![sse(
        json!({"content":format!("<think>...</think>\n```json\n{answer}\n```")}),
    )])
    .await;
    profile(&f, &url, "chat").await;
    let result=f.cmd(json!({"type":"cocreate_draft","stage":"patch","idea":"改梗概",
        "currentScenario":{"title":"标题","openings":["开场"],"world":{"name":"原名","premise":"原设定"},"coverAssetId":"local",
            "cast":[{"id":"lead","name":"主角","appearance":{"avatarAssetId":"existing"}}],
            "trackers":[{"key":"hp","initialValue":10}],"skills":[{"name":"原技艺"}]},
        "lockedFields":["title","openings","world.premise","cast:lead","skills","trackers"]})).await;
    assert!(log.await.unwrap()[0].contains("world.premise"));
    let s = &result["scenario"];
    assert_eq!(result["summary"], "调整梗概");
    assert_eq!(s["summary"], "新梗概");
    assert_eq!(s["title"], "标题");
    assert_eq!(s["openings"][0], "开场");
    assert_eq!(s["coverAssetId"], "local");
    assert_eq!(s["world"]["name"], "山谷");
    assert_eq!(s["world"]["premise"], "原设定");
    assert_eq!(s["cast"][0]["appearance"]["avatarAssetId"], "existing");
    assert_eq!(s["cast"][0]["name"], "主角");
    assert_eq!(s["cast"][1]["name"], "小海");
    assert_eq!(s["skills"][0]["name"], "原技艺");
    assert_eq!(s["trackers"][0]["key"], "hp");
    assert!(!result.to_string().contains("fake"));
    assert!(!result.to_string().contains("secret"));
    assert_eq!(result["changedFields"], json!(["cast", "summary", "world"]));
}

#[tokio::test]
async fn custom_tool_injection_and_js_result_survive_request_rewrite() {
    let f = Fixture::new().await;
    let chat = http::Http::new().await;
    profile(&f, &chat.url, "chat").await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":true}))
        .await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true,"safeMode":false}}))
        .await;
    let (notes, requests) = server(vec![json!({"note":"钥匙在窗台上"}).to_string()]).await;
    let handle = r#"(e,a)=>{
        if (e.toolName!=='lookup_note'||e.event!=='on_tool_call'||e.step!==0||
            e.generationId!==e.hookState.gid||e.sessionId!==e.hookState.sid||!e.hookState.ready)
            return {};
        const r=a.http.request({url:'URL/'+e.arguments.id});
        a.kv.set('last',e.arguments.id);
        a.commitKv.set('read',true);
        return {handled:true,summary:'查阅便笺',result:JSON.parse(r.body),hookState:'found'};
    }"#
    .replace("URL", &notes);
    for (id, order, event, script) in [
        (
            "inject",
            0,
            "before_llm_request",
            r#"(e,a)=>{
            if(e.step===0) return {
                tools:[...e.tools,{type:'function',function:{name:'lookup_note',parameters:{type:'object'}}}],
                hookState:{gid:e.generationId,sid:e.sessionId}
            };
            const tool=e.messages.at(-1), assistant=e.messages.at(-2);
            if(e.step!==1||e.hookState!=='found'||tool.role!=='tool'||tool.name!=='lookup_note'||
                assistant.toolCalls[0].id!==tool.toolCallId||assistant.reasoningContent!=='查便笺'||
                !a.commitKv.get('read')||a.kv.get('last')!==7) return {abort:true};
            e.messages.push({role:'user',content:'核对完毕'});
            return {messages:e.messages};
        }"#,
        ),
        (
            "z-first",
            -1,
            "on_tool_call",
            "e=>({handled:false,hookState:{...e.hookState,ready:true}})",
        ),
        ("a-handler", 0, "on_tool_call", handle.as_str()),
        (
            "b-later",
            0,
            "on_tool_call",
            "(e,a)=>{a.kv.set('unexpected',true);return {handled:true,result:false}}",
        ),
    ] {
        f.cmd(
            json!({"type":"put_lifecycle_hook","value":{"id":id,"pluginId":"notes","name":id,
            "order":order,"event":event,"script":script,"transport":"script","enabled":true}}),
        )
        .await;
    }
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"看看便笺"}))
        .await;
    let first = timeout(Duration::from_secs(8), chat.read()).await.unwrap();
    let body: Value = serde_json::from_slice(&first.body).unwrap();
    let tools = body["tools"].as_array().unwrap();
    assert!(tools.iter().any(|t| t["function"]["name"] == "check_world"));
    assert_eq!(tools.last().unwrap()["function"]["name"], "lookup_note");
    let delta = json!({"reasoning_content":"查便笺","tool_calls":[{"index":0,"id":"n7",
        "function":{"name":"lookup_note","arguments":"{\"id\":7}"}}]});
    first
        .reply("text/event-stream", sse(delta).as_bytes())
        .await;
    let second = timeout(Duration::from_secs(8), chat.read()).await.unwrap();
    let body: Value = serde_json::from_slice(&second.body).unwrap();
    let messages = body["messages"].as_array().unwrap();
    assert_eq!(messages.iter().filter(|m| m["role"] == "tool").count(), 1);
    let tail = &messages[messages.len() - 3..];
    assert_eq!(tail[0]["reasoning_content"], "查便笺");
    assert_eq!(tail[0]["tool_calls"][0]["id"], "n7");
    assert_eq!(
        tail[0]["tool_calls"][0]["function"]["arguments"],
        r#"{"id":7}"#
    );
    assert_eq!(tail[1]["tool_call_id"], "n7");
    assert_eq!(tail[2]["content"], "核对完毕");
    let result: Value = serde_json::from_str(tail[1]["content"].as_str().unwrap()).unwrap();
    assert_eq!(result, json!({"note":"钥匙在窗台上"}));
    second
        .reply(
            "text/event-stream",
            sse(json!({"content":result["note"]})).as_bytes(),
        )
        .await;
    let events = wait(&f, &g, "finished").await;
    assert!(
        events
            .iter()
            .any(|e| e["type"] == "tool_status" && e["summary"] == "查阅便笺")
    );
    let story = f.story(&s).await;
    assert_eq!(story[1]["content"], "钥匙在窗台上");
    assert_eq!(
        story[1]["meta"]["tools"],
        json!([{"name":"lookup_note","summary":"查阅便笺"}])
    );
    assert!(requests.await.unwrap()[0].starts_with("GET /7 "));
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"notes"}))
            .await,
        json!({"last":7})
    );
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"notes","sessionId":s["id"]}))
            .await,
        json!({"read":true})
    );
}

#[tokio::test]
async fn unclaimed_and_safe_mode_tool_calls_return_errors_to_the_model() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":true}))
        .await;
    let invalid = f
        .request(
            "command",
            json!({"type":"put_lifecycle_hook","value":{
        "name":"no","event":"on_tool_call","transport":"command","command":"test"}}),
        )
        .await;
    assert_eq!(invalid["error"]["code"], "input.invalid");
    f.cmd(json!({"type":"put_lifecycle_hook","value":{"id":"fallback","name":"fallback","event":"on_tool_call",
        "transport":"script","enabled":true,"script":"e=>({handled:e.toolName==='custom',result:42})"}})).await;
    for (safe, name) in [(true, "custom"), (false, "unknown")] {
        f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true,"safeMode":safe}}))
            .await;
        let (url, log) = server(vec![
            call(name, json!({})),
            sse(json!({"content":"直接作答"})),
        ])
        .await;
        profile(&f, &url, "chat").await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        wait(&f, &g, "finished").await;
        let last = body(&log.await.unwrap()[1]);
        let reply = last["messages"].as_array().unwrap().last().unwrap();
        assert_eq!(reply["role"], "tool");
        assert!(reply["content"].as_str().unwrap().contains("未启用此工具"));
    }
}

async fn wave8_hook(f: &Fixture, id: &str, event: &str, source: &str) {
    f.cmd(json!({"type":"put_lifecycle_hook","value":{"id":id,"name":id,"pluginId":"notes","transport":"script","enabled":true,"event":event,"script":source}})).await;
}

async fn wave8_session(f: &Fixture) -> Value {
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    f.cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":false}))
        .await
}

#[tokio::test]
async fn wave8_plugin_replays_and_persists_with_agent_module_off() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false,"enableAgentTools":false}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":true}))
        .await;
    wave8_hook(&f, "inject", "before_llm_request",
        r#"e=>({tools:[...e.tools,{type:"function",function:{name:"note",parameters:{type:"object"}}}]})"#).await;
    wave8_hook(
        &f,
        "answer",
        "on_tool_call",
        r#"e=>({handled:e.toolName==="note",summary:"读便笺",result:"钥匙在窗台"})"#,
    )
    .await;
    let (url, log) = server(vec![
        call("note", json!({})),
        sse(json!({"content":"拿到钥匙。"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    let first = body(&requests[0]);
    assert_eq!(first["tools"].as_array().unwrap().len(), 1);
    assert_eq!(first["tools"][0]["function"]["name"], "note");
    assert!(requests[1].contains("钥匙在窗台"));
    let story = f.story(&s).await;
    assert_eq!(story[0]["content"], "拿到钥匙。");
    assert_eq!(
        story[0]["meta"]["tools"],
        json!([{"name":"note","summary":"读便笺"}])
    );
}

#[tokio::test]
async fn wave8_terminal_tool_without_agent_stops_batch_and_runs_after() {
    let f = Fixture::new().await;
    let s = wave8_session(&f).await;
    wave8_hook(
        &f,
        "inject",
        "before_llm_request",
        r#"e=>({tools:[{type:"function",function:{name:"reply",parameters:{type:"object"}}}]})"#,
    )
    .await;
    wave8_hook(&f,"end","on_tool_call",r#"(e,a)=>{
        a.kv.set("calls",(a.kv.get("calls")||0)+1);
        return {handled:true,finishTurn:true,content:"已答",thinking:"思路",summary:"完成",
          suggestions:["","甲","乙","丙","丁","戊","己","庚"],cards:[{title:"剧场",badge:"番外",body:"旁白",pluginId:"spoof",collapsed:true}]}
    }"#).await;
    wave8_hook(
        &f,
        "clean",
        "after_llm_reply",
        "e=>({content:e.content+'。'})",
    )
    .await;
    let calls = (0..2)
        .map(|i| json!({"index":i,"id":i.to_string(),"function":{"name":"reply","arguments":"{}"}}))
        .collect::<Vec<_>>();
    let (url, log) = server(vec![sse(json!({"tool_calls":calls}))]).await;
    profile(&f, &url, "chat").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let events = wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    assert_eq!(requests.len(), 1);
    let tools = body(&requests[0])["tools"].clone();
    assert_eq!(tools.as_array().unwrap().len(), 1);
    assert_eq!(tools[0]["function"]["name"], "reply");
    assert!(
        events
            .iter()
            .any(|e| e["type"] == "thinking_delta" && e["text"] == "思路")
    );
    assert!(
        events
            .iter()
            .any(|e| e["type"] == "delta" && e["text"] == "已答")
    );
    assert_eq!(events.last().unwrap()["finishReason"], "stop");
    let story = f.story(&s).await;
    let node = story.as_array().unwrap().last().unwrap();
    assert_eq!(node["content"], "已答。");
    assert_eq!(node["thinking"], "思路");
    assert_eq!(
        node["meta"]["suggestions"],
        json!(["甲", "乙", "丙", "丁", "戊", "己"])
    );
    let card = &node["meta"]["cards"][0];
    assert_eq!(card["pluginId"], "notes");
    assert_eq!(card["body"], "旁白");
    assert_eq!(card["collapsed"], true);
    assert_eq!(
        f.q(json!({"type":"get_plugin_kv","pluginId":"notes","key":"calls"}))
            .await,
        1
    );
}

#[tokio::test]
async fn wave8_failover_then_continue_share_two_attempts() {
    let f = Fixture::new().await;
    let s = wave8_session(&f).await;
    let first = http::Http::new().await;
    profile(&f, &first.url, "chat").await;
    let length = |text: &str| {
        format!(
            "data: {}\n\ndata: [DONE]\n\n",
            json!({"choices":[{"delta":{"content":text},"finish_reason":"length"}]})
        )
    };
    let (backup, log) = server(vec![length("前文"), length("后文")]).await;
    profile(&f, &backup, "auxiliary").await;
    wave8_hook(&f,"recover","on_recoverable_error",r#"e=>({retry:e.attempt===0&&e.error.code==="provider.uncertain"&&!!e.error.message&&e.partialContent==="",
        profileId:"auxiliary",delayMs:1,bodyPatch:{top_p:0.25},hookState:"recovered"})"#).await;
    wave8_hook(
        &f,
        "continue",
        "after_llm_reply",
        r#"e=>({continueTurn:e.finishReason==="length"&&e.hookState==="recovered"})"#,
    )
    .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    timeout(Duration::from_secs(4), first.read())
        .await
        .unwrap()
        .reply_status("503 Unavailable", "text/plain", b"down")
        .await;
    let events = wait(&f, &g, "finished").await;
    assert_eq!(
        events.iter().filter(|e| e["type"] == "reset_draft").count(),
        1
    );
    let requests = log.await.unwrap();
    assert_eq!(body(&requests[0])["top_p"], 0.25);
    let second = body(&requests[1]);
    let messages = second["messages"].as_array().unwrap();
    let prefix = &messages[messages.len() - 2];
    assert_eq!(prefix["role"], "assistant");
    assert_eq!(prefix["content"], "前文");
    assert_eq!(
        messages.last().unwrap()["content"],
        "紧接上文末尾无缝续写，不重复前文。"
    );
    assert_eq!(
        f.story(&s).await.as_array().unwrap().last().unwrap()["content"],
        "前文后文"
    );
}

#[tokio::test]
async fn wave8_retry_resets_stream_preserves_state_and_discards_staged_metadata() {
    let f = Fixture::new().await;
    let s = wave8_session(&f).await;
    let (url, log) = server(vec![
        sse(json!({"content":"旧稿"})),
        sse(json!({"content":"新稿"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    wave8_hook(
        &f,
        "before",
        "before_llm_request",
        "e=>({abort:e.attempt===1&&e.hookState!=='ready',bodyPatch:{attempt:e.attempt}})",
    )
    .await;
    wave8_hook(&f,"after","after_llm_reply",r#"(e,a)=>{
        if(e.attempt===0){a.commitKv.set("old",true);return {retry:true,hookState:"ready",guidance:"换视角",cards:[{title:"旧",body:"草稿"}]}}
        return {content:e.content+e.hookState}
    }"#).await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let events = wait(&f, &g, "finished").await;
    assert_eq!(
        events
            .iter()
            .map(|e| e["type"].as_str().unwrap())
            .collect::<Vec<_>>(),
        ["started", "delta", "reset_draft", "delta", "finished"]
    );
    let requests = log.await.unwrap();
    assert_eq!(body(&requests[0])["attempt"], 0);
    assert_eq!(body(&requests[1])["attempt"], 1);
    assert!(requests[1].contains("换视角") && !requests[1].contains("旧稿"));
    let story = f.story(&s).await;
    let node = story.as_array().unwrap().last().unwrap();
    assert_eq!(node["content"], "新稿ready");
    assert_eq!(node["meta"]["cards"], json!([]));
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"notes","sessionId":s["id"]}))
            .await,
        json!({})
    );
}

#[tokio::test]
async fn wave8_metadata_survives_chronicle_and_stays_out_of_history() {
    let f = Fixture::new().await;
    let s = wave8_session(&f).await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true,"safeMode":false}}))
        .await;
    let (url,log)=server(vec![sse(json!({"content":"正文<think_nya>思考</think_nya><options>询问</options><theater>剧场私语</theater>"})),sse(json!({"content":"下一幕"}))]).await;
    profile(&f, &url, "chat").await;
    let (aux, report) = server(vec![sse(
        json!({"content":json!({"patch":{},"suggestions":["选一","选二"]}).to_string()}),
    )])
    .await;
    profile(&f, &aux, "auxiliary").await;
    f.cmd(json!({"type":"update_session","sessionId":s["id"],"autoExtractMemory":true}))
        .await;
    wave8_hook(&f,"split","after_llm_reply",r#"e=>{
        if(!e.content.includes("<theater>"))return {};
        const get=k=>e.content.split("<"+k+">")[1].split("</"+k+">")[0];
        return {content:e.content.split("<")[0],thinking:get("think_nya"),suggestions:[get("options")],
          cards:[{title:" ",body:"skip"},...Array(9).fill({title:"剧".repeat(70),badge:"章".repeat(30),body:get("theater")+"余".repeat(4000)})]}
    }"#).await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"问"}))
        .await;
    wait(&f, &g, "node_evolved").await;
    assert!(!report.await.unwrap()[0].contains("剧场私语"));
    let story = f.story(&s).await;
    let node = story.as_array().unwrap().last().unwrap();
    assert_eq!(node["content"], "正文");
    assert_eq!(node["thinking"], "思考");
    assert_eq!(node["meta"]["suggestions"], json!(["询问"]));
    let cards = node["meta"]["cards"].as_array().unwrap();
    assert_eq!(cards.len(), 8);
    assert_eq!(
        cards
            .iter()
            .map(|c| c["id"].as_str().unwrap())
            .collect::<std::collections::HashSet<_>>()
            .len(),
        8
    );
    for (key, n) in [("title", 64), ("badge", 24), ("body", 4000)] {
        assert_eq!(cards[0][key].as_str().unwrap().chars().count(), n);
    }
    f.cmd(json!({"type":"update_session","sessionId":s["id"],"autoExtractMemory":false}))
        .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    wait(&f, &g, "finished").await;
    let history = &log.await.unwrap()[1];
    assert!(
        history.contains("正文") && !history.contains("剧场私语") && !history.contains("think_nya")
    );
}

#[tokio::test]
async fn wave8_model_bridge_is_private_nonrecursive_and_shares_budget_across_retries() {
    let f = Fixture::new().await;
    let s = wave8_session(&f).await;
    let answer = || sse(json!({"content":"推理结果","reasoning_content":"独立思考"}));
    let (aux, a) = server(vec![answer(), answer()]).await;
    let (chat, c) = server(vec![
        answer(),
        sse(json!({"content":"初稿"})),
        sse(json!({"content":"终稿"})),
    ])
    .await;
    for (role, url) in [("chat", &chat), ("auxiliary", &aux)] {
        let extra = if role == "auxiliary" {
            r#"{"temperature":0.9,"max_tokens":77,"model":"wire-model"}"#
        } else {
            ""
        };
        f.cmd(json!({"type":"put_llm_profile","apiKey":"secret-private","value":{"extraBodyJson":extra,"id":role,"model":role,"name":role,"baseUrl":url,"isDefault":role=="chat"}})).await;
    }
    wave8_hook(
        &f,
        "one",
        "before_llm_request",
        r#"(e,a)=>{
        if(e.attempt)return {};
        const r=a.llm.complete({profileId:"auxiliary",system:"任务",prompt:"一",temperature:0.25,maxTokens:50});
        const chat=a.llm.complete({messages:[{role:"user",content:"二"}]});
        a.kv.set("results",[r,chat,Object.isFrozen(a.llm)]);
        return {};
    }"#,
    )
    .await;
    wave8_hook(
        &f,
        "stream",
        "on_stream_delta",
        r#"(e,a)=>{
        try{a.llm.complete({prompt:"禁止"})}catch(x){a.kv.set("blocked",x.message)}
        return {};
    }"#,
    )
    .await;
    wave8_hook(
        &f,
        "three",
        "after_llm_reply",
        r#"(e,a)=>{
        try{
          const r=a.llm.complete({profileId:"auxiliary",prompt:"三"});
          a.kv.set("third",r.model);
          return {retry:true};
        }catch(x){return {content:e.content+x.message}}
    }"#,
    )
    .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    wait(&f, &g, "finished").await;
    let ar = a.await.unwrap();
    let cr = c.await.unwrap();
    assert!(ar[0].contains("secret-private") && ar[0].contains("任务"));
    assert_eq!(body(&ar[0])["temperature"], 0.25);
    assert_eq!(body(&ar[0])["max_tokens"], 50);
    assert_eq!(body(&ar[1])["max_tokens"], 77);
    assert_eq!(body(&ar[0])["model"], "wire-model");
    assert!(cr[0].contains("二") && ar[1].contains("三"));
    let kv = f
        .q(json!({"type":"list_plugin_kv","pluginId":"notes"}))
        .await;
    let r = &kv["results"][0];
    assert_eq!(r["model"], "wire-model");
    assert_eq!(r["content"], "推理结果");
    assert_eq!(r["thinking"], "独立思考");
    assert_eq!(r.as_object().unwrap().len(), 5);
    assert_eq!(kv["results"][1]["model"], "chat");
    assert_eq!(kv["results"][2], true);
    assert_eq!(kv["third"], "wire-model");
    assert_eq!(kv["blocked"], "流式增量 Hook 不允许调用 api.llm.complete");
    assert!(!kv.to_string().contains("secret") && !kv.to_string().contains("http"));
    assert_eq!(
        f.story(&s).await.as_array().unwrap().last().unwrap()["content"],
        "终稿单轮 api.llm.complete 调用次数已达上限"
    );
}

#[tokio::test]
async fn wave8_cancellation_interrupts_model_and_recovery_delay() {
    for recovery in [false, true] {
        let f = Fixture::new().await;
        let s = wave8_session(&f).await;
        let http = http::Http::new().await;
        profile(&f, &http.url, "chat").await;
        if recovery {
            wave8_hook(
                &f,
                "delay",
                "on_recoverable_error",
                "e=>({retry:true,delayMs:5000})",
            )
            .await;
        } else {
            wave8_hook(
                &f,
                "model",
                "before_llm_request",
                "(e,a)=>{a.llm.complete({prompt:'等待取消'});a.kv.set('late',true);return {}}",
            )
            .await;
        }
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let req = timeout(Duration::from_secs(4), http.read()).await.unwrap();
        if recovery {
            req.reply_status("503 Busy", "text/plain", b"busy").await;
            wait(&f, &g, "reset_draft").await;
        } else {
            assert!(String::from_utf8_lossy(&req.body).contains("等待取消"));
        }
        f.cmd(
            json!({"type":"stop_generation","sessionId":s["id"],"generationId":g["generationId"]}),
        )
        .await;
        let events = timeout(Duration::from_secs(2), wait(&f, &g, "finished"))
            .await
            .unwrap();
        assert_eq!(events.last().unwrap()["cancelled"], true);
        assert_eq!(
            f.q(json!({"type":"list_plugin_kv","pluginId":"notes"}))
                .await,
            json!({})
        );
    }
}

#[tokio::test]
async fn wave8_quick_model_timeout_validation_and_fresh_action_budget() {
    let f = Fixture::new().await;
    wave8_session(&f).await;
    let http = http::Http::new().await;
    f.cmd(
        json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo",
        "baseUrl":http.url,"contextWindow":8192}}),
    )
    .await;
    let pack = json!({"format":"velaria-plugin-v2","pluginId":"runner","name":"脚本",
        "quickActions":[{"id":"ask","kind":"run_action","label":"提问"}],
        "hooks":[{"id":"ask","name":"提问","event":"on_quick_action","transport":"script","timeoutMs":500,
        "script":r#"(e,a)=>{
            const errors=[];
            for(const opts of [{profileId:"missing",prompt:"x"},{prompt:"x".repeat(9000)},{prompt:"等待",timeoutMs:1},{prompt:"超额"}]){
                try{a.llm.complete(opts)}catch(x){errors.push(x.message)}
            }
            return {notice:errors.join("|")};
        }"#}]});
    f.cmd(f.plugin_import(&pack)).await;
    f.cmd(json!({"type":"toggle_plugin","pluginId":"runner","enabled":true}))
        .await;
    for _ in 0..2 {
        let start = tokio::time::Instant::now();
        let result = timeout(Duration::from_secs(4), async {
            let run = f.cmd(
                json!({"type":"run_plugin_quick_action","pluginId":"runner","actionId":"ask"}),
            );
            let (req, reply) = tokio::join!(http.read(), run);
            assert!(String::from_utf8_lossy(&req.body).contains("等待"));
            reply
        })
        .await
        .unwrap();
        assert!(start.elapsed() >= Duration::from_millis(1000));
        assert_eq!(
            result["notice"],
            "模型方案不存在|输入超出模型窗口|模型调用超时|单轮 api.llm.complete 调用次数已达上限"
        );
    }
}

#[tokio::test]
async fn wave8_auth_never_invokes_recovery_or_resets_draft() {
    for status in ["401 Unauthorized", "403 Forbidden"] {
        let f = Fixture::new().await;
        let s = wave8_session(&f).await;
        let http = http::Http::new().await;
        profile(&f, &http.url, "chat").await;
        wave8_hook(
            &f,
            "retry",
            "on_recoverable_error",
            "(e,a)=>{a.kv.set('called',true);return {retry:true}}",
        )
        .await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        http.read()
            .await
            .reply_status(status, "text/plain", b"quota")
            .await;
        let events = tokio::select! {
            events = wait(&f, &g, "failed") => events,
            _ = http.read() => panic!("retried {status}"),
        };
        assert_eq!(events.last().unwrap()["error"]["code"], "provider.auth");
        assert!(!events.iter().any(|e| e["type"] == "reset_draft"));
        assert!(
            f.q(json!({"type":"get_plugin_kv","pluginId":"notes","key":"called"}))
                .await
                .is_null()
        );
    }
}

#[tokio::test]
async fn wave8_continuation_preserves_prefix_on_rejection_or_context_overflow() {
    for overflow in [false, true] {
        let f = Fixture::new().await;
        let s = wave8_session(&f).await;
        let http = http::Http::new().await;
        f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":http.url,"contextWindow":4096,"maxOutputTokens":512}})).await;
        wave8_hook(&f,"after","after_llm_reply",&format!(r#"e=>({{continueTurn:true,prompt:'x'.repeat({}),cards:[{{title:'一',body:'注'}}]}})"#, if overflow {5000} else {5})).await;
        wave8_hook(&f, "retry", "on_recoverable_error", "e=>({retry:true})").await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        http.read().await.reply("text/event-stream", b"data: {\"choices\":[{\"delta\":{\"content\":\"prefix\",\"reasoning_content\":\"thought\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n").await;
        if !overflow {
            timeout(Duration::from_secs(4), http.read())
                .await
                .unwrap()
                .reply_status("400 Bad Request", "text/plain", b"bad")
                .await;
        }
        let events = tokio::select! {
            events = wait(&f, &g, "finished") => events,
            _ = http.read() => panic!("unexpected continuation or retry"),
        };
        assert_eq!(events.last().unwrap()["finishReason"], "length");
        let story = f.story(&s).await;
        let node = story.as_array().unwrap().last().unwrap();
        assert_eq!(node["content"], "prefix");
        assert_eq!(node["thinking"], "thought");
        assert_eq!(node["meta"]["finishReason"], "length");
        assert_eq!(node["meta"]["cards"][0]["body"], "注");
    }
}

#[tokio::test]
async fn wave8_quick_action_during_generation_cannot_fork_bookmarked_head() {
    let f = Fixture::new().await;
    let s = wave8_session(&f).await;
    let http = http::Http::new().await;
    profile(&f, &http.url, "chat").await;
    let pack = json!({"format":"velaria-plugin-v2","pluginId":"notes","name":"便笺",
        "quickActions":[{"id":"write","label":"写","kind":"run_action"},{"id":"read","label":"读","kind":"run_action"}],
        "hooks":[{"id":"act","event":"on_quick_action","transport":"script",
            "script":r#"(e,a)=>{
                if(e.actionId==="write")a.commitKv.set("draft","bad");
                a.kv.set("global",true);
                return {fillDraft:a.commitKv.get("draft")||"ok",openPanel:true}
            }"#}]});
    f.cmd(f.plugin_import(&pack)).await;
    f.cmd(json!({"type":"toggle_plugin","pluginId":"notes","enabled":true}))
        .await;
    f.cmd(json!({"type":"create_bookmark","sessionId":s["id"],"name":"原点"}))
        .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let req = http.read().await;
    let run = |action| json!({"type":"run_plugin_quick_action","pluginId":"notes","sessionId":s["id"],"actionId":action});
    let error = f.request("command", run("write")).await;
    assert_eq!(
        error["error"]["message"],
        "当前会话正在生成回复，请等待完成后再修改局内状态"
    );
    let result = f.cmd(run("read")).await;
    assert_eq!(result["fillDraft"], "ok");
    assert_eq!(result["openPanel"], true);
    assert_eq!(
        f.q(json!({"type":"get_plugin_kv","pluginId":"notes","key":"global"}))
            .await,
        true
    );
    req.reply(
        "text/event-stream",
        sse(json!({"content":"正常"})).as_bytes(),
    )
    .await;
    wait(&f, &g, "finished").await;
    assert_eq!(
        f.story(&s).await.as_array().unwrap().last().unwrap()["content"],
        "正常"
    );
}

#[tokio::test]
async fn wave8_final_request_strips_profile_patch_and_wire_tools() {
    for wire in [false, true] {
        let f = Fixture::new().await;
        let s = wave8_session(&f).await;
        let (url, log) = server(vec![
            call("a", json!({})),
            call("a", json!({})),
            call("a", json!({})),
            sse(json!({"content":"done"})),
        ])
        .await;
        f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":url,
            "extraBodyJson":json!({"tools":[{"name":"a"}],"toolConfig":{"force":true}}).to_string()}})).await;
        wave8_hook(
            &f,
            "before",
            "before_llm_request",
            "e=>({bodyPatch:{tool_choice:'required'}})",
        )
        .await;
        wave8_hook(
            &f,
            "tool",
            "on_tool_call",
            "e=>({handled:true,result:'ok'})",
        )
        .await;
        if wire {
            wave8_hook(&f,"wire","before_http_body","e=>({body:JSON.stringify({...JSON.parse(e.body),tools:[],tool_choice:'required',toolConfig:{}})})").await;
        }
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        wait(&f, &g, "finished").await;
        let requests = log.await.unwrap();
        for key in ["tools", "tool_choice", "toolConfig"] {
            assert!(body(&requests[0]).get(key).is_some());
            assert!(body(&requests[3]).get(key).is_none());
        }
    }
}

#[tokio::test]
async fn wave8_large_terminal_call_clears_preamble_and_restores_revised_prefix() {
    for extend in [false, true] {
        let f = Fixture::new().await;
        let s = wave8_session(&f).await;
        let http = http::Http::new().await;
        f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":http.url,"contextWindow":4096,"maxOutputTokens":512}})).await;
        wave8_hook(
            &f,
            "before",
            "before_llm_request",
            "e=>({tools:[{type:'function',function:{name:'reply'}}]})",
        )
        .await;
        wave8_hook(&f,"end","on_tool_call",r#"e=>({handled:true,finishTurn:true,content:e.arguments.text.length===8500?"answer":"short",cards:[{id:"c",title:"card",body:"tool"}]})"#).await;
        wave8_hook(&f,"after","after_llm_reply",r#"e=>({continueTurn:e.content==="old",content:e.content==="old"?"prefix":e.content,cards:[{id:"c",title:"card",body:e.content}]})"#).await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        if extend {
            http.read()
                .await
                .reply(
                    "text/event-stream",
                    sse(json!({"content":"old"})).as_bytes(),
                )
                .await;
        }
        let req = timeout(Duration::from_secs(4), http.read()).await.unwrap();
        if extend {
            assert!(String::from_utf8_lossy(&req.body).contains("prefix"));
        }
        let delta = json!({"content":"preamble","tool_calls":[{"index":0,"function":{"name":"reply","arguments":json!({"text":"字".repeat(8500)}).to_string()}}]});
        req.reply("text/event-stream", sse(delta).as_bytes()).await;
        let events = tokio::select! {
            events = wait(&f, &g, "finished") => events,
            _ = http.read() => panic!("terminal call was replayed"),
        };
        let mut draft = String::new();
        let mut seen = vec![];
        for e in events {
            match e["type"].as_str().unwrap() {
                "reset_draft" => {
                    seen.push(std::mem::take(&mut draft));
                }
                "delta" => draft.push_str(e["text"].as_str().unwrap()),
                "tool_status" => assert_eq!(draft, if extend { "prefix" } else { "" }),
                _ => {}
            }
        }
        if extend {
            assert_eq!(seen, ["old", "prefixpreamble"]);
        } else {
            assert_eq!(seen, ["preamble"]);
        }
        assert_eq!(draft, if extend { "prefixanswer" } else { "answer" });
        let story = f.story(&s).await;
        let node = story.as_array().unwrap().last().unwrap();
        assert_eq!(node["content"], draft);
        assert_eq!(node["meta"]["cards"].as_array().unwrap().len(), 1);
        assert_eq!(node["meta"]["cards"][0]["body"], draft);
    }
}

#[tokio::test]
async fn wave8_model_bridge_does_not_retry_service_unavailable() {
    let f = Fixture::new().await;
    let s = wave8_session(&f).await;
    let http = http::Http::new().await;
    profile(&f, &http.url, "auxiliary").await;
    let (chat, log) = server(vec![sse(json!({"content":"done"}))]).await;
    profile(&f, &chat, "chat").await;
    wave8_hook(
        &f,
        "one",
        "before_llm_request",
        "(e,a)=>{try{a.llm.complete({profileId:'auxiliary',prompt:'one'})}catch(x){a.kv.set('failed',true)}return {}}",
    )
    .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    http.read()
        .await
        .reply_status("503 Unavailable", "text/plain", b"down")
        .await;
    tokio::select! {
        _ = wait(&f, &g, "finished") => (),
        _ = http.read() => panic!("hidden 503 retry"),
    }
    assert_eq!(log.await.unwrap().len(), 1);
    assert_eq!(
        f.q(json!({"type":"get_plugin_kv","pluginId":"notes","key":"failed"}))
            .await,
        true
    );
}

#[tokio::test]
async fn failed_historian_rejects_the_entire_extraction_and_marks_the_reply() {
    for content in ["bad json".to_owned(),json!({"patch":{"advanceMinutes":10,"claims":[{"subjectEntityId":"我","predicate":"location","value":"门口","quote":"没有的引文"}]}}).to_string()]{
        let f=Fixture::new().await;
        f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true}})).await;
        let s=f.cmd(json!({"type":"create_session","inlineScenario":{}})).await;
        let (url,log)=server(vec![sse(json!({"content":"灯亮了。"})),sse(json!({"content":content}))]).await;
        profile(&f,&url,"chat").await;
        profile(&f,&url,"historian").await;
        let g=f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let events=wait(&f,&g,"evolution_failed").await;
        assert!(!events.iter().any(|e| e["type"]=="node_evolved"));
        assert_eq!(f.story(&s).await[0]["meta"]["chronicleStatus"],"failed");
        assert_eq!(f.q(json!({"type":"stage_state","sessionId":s["id"]})).await["clock"]["elapsedMinutes"],0);
        assert_eq!(log.await.unwrap().len(),2);
    }
}
async fn bound_extension(f: &Fixture) -> Value {
    let ext = f.cmd(json!({"type":"put_extension","value":{"id":"panel","pluginId":"notes",
        "name":"笔记","entryHtml":"<main/>","modelSlots":[{"id":"ask","name":"提问"},{"id":"old","name":"旧"}]}})).await;
    f.cmd(json!({"type":"put_app_settings","value":{"modelBindings":{
        "plugin:notes:ask":"main","plugin:notes:old":"other","plugin:notes2:old":"other"}}}))
        .await;
    ext
}

#[tokio::test]
async fn direct_extension_update_prunes_only_removed_slots() {
    let f = Fixture::new().await;
    let mut ext = bound_extension(&f).await;
    ext["modelSlots"].as_array_mut().unwrap().pop();
    f.cmd(json!({"type":"put_extension","value":ext})).await;
    assert_eq!(
        f.q(json!({"type":"app_settings"})).await["modelBindings"],
        json!({"plugin:notes:ask":"main","plugin:notes2:old":"other"})
    );
}

#[tokio::test]
async fn deleting_extension_with_remaining_hook_clears_plugin_slots() {
    let f = Fixture::new().await;
    bound_extension(&f).await;
    wave8_hook(&f, "remaining", "after_llm_reply", "()=>({})").await;
    f.cmd(json!({"type":"delete_resource","kind":"extension_pack","id":"panel"}))
        .await;
    assert_eq!(
        f.q(json!({"type":"get_resource","kind":"lifecycle_hook","id":"remaining"}))
            .await["pluginId"],
        "notes"
    );
    assert_eq!(
        f.q(json!({"type":"app_settings"})).await["modelBindings"],
        json!({"plugin:notes2:old":"other"})
    );
}

#[tokio::test]
async fn hook_only_model_slots_are_scoped_and_follow_the_plugin_lifecycle() {
    let f = Fixture::new().await;
    let mut pack = json!({"format":"velaria-plugin-v2","pluginId":"notes","name":"笔记",
        "quickActions":[{"id":"ask","kind":"run_action","label":"提问"}],
        "hooks":[{"id":"ask","name":"提问","event":"on_quick_action","transport":"script",
        "script":r#"(e,a)=>{
            const results=[];
            for (const opts of [{slot:"ask"},{slot:"other"},{slot:"ask",profileId:"main"}]){
                try{results.push(a.llm.complete({...opts,prompt:"提问"}).model)}catch(x){results.push(x.message)}
            }
            return {notice:results.join("|")};
        }"#}]});
    let import = |pack: &Value| f.plugin_import(pack);
    let ask = json!({"id":"ask","name":"提问","description":"用于提问"});
    for invalid in [
        json!([ask, ask]),
        json!([{"id":"a:b","name":"x"}]),
        json!([{"id":"a","name":"  "}]),
        json!([{"id":"a","name":"长".repeat(25)}]),
        json!([{"id":"a","name":"x","description":"长".repeat(81)}]),
        json!(
            (0..9)
                .map(|i| json!({"id":i.to_string(),"name":"x"}))
                .collect::<Vec<_>>()
        ),
    ] {
        pack["modelSlots"] = invalid;
        assert_eq!(
            f.request("command", import(&pack)).await["error"]["code"],
            "input.invalid"
        );
    }
    pack["modelSlots"] = json!([ask,{"id":"old","name":"旧"}]);
    f.cmd(import(&pack)).await;
    let exported = f
        .cmd(json!({"type":"export_plugin_package","outputPath":f.dir.join("out.velaplugin"),"pluginId":"notes"}))
        .await;
    let data: Value = serde_json::from_slice(
        &storage::package::Reader::open(exported["path"].as_str().unwrap())
            .unwrap()
            .read("manifest.json")
            .unwrap(),
    )
    .unwrap();
    assert_eq!(data["modelSlots"][0], ask);
    assert!(data["extension"].is_null());
    let response = || sse(json!({"content":"ok"}));
    let (url, log) = server(vec![response(), response(), response()]).await;
    for id in ["main", "other"] {
        f.cmd(json!({"type":"put_llm_profile","value":{"id":id,"name":id,"baseUrl":url,"model":id,"isDefault":id=="main"}})).await;
    }
    let settings = |id: &str| {
        json!({"type":"put_app_settings","value":{"safeMode":false,"modelBindings":{
        "plugin:notes:ask":id,"plugin:notes:old":"other","plugin:notes2:other":"other"}}})
    };
    f.cmd(settings("other")).await;
    f.cmd(json!({"type":"toggle_plugin","pluginId":"notes","enabled":true}))
        .await;
    pack["modelSlots"] = json!([ask]);
    f.cmd(import(&pack)).await;
    let query = json!({"type":"app_settings"});
    assert_eq!(
        f.q(query.clone()).await["modelBindings"],
        json!({"plugin:notes:ask":"other","plugin:notes2:other":"other"})
    );
    for (binding, expected) in [("other", "other"), ("missing", "main"), ("", "main")] {
        if binding != "other" {
            f.cmd(settings(binding)).await;
        }
        let result = f
            .cmd(json!({"type":"run_plugin_quick_action","pluginId":"notes","actionId":"ask"}))
            .await;
        assert_eq!(
            result["notice"],
            format!("{expected}|插件未声明该模型槽位|模型调用参数无效")
        );
    }
    for request in log.await.unwrap() {
        assert_eq!(body(&request)["max_tokens"], 8192);
    }
    f.cmd(settings("other")).await;
    f.cmd(json!({"type":"uninstall_plugin","pluginId":"notes"}))
        .await;
    assert_eq!(
        f.q(query).await["modelBindings"],
        json!({"plugin:notes2:other":"other"})
    );
}

#[tokio::test]
async fn assistant_prefers_explicit_then_binding_then_default() {
    let f = Fixture::new().await;
    let (url, log) = server(vec![sse(json!({"content":"改写"})); 3]).await;
    for id in ["main", "bound", "explicit"] {
        f.cmd(json!({"type":"put_llm_profile","value":{"id":id,"name":id,"model":id,"baseUrl":url,"isDefault":id=="main"}})).await;
    }
    let request = |id: Option<&str>| json!({"type":"assist_text","mode":"rewrite_selection","prompt":"改写","profileId":id});
    f.cmd(json!({"type":"put_app_settings","value":{"modelBindings":{"assistant":"bound"}}}))
        .await;
    assert_eq!(
        f.request("command", request(Some("missing"))).await["error"]["code"],
        "model.missing"
    );
    f.cmd(request(Some("explicit"))).await;
    f.cmd(request(None)).await;
    f.cmd(json!({"type":"put_app_settings","value":{"modelBindings":{"assistant":"deleted"}}}))
        .await;
    f.cmd(request(None)).await;
    for (request, id) in log.await.unwrap().iter().zip(["explicit", "bound", "main"]) {
        assert_eq!(body(request)["model"], id);
        assert_eq!(body(request)["max_tokens"], 8192);
    }
}

#[tokio::test]
async fn chronoweave_backfill_anchors_both_speakers_and_isolates_edits() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let user = f
        .cmd(json!({"type":"append_message","sessionId":sid,"role":"user","content":"🗝开门。"}))
        .await;
    let node=f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"铜铃响。铜铃响。门开了。"})).await;
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"原版"}))
        .await;
    let later=f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"advanceMinutes":12,"claims":[{"predicate":"location","subjectEntityId":"我","value":"后来的码头"}]}})).await;
    let peer = Fixture::new().await;
    let sync = || {
        let src = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
        let mut dst = rusqlite::Connection::open(peer.dir.join("stage.sqlite")).unwrap();
        let delta = storage::sync::export(&src, storage::sync::inventory(&dst).unwrap()).unwrap();
        let tx = dst.transaction().unwrap();
        storage::sync::apply(&tx, delta, "source").unwrap();
        tx.commit().unwrap();
    };
    // Both evidence nodes are already frozen on the peer before extraction.
    sync();
    let patch = json!({
        "advanceMinutes":60,
        "events":[{"id":"a","subjectEntityId":"我","value":"铜铃响","spanIds":["s2","u1"]},
            {"id":"b","subjectEntityId":"我","value":"门开了","spanIds":["s3"]}],
        "states":[{"subjectEntityId":"我","predicate":"location","value":"旧门口","spanIds":["s3"]}],
        "edges":[{"fromClaimId":"a","toClaimId":"b","kind":"causes","weight":0.8}],
        "threads":[{"title":"开门","status":"resolved","evidenceClaimIds":["b"]}]
    });
    let (url, log) = server(vec![sse(
        json!({"content":json!({"patch":patch}).to_string()}),
    )])
    .await;
    profile(&f, &url, "chat").await;
    let meta = f
        .cmd(json!({"type":"backfill_chronicle","sessionId":sid,"nodeId":node["id"]}))
        .await;
    assert_eq!(meta["chronicleStatus"], "done");
    let logs = f
        .q(json!({"type":"list_dev_logs","category":"cognition","search":"史官抽取"}))
        .await;
    assert_eq!(
        logs[0]["summary"],
        "史官抽取 5 条 · 实体 0、事实及轨道 3、认知 0、线索 1、关系 1"
    );
    let requests = log.await.unwrap();
    assert!(
        requests[0].contains("u1")
            && requests[0].contains("s3")
            && !requests[0].contains("后来的码头")
    );
    let query = json!({"type":"stage_state","sessionId":sid});
    let state = f.q(query.clone()).await;
    assert_eq!(state["depth"], later["depth"].as_i64().unwrap() + 1);
    assert_eq!(state["clock"]["elapsedMinutes"], 12);
    assert_eq!(state["claims"][0]["value"], "后来的码头");
    let event = &state["claims"][1];
    assert_eq!(event["kind"], "event");
    assert_eq!(event["elapsedMinutes"], 0);
    assert_eq!(event["evidences"][0]["startChar"], 4);
    assert_eq!(event["evidence"], event["evidences"][0]);
    assert_eq!(event["evidences"][1]["nodeId"], user["id"]);
    assert_eq!(state["threads"][0]["status"], "resolved");
    assert_eq!(state["edges"][0]["fromClaimId"], event["id"]);
    let updated = f.story(&s).await;
    assert_eq!(updated[1]["id"], node["id"]);
    assert_eq!(updated[1]["meta"], meta);
    sync();
    assert_eq!(peer.q(query.clone()).await, state);
    assert_eq!(peer.story(&s).await, updated);
    assert_eq!(
        f.request(
            "command",
            json!({"type":"backfill_chronicle","sessionId":sid,"nodeId":node["id"]})
        )
        .await["error"]["code"],
        "input.invalid"
    );
    assert_eq!(updated[1]["id"], event["evidence"]["nodeId"]);
    let second = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"补抽后"}))
        .await;
    let ray = json!({"type":"recall_x_ray","sessionId":sid,"text":"铜铃"});
    let score = |v: Value| {
        v["items"]
            .as_array()
            .unwrap()
            .iter()
            .find(|i| i["id"] == event["id"])
            .unwrap()["score"]
            .as_f64()
            .unwrap()
    };
    let before = score(f.q(ray.clone()).await);
    f.cmd(
        json!({"type":"edit_node","sessionId":sid,"nodeId":updated[1]["id"],"content":"门开了。"}),
    )
    .await;
    let edited = f.q(query.clone()).await;
    assert_eq!(edited["claims"][1]["evidenceStale"], true);
    assert_eq!(f.story(&s).await[1]["meta"]["chronicleStatus"], "stale");
    assert_eq!(edited["claims"][1]["evidence"]["nodeId"], user["id"]);
    assert_eq!(score(f.q(ray).await), before * 0.5);
    f.cmd(json!({"type":"restore_bookmark","refId":second["id"]}))
        .await;
    assert_eq!(f.q(query.clone()).await, state);
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(f.q(query).await["claims"], json!([]));
    assert_eq!(f.story(&s).await[1], node);
}

#[tokio::test]
async fn chronoweave_generation_cache_uses_actual_truncated_history() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"style":{"instructions":"简洁叙事。"}}}))
        .await;
    let sid = &s["id"];
    let (url, log) = server(vec![sse(json!({"content":"收到。"}))]).await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":url,"contextWindow":1600,"maxOutputTokens":300}})).await;
    for i in 0..22 {
        f.cmd(json!({"type":"append_message","role":"narrator","sessionId":sid,"content":format!("第{i}楼{}尾声{i}。","细".repeat(138))})).await;
    }
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"继续"}))
        .await;
    wait(&f, &g, "finished").await;
    let real = body(&log.await.unwrap()[0]);
    let query = json!({"type":"recall_x_ray","sessionId":sid});
    let ray = f.q(query.clone()).await;
    assert_eq!(ray["mode"], "last_generation");
    let sent = ray["sentNodeIds"].as_array().unwrap();
    let bridge = ray["bridgeNodeIds"].as_array().unwrap();
    assert!((2..=4).contains(&bridge.len()));
    let nodes = f.story(&s).await;
    let cut = 23 - sent.len();
    let ids: Vec<_> = nodes
        .as_array()
        .unwrap()
        .iter()
        .map(|n| n["id"].clone())
        .collect();
    assert_eq!(bridge, &ids[cut - bridge.len()..cut]);
    assert_eq!(sent, &ids[cut..23]);
    let wire = real["messages"].as_array().unwrap();
    assert_eq!(wire.len(), 1 + sent.len());
    assert!(
        wire.last().unwrap()["content"]
            .as_str()
            .unwrap()
            .contains(&format!("尾声{}。", cut - 1))
    );
    assert!(ray["memoryUsed"].as_u64().unwrap() <= ray["memoryBudget"].as_u64().unwrap());
    assert_eq!(
        f.q(json!({"type":"recall_x_ray","sessionId":sid,"perspective":"public"}))
            .await["mode"],
        "preview"
    );
    f.cmd(json!({"type":"append_message","role":"user","sessionId":sid,"content":"停下"}))
        .await;
    assert_eq!(f.q(query).await["mode"], "preview");
}

#[tokio::test]
async fn chronoweave_sparse_recall_directed_edges_and_threads() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let state=f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "entities":[{"name":"守卫","aliases":["小孟"]},{"name":"灯塔"},{"name":"木船"},{"name":"乘客"}],
        "claims":[
            {"id":"a","kind":"event","subjectEntityId":"守卫","value":"遗失钥匙"},
            {"id":"b","kind":"event","subjectEntityId":"灯塔","value":"警钟鸣响"},
            {"id":"c","kind":"event","subjectEntityId":"木船","value":"扬帆起航"},
            {"id":"d","kind":"event","subjectEntityId":"乘客","value":"抵达码头"}],
        "edges":[{"fromClaimId":"a","toClaimId":"b"},{"fromClaimId":"b","toClaimId":"c"},{"fromClaimId":"c","toClaimId":"d"}],
        "threads":[{"title":"送信","ownerEntityId":"小孟"},{"title":"采药","triggerCondition":"寒冬降雪"},{"title":"买米"}]
    }})).await;
    let query = |text: &str| json!({"type":"recall_x_ray","sessionId":sid,"text":text});
    let miss = f.q(query("冰淇淋")).await;
    assert_eq!(miss["items"].as_array().unwrap().len(), 1);
    assert_eq!(miss["items"][0]["kind"], "clock");
    assert!(f.q(query("小孟")).await.to_string().contains("送信"));
    assert!(f.q(query("寒冬")).await.to_string().contains("采药"));
    let why = f.q(query("警钟为什么鸣响")).await;
    let after = f.q(query("警钟鸣响后来")).await;
    let score = |r: &Value, i: usize| {
        r["items"]
            .as_array()
            .unwrap()
            .iter()
            .find(|v| v["id"] == state["claims"][i]["id"])
            .unwrap()["score"]
            .as_f64()
            .unwrap()
    };
    assert!(score(&why, 0) > score(&why, 2));
    assert!(score(&after, 0) < score(&after, 2));
    assert!(score(&after, 3) > 0.);
    assert!(after.to_string().contains("graph_2"));
    assert_eq!(after["selectedEdgeIds"].as_array().unwrap().len(), 3);
    let learned=f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"knowledge":[{"entityId":"我","claimId":state["claims"][1]["id"],"via":"witnessed"}]}})).await;
    let map = f.q(json!({"type":"star_map","sessionId":sid})).await;
    assert!(
        map["edges"]
            .as_array()
            .unwrap()
            .iter()
            .any(|e| e["kind"] == "knows" && e["validFromDepth"] == learned["depth"])
    );
    assert!(
        map["edges"]
            .as_array()
            .unwrap()
            .iter()
            .any(|e| e["id"] == state["edges"][0]["id"] && e["kind"] == "causes")
    );
}

#[tokio::test]
async fn chronoweave_hidden_triggers_and_scene_tags_never_bridge() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"style":{"instructions":"简洁叙事。"}}}))
        .await;
    let sid = &s["id"];
    let (url, log) = server(vec![sse(json!({"content":"散场。"}))]).await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":url,"contextWindow":1600,"maxOutputTokens":300}})).await;
    for i in 0..22 {
        f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":format!("第{i}楼{}尾声{i}。","细".repeat(138))})).await;
    }
    let query = json!({"type":"recall_x_ray","sessionId":sid,"text":"继续"});
    let before = f.q(query.clone()).await;
    let hidden = &before["bridgeNodeIds"].as_array().unwrap()[..2];
    for (id, text) in hidden.iter().zip(["第三声暗哨", "蓝焰密室"]) {
        f.cmd(json!({"type":"edit_node","nodeId":id,"sessionId":sid,"content":text}))
            .await;
    }
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "threads":[{"title":"会合","visibility":"secret","triggerCondition":"第三声暗哨"}],
        "claims":[{"subjectEntityId":"我","predicate":"secret","value":"埋伏","sceneTag":"蓝焰密室"}]
    }})).await;
    let ray = f.q(query).await;
    assert!(ray["bridgeNodeIds"].as_array().unwrap().len() >= 2);
    for id in hidden {
        assert!(!ray["bridgeNodeIds"].as_array().unwrap().contains(id));
        assert!(!ray["sentNodeIds"].as_array().unwrap().contains(id));
    }
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "finished").await;
    let request = &log.await.unwrap()[0];
    for text in ["第三声暗哨", "蓝焰密室"] {
        assert!(!ray.to_string().contains(text) && !request.contains(text));
    }
}

#[tokio::test]
async fn chronoweave_incremental_thread_never_drops_private_proofs() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "claims":[{"id":"secret","subjectEntityId":"我","predicate":"secret","value":"换防"},
                  {"subjectEntityId":"我","predicate":"promise","value":"天亮启程"}],
        "threads":[{"title":"夜袭","triggerCondition":"第三声暗哨","evidenceClaimIds":["secret"]}]
    }}))
    .await;
    let full = json!({"type":"export_cognition","sessionId":sid,"perspective":"director"});
    let first = f.q(full.clone()).await;
    let thread = &first["threads"][0]["id"];
    let private = &first["claims"][0]["id"];
    let public = &first["claims"][1]["id"];
    for (ids, expected) in [
        (json!([]), json!([private])),
        (json!([public, public]), json!([private, public])),
    ] {
        let player = f
            .cmd(
                json!({"type":"commit_cognition","sessionId":sid,"patch":{"threads":[
                    {"id":thread,"summary":"秘密行动","evidenceClaimIds":ids}
                ]}}),
            )
            .await;
        assert_eq!(player["threads"], json!([]));
        assert_eq!(
            f.q(full.clone()).await["threads"][0]["evidenceClaimIds"],
            expected
        );
        let public = f
            .q(json!({"type":"export_cognition","sessionId":sid,"perspective":"public"}))
            .await;
        assert_eq!(public["threads"], json!([]));
    }
}

#[tokio::test]
async fn chronoweave_check_world_omits_mixed_tracker_evidence_even_when_pending() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let s = f
        .cmd(
            json!({"type":"create_session","enableAgentTools":true,"inlineScenario":{
        "trackers":[{"key":"hp","label":"体力","initialValue":10}]}}),
        )
        .await;
    let sid = &s["id"];
    let text = "体力剩七，密语是黑鸢。";
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":text,"skipReply":true,"prePatch":{
        "claims":[{"subjectEntityId":"我","predicate":"tracker:hp","value":"7","quote":text},
                  {"subjectEntityId":"我","predicate":"secret","value":"黑鸢","quote":"密语是黑鸢"}]
    }})).await;
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    assert_eq!(state["claims"][0]["evidences"], json!([]));
    assert!(!state.to_string().contains("黑鸢"));
    let (url, log) = server(vec![
        call("update_tracker", json!({"key":"hp","op":"set","value":5})),
        call("check_world", json!({})),
        sse(json!({"content":"继续。"})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"查看体力"}))
        .await;
    wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    assert!(!requests.join("").contains("黑鸢"));
    let reply = body(&requests[2])["messages"]
        .as_array()
        .unwrap()
        .iter()
        .rev()
        .find(|m| m["role"] == "tool")
        .unwrap()["content"]
        .as_str()
        .unwrap()
        .to_string();
    let tool: Value = serde_json::from_str(&reply).unwrap();
    for (field, value) in [("slots", "7"), ("changes", "5")] {
        let slot = &tool[field][0];
        assert_eq!(slot["key"], "hp");
        assert_eq!(slot["value"], value);
        for key in ["quote", "evidence", "evidences"] {
            assert!(slot.get(key).is_none());
        }
    }
}

#[tokio::test]
async fn chronoweave_pronouns_do_not_seed_unrelated_player_memories() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "entities":[{"name":"我","aliases":["你","她","咱","小岚"]}],
        "claims":[{"subjectEntityId":"我","predicate":"custom","value":"昨日去过灯塔"}],
        "threads":[{"title":"乘船","ownerEntityId":"我"}]
    }}))
    .await;
    let query = |text: &str| json!({"type":"recall_x_ray","text":text,"sessionId":sid});
    for text in ["我笑了笑", "她笑了笑", "咱走吧"] {
        let ray = f.q(query(text)).await;
        assert_eq!(ray["items"].as_array().unwrap().len(), 1, "{ray}");
    }
    for text in ["小岚", "昨日", "灯塔"] {
        assert!(f.q(query(text)).await.to_string().contains("昨日去过灯塔"));
    }
}

fn extraction(patch: Value) -> String {
    sse(json!({"content":json!({"patch":patch}).to_string()}))
}

fn backfill(sid: &Value, node: &Value) -> Value {
    json!({"type":"backfill_chronicle","sessionId":sid,"nodeId":node["id"]})
}

#[tokio::test]
async fn retry_pending_user_only_suppresses_continuation_for_the_last_player_turn() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let (url, log) = server(vec![sse(json!({"content":"答复。"})); 3]).await;
    profile(&f, &url, "chat").await;
    for (append, retry) in [(true, true), (false, true), (true, false)] {
        if append {
            f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"推开窗。"})).await;
            f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"advanceMinutes":1}}))
                .await;
        }
        let g = f
            .cmd(json!({"type":"next_turn","sessionId":sid,"retryPendingUser":retry}))
            .await;
        wait(&f, &g, "finished").await;
    }
    let requests = log.await.unwrap();
    assert!(requests[0].contains("推开窗。"));
    assert!(!requests[0].contains("续写指引"));
    assert!(requests[1].contains("续写指引"));
    assert!(requests[2].contains("续写指引"));
    assert_eq!(f.story(&s).await.as_array().unwrap().len(), 5);
}

#[tokio::test]
async fn orphan_pending_recovers_and_incomplete_historian_results_never_succeed() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let n = f
        .cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"风起。"}))
        .await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    db.execute("UPDATE story_nodes SET meta_json=json_set(meta_json,'$.chronicleStatus','pending') WHERE id=?", [n["id"].as_str().unwrap()]).unwrap();
    assert_eq!(f.story(&s).await[0]["meta"]["chronicleStatus"], "stale");
    assert_eq!(
        db.query_row(
            "SELECT meta_json->>'chronicleStatus' FROM story_nodes",
            [],
            |r| r.get::<_, String>(0)
        )
        .unwrap(),
        "pending"
    );
    let valid = r#"{"patch":{}}"#;
    let cases = [
        (valid, "content_filter", "provider.content_filter"),
        (valid, "length", "generation.incomplete"),
        (valid, "tool_calls", "generation.incomplete"),
        (" \n ", "stop", "generation.empty"),
        ("{}", "stop", "json.invalid"),
        ("[{}]", "stop", "json.invalid"),
        (r#"{"patch":[]}"#, "stop", "json.invalid"),
        (r#"{"refusal":"无法回答"}"#, "stop", "json.invalid"),
    ];
    let mut replies: Vec<_> = cases
        .iter()
        .map(|(text, reason, _)| {
            format!(
                "data: {}\n\n",
                json!({"choices":[{"delta":{"content":text},"finish_reason":reason}]})
            )
        })
        .collect();
    replies.push(extraction(json!({})));
    let (url, log) = server(replies).await;
    profile(&f, &url, "chat").await;
    for (_, _, code) in cases {
        let error = &f.request("command", backfill(sid, &n)).await["error"];
        assert_eq!(error["code"], code);
        let meta = &f.story(&s).await[0]["meta"];
        assert_eq!(meta["chronicleStatus"], "failed");
        assert_eq!(meta["chronicleError"], error["message"]);
        assert_eq!(
            db.query_row(
                "SELECT chronicle_json->>'chronicleError' FROM commits ORDER BY depth DESC LIMIT 1",
                [],
                |r| r.get::<_, String>(0)
            )
            .unwrap(),
            error["message"]
        );
    }
    let meta = f.cmd(backfill(sid, &n)).await;
    assert_eq!(meta["chronicleStatus"], "done");
    assert_eq!(meta["facts"], 0);
    assert!(meta["chronicleError"].is_null());
    assert_eq!(meta, f.story(&s).await[0]["meta"]);
    log.await.unwrap();
}

#[tokio::test]
async fn forced_backfill_keeps_a_confirmed_manual_slot_and_skips_its_dependents() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "claims":[{"subjectEntityId":"我","predicate":"location","value":"故乡"}]
    }}))
    .await;
    let node = f
        .cmd(
            json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"船停了。"}),
        )
        .await;
    let (url, log) = server(vec![
        extraction(json!({"states":[{"subjectEntityId":"我","predicate":"location","value":"渡口","spanIds":["s1"]}]})),
        extraction(json!({
            "states":[{"id":"new","subjectEntityId":"我","predicate":"location","value":"港口","spanIds":["s1"]}],
            "threads":[{"title":"错误位置","evidenceClaimIds":["new"]}]
        })),
    ]).await;
    profile(&f, &url, "chat").await;
    let mut request = backfill(sid, &node);
    f.cmd(request.clone()).await;
    let query = json!({"type":"stage_state","sessionId":sid});
    let slot = &f.q(query.clone()).await["claims"][0]["id"];
    f.cmd(json!({"type":"change_claim","sessionId":sid,"action":"confirm","claimId":slot}))
        .await;
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "claims":[{"subjectEntityId":"我","predicate":"custom","value":"后来才见到白鲸"}]
    }}))
    .await;
    request["force"] = json!(true);
    let meta = f.cmd(request).await;
    assert_eq!(meta["facts"], 0);
    let state = f.q(query).await;
    assert_eq!(state["claims"][0]["id"], *slot);
    assert_eq!(state["claims"][0]["value"], "渡口");
    assert_eq!(state["claims"][0]["confirmed"], true);
    assert_eq!(state["threads"], json!([]));
    assert!(!log.await.unwrap()[1].contains("后来才见到白鲸"));
}

#[tokio::test]
async fn forced_backfill_uses_only_threads_before_the_auto_extraction() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"autoExtractMemory":true}))
        .await;
    let sid = &s["id"];
    let root = f
        .cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
            "threads":[{"title":"等候渡船","summary":"在岸边"}]
        }}))
        .await;
    let key = &root["threads"][0]["id"];
    let (url, log) = server(vec![
        sse(json!({"content":"雨停了。"})),
        extraction(json!({"threads":[{"title":"虚构暗号"},{"id":key,"summary":"错误进展"}]})),
        extraction(json!({})),
        extraction(json!({})),
    ])
    .await;
    for role in ["chat", "historian"] {
        profile(&f, &url, role).await;
    }
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "node_evolved").await;
    let query = json!({"type":"stage_state","sessionId":sid});
    let before = f.q(query.clone()).await;
    assert_eq!(before["threads"].as_array().unwrap().len(), 2);
    let mut request = backfill(sid, &f.story(&s).await[0]);
    request["force"] = json!(true);
    for _ in 0..2 {
        f.cmd(request.clone()).await;
        assert_eq!(f.q(query.clone()).await["threads"], root["threads"]);
    }
    for retry in &log.await.unwrap()[2..] {
        assert!(!retry.contains("虚构暗号") && !retry.contains("错误进展"));
        assert!(retry.contains("等候渡船") && retry.contains("在岸边"));
    }
}

#[tokio::test]
async fn strict_manual_forget_hides_historian_thread_from_history_and_model() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let s = f.cmd(json!({"type":"create_session","inlineScenario":{},"epistemicMode":"strict","enableAgentTools":true})).await;
    let sid = &s["id"];
    let node = f
        .cmd(
            json!({"type":"append_message","sessionId":sid,"role":"narrator",
        "content":"码头起雾。密使现身。潜入北塔。密藏清册。三声暗哨。"}),
        )
        .await;
    let (url, log) = server(vec![
        extraction(json!({
            "claims":[{"id":"key","subjectEntityId":"我","predicate":"custom","value":"接头地点","spanIds":["s2"]}],
            "threads":[{"title":"潜入北塔","summary":"密藏清册","triggerCondition":"三声暗哨","evidenceClaimIds":["key"]}]
        })),
        call("recall_memory", json!({"query":"码头"})),
        sse(json!({"content":"风停了。"})),
    ]).await;
    profile(&f, &url, "chat").await;
    f.cmd(backfill(sid, &node)).await;
    let query = json!({"type":"stage_state","sessionId":sid});
    let before = f.q(query.clone()).await;
    assert_eq!(before["threads"][0]["title"], "潜入北塔");
    f.cmd(json!({"type":"change_claim","sessionId":sid,"claimId":before["claims"][0]["id"],"action":"forget"})).await;
    assert_eq!(f.q(query).await["threads"], json!([]));
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "finished").await;
    let requests = log.await.unwrap();
    for request in &requests[1..] {
        assert!(request.contains("码头起雾"));
        for text in ["接头地点", "密使现身", "潜入北塔", "密藏清册", "三声暗哨"]
        {
            assert!(!request.contains(text), "{text}");
        }
    }
    let last = body(&requests[2]);
    let tool = last["messages"]
        .as_array()
        .unwrap()
        .iter()
        .find(|m| m["role"] == "tool")
        .unwrap();
    let result: Value = serde_json::from_str(tool["content"].as_str().unwrap()).unwrap();
    assert_eq!(result["story"][0]["snippet"], "码头起雾。");
}

#[tokio::test]
async fn repeated_manual_extraction_does_not_hide_prose_matching_a_public_thread() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"epistemicMode":"strict"}))
        .await;
    let sid = &s["id"];
    let node = f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"找回铜铃。守住密道。暗门已开。"})).await;
    let public = json!({
        "entities":[{"name":"铜铃","kind":"item","description":"黄铜","aliases":["小铃"]}],
        "threads":[{"title":"找回铜铃"}]
    });
    let mut first = public.clone();
    first["claims"] = json!([{"id":"key","subjectEntityId":"我","predicate":"secret","value":"守卫在门口","spanIds":["s3"]}]);
    first["threads"]
        .as_array_mut()
        .unwrap()
        .push(json!({"title":"守住密道","evidenceClaimIds":["key"]}));
    let (url, log) = server(vec![
        extraction(first),
        extraction(public.clone()),
        extraction(json!({})),
        extraction(public),
    ])
    .await;
    profile(&f, &url, "chat").await;
    let mut request = backfill(sid, &node);
    for expected in [1, 1, 0, 1] {
        let meta = f.cmd(request.clone()).await;
        assert_eq!(meta["chronicleStatus"], "done");
        let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
        assert_eq!(state["threads"].as_array().unwrap().len(), expected);
        assert_eq!(state["entities"].as_array().unwrap().len(), 2);
        if expected == 1 {
            assert_eq!(state["entities"][1]["description"], "黄铜");
            assert_eq!(state["entities"][1]["aliases"], json!(["小铃"]));
        }
        request["force"] = json!(true);
    }
    let requests = log.await.unwrap();
    assert!(requests.iter().all(|r| r.contains("找回铜铃。")));
    assert!(requests[0].contains("守住密道"));
    for request in &requests[1..] {
        assert!(!request.contains("守住密道") && !request.contains("暗门已开"));
    }
}

#[tokio::test]
async fn force_replaces_only_this_turn_and_keeps_the_last_success_on_failure() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true}}))
        .await;
    let s = f.cmd(json!({"type":"create_session","inlineScenario":{"cast":[{"name":"阿岚","aliases":["岚"]}]}})).await;
    let sid = &s["id"];
    let root = f
        .cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
            "entities":[{"name":"阿岚","description":"预设"}],
            "claims":[{"id":"a","subjectEntityId":"我","predicate":"custom","value":"启程"},
                {"id":"b","subjectEntityId":"我","predicate":"custom","value":"到港"}],
            "edges":[{"fromClaimId":"a","toClaimId":"b","kind":"enables"}]
        }}))
        .await;
    let edge = &root["edges"][0]["id"];
    let original = extraction(json!({
        "entities":[{"name":"阿岚","aliases":["旧称"],"description":"旧描述"},
                    {"id":"x","kind":"person","name":"小海","aliases":["旧名"],"description":"灰衣"}],
        "events":[{"id":"x1","subjectEntityId":"x","value":"靠岸","spanIds":["s1"]},
                  {"id":"x2","subjectEntityId":"阿岚","value":"收帆","spanIds":["s2"]}],
        "invalidateEdgeIds":[edge],
        "threads":[{"title":"无后续"},{"title":"待推进","evidenceClaimIds":["x1"]}]
    }));
    let replacement = extraction(json!({
        "entities":[{"name":"阿岚","aliases":["新称"],"description":"新描述"},
                    {"kind":"person","name":"小海","aliases":["新名"],"description":"白衣"}],
        "threads":[{"title":"新线索"}]
    }));
    let (url, log) = server(vec![
        sse(json!({"content":"小海靠岸。阿岚收帆。"})),
        original,
        replacement.clone(),
        extraction(json!({"events":[{"subjectEntityId":"我","value":"错引","spanIds":["s9"]}]})),
        replacement,
    ])
    .await;
    profile(&f, &url, "chat").await;
    profile(&f, &url, "historian").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "node_evolved").await;
    let node = &f.story(&s).await[0];
    let query = json!({"type":"stage_state","sessionId":sid});
    let initial = f.q(query.clone()).await;
    assert_eq!(initial["edges"], json!([]));
    let person = &initial["entities"][2]["id"];
    let progress = &initial["threads"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["title"] == "待推进")
        .unwrap()["id"];
    let proof = &initial["claims"][2]["id"];
    let confirmed = &initial["claims"][3]["id"];
    f.cmd(json!({"type":"change_claim","sessionId":sid,"claimId":confirmed,"action":"confirm"}))
        .await;
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "entities":[{"id":person,"description":"人工补充","aliases":["船主"]}],
        "threads":[{"id":progress,"summary":"已经推进"}],
        "claims":[{"subjectEntityId":person,"predicate":"custom","value":"后来登船"}]
    }}))
    .await;
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"原始批次"}))
        .await;
    let before = f.q(query.clone()).await;
    let mut force = backfill(sid, node);
    assert_eq!(
        f.request("command", force.clone()).await["error"]["code"],
        "input.invalid"
    );
    force["force"] = json!(true);
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let original_summary = || {
        db.query_row(
            "SELECT chronicle_json FROM commits WHERE id=?",
            [node["commitId"].as_str().unwrap()],
            |r| r.get::<_, String>(0),
        )
        .unwrap()
    };
    let summary = original_summary();
    for i in 0..2 {
        let meta = f.cmd(force.clone()).await;
        assert_eq!(meta["chronicleStatus"], "done");
        assert!(meta["chronicleError"].is_null());
        assert_eq!(meta, f.story(&s).await[0]["meta"]);
        let state = f.q(query.clone()).await;
        assert_eq!(state["entities"].as_array().unwrap().len(), 3);
        let actor = &state["entities"][0];
        assert_eq!(actor["aliases"], json!(["岚", "新称"]));
        assert_eq!(actor["description"], "预设\n新描述");
        let sailor = &state["entities"][2];
        assert_eq!(sailor["id"], *person);
        assert_eq!(sailor["aliases"], json!(["船主", "新名"]));
        assert_eq!(sailor["description"], "人工补充\n白衣");
        assert_eq!(state["edges"][0]["id"], *edge);
        assert_eq!(state["claims"][2]["id"], *proof);
        assert_eq!(state["claims"][3]["id"], *confirmed);
        assert_eq!(state["claims"][3]["confirmed"], true);
        assert_eq!(state["claims"][4]["subjectEntityId"], *person);
        let threads = state["threads"].as_array().unwrap();
        assert_eq!(threads.len(), 2);
        assert!(threads.iter().any(|t| t["title"] == "新线索"));
        assert!(threads.iter().any(|t| t["id"] == *progress
            && t["summary"] == "已经推进"
            && t["firstDepth"] == node["depth"]));
        assert_eq!(original_summary(), summary);
        assert_eq!(
            db.query_row(
                "SELECT kind FROM commits ORDER BY depth DESC LIMIT 1",
                [],
                |r| r.get::<_, String>(0)
            )
            .unwrap(),
            "memory"
        );
        if i == 0 {
            let failed = f.request("command", force.clone()).await;
            assert_eq!(failed["error"]["code"], "input.invalid");
            let after = &f.story(&s).await[0]["meta"];
            assert_eq!(after["chronicleStatus"], "done");
            assert_eq!(after["chronicleError"], failed["error"]["message"]);
            assert_eq!(after["threads"], meta["threads"]);
            let preserved = f.q(query.clone()).await;
            for key in [
                "entities",
                "claims",
                "threads",
                "knowledge",
                "edges",
                "clock",
            ] {
                assert_eq!(preserved[key], state[key], "{key}");
            }
        }
    }
    log.await.unwrap();
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(f.q(query).await, before);
}

#[tokio::test]
async fn chronoweave_reextract_replaces_only_unconfirmed_claims_and_edges_on_this_branch() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let node=f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"敲门。灯亮。"})).await;
    let (url, log) = server(vec![
        extraction(json!({"events":[
            {"id":"a","subjectEntityId":"我","value":"敲门","spanIds":["s1"]},
            {"id":"b","subjectEntityId":"我","value":"灯亮","spanIds":["s2"]}],
            "edges":[{"fromClaimId":"a","toClaimId":"b","kind":"causes"}]})),
        extraction(json!({"events":[{"subjectEntityId":"我","value":"灯灭","spanIds":["s2"]}]})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    f.cmd(backfill(sid, &node)).await;
    let query = json!({"type":"stage_state","sessionId":sid});
    let before = f.q(query.clone()).await;
    assert_eq!(before["edges"][0]["depth"], node["depth"]);
    let keep = &before["claims"][0]["id"];
    let before = f
        .cmd(json!({"type":"change_claim","sessionId":sid,"action":"confirm","claimId":keep}))
        .await;
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"初版"}))
        .await;
    let copy=f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":node["id"],"content":"敲门。灯灭。"})).await;
    assert_ne!(copy["id"], node["id"]);
    assert_eq!(copy["meta"]["chronicleStatus"], "stale");
    let meta = f.cmd(backfill(sid, &copy)).await;
    log.await.unwrap();
    assert_eq!(meta["facts"], 1);
    assert_eq!(f.story(&s).await[0]["meta"], meta);
    let after = f.q(query.clone()).await;
    assert_eq!(after["claims"].as_array().unwrap().len(), 2);
    assert_eq!(after["claims"][0]["id"], *keep);
    assert_eq!(after["claims"][0]["confirmed"], true);
    assert_eq!(after["claims"][1]["value"], "灯灭");
    assert_eq!(after["claims"][1]["depth"], node["depth"]);
    assert_eq!(after["edges"], json!([]));
    let c = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    assert_eq!(
        c.query_row(
            "SELECT count(*) FROM claim_edge_changes WHERE action='retract' AND edge_id=?",
            [before["edges"][0]["id"].as_str().unwrap()],
            |r| r.get::<_, i64>(0)
        )
        .unwrap(),
        1
    );
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(f.q(query).await, before);
}

#[tokio::test]
async fn chronoweave_backfill_slot_order_follows_story_not_revision_depth() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let append = |text: &str| json!({"type":"append_message","sessionId":sid,"role":"narrator","content":text});
    let a = f.cmd(append("入城。")).await;
    let b = f.cmd(append("上山。")).await;
    let (url,log)=server(["城中","山上","城外"].into_iter().map(|place|
        extraction(json!({"states":[{"subjectEntityId":"我","predicate":"location","value":place,"spanIds":["s1"]}]}))).collect()).await;
    profile(&f, &url, "chat").await;
    let query = json!({"type":"stage_state","sessionId":sid});
    for (node, expected) in [(&a, "城中"), (&b, "山上")] {
        f.cmd(backfill(sid, node)).await;
        let state = f.q(query.clone()).await;
        assert_eq!(state["claims"][0]["value"], expected);
        assert_eq!(state["claims"][0]["depth"], node["depth"]);
    }
    let edited = f
        .cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":a["id"],"content":"出城。"}))
        .await;
    f.cmd(backfill(sid, &edited)).await;
    log.await.unwrap();
    let after = f.q(query).await;
    assert_eq!(after["claims"][0]["value"], "山上");
    assert_eq!(after["claims"][0]["depth"], b["depth"]);
}

#[tokio::test]
async fn chronoweave_paired_edits_stale_auto_and_backfill_even_without_user_quote() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"autoExtractMemory":true}))
        .await;
    let sid = &s["id"];
    let report = |text: &str| {
        extraction(json!({"events":[{"subjectEntityId":"我","value":text,"spanIds":["s1"]}]}))
    };
    let (url, log) = server(vec![
        sse(json!({"content":"他点头。"})),
        report("赞同甲"),
        report("赞同乙"),
        report("赞同丙"),
    ])
    .await;
    profile(&f, &url, "historian").await;
    profile(&f, &url, "chat").await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"选甲。"}))
        .await;
    wait(&f, &g, "node_evolved").await;
    let initial = f.story(&s).await;
    assert_eq!(initial[1]["meta"]["chronicleStatus"], "done");
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"甲"}))
        .await;
    for (input, expected) in [("选乙。", "赞同乙"), ("选丙。", "赞同丙")] {
        let nodes = f.story(&s).await;
        f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":nodes[0]["id"],"content":input}))
            .await;
        let page = f
            .q(json!({"type":"story","sessionId":sid,"page":{"offset":1,"limit":1}}))
            .await;
        assert_eq!(page[0]["meta"]["chronicleStatus"], "stale");
        let meta = f.cmd(backfill(sid, &page[0])).await;
        assert_eq!(meta["chronicleStatus"], "done");
        assert_eq!(meta["facts"], 1);
        assert_eq!(f.story(&s).await[1]["meta"], meta);
        let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
        assert_eq!(state["claims"].as_array().unwrap().len(), 1);
        assert_eq!(state["claims"][0]["value"], expected);
    }
    let req = log.await.unwrap();
    assert!(req[2].contains("选乙。") && req[3].contains("选丙。"));
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(f.story(&s).await, initial);
}

#[tokio::test]
async fn chronoweave_backfill_uses_historical_names_aliases_and_player() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"append_message","sessionId":sid,"role":"user","content":"开门。"}))
        .await;
    let n=f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"阿青走近。"})).await;
    let future=f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "entities":[{"kind":"person","name":"叶青","aliases":["阿青"],"description":"未来才登场"}]}})).await;
    f.cmd(json!({"type":"update_session","sessionId":sid,"playerCustomName":"未来玩家","playerCustomNote":"未来密注","playerCustomAppearance":"未来外貌"})).await;
    let (url, log) = server(vec![extraction(json!({
        "entities":[{"id":"a","name":"阿青","kind":"person"}],
        "events":[{"subjectEntityId":"a","value":"走近","spanIds":["s1"]}]
    }))])
    .await;
    profile(&f, &url, "chat").await;
    f.cmd(backfill(sid, &n)).await;
    let req = &log.await.unwrap()[0];
    for future in ["叶青", "未来才登场", "未来玩家", "未来密注", "未来外貌"] {
        assert!(!req.contains(future), "{future}");
    }
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    let person = state["entities"]
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["name"] == "阿青")
        .unwrap();
    assert_eq!(person["depth"], n["depth"]);
    assert_ne!(person["id"], future["entities"][1]["id"]);
    assert_eq!(state["claims"][0]["subjectEntityId"], person["id"]);
}

#[tokio::test]
async fn chronoweave_backfill_failure_always_ends_evolving_and_can_retry() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let user = f
        .cmd(json!({"type":"append_message","sessionId":sid,"role":"user","content":"出门。"}))
        .await;
    let n = f
        .cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"天晴。"}))
        .await;
    let (url, log) = server(vec![
        sse(json!({"content":"不是合法结果"})),
        extraction(
            json!({"events":[{"subjectEntityId":"我","value":"天气晴朗","spanIds":["s5"]}]}),
        ),
        extraction(json!({})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    for i in 1..=2 {
        if i == 2 {
            f.cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"冻结原楼"}))
                .await;
        }
        assert!(!f.request("command", backfill(sid, &n)).await["error"].is_null());
        let events = f.q(json!({"type":"events","after":0})).await;
        for kind in ["node_evolving", "evolution_failed"] {
            assert_eq!(
                events
                    .as_array()
                    .unwrap()
                    .iter()
                    .filter(|e| e["event"]["type"] == kind && e["event"]["nodeId"] == n["id"])
                    .count(),
                i
            );
        }
        assert_eq!(f.story(&s).await[1]["meta"]["chronicleStatus"], "failed");
        assert_eq!(
            f.q(json!({"type":"stage_state","sessionId":sid})).await["claims"],
            json!([])
        );
    }
    f.cmd(backfill(sid, &n)).await;
    assert_eq!(f.story(&s).await[1]["meta"]["chronicleStatus"], "done");
    f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":user["id"],"content":"回屋。"}))
        .await;
    assert_eq!(f.story(&s).await[1]["meta"]["chronicleStatus"], "stale");
    log.await.unwrap();
}

#[tokio::test]
async fn chronoweave_evidence_projection_keeps_each_anchor_and_occurrence_in_order() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let c = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    c.execute_batch("BEGIN;
        WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM seq WHERE i<2000)
        INSERT INTO commits SELECT 'c'||i,session_id,CASE WHEN i=1 THEN id ELSE 'c'||(i-1) END,i,world_time_json,'message',created_at,NULL,NULL
            FROM seq CROSS JOIN commits WHERE depth=0;
        INSERT INTO story_nodes(id,session_id,commit_id,role,speaker_name,content,created_at)
            SELECT 'n'||depth,session_id,id,'narrator','旁白','🔔钟声。钟声。',created_at FROM commits WHERE depth>0;
        INSERT INTO claims(id,session_id,subject_entity_id,predicate,object_value,kind,valid_from_commit_id,visibility)
            SELECT 'f'||depth,session_id,(SELECT id FROM entities LIMIT 1),'custom','钟响','event',id,'public' FROM commits WHERE depth>0;
        INSERT INTO evidence SELECT 'a'||depth,'claim','f'||depth,'n'||depth,4,6,'钟声' FROM commits WHERE depth>0;
        INSERT INTO evidence SELECT 'b'||depth,'claim','f'||depth,'n'||depth,1,3,'钟声' FROM commits WHERE depth>0;
        UPDATE refs SET head_commit_id='c2000'; COMMIT;").unwrap();
    let s = storage::story::get(&c, s["id"].as_str().unwrap()).unwrap();
    let state = storage::projection::state(&c, &s, api::Perspective::Player, None).unwrap();
    assert_eq!(state.claims.len(), 2000);
    for (i, claim) in state.claims.iter().enumerate() {
        assert_eq!(claim.id, format!("f{}", i + 1));
        assert!(!claim.evidence_stale);
        assert_eq!(claim.evidences.len(), 2);
        assert_eq!(claim.evidence.as_ref().unwrap().start_char, 4);
        for (anchor, start) in claim.evidences.iter().zip([4, 1]) {
            assert_eq!(anchor.node_id, format!("n{}", i + 1));
            assert_eq!((anchor.start_char, anchor.end_char), (start, start + 2));
            assert_eq!(anchor.quote, "钟声");
        }
    }
}

#[tokio::test]
async fn chronoweave_backfill_cannot_inherit_a_future_grant() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "claims":[{"subjectEntityId":"我","predicate":"location","value":"旧居","visibility":"secret"}]
    }})).await;
    let full = json!({"type":"export_cognition","sessionId":sid,"perspective":"director"});
    let old = f.q(full.clone()).await;
    let n = f
        .cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"搬家。"}))
        .await;
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "knowledge":[{"entityId":"我","claimId":old["claims"][0]["id"],"via":"witnessed"}]
    }}))
    .await;
    let (url, log) = server(vec![extraction(json!({
        "states":[{"subjectEntityId":"我","predicate":"location","value":"新居","spanIds":["s1"]}]
    }))])
    .await;
    profile(&f, &url, "chat").await;
    f.cmd(backfill(sid, &n)).await;
    log.await.unwrap();
    assert_eq!(f.q(full).await["claims"][0]["value"], "新居");
    let player = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    assert_eq!(player["claims"][0]["value"], "旧居");
}

#[tokio::test]
async fn chronoweave_hidden_thread_revision_does_not_share_the_public_versions_access() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let public = f
        .cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
            "threads":[{"title":"赶集","summary":"采购蔬菜","triggerCondition":"太阳升起"}]
        }}))
        .await;
    let player = f
        .cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
            "claims":[{"id":"key","predicate":"secret","subjectEntityId":"我","value":"换防时间"}],
            "threads":[{"id":public["threads"][0]["id"],"title":"潜入北塔","summary":"密藏清册",
                "triggerCondition":"第三声暗哨","evidenceClaimIds":["key"]}]
        }}))
        .await;
    assert_eq!(player["threads"], public["threads"]);
    let hidden = ["潜入北塔", "密藏清册", "第三声暗哨"];
    for text in hidden.into_iter().chain(["太阳升起，赶集采购蔬菜。"]) {
        f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":text}))
            .await;
    }
    let (url, log) = server(vec![sse(json!({"content":"散场。"}))]).await;
    profile(&f, &url, "chat").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "finished").await;
    let req = &log.await.unwrap()[0];
    assert!(req.contains("太阳升起，赶集采购蔬菜。"));
    for literal in hidden {
        assert!(!req.contains(literal), "{literal}");
    }
}

#[tokio::test]
async fn chronoweave_reextract_rebinds_thread_without_the_replaced_auto_proof() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"autoExtractMemory":true}))
        .await;
    let sid = &s["id"];
    let root = f
        .cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
            "claims":[{"id":"promise","predicate":"promise","subjectEntityId":"我","value":"守门"}],
            "threads":[{"title":"值夜","evidenceClaimIds":["promise"]}]
        }}))
        .await;
    let thread = &root["threads"][0]["id"];
    let prior = &root["claims"][0]["id"];
    let (url, log) = server(vec![
        sse(json!({"content":"门开。灯亮。"})),
        extraction(json!({"events":[
            {"id":"keep","subjectEntityId":"我","value":"开门","spanIds":["s1"]},
            {"id":"old","subjectEntityId":"我","visibility":"secret","value":"旧灯点亮","spanIds":["s2"]}],
            "edges":[{"fromClaimId":"keep","toClaimId":"old","kind":"causes"}],
            "knowledge":[{"entityId":"我","claimId":"old","via":"witnessed"}],
            "threads":[{"id":thread,"summary":"守门进展","evidenceClaimIds":["keep","old"]}]
        })),
        extraction(
            json!({"events":[{"id":"new","subjectEntityId":"我","value":"灯灭","spanIds":["s2"]}],
                "threads":[{"id":thread,"summary":"灯灭后关门","evidenceClaimIds":["new"]}]
            }),
        ),
        extraction(json!({"events":[{"id":"again","subjectEntityId":"我","value":"灯闪","spanIds":["s2"]}],
            "threads":[{"id":thread,"summary":"闪灯示警","evidenceClaimIds":["again"]}]
        })),
    ])
    .await;
    profile(&f, &url, "chat").await;
    profile(&f, &url, "historian").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "node_evolved").await;
    let node = &f.story(&s).await[0];
    let query = json!({"type":"stage_state","sessionId":sid});
    let initial = f.q(query.clone()).await;
    let keep = &initial["claims"][1]["id"];
    let old = &initial["claims"][2]["id"];
    f.cmd(json!({"type":"change_claim","sessionId":sid,"action":"confirm","claimId":keep}))
        .await;
    f.cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"亮灯"}))
        .await;
    let edited=f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":node["id"],"content":"门开。灯灭。"})).await;
    f.cmd(backfill(sid, &edited)).await;
    let state = f.q(query.clone()).await;
    let updated = &state["threads"][0];
    assert_eq!(updated["id"], *thread);
    assert_eq!(updated["summary"], "灯灭后关门");
    assert_eq!(
        updated["evidenceClaimIds"],
        json!([prior, keep, state["claims"][2]["id"]])
    );
    let edited=f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":edited["id"],"content":"门开。灯闪。"})).await;
    f.cmd(backfill(sid, &edited)).await;
    let again = f.q(query).await;
    assert_eq!(again["threads"][0]["summary"], "闪灯示警");
    assert_eq!(
        again["threads"][0]["evidenceClaimIds"],
        json!([prior, keep, again["claims"][2]["id"]])
    );
    let requests = log.await.unwrap();
    let input = body(&requests[2])["messages"][1]["content"]
        .as_str()
        .unwrap()
        .to_owned();
    assert!(
        !input.contains(old.as_str().unwrap()) && !input.contains("旧灯点亮"),
        "{input}"
    );
    assert!(input.contains(keep.as_str().unwrap()) && input.contains(prior.as_str().unwrap()));
    assert!(!requests[3].contains(state["claims"][2]["id"].as_str().unwrap()));
}

#[tokio::test]
async fn chronoweave_sequential_backfill_sees_earlier_aliases_and_events_only() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let append = |text: &str| json!({"type":"append_message","sessionId":sid,"role":"narrator","content":text});
    let a = f.cmd(append("顾舟又名阿舟，停船。")).await;
    let b = f.cmd(append("阿舟下船。")).await;
    let c = f.cmd(append("未来人物登场。")).await;
    let (url, log) = server(vec![
        extraction(
            json!({"entities":[{"name":"未来人物","kind":"person","aliases":["未来绰号"]}],
            "events":[{"subjectEntityId":"未来人物","value":"未来事件","spanIds":["s1"]}]}),
        ),
        extraction(
            json!({"entities":[{"name":"顾舟","kind":"person","aliases":["阿舟"]}],
            "events":[{"subjectEntityId":"顾舟","value":"停船靠岸","spanIds":["s1"]}]}),
        ),
    ])
    .await;
    profile(&f, &url, "chat").await;
    f.cmd(backfill(sid, &c)).await;
    f.cmd(backfill(sid, &a)).await;
    log.await.unwrap();
    let query = json!({"type":"stage_state","sessionId":sid});
    let first = f.q(query.clone()).await;
    let origin = &first["claims"][1];
    assert_eq!(origin["value"], "停船靠岸");
    let (url, log) = server(vec![extraction(json!({
        "events":[{"id":"now","subjectEntityId":"阿舟","value":"下船","spanIds":["s1"]}],
        "edges":[{"fromClaimId":origin["id"],"toClaimId":"now","kind":"enables"}]
    }))])
    .await;
    profile(&f, &url, "chat").await;
    let reply = f.request("command", backfill(sid, &b)).await;
    let req = &log.await.unwrap()[0];
    assert!(
        req.contains("顾舟") && req.contains("阿舟") && req.contains("停船靠岸"),
        "{reply}"
    );
    assert!(!req.contains("未来人物") && !req.contains("未来绰号") && !req.contains("未来事件"));
    assert!(reply["error"].is_null(), "{reply}");
    let after = f.q(query).await;
    assert_eq!(after["entities"], first["entities"]);
    assert_eq!(
        after["claims"][2]["subjectEntityId"],
        origin["subjectEntityId"]
    );
    assert_eq!(after["edges"][0]["fromClaimId"], origin["id"]);
    assert_eq!(after["edges"][0]["toClaimId"], after["claims"][2]["id"]);
}

#[tokio::test]
async fn belief_sally_anne_and_director_lens_are_branch_local() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"cast":[{"name":"甲"}]}}))
        .await;
    let sid = &s["id"];
    let first=f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "entities":[{"name":"钥匙","kind":"item"}],
        "claims":[{"id":"old","subjectEntityId":"钥匙","predicate":"location","value":"抽屉","visibility":"secret"}],
        "knowledge":[{"entityId":"甲","claimId":"old"},{"entityId":"我","claimId":"old"}]
    }})).await;
    let viewer = &first["knowledge"][0]["entityId"];
    let actor = &first["entities"][0]["id"];
    let updated=f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "claims":[{"id":"new","subjectEntityId":"钥匙","predicate":"location","value":"保险柜","visibility":"secret"},
            {"id":"pin","subjectEntityId":"甲","predicate":"secret","value":"暗号黑鸢"}],
        "knowledge":[{"entityId":"甲","claimId":"new"},{"entityId":"甲","claimId":"pin"}]
    }})).await;
    assert_eq!(updated["claims"], first["claims"]);
    assert_eq!(updated["rifts"], json!([]));
    let map = |p: &str, id: &Value| json!({"type":"star_map","sessionId":sid,"perspective":p,"viewerEntityId":id});
    let full = f.q(map("director", viewer)).await;
    let actual = &full["state"]["claims"][0];
    assert_eq!(actual["value"], "保险柜");
    let rift = &full["state"]["rifts"][0];
    assert_eq!(rift["entityId"], *viewer);
    assert_eq!(rift["kind"], "stale_state");
    assert_eq!(rift["believedValue"], "抽屉");
    assert_eq!(rift["worldValue"], "保险柜");
    let point = full["points"]
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["id"] == actual["id"])
        .unwrap();
    assert_eq!(point["knowledgeStatus"], "misbelieved");
    assert_eq!(point["riftSummary"], rift["summary"]);
    for relation in ["misbelieves", "unaware_of"] {
        assert!(
            full["edges"]
                .as_array()
                .unwrap()
                .iter()
                .any(|e| e["source"] == *viewer && e["kind"] == relation)
        );
    }
    for p in ["player", "actor", "public"] {
        let strict = f.q(map(p, actor)).await;
        assert_eq!(strict, f.q(map(p, viewer)).await);
        assert_eq!(strict["state"]["rifts"], json!([]));
        assert!(!strict.to_string().contains("misbelieves"));
        if p != "actor" {
            assert!(!strict.to_string().contains("保险柜"));
        }
    }
    let recall = f
        .q(json!({"type":"recall_x_ray","sessionId":sid,"text":"钥匙在哪里"}))
        .await
        .to_string();
    assert!(
        recall.contains("抽屉") && !recall.contains("保险柜"),
        "{recall}"
    );
    let old = &first["claims"][0]["id"];
    let cleared=f.cmd(json!({"type":"forget_claim_for_entity","sessionId":sid,"entityId":viewer,"claimId":old})).await;
    assert_eq!(cleared["claims"], json!([]));
    assert_eq!(
        f.q(map("director", viewer)).await["state"]["claims"][0],
        *actual
    );
}

#[tokio::test]
async fn belief_deception_is_an_independent_statement_with_its_own_evidence() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"cast":[{"name":"甲"}]}}))
        .await;
    let sid = &s["id"];
    let n=f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"甲悄悄把钥匙锁进保险柜。甲说钥匙丢了。"})).await;
    let (url,requests)=server(vec![extraction(json!({
        "claims":[{"id":"key","subjectEntityId":"甲","predicate":"secret","value":"保险柜","sceneTag":"私人金库","spanIds":["s1"]}],
        "knowledge":[{"entityId":"甲","claimId":"key","via":"witnessed"},
            {"entityId":"我","claimId":"key","via":"told","sourceEntityId":"甲","deceptiveClaim":"钥匙丢了","spanIds":["s2"],"attitude":"accepts","sequence":2}]
    }))]).await;
    profile(&f, &url, "chat").await;
    f.cmd(backfill(sid, &n)).await;
    assert_eq!(requests.await.unwrap().len(), 1);
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    assert_eq!(state["claims"].as_array().unwrap().len(), 1);
    assert_eq!(state["claims"][0]["modality"], "claim");
    assert_eq!(state["claims"][0]["value"], "钥匙丢了");
    assert_eq!(state["knowledge"][0]["status"], "believed");
    assert_eq!(state["knowledge"][0]["evidence"]["quote"], "甲说钥匙丢了。");
    assert_eq!(state["edges"], json!([]));
    let recall = f
        .q(json!({"type":"recall_x_ray","sessionId":sid,"text":"钥匙"}))
        .await;
    for v in [&state, &recall] {
        assert!(v.to_string().contains("钥匙丢了"));
        for hidden in ["保险柜", "私人金库", "悄悄"] {
            assert!(!v.to_string().contains(hidden));
        }
    }
    let author=f.q(json!({"type":"star_map","perspective":"director","viewerEntityId":state["entities"][0]["id"],"sessionId":sid})).await;
    assert!(
        author["edges"]
            .as_array()
            .unwrap()
            .iter()
            .any(|e| e["kind"] == "conceals")
    );
    assert!(
        author["state"]["rifts"]
            .as_array()
            .unwrap()
            .iter()
            .any(|r| r["kind"] == "misbelief"
                && r["believedValue"] == "钥匙丢了"
                && r["worldValue"] == "保险柜")
    );
}

#[tokio::test]
async fn belief_relay_order_forget_relearn_and_isolated_bookmarks() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"cast":[{"name":"甲"}]}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"甲心里默念密语乌梅。有人猜测。","prePatch":{
        "claims":[{"id":"secret","subjectEntityId":"甲","predicate":"secret","value":"乌梅","sceneTag":"密室","spanIds":["u1"]}],
        "knowledge":[{"entityId":"甲","claimId":"secret","via":"witnessed","sequence":2},
            {"entityId":"我","claimId":"secret","via":"heard","sourceEntityId":"甲","sequence":1,"spanIds":["u2"]}]
    }})).await;
    let query = |view: &str| json!({"type":"export_cognition","sessionId":sid,"perspective":view});
    let full = f.q(query("director")).await;
    let claim = &full["claims"][0]["id"];
    let viewer = &full["entities"][1]["id"];
    assert_eq!(full["knowledge"][0]["relayBroken"], true);
    assert_eq!(f.q(query("player")).await["claims"], json!([]));
    let revise = |attitude: &str| json!({"type":"revise_entity_belief","sessionId":sid,"claimId":claim,"entityId":viewer,"attitude":attitude,"believedValue":"白桃"});
    assert_eq!(f.cmd(revise("accepts")).await["claims"], json!([]));
    let tell = || {
        json!({"type":"send_message","sessionId":sid,"content":"甲转述了密语。","skipReply":true,"prePatch":{
            "knowledge":[{"entityId":"我","claimId":claim,"sourceEntityId":"甲","via":"told","spanIds":["u1"]}]
        }})
    };
    let learned = f.cmd(tell()).await;
    let known = f.q(query("player")).await;
    assert_eq!(known["claims"][0]["value"], "乌梅");
    assert_eq!(known["claims"][0]["evidences"], json!([]));
    assert_eq!(known["knowledge"][0]["evidence"]["quote"], "甲转述了密语。");
    assert_eq!(known["knowledge"][0]["attitude"], "unknown");
    assert!(!known.to_string().contains("默念") && !known.to_string().contains("密室"));
    let bookmark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"听到"}))
        .await;
    f.cmd(json!({"type":"fork_branch","sessionId":sid,"nodeId":learned["id"],"name":"失忆"}))
        .await;
    let forgotten=f.cmd(json!({"type":"forget_claim_for_entity","sessionId":sid,"entityId":viewer,"claimId":claim})).await;
    assert_eq!(forgotten["claims"], json!([]));
    assert_eq!(forgotten["knowledge"], json!([]));
    assert!(f.q(query("actor")).await.to_string().contains("默念"));
    assert_eq!(f.q(query("director")).await["claims"], full["claims"]);
    f.cmd(tell()).await;
    assert_eq!(f.q(query("player")).await["claims"], known["claims"]);
    f.cmd(json!({"type":"switch_branch","sessionId":sid,"refId":s["activeBranchRefId"]}))
        .await;
    assert_eq!(f.q(query("player")).await, known);
    f.cmd(json!({"type":"restore_bookmark","refId":bookmark["id"]}))
        .await;
    assert_eq!(f.q(query("player")).await, known);
}

#[tokio::test]
async fn belief_latest_attitude_and_second_order_do_not_grant_witness_access() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"cast":[{"name":"甲"}]}}))
        .await;
    let sid = &s["id"];
    let state=f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "claims":[{"id":"k","subjectEntityId":"甲","predicate":"secret","value":"密钥"}],
        "knowledge":[{"entityId":"我","claimId":"k","action":"revise","attitude":"doubts","sequence":8},
            {"entityId":"我","claimId":"k","via":"witnessed","attitude":"unknown","sequence":2}]
    }})).await;
    let k = &state["knowledge"][0];
    assert_eq!(state["knowledge"].as_array().unwrap().len(), 1);
    assert_eq!(k["attitude"], "doubts");
    assert_eq!(k["status"], "conflicted");
    let mut cmd = json!({"type":"revise_entity_belief","sessionId":sid,"entityId":k["entityId"],"claimId":k["claimId"],"attitude":"accepts","believedValue":"钥匙丢失"});
    let updated = f.cmd(cmd.clone()).await;
    assert_eq!(updated["knowledge"][0]["attitude"], "accepts");
    assert_eq!(updated["knowledge"][0]["via"], "witnessed");
    assert_eq!(updated["knowledge"][0]["belief"], "钥匙丢失");
    cmd["aboutEntityId"] = state["entities"][0]["id"].clone();
    cmd["attitude"] = json!("rejects");
    let second = f.cmd(cmd).await;
    assert_eq!(second["knowledge"][0], updated["knowledge"][0]);
    assert_eq!(
        second["knowledge"][1]["aboutEntityId"],
        state["entities"][0]["id"]
    );
    assert_eq!(second["knowledge"][1]["attitude"], "rejects");
    assert_eq!(second["rifts"], json!([]));
    let full = f
        .q(json!({"type":"export_cognition","sessionId":sid,"perspective":"director"}))
        .await;
    assert!(
        full["rifts"]
            .as_array()
            .unwrap()
            .iter()
            .any(|r| r["kind"] == "misbelief" && r["believedValue"] == "钥匙丢失")
    );
    assert_eq!(
        f.q(json!({"type":"export_cognition","sessionId":sid,"perspective":"actor"}))
            .await["claims"],
        json!([])
    );
}

#[tokio::test]
async fn belief_mixed_turn_clips_before_history_bridge_and_prompt() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"style":{"instructions":"简洁叙事。"}}}))
        .await;
    let sid = &s["id"];
    let (url, requests) = server(vec![sse(json!({"content":"散场。"}))]).await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":url,"contextWindow":1600,"maxOutputTokens":300}})).await;
    let n=f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,
        "content":"“喝茶吧。”他心想钥匙在保险柜。",
        "prePatch":{"claims":[{"subjectEntityId":"我","predicate":"secret","value":"保险柜","sceneTag":"密阁","spanIds":["u2"]}],
            "threads":[{"title":"打开暗门","summary":"秘密行动","triggerCondition":"夜半钟声","visibility":"secret"}]}
    })).await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let active = storage::story::get(&db, sid.as_str().unwrap()).unwrap();
    let state = storage::projection::state(&db, &active, api::Perspective::Player, None).unwrap();
    let hidden = storage::search::Hidden::for_view(&db, &state, api::Perspective::Player).unwrap();
    for (query, id) in [("", n["id"].as_str()), ("喝茶", None)] {
        let history =
            storage::search::history(&db, &state.head_commit_id, &hidden, query, id, 0).unwrap();
        let text = json!(history).to_string();
        assert!(
            text.contains("喝茶吧") && !text.contains("他心想") && !text.contains("保险柜"),
            "{text}"
        );
    }
    assert!(
        storage::search::history(&db, &state.head_commit_id, &hidden, "保险柜", None, 0)
            .unwrap()
            .is_empty()
    );
    let mut bridged = false;
    for i in 0..16 {
        f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":format!("第{i}楼{}尾声。","细".repeat(138))})).await;
        let ray = f
            .q(json!({"type":"recall_x_ray","sessionId":sid,"text":"继续"}))
            .await;
        if ray["bridgeNodeIds"].as_array().unwrap().contains(&n["id"]) {
            let text = ray.to_string();
            assert!(
                text.contains("喝茶") && !text.contains("他心想") && !text.contains("保险柜"),
                "{text}"
            );
            bridged = true;
            break;
        }
    }
    assert!(bridged);
    let turn = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &turn, "finished").await;
    let req = &requests.await.unwrap()[0];
    assert!(req.contains("喝茶"), "{req}");
    for word in [
        "他心想",
        "保险柜",
        "密阁",
        "打开暗门",
        "秘密行动",
        "夜半钟声",
    ] {
        assert!(!req.contains(word), "{word}");
    }
}

#[tokio::test]
async fn belief_backfill_before_forget_and_cow_reanchor_obey_source_order() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let known = f
        .cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
            "claims":[{"id":"key","subjectEntityId":"我","predicate":"secret","value":"旧码头"}],
            "knowledge":[{"entityId":"我","claimId":"key","via":"witnessed"}]
        }}))
        .await;
    let id = &known["claims"][0]["id"];
    let holder = &known["entities"][0]["id"];
    let n=f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"他又亲眼见到了。"})).await;
    let forgotten=f.cmd(json!({"type":"forget_claim_for_entity","sessionId":sid,"claimId":id,"entityId":holder})).await;
    assert_eq!(forgotten["claims"], json!([]));
    let (url, requests) = server(vec![extraction(json!({
        "knowledge":[{"entityId":"我","claimId":id,"via":"witnessed","sequence":9,"spanIds":["s1"]}]
    }))])
    .await;
    profile(&f, &url, "chat").await;
    f.cmd(backfill(sid, &n)).await;
    requests.await.unwrap();
    let view = json!({"type":"stage_state","sessionId":sid});
    assert_eq!(f.q(view.clone()).await["claims"], json!([]));
    let learned=f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,
        "content":"看清了。","prePatch":{"knowledge":[{"entityId":"我","claimId":id,"via":"witnessed","spanIds":["u1"]}]}})).await;
    let original = f.q(view.clone()).await;
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"重识"}))
        .await;
    let edited=f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":learned["id"],"content":"雨停。看清了。"})).await;
    let after = f.q(view.clone()).await;
    assert_ne!(edited["id"], learned["id"]);
    assert_eq!(after["knowledge"][0]["evidence"]["nodeId"], edited["id"]);
    assert_eq!(after["knowledge"][0]["evidence"]["startChar"], 3);
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(f.q(view).await, original);
}

#[tokio::test]
async fn belief_unsourced_relays_and_inference_never_authorize_secrets() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"cast":[{"name":"甲"}]}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":"街头流言。","skipReply":true,"prePatch":{
        "claims":[{"id":"a","subjectEntityId":"甲","predicate":"secret","value":"密令甲"},
                  {"id":"b","subjectEntityId":"甲","predicate":"secret","value":"密令乙"},
                  {"id":"c","subjectEntityId":"甲","predicate":"secret","value":"密令丙"}],
        "knowledge":[{"entityId":"我","claimId":"a","via":"told"},
                     {"entityId":"我","claimId":"b","via":"heard"},
                     {"entityId":"我","claimId":"c","via":"inferred"},
                     {"entityId":"甲","claimId":"c","via":"told","sourceEntityId":"我","sequence":2}]
    }})).await;
    let view = |p: &str| json!({"type":"export_cognition","sessionId":sid,"perspective":p});
    let world = f.q(view("director")).await;
    assert_eq!(
        world["knowledge"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|k| k["relayBroken"] == true)
            .count(),
        3
    );
    for p in ["actor", "player", "public"] {
        assert_eq!(f.q(view(p)).await["claims"], json!([]));
    }
}

#[tokio::test]
async fn belief_forgotten_last_user_turn_is_filtered_before_recall_and_continuation() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"早安。口令是紫丁香。","prePatch":{
        "claims":[{"id":"k","subjectEntityId":"我","predicate":"secret","value":"紫丁香"}],
        "knowledge":[{"entityId":"我","claimId":"k","via":"witnessed"}]
    }})).await;
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    f.cmd(json!({"type":"forget_claim_for_entity","sessionId":sid,"entityId":state["entities"][0]["id"],"claimId":state["claims"][0]["id"]})).await;
    let (url, log) = server(vec![sse(json!({"content":"你好。"}))]).await;
    profile(&f, &url, "chat").await;
    let ray = f.q(json!({"type":"recall_x_ray","sessionId":sid})).await;
    assert!(ray["query"].as_str().unwrap().contains("早安"), "{ray}");
    assert!(!ray.to_string().contains("紫丁香"));
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "finished").await;
    let request = &log.await.unwrap()[0];
    assert!(request.contains("早安") && !request.contains("紫丁香"));
}

#[tokio::test]
async fn belief_late_private_evidence_clips_reextraction_without_renumbering() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"cast":[{"name":"甲"}]}}))
        .await;
    let sid = &s["id"];
    let n=f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"早安。心里藏着密银。散会。"})).await;
    let (url,log)=server(vec![
        extraction(json!({"claims":[{"id":"secret","subjectEntityId":"我","predicate":"secret","value":"暗藏财物","spanIds":["s2"]}],"knowledge":[{"entityId":"甲","claimId":"secret"}]})),
        extraction(json!({"events":[{"subjectEntityId":"我","value":"错误引用","spanIds":["s2"]}]})),
        extraction(json!({"events":[{"subjectEntityId":"我","value":"离场","spanIds":["s3"]}]}))
    ]).await;
    profile(&f, &url, "chat").await;
    f.cmd(backfill(sid, &n)).await;
    let edited=f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":n["id"],"content":"早安。心里藏着密银。离场。"})).await;
    let bad = f.request("command", backfill(sid, &edited)).await;
    assert_eq!(bad["error"]["code"], "input.invalid");
    f.cmd(backfill(sid, &edited)).await;
    let requests = log.await.unwrap();
    assert!(requests[0].contains("密银"));
    for (req, end) in requests[1..].iter().zip(["离场。", "离场。"]) {
        assert!(!req.contains("密银") && !req.contains("暗藏财物"));
        let input: Value =
            serde_json::from_str(body(req)["messages"][1]["content"].as_str().unwrap()).unwrap();
        assert_eq!(input["正文"], json!([["s1", "早安。"], ["s3", end]]));
    }
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    assert_eq!(state["claims"][0]["quote"], "离场。");
    let actor = f
        .q(json!({"type":"export_cognition","sessionId":sid,"perspective":"actor"}))
        .await;
    assert_eq!(actor["claims"][0]["value"], "暗藏财物");
    assert_eq!(actor["knowledge"][0]["via"], "witnessed");
}

#[tokio::test]
async fn belief_reextract_preserves_tool_tracker_witness_on_same_commit() {
    let f = Fixture::new().await;
    f.cmd(
        json!({"type":"put_app_settings","value":{"enableHistorian":true,"enableAgentTools":true}}),
    )
    .await;
    let s=f.cmd(json!({"type":"create_session","enableAgentTools":true,"autoExtractMemory":true,
        "inlineScenario":{"cast":[{"name":"甲"}],"trackers":[{"key":"hp","label":"体力","initialValue":10}]}})).await;
    let sid = &s["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "claims":[{"id":"hp","subjectEntityId":"甲","predicate":"tracker:hp","visibility":"secret","value":"18"}],
        "knowledge":[{"entityId":"甲","claimId":"hp"}]}})).await;
    let (url, log) = server(vec![
        call(
            "update_tracker",
            json!({"key":"hp","op":"subtract","value":2}),
        ),
        sse(json!({"content":"天色渐晚。"})),
        extraction(json!({})),
        extraction(json!({})),
    ])
    .await;
    profile(&f, &url, "chat").await;
    profile(&f, &url, "historian").await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"行路"}))
        .await;
    wait(&f, &g, "node_evolved").await;
    let actor = json!({"type":"export_cognition","sessionId":sid,"perspective":"actor"});
    let before = f.q(actor.clone()).await;
    assert_eq!(before["trackers"][0]["value"], 16);
    assert_eq!(before["knowledge"][0]["via"], "witnessed");
    let n = &f.story(&s).await[1];
    let edited = f
        .cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":n["id"],"content":"天色已晚。"}))
        .await;
    f.cmd(backfill(sid, &edited)).await;
    log.await.unwrap();
    let after = f.q(actor).await;
    assert_eq!(after["trackers"], before["trackers"]);
    assert_eq!(after["knowledge"], before["knowledge"]);
    assert_eq!(
        f.q(json!({"type":"stage_state","sessionId":sid})).await["claims"],
        json!([])
    );
}

#[tokio::test]
async fn belief_public_slot_backfilled_before_later_secret_survives_for_player() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let n=f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"人在码头。"})).await;
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"claims":[
        {"subjectEntityId":"我","predicate":"location","visibility":"secret","value":"暗室","sequence":1}]}})).await;
    let (url,log)=server(vec![extraction(json!({"states":[{"subjectEntityId":"我","predicate":"location","value":"码头","sequence":9,"spanIds":["s1"]}]}))]).await;
    profile(&f, &url, "chat").await;
    f.cmd(backfill(sid, &n)).await;
    log.await.unwrap();
    let player = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    assert_eq!(player["claims"][0]["value"], "码头");
    assert!(!player.to_string().contains("暗室"));
    let world = f
        .q(json!({"type":"export_cognition","sessionId":sid,"perspective":"director"}))
        .await;
    assert_eq!(world["claims"][0]["value"], "暗室");
    assert_eq!(world["rifts"][0]["kind"], "stale_state");
    assert_eq!(world["rifts"][0]["believedValue"], "码头");
}

#[tokio::test]
async fn belief_edit_preserves_valid_earlier_relay_even_after_source_forgets() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"cast":[{"name":"甲"}]}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "claims":[{"id":"k","subjectEntityId":"甲","predicate":"secret","value":"旧密码"}],
        "knowledge":[{"entityId":"甲","claimId":"k","via":"witnessed","sequence":9}]}}))
        .await;
    let actor = json!({"type":"export_cognition","sessionId":sid,"perspective":"actor"});
    let state = f.q(actor.clone()).await;
    let id = &state["claims"][0]["id"];
    let source = &state["entities"][0]["id"];
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "knowledge":[{"entityId":"我","claimId":id,"via":"told","sourceEntityId":source,"sequence":1}]}})).await;
    let edit = |id: &Value, value: &str| json!({"type":"edit_claim","sessionId":sid,"claimId":id,"value":value});
    let first = f.cmd(edit(id, "改正密码")).await;
    assert_eq!(first["claims"][0]["value"], "改正密码");
    let id = &first["claims"][0]["id"];
    f.cmd(json!({"type":"forget_claim_for_entity","sessionId":sid,"entityId":source,"claimId":id}))
        .await;
    let last = f.cmd(edit(id, "最新密码")).await;
    assert_eq!(last["claims"][0]["value"], "最新密码");
    assert_eq!(last["knowledge"][0]["via"], "told");
    assert_eq!(last["knowledge"][0]["sourceEntityId"], *source);
    assert_eq!(last["knowledge"][0]["relayBroken"], false);
    assert_eq!(f.q(actor).await["claims"], json!([]));
}

#[tokio::test]
async fn belief_nonwitness_cannot_reuse_original_private_statement_proof() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"cast":[{"name":"甲"}]}}))
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"甲在日记里写下了真名。","prePatch":{
        "claims":[{"id":"k","subjectEntityId":"甲","predicate":"secret","modality":"claim","value":"白桃","spanIds":["u1"]}],
        "knowledge":[{"entityId":"甲","claimId":"k","via":"witnessed"},
            {"entityId":"我","claimId":"k","sourceEntityId":"甲","via":"told","spanIds":["u1"],"sequence":1}]
    }})).await;
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    assert_eq!(state["claims"][0]["value"], "白桃");
    assert_eq!(state["claims"][0]["evidences"], json!([]));
    assert!(state["knowledge"][0]["evidence"].is_null());
    assert!(!state.to_string().contains("日记"));
    let ray = f.q(json!({"type":"recall_x_ray","sessionId":sid})).await;
    assert!(!ray.to_string().contains("日记"));
}

#[tokio::test]
async fn belief_tracker_json_strings_and_list_items_filter_unquoted_history() {
    let f = Fixture::new().await;
    let s = f
        .cmd(
            json!({"type":"create_session","inlineScenario":{"trackers":[
        {"key":"code","kind":"text","label":"暗号","initialValue":"未设"},
        {"key":"bag","kind":"list","label":"物品","initialValue":[]}]}}),
        )
        .await;
    let sid = &s["id"];
    f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"散场。口令是紫丁香。带上翡翠。藏好玛瑙。"})).await;
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"claims":[
        {"subjectEntityId":"我","predicate":"tracker:code","value":"紫丁香","visibility":"secret"},
        {"subjectEntityId":"我","predicate":"tracker:bag","value":json!(["翡翠","玛瑙"]).to_string(),"visibility":"secret"}
    ]}})).await;
    let (url, log) = server(vec![sse(json!({"content":"告辞。"}))]).await;
    profile(&f, &url, "chat").await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    wait(&f, &g, "finished").await;
    let request = &log.await.unwrap()[0];
    assert!(request.contains("散场"));
    for hidden in ["紫丁香", "翡翠", "玛瑙"] {
        assert!(!request.contains(hidden), "{hidden}");
    }
}

#[tokio::test]
async fn belief_unanchored_deceptive_historian_statement_is_rejected_atomically() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"cast":[{"name":"甲"}]}}))
        .await;
    let sid = &s["id"];
    let n=f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"有人说谎。"})).await;
    let (url, log) = server(vec![extraction(
        json!({"knowledge":[{"entityId":"我","sourceEntityId":"甲","deceptiveClaim":"钥匙丢了"}]}),
    )])
    .await;
    profile(&f, &url, "chat").await;
    let reply = f.request("command", backfill(sid, &n)).await;
    log.await.unwrap();
    assert_eq!(reply["error"]["code"], "input.invalid");
    let world = f
        .q(json!({"type":"export_cognition","sessionId":sid,"perspective":"director"}))
        .await;
    assert_eq!(world["claims"], json!([]));
}

#[tokio::test]
async fn belief_historian_forget_invalidates_last_generation_on_same_head() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"autoExtractMemory":true}))
        .await;
    let sid = &s["id"];
    let known = f
        .cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
            "claims":[{"id":"code","subjectEntityId":"我","predicate":"secret","value":"紫丁香"}],
            "knowledge":[{"entityId":"我","claimId":"code","via":"witnessed"}]
        }}))
        .await;
    let (url,log)=server(vec![
        sse(json!({"content":"他忘记了暗号。"})),
        extraction(json!({"knowledge":[{"entityId":"我","claimId":known["claims"][0]["id"],"action":"forget"}]})),
    ]).await;
    profile(&f, &url, "chat").await;
    profile(&f, &url, "historian").await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"暗号是紫丁香。"}))
        .await;
    wait(&f, &g, "node_evolved").await;
    assert!(log.await.unwrap()[0].contains("紫丁香"));
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    assert_eq!(state["claims"], json!([]));
    assert_eq!(state["headCommitId"], f.story(&s).await[1]["commitId"]);
    let ray = f.q(json!({"type":"recall_x_ray","sessionId":sid})).await;
    assert_eq!(ray["mode"], "preview", "{ray}");
    assert!(!ray.to_string().contains("紫丁香"));
}

#[tokio::test]
async fn belief_historian_reextract_keeps_public_paired_input_spans() {
    let f = Fixture::new().await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let user=f.cmd(json!({"type":"append_message","sessionId":sid,"role":"user","content":"我敲门。心中默念密令。请开门。"})).await;
    let node=f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"屋里有人。"})).await;
    let public =
        json!({"subjectEntityId":"我","predicate":"custom","value":"敲门","spanIds":["u1"]});
    let (url,log)=server(vec![
        extraction(json!({"claims":[public,{"subjectEntityId":"我","predicate":"secret","value":"隐藏密令","spanIds":["u2"]}]})),
        extraction(json!({"claims":[public]})),
    ]).await;
    profile(&f, &url, "chat").await;
    f.cmd(backfill(sid, &node)).await;
    let edited=f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":node["id"],"content":"屋里有人应声。"})).await;
    let result = f.request("command", backfill(sid, &edited)).await;
    let requests = log.await.unwrap();
    assert!(requests[0].contains("心中默念密令"));
    assert!(!requests[1].contains("密令"));
    let input: Value = serde_json::from_str(
        body(&requests[1])["messages"][1]["content"]
            .as_str()
            .unwrap(),
    )
    .unwrap();
    assert_eq!(
        input["正文"],
        json!([
            ["s1", "屋里有人应声。"],
            ["u1", "我敲门。"],
            ["u3", "请开门。"]
        ])
    );
    assert!(result["error"].is_null(), "{result}");
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    assert_eq!(state["claims"].as_array().unwrap().len(), 1);
    assert_eq!(state["claims"][0]["evidence"]["nodeId"], user["id"]);
    assert_eq!(state["claims"][0]["quote"], "我敲门。");
    let full = f
        .q(json!({"type":"export_cognition","sessionId":sid,"perspective":"director"}))
        .await;
    assert_eq!(full["claims"].as_array().unwrap().len(), 2);
    assert!(full.to_string().contains("心中默念密令"));
}

#[path = "world/director.rs"]
mod director;
#[path = "world/reply_variants.rs"]
mod reply_variants;
