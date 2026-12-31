mod common;
#[path = "chat/scenario.rs"]
mod scenario;
use common::Fixture;
use serde_json::{Value, json};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::TcpListener,
    task::JoinHandle,
};

async fn mock(f: &Fixture, kind: &str, body: &str, hold: bool) -> JoinHandle<String> {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    f.cmd(json!({"type":"put_llm_profile","value":{"id":"test","name":"示例","model":"demo","providerKind":kind,
        "baseUrl":format!("http://{address}"),"isDefault":true}})).await;
    serve(listener, body, hold)
}

async fn read_request(socket: &mut tokio::net::TcpStream) -> Vec<u8> {
    let mut bytes = Vec::new();
    loop {
        let n = socket.read_buf(&mut bytes).await.unwrap();
        assert!(n > 0);
        if let Some(end) = bytes.windows(4).position(|w| w == b"\r\n\r\n") {
            let headers = String::from_utf8_lossy(&bytes[..end]).to_lowercase();
            let length = headers
                .lines()
                .find_map(|line| line.strip_prefix("content-length: "))
                .unwrap()
                .parse::<usize>()
                .unwrap();
            if bytes.len() >= end + 4 + length {
                break;
            }
        }
    }
    bytes
}

fn serve(listener: TcpListener, body: &str, hold: bool) -> JoinHandle<String> {
    let body = body.to_owned();
    tokio::spawn(async move {
        let (mut socket, _) = listener.accept().await.unwrap();
        let bytes = read_request(&mut socket).await;
        let response = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n{body}"
        );
        for chunk in response.as_bytes().chunks(7) {
            socket.write_all(chunk).await.unwrap();
        }
        if hold {
            let _ = socket.read_u8().await;
        }
        String::from_utf8(bytes).unwrap()
    })
}
async fn events(f: &Fixture, task: &Value, stop: bool) -> Vec<Value> {
    let mut cursor = task["cursor"].clone();
    let mut out = vec![];
    for _ in 0..10 {
        let page = f
            .q(json!({"type":"events","after":cursor,"waitMs":1000}))
            .await;
        for row in page.as_array().unwrap() {
            cursor = row["cursor"].clone();
            let event = &row["event"];
            if event["type"] == "active_tasks_changed" || event["type"] == "plugin_kv_changed" {
                continue;
            }
            assert_eq!(event["generationId"], task["generationId"]);
            out.push(event.clone());
            match event["type"].as_str().unwrap() {
                "finished" | "failed" => return out,
                "delta" if stop => {
                    assert_eq!(f.cmd(json!({"type":"stop_generation","sessionId":task["sessionId"],"generationId":task["generationId"]})).await,true);
                }
                _ => (),
            }
        }
    }
    panic!("missing terminal event: {out:?}")
}
const OPENAI: &str =
    "data: {\"choices\":[{\"delta\":{\"content\":\"回信\"}}]}\r\n\r\ndata: [DONE]\r\n\r\n";
#[tokio::test]
async fn four_protocols_and_new_turns() {
    let f = Fixture::new().await;
    let s = f.session().await;
    for (kind, path, body) in [
        ("open_ai_compat", "/v1/chat/completions", OPENAI),
        (
            "anthropic",
            "/v1/messages",
            "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"回信\"}}\n\ndata: {\"type\":\"message_stop\"}\n\n",
        ),
        (
            "gemini",
            "/v1beta/models/demo:streamGenerateContent?alt=sse",
            "data: {\"candidates\":[{\"content\":{\"parts\":[{\"thought\":true,\"text\":\"秘密\"},{\"text\":\"回信\"}]},\"finishReason\":\"STOP\"}]}\n\n",
        ),
        (
            "ollama",
            "/api/chat",
            "{\"message\":{\"content\":\"回信\"},\"done\":false}\n{\"done\":true}",
        ),
    ] {
        let request = mock(&f, kind, body, false).await;
        let task = f
            .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"请读信。"}))
            .await;
        let captured = events(&f, &task, false).await;
        assert_eq!(captured[0]["type"], "started");
        assert!(
            captured
                .iter()
                .any(|e| e["type"] == "delta" && e["text"] == "回信")
        );
        assert_eq!(captured.last().unwrap()["type"], "finished");
        let raw = request.await.unwrap();
        assert!(!raw.contains("秘密"));
        assert!(raw.starts_with(&format!("POST {path} ")));
        assert!(raw.contains("请读信。") && raw.contains("小岚"));
        assert_eq!(
            f.story(&s).await.as_array().unwrap().last().unwrap()["content"],
            "回信"
        );
    }
    assert_eq!(f.story(&s).await.as_array().unwrap().len(), 9);
}
#[tokio::test]
async fn stop_preserves_only_visible_partial_and_busy_is_safe() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let request=mock(&f,"open_ai_compat","data: {\"choices\":[{\"delta\":{\"content\":\"<thi\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"nk>机密</think>半封信\"}}]}\n\n",true).await;
    let cmd = json!({"type":"next_turn","sessionId":s["id"]});
    let g = f.cmd(cmd.clone()).await;
    assert_eq!(
        f.request("command", cmd).await["error"]["code"],
        "generation.busy"
    );
    let recorded = events(&f, &g, true).await;
    assert_eq!(recorded.last().unwrap()["cancelled"], true);
    assert_eq!(recorded.last().unwrap()["finishReason"], "cancelled");
    assert_eq!(f.story(&s).await[1]["meta"]["finishReason"], "cancelled");
    let logs = f
        .q(json!({"type":"list_dev_logs","level":"warn","traceId":g["generationId"]}))
        .await;
    assert_eq!(logs[0]["summary"], "生成取消");
    assert!(
        recorded
            .iter()
            .any(|e| e["type"] == "thinking_delta" && e["text"] == "机密")
    );
    assert_eq!(f.story(&s).await[1]["content"], "半封信");
    assert_eq!(f.story(&s).await[1]["thinking"], "机密");
    assert_eq!(f.q(json!({"type":"search","text":"机密"})).await, json!([]));
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    assert!(db.prepare("SELECT * FROM events").is_err());
    f.cmd(json!({"type":"delete_session","sessionId":s["id"]}))
        .await;
    let page = f.q(json!({"type":"events"})).await;
    let snapshots = page
        .as_array()
        .unwrap()
        .iter()
        .map(|r| &r["event"])
        .collect::<Vec<_>>();
    let empty = json!({"type":"active_tasks_changed","tasks":[]});
    assert_eq!(
        snapshots,
        vec![
            &empty,
            &json!({"type":"session_deleted","sessionId":s["id"]}),
            &empty
        ]
    );

    request.await.unwrap();
}
#[tokio::test]
async fn identity_is_scoped_to_refs_and_survives_regeneration() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let view = json!({"type":"stage_state","sessionId":sid});
    let player = |v: Value| {
        v["entities"]
            .as_array()
            .unwrap()
            .iter()
            .find(|e| e["kind"] == "player")
            .unwrap()
            .clone()
    };
    let old = player(f.q(view.clone()).await);
    let reply = f
        .cmd(json!({"type":"append_message","sessionId":sid,"role":"character","content":"旧回复"}))
        .await;
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"旧身份"}))
        .await;
    let branch = f
        .cmd(json!({"type":"fork_branch","sessionId":sid,"nodeId":reply["id"],"name":"分支"}))
        .await;
    f.cmd(json!({"type":"update_session","sessionId":sid,"playerCustomName":"新姓名","playerCustomNote":"新背景"})).await;
    let new = player(f.q(view.clone()).await);
    assert_eq!(new["name"], "新姓名");
    assert_eq!(new["description"], "新背景");
    assert_eq!(new["id"], old["id"]);
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let task = f
        .cmd(json!({"type":"regenerate_last","sessionId":sid}))
        .await;
    assert_eq!(
        events(&f, &task, false).await.last().unwrap()["type"],
        "finished"
    );
    assert!(request.await.unwrap().contains("新姓名"));
    assert_ne!(f.story(&s).await[1]["id"], reply["id"]);
    for cmd in [
        json!({"type":"switch_branch","sessionId":sid,"refId":s["activeBranchRefId"]}),
        json!({"type":"restore_bookmark","refId":mark["id"]}),
    ] {
        assert_eq!(f.cmd(cmd).await["playerName"], old["name"]);
        assert_eq!(player(f.q(view.clone()).await), old);
        assert_eq!(f.story(&s).await[1], reply);
    }
    f.cmd(json!({"type":"switch_branch","sessionId":sid,"refId":branch["activeBranchRefId"]}))
        .await;
    assert_eq!(player(f.q(view).await), new);
    let msg = f
        .cmd(json!({"type":"append_message","sessionId":sid,"role":"user","content":"你好"}))
        .await;
    assert_eq!(msg["speakerName"], "新姓名");
    assert_eq!(msg["speakerEntityId"], old["id"]);
}

#[tokio::test]
async fn regenerate_preflights_and_moves_only_the_active_ref() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let cmd = json!({"type":"regenerate_last","sessionId":sid});
    let first = mock(&f, "open_ai_compat", OPENAI, false).await;
    let before = f.story(&s).await;
    assert!(!f.request("command", cmd.clone()).await["error"].is_null());
    assert_eq!(before, f.story(&s).await);
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"读信"}))
        .await;
    events(&f, &g, false).await;
    let original = first.await.unwrap();
    let old = f.story(&s).await;
    let mark = f
        .cmd(json!({"type":"create_bookmark","name":"初稿","sessionId":sid}))
        .await;
    // A CoW KV revision has no story node and must not mask the last reply.
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    f.cmd(json!({"type":"put_plugin_kv","sessionId":sid,"pluginId":"test","key":"k","value":1}))
        .await;
    f.cmd(json!({"type":"delete_resource","kind":"llm_profile","id":"test"}))
        .await;
    assert_eq!(
        f.request("command", cmd.clone()).await["error"]["code"],
        "model.missing"
    );
    assert_eq!(old, f.story(&s).await);
    for (value, code) in [
        (
            json!({"id":"test","name":"坏地址","model":"demo","baseUrl":"bad"}),
            "model.configuration",
        ),
        (
            json!({"id":"test","name":"预算","model":"demo","baseUrl":"http://localhost","contextWindow":12}),
            "model.context",
        ),
        (
            json!({"id":"test","name":"凭据","model":"demo","baseUrl":"https://example.com"}),
            "model.credential",
        ),
    ] {
        f.cmd(json!({"type":"put_llm_profile","value":value})).await;
        assert_eq!(
            f.request("command", cmd.clone()).await["error"]["code"],
            code
        );
        assert_eq!(old, f.story(&s).await);
    }
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let task = f.cmd(cmd.clone()).await;
    let log = events(&f, &task, false).await;
    assert_eq!(log.last().unwrap()["type"], "finished");
    assert_eq!(
        original.split_once("\r\n\r\n").unwrap().1,
        request.await.unwrap().split_once("\r\n\r\n").unwrap().1
    );
    let new = f.story(&s).await;
    assert_ne!(new[2]["id"], old[2]["id"]);
    assert_eq!(new[1], old[1]);
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(old, f.story(&s).await);
    let request = mock(&f, "open_ai_compat", "data: {}\n\n", false).await;
    let fail = f.cmd(cmd).await;
    let log = events(&f, &fail, false).await;
    assert_eq!(log.last().unwrap()["error"]["code"], "provider.protocol");
    request.await.unwrap();
    assert_eq!(f.story(&s).await, old);
}

#[tokio::test]
async fn world_seeds_are_shared_and_projected_by_viewpoint() {
    let f = Fixture::new().await;
    let w=f.cmd(json!({"type":"put_world","value":{"name":"岚城","premise":"每晚九点落雪。",
        "seedEntities":[{"name":"石塔","description":"沾着白霜"}],
        "seedFacts":[{"subject":"石塔","predicate":"地窖","value":"银色羽毛","visibility":"secret"}]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"world":w}}))
        .await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let count = || {
        db.query_row("SELECT count(*) FROM claims f JOIN entities e ON e.id=f.subject_entity_id JOIN commits x ON x.id=f.valid_from_commit_id WHERE x.depth=0 AND f.visibility='secret' AND e.name='石塔'",[],|r|r.get::<_,i64>(0)).unwrap()
    };
    assert_eq!(count(), 1);
    assert_eq!(
        db.query_row(
            "SELECT count(*) FROM cog_fts WHERE cog_fts MATCH '羽毛'",
            [],
            |r| r.get::<_, i64>(0)
        )
        .unwrap(),
        1
    );
    assert_eq!(f.q(json!({"type":"search","text":"羽毛"})).await, json!([]));
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"去石塔的地窖"}))
        .await;
    let log = events(&f, &g, false).await;
    let raw = request.await.unwrap();
    assert!(raw.contains("每晚九点落雪") && !raw.contains("银色羽毛"));
    let fork=f.cmd(json!({"type":"fork_branch","sessionId":s["id"],"nodeId":log.last().unwrap()["nodeId"],"name":"分歧"})).await;
    assert_ne!(fork["activeBranchRefId"], s["activeBranchRefId"]);
    assert_eq!(count(), 1);
    f.cmd(json!({"type":"update_session","sessionId":s["id"],"epistemicMode":"omniscient"}))
        .await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"去石塔的地窖"}))
        .await;
    events(&f, &g, false).await;
    assert!(request.await.unwrap().contains("银色羽毛"));
}

#[tokio::test]
async fn pending_generation_cannot_overwrite_an_edit_or_rewind_a_busy_session() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let request = mock(
        &f,
        "open_ai_compat",
        "data: {\"choices\":[{\"delta\":{\"content\":\"迟到\"}}]}\n\n",
        true,
    )
    .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let orig = f.story(&s).await;
    assert_eq!(
        f.request(
            "command",
            json!({"type":"regenerate_last","sessionId":s["id"]})
        )
        .await["error"]["code"],
        "generation.busy"
    );
    let edited = f.cmd(json!({"type":"edit_node","sessionId":s["id"],"nodeId":orig[0]["id"],"content":"改好的正文"})).await;
    let log = events(&f, &g, true).await;
    assert_eq!(log.last().unwrap()["error"]["code"], "generation.stale");
    assert_eq!(f.story(&s).await, json!([edited]));
    request.await.unwrap();
}

#[tokio::test]
async fn edited_reply_rewinds_and_anthropic_continuation_is_transport_only() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let request=mock(&f,"anthropic","data: {\"type\":\"content_block_delta\",\"delta\":{\"text\":\"起雾了\"}}\n\ndata: {\"type\":\"message_stop\"}\n\n",false).await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    events(&f, &g, false).await;
    let raw = request.await.unwrap();
    let body: Value = serde_json::from_str(raw.split_once("\r\n\r\n").unwrap().1).unwrap();
    assert_eq!(body["messages"][1]["role"], "user");
    let nodes = f.story(&s).await;
    assert_eq!(nodes.as_array().unwrap().len(), 2);
    assert_eq!(nodes[1]["role"], "character");
    f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":nodes[1]["id"],"content":"修改后"}))
        .await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let g = f
        .cmd(json!({"type":"regenerate_last","sessionId":sid}))
        .await;
    events(&f, &g, false).await;
    assert!(!request.await.unwrap().contains("修改后"));
    assert_eq!(f.story(&s).await[1]["content"], "回信");
}
#[tokio::test]
async fn bindings_are_independent_and_secrets_never_persist() {
    let f = Fixture::new().await;
    for id in ["a", "b", "c"] {
        f.cmd(json!({"type":"put_llm_profile","value":{"id":id,"name":id,"isDefault":id=="a"}}))
            .await;
    }
    let settings = f.cmd(json!({"type":"put_app_settings","value":{"modelBindings":{"embedding":" b ","rerank":"c","assistant":" "}}})).await;
    assert_eq!(
        settings["modelBindings"],
        json!({"embedding":"b","rerank":"c"})
    );
    for url in [
        "https://gw.example/custom#",
        "https://gw.example/?api-version=2024-10-21",
    ] {
        f.cmd(
            json!({"type":"put_llm_profile","value":{"id":"gateway","name":"test","baseUrl":url}}),
        )
        .await;
    }
    for family in ["llm", "tts", "stt", "image"] {
        for url in [
            "https://user:secret@host",
            "http://host/?key=secret",
            "unfinished?api_key=secret",
            "https://host/?%74oken=secret#",
            "https://host/#part",
        ] {
            let result=f.request("command",json!({"type":format!("put_{family}_profile"),"value":{"name":"test","baseUrl":url}})).await;
            assert_eq!(result["error"]["code"], "input.invalid");
        }
    }
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    assert_eq!(storage::providers::chat(&db, None).unwrap().id, "a");
    assert_eq!(
        storage::providers::bound(
            &db,
            &storage::providers::settings(&db, "app").unwrap(),
            api::model_slot::EMBEDDING
        )
        .unwrap()
        .unwrap()
        .id,
        "b"
    );
    assert_eq!(
        db.query_row(
            "SELECT count(*) FROM providers WHERE data LIKE '%secret@%' OR data LIKE '%=secret%'",
            [],
            |r| r.get::<_, i64>(0)
        )
        .unwrap(),
        0
    );
}
#[tokio::test]
async fn deleting_does_not_block_jobs_and_fts_deletes_by_rowid() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    for (table, fts) in [("story_nodes", "story_fts"), ("claims", "cog_fts")] {
        assert!(
            db.prepare(&format!(
                "SELECT 1 FROM {table} n JOIN {fts} f ON n.fts_id=f.rowid AND n.id=f.id"
            ))
            .unwrap()
            .exists([])
            .unwrap()
        );
        let sql: String = db
            .query_row(
                "SELECT sql FROM sqlite_schema WHERE type='trigger' AND tbl_name=?",
                [table],
                |r| r.get(0),
            )
            .unwrap();
        assert!(sql.contains("rowid=old.fts_id"));
    }
    db.execute_batch("BEGIN IMMEDIATE").unwrap();
    let deletion = f.cmd(json!({"type":"delete_session","sessionId":s["id"]}));
    let stop = async {
        tokio::time::sleep(std::time::Duration::from_millis(40)).await;
        let call = f.cmd(json!({"type":"stop_generation","sessionId":"elsewhere"}));
        assert_eq!(
            tokio::time::timeout(std::time::Duration::from_millis(400), call)
                .await
                .unwrap(),
            false
        );
        db.execute_batch("ROLLBACK").unwrap();
    };
    tokio::join!(deletion, stop);
    f.cmd(json!({"type":"purge_trash","kind":"session"})).await;
    for fts in ["story_fts", "cog_fts"] {
        assert!(
            !db.prepare(&format!("SELECT 1 FROM {fts}"))
                .unwrap()
                .exists([])
                .unwrap()
        );
    }
}

#[tokio::test]
async fn names_are_frozen_in_openings_and_rendered_in_prompts() {
    let f = Fixture::new().await;
    let mut hero = f.cmd(json!({"type":"put_character","value":{"name":"小岚","profile":"{{char}}认识{{user}}"}})).await;
    let style = f.cmd(json!({"type":"put_narrative_style","value":{"name":"独白","instructions":"从{{char}}的视角写{{user}}"}})).await;
    let session = f.cmd(json!({"type":"create_session","inlineScenario":{"cast":[hero],"openings":["{{user}}，我是{{char}}。"]},"playerOverrideMode":"custom_profile","playerCustomName":"小舟","styleId":style["id"]})).await;
    hero["name"] = json!("岚");
    f.cmd(json!({"type":"put_character","value":hero})).await;
    assert_eq!(f.story(&session).await[0]["content"], "小舟，我是小岚。");
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let task = f
        .cmd(json!({"type":"next_turn","sessionId":session["id"]}))
        .await;
    events(&f, &task, false).await;
    let raw = request.await.unwrap();
    assert!(raw.contains("岚认识小舟") && raw.contains("从小岚的视角写小舟"));
    assert!(raw.contains("小舟，我是小岚。"));
    assert!(!raw.contains("{{user}}") && !raw.contains("{{char}}"));
}

#[tokio::test]
async fn provider_errors_are_only_in_redacted_diagnostics() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let before = f.story(&s).await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"test","model":"demo","baseUrl":format!("http://{}", listener.local_addr().unwrap())}})).await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"读信"}))
        .await;
    let (mut socket, _) = listener.accept().await.unwrap();
    socket.read_u8().await.unwrap();
    socket.write_all(b"HTTP/1.1 429 Too Many Requests\r\nConnection: close\r\n\r\n{\"error\":\"quota exceeded\",\"api_key\":\"hidden\"}").await.unwrap();
    socket.shutdown().await.unwrap();
    let events = events(&f, &g, false).await;
    assert_eq!(events.last().unwrap()["type"], "failed");
    assert_eq!(events.last().unwrap()["error"]["code"], "provider.quota");
    assert_eq!(events.last().unwrap()["userReverted"], true);
    assert_eq!(f.story(&s).await, before);
    assert!(!json!(events).to_string().contains("quota exceeded"));
    let logs = f.q(json!({"type":"list_dev_logs","category":"llm","level":"error","traceId":g["generationId"],"search":"quota exceeded","limit":1})).await;
    let body = logs[0]["details"].as_str().unwrap();
    assert!(body.contains("429") && body.contains("[REDACTED]") && !body.contains("hidden"));
    f.cmd(json!({"type":"clear_dev_logs"})).await;
    assert_eq!(f.q(json!({"type":"list_dev_logs"})).await, json!([]));
}

#[tokio::test]
async fn style_axes_and_blocks_render_once_in_order_and_are_validated() {
    let f = Fixture::new().await;
    let put = |blocks: Value| {
        json!({"type":"put_narrative_style","value":{
            "name":"试写","instructions":"  {{user}}看向{{char}}  ","isDefault":true,"blocks":blocks,
            "axes":[{"label":"文体","selected":"dialogue","options":[
                {"label":"独白","id":"mono","content":"未启用的独白"},
                {"label":"对白","id":"dialogue","content":"  {{user}}先开口  ","anchor":"{{char}}回应{{user}}"}
            ]}]
        }})
    };
    let bad = f.request("command", put(json!([{"title":"  "}]))).await;
    assert!(bad["error"]["message"].as_str().unwrap().contains("标题"));
    let saved = f
        .cmd(put(json!([
            {"title":"乙","id":" ","content":"  乙{{char}}  ","enabled":true},
            {"title":"关","content":"隐藏段落"},
            {"title":"空","content":"  ","enabled":true},
            {"title":"甲","id":"fixed","content":"  甲{{user}}  ","enabled":true}
        ])))
        .await;
    let blocks = saved["blocks"].as_array().unwrap();
    assert_eq!(blocks[3]["id"], "fixed");
    let ids = blocks
        .iter()
        .map(|b| b["id"].as_str().unwrap())
        .collect::<std::collections::HashSet<_>>();
    assert_eq!(ids.len(), 4);
    assert!(ids.iter().all(|id| !id.trim().is_empty()));
    let s = f.session().await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let task = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    events(&f, &task, false).await;
    let raw = request.await.unwrap();
    let body: Value = serde_json::from_str(raw.split_once("\r\n\r\n").unwrap().1).unwrap();
    let system = body["messages"][0]["content"].as_str().unwrap();
    assert!(system.contains("我看向小岚\n\n我先开口\n\n乙小岚\n\n甲我"));
    assert!(!system.contains("未启用的独白"));
    assert!(
        body["messages"]
            .to_string()
            .contains("本轮约束：小岚回应我。")
    );
    assert!(!system.contains("隐藏段落"));
}

#[tokio::test]
async fn sampling_validation_precedes_profile_write() {
    let f = Fixture::new().await;
    let put = |b| {
        json!({"type":"put_llm_profile","value":{"id":"a","name":"模型",
        "providerKind":"anthropic","maxOutputTokens":2048,"thinkingBudget":b}})
    };
    for budget in [0, 1024, 2047] {
        assert_eq!(f.cmd(put(budget)).await["thinkingBudget"], budget);
    }
    for budget in [1, 1023, 2048, 2049] {
        let bad = f.request("command", put(budget)).await;
        assert!(bad["error"]["message"].as_str().unwrap().contains("1024"));
    }
    for (key, value) in [
        ("topK", 0),
        ("temperature", 3),
        ("topP", 0),
        ("presencePenalty", -3),
        ("frequencyPenalty", 3),
        ("maxOutputTokens", 0),
        ("maxOutputTokens", 128_000),
    ] {
        let mut command = put(0);
        command["value"][key] = value.into();
        assert!(f.request("command", command).await["error"].is_object());
    }
    assert_eq!(
        f.q(json!({"type":"list_llm_profiles"})).await[0]["thinkingBudget"],
        2047
    );
}

#[tokio::test]
async fn terminal_reasons_reach_events_and_non_agent_nodes() {
    let f = Fixture::new().await;
    let s = f.session().await;
    assert_eq!(s["enableAgentTools"], false);
    for (kind, body, reason) in [
        (
            "open_ai_compat",
            "data: {\"choices\":[{\"finish_reason\":\"\"}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"信\"},\"finish_reason\":\"length\"}]}\n\n",
            "length",
        ),
        (
            "open_ai_compat",
            "data: {\"choices\":[{\"delta\":{\"content\":\"信\"},\"finish_reason\":\"content_filter\"}]}\n\n",
            "content_filter",
        ),
        (
            "anthropic",
            "data: {\"type\":\"content_block_delta\",\"delta\":{\"text\":\"信\"}}\n\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"max_tokens\"}}\n\ndata: {\"type\":\"message_stop\"}\n\n",
            "length",
        ),
        (
            "gemini",
            "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"信\"}]},\"finishReason\":\"MAX_TOKENS\"}]}\n\n",
            "length",
        ),
        (
            "ollama",
            "{\"message\":{\"content\":\"信\"},\"done\":true,\"done_reason\":\"length\"}\n",
            "length",
        ),
        (
            "open_ai_compat",
            "data: {\"choices\":[{\"delta\":{\"content\":\"信\"},\"finish_reason\":\"vendor_end\"}]}\n\n",
            "other",
        ),
    ] {
        let request = mock(&f, kind, body, false).await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let rows = events(&f, &g, false).await;
        assert_eq!(rows.last().unwrap()["finishReason"], reason, "{rows:?}");
        let story = f.story(&s).await;
        let node = story.as_array().unwrap().last().unwrap();
        assert_eq!(node["content"], "信");
        assert_eq!(node["meta"]["finishReason"], reason);
        let logs = f
            .q(json!({"type":"list_dev_logs","traceId":g["generationId"]}))
            .await
            .to_string();
        assert!(logs.contains("finish_reason") && logs.contains(reason));
        if reason == "other" {
            assert!(logs.contains("vendor_end"));
        }
        request.await.unwrap();
    }
}

#[tokio::test]
async fn blocked_empty_stream_is_explicit_and_writes_no_node() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(
        &f,
        "rescue",
        "after_llm_reply",
        "e=>({content:'unexpected'})",
    )
    .await;
    let s = f.session().await;
    let before = f.story(&s).await;
    for (kind, body) in [
        (
            "open_ai_compat",
            "data: {\"choices\":[{\"finish_reason\":\"content_filter\"}]}\n\n",
        ),
        (
            "anthropic",
            "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"refusal\"}}\n\ndata: {\"type\":\"message_stop\"}\n\n",
        ),
        (
            "gemini",
            "data: {\"candidates\":[{\"finishReason\":\"SAFETY\"}]}\n\n",
        ),
        (
            "gemini",
            "data: {\"candidates\":[],\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}\n\n",
        ),
        (
            "gemini",
            "data: {\"promptFeedback\":{\"blockReason\":\"BLOCKLIST\"}}\n\n",
        ),
    ] {
        let request = mock(&f, kind, body, false).await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let rows = events(&f, &g, false).await;
        assert_eq!(
            rows.last().unwrap()["error"]["code"],
            "provider.content_filter",
            "{rows:?}"
        );
        assert_eq!(f.story(&s).await, before);
        request.await.unwrap();
    }
}

#[tokio::test]
async fn extension_crud_import_and_size_limit() {
    let f = Fixture::new().await;
    let put = |html: &str| json!({"type":"put_extension","value":{"id":"one","enabled":true,"name":"面板","slot":"stage_panel","entryHtml":html}});
    for html in ["  ", &"x".repeat(4 * 1024 * 1024 + 1)] {
        assert_eq!(
            f.request("command", put(html)).await["error"]["code"],
            "input.invalid"
        );
    }
    let original = f.cmd(put(&"x".repeat(4 * 1024 * 1024))).await;
    let saved = f.cmd(put("<main>更新</main>")).await;
    assert_eq!(saved["createdAt"], original["createdAt"]);
    assert_eq!(
        f.q(json!({"type":"get_resource","kind":"extension_pack","id":"one"}))
            .await,
        saved
    );
    let document = f
        .q(json!({"type":"export_resource","kind":"extension_pack","id":"one"}))
        .await;
    f.cmd(json!({"type":"delete_resource","kind":"extension_pack","id":"one"}))
        .await;
    assert_eq!(f.q(json!({"type":"list_extensions"})).await, json!([]));
    let copy = f
        .cmd(json!({"type":"import_resource","json":document}))
        .await;
    assert_ne!(copy["id"], saved["id"]);
    assert_eq!(copy["entryHtml"], saved["entryHtml"]);
    assert_eq!(copy["slot"], "stage_panel");
    assert_eq!(copy["enabled"], false);
    assert_eq!(f.q(json!({"type":"list_extensions"})).await, json!([copy]));
}

#[tokio::test]
async fn validate_request_extras_and_hooks() {
    let f = Fixture::new().await;
    for raw in ["null", "[]", "1", "{"] {
        let failure = f
            .request(
                "command",
                json!({"type":"put_llm_profile","value":{"name":"a","extraBodyJson":raw}}),
            )
            .await;
        assert_eq!(
            failure["error"]["message"],
            "额外请求参数需要有效的 JSON 对象。"
        );
    }
    for headers in [json!({"bad name":"x"}), json!({"x-test":"a\r\nb"})] {
        let failure = f
            .request(
                "command",
                json!({"type":"put_llm_profile","value":{"name":"a","extraHeaders":headers}}),
            )
            .await;
        assert_eq!(failure["error"]["code"], "input.invalid");
    }
    for url in [
        "file:///tmp",
        "http:bad",
        "https://u:p@host",
        "https://user@host/?mode=rewrite",
        "http://host/#a",
    ] {
        let failure = f.request("command",json!({"type":"put_lifecycle_hook","value":{"name":"a","transport":"http","url":url}})).await;
        assert_eq!(failure["error"]["code"], "input.invalid");
    }
    assert_eq!(
        f.request(
            "command",
            json!({"type":"put_lifecycle_hook","value":{"name":"a","command":"  "}})
        )
        .await["error"]["code"],
        "input.invalid"
    );
    for (ms, expected) in [(0, 5000), (1, 500), (90000, 30000)] {
        let hook = f.cmd(json!({"type":"put_lifecycle_hook","value":{"name":"a","command":"echo","timeoutMs":ms}})).await;
        assert_eq!(hook["timeoutMs"], expected);
    }
}

#[tokio::test]
async fn custom_headers_override_auth_and_only_credentials_are_hidden() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let request = mock(
        &f,
        "open_ai_compat",
        "data: {\"error\":\"upstream echo-private-header Custom auth\"}\n\n",
        false,
    )
    .await;
    let mut p = f.q(json!({"type":"list_llm_profiles"})).await[0].clone();
    p["secretRef"] = json!("missing-key-should-be-ignored");
    p["extraHeaders"] = json!({"X-Private":"echo-private-header","Authorization":"Custom auth","Content-Type":"text/plain"," ":"ignored"});
    p["extraBodyJson"] = json!(r#"{"stream":false,"provider":{"order":["test"]}}"#);
    f.cmd(json!({"type":"put_llm_profile","value":p})).await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    assert_eq!(
        events(&f, &g, false).await.last().unwrap()["type"],
        "failed"
    );
    let raw = request.await.unwrap();
    let (headers, body) = raw.split_once("\r\n\r\n").unwrap();
    assert!(headers.contains("x-private: echo-private-header"));
    assert!(headers.contains("authorization: Custom auth"));
    assert_eq!(headers.matches("authorization:").count(), 1);
    assert!(headers.contains("content-type: application/json"));
    assert!(!headers.contains("text/plain") && !headers.contains("ignored"));
    let body: Value = serde_json::from_str(body).unwrap();
    assert_eq!(body["stream"], true);
    assert_eq!(body["provider"]["order"], json!(["test"]));
    let logs = f.q(json!({"type":"list_dev_logs"})).await.to_string();
    assert!(logs.contains("X-Private=echo-private-header"));
    assert!(logs.contains("upstream echo-private-header [REDACTED]"));
    assert!(!logs.contains("Custom auth") && !logs.contains("text/plain"));
}

#[cfg(all(unix, not(target_os = "android")))]
async fn script(f: &Fixture, id: &str, script: &str) {
    f.cmd(
        json!({"type":"put_lifecycle_hook","value":{"id":id,"name":id,"enabled":true,
        "command":"sh","args":["-c",script],"timeoutMs":500}}),
    )
    .await;
}

#[cfg(all(unix, not(target_os = "android")))]
#[tokio::test]
async fn scripts_chain_by_id_and_http_reply_is_saved_only_after_streaming() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f.session().await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    script(
        &f,
        "b",
        r#"grep -q 'first-pass' && echo '{"messages":[{"role":"user","content":"second-pass"}]}'"#,
    )
    .await;
    script(&f,"a",r#"grep -q 'before_llm_request' && echo '{"messages":[{"role":"user","content":"first-pass"}]}'"#).await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    f.cmd(json!({"type":"put_lifecycle_hook","value":{"name":"润色","enabled":true,"event":"after_llm_reply",
        "transport":"http","url":format!("http://{}/rewrite",listener.local_addr().unwrap())}})).await;
    let hook = serve(listener, r#"{"content":"转换后"}"#, false);
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"原始消息"}))
        .await;
    let seen = events(&f, &g, false).await;
    assert_eq!(seen.last().unwrap()["type"], "finished");
    assert!(seen.iter().any(|e| e["text"] == "回信"));
    let raw = request.await.unwrap();
    assert!(raw.contains("second-pass") && !raw.contains("原始消息"));
    let raw = hook.await.unwrap();
    let input: Value = serde_json::from_str(raw.split_once("\r\n\r\n").unwrap().1).unwrap();
    assert_eq!(
        input,
        json!({"event":"after_llm_reply","attempt":0,"sessionId":s["id"],"model":"demo","content":"回信","thinking":"","finishReason":"length","hookState":null})
    );
    let story = f.story(&s).await;
    assert_eq!(story[1]["content"], "原始消息");
    assert_eq!(story[2]["content"], "转换后");
}

#[cfg(all(unix, not(target_os = "android")))]
#[tokio::test]
async fn abort_delete_and_restore_refresh_hook_snapshot() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f.session().await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    script(
        &f,
        "a",
        r#"cat >/dev/null; echo '{"abort":true,"reason":"暂停"}'"#,
    )
    .await;
    let path = f.dir.join("hooks.db");
    f.cmd(json!({"type":"backup","path":path})).await;
    let turn = json!({"type":"next_turn","sessionId":s["id"]});
    f.cmd(json!({"type":"delete_resource","kind":"lifecycle_hook","id":"a"}))
        .await;
    let g = f.cmd(turn.clone()).await;
    assert_eq!(
        events(&f, &g, false).await.last().unwrap()["type"],
        "finished"
    );
    request.await.unwrap();
    f.cmd(json!({"type":"restore","path":path})).await;
    let mut hook = f.q(json!({"type":"list_lifecycle_hooks"})).await[0].clone();
    assert_eq!(hook["enabled"], false);
    hook["enabled"] = json!(true);
    f.cmd(json!({"type":"put_lifecycle_hook","value":hook}))
        .await;
    let g = f.cmd(turn).await;
    let seen = events(&f, &g, false).await;
    assert_eq!(seen.last().unwrap()["error"]["code"], "hook.aborted");
    assert_eq!(seen.last().unwrap()["error"]["message"], "暂停");
    assert_eq!(f.story(&s).await.as_array().unwrap().len(), 1);
}

#[tokio::test]
async fn next_turn_uses_http_hook_saved_by_cloned_engine_with_query() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f.session().await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!(
        "http://{}/hook?mode=rewrite",
        listener.local_addr().unwrap()
    );
    let peer = f.engine.clone();
    let saved = peer.command(serde_json::from_value(json!({"type":"put_lifecycle_hook",
        "value":{"name":"润色","enabled":true,"event":"after_llm_reply","transport":"http","url":url}
    })).unwrap()).await.unwrap();
    assert_eq!(saved["url"], url);
    let hook = serve(listener, r#"{"content":"改写"}"#, false);
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    assert_eq!(
        events(&f, &g, false).await.last().unwrap()["type"],
        "finished"
    );
    assert_eq!(f.story(&s).await[1]["content"], "改写");
    assert!(hook.await.unwrap().starts_with("POST /hook?mode=rewrite "));
    request.await.unwrap();
}

#[cfg(all(unix, not(target_os = "android")))]
#[tokio::test]
async fn timeout_kills_sleep_spawned_by_shell_wrapper() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f.session().await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let path = f.dir.join("sleep.pid");
    script(
        &f,
        "wrapper",
        &format!(
            "cat >/dev/null; sleep 30 & echo $! > '{}'; wait",
            path.display()
        ),
    )
    .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    assert_eq!(
        events(&f, &g, false).await.last().unwrap()["type"],
        "finished"
    );
    request.await.unwrap();
    let pid: libc::pid_t = std::fs::read_to_string(path)
        .unwrap()
        .trim()
        .parse()
        .unwrap();
    for _ in 0..100 {
        // Signal 0 checks existence without sending a signal.
        if unsafe { libc::kill(pid, 0) } == -1
            && std::io::Error::last_os_error().raw_os_error() == Some(libc::ESRCH)
        {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    panic!("sleep {pid} survived hook timeout");
}

#[cfg(all(unix, not(target_os = "android")))]
#[tokio::test]
async fn failed_and_slow_scripts_warn_and_preserve_messages() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f.session().await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    for (id, cmd) in [
        ("timeout", "exec sleep 30"),
        ("failed", "exit 1"),
        ("bad", "echo invalid"),
        ("empty", "true"),
        ("large", "head -c 2097153 /dev/zero"),
        (
            "role",
            r#"echo '{"messages":[{"role":"tool","content":"bad"}]}'"#,
        ),
    ] {
        script(&f, id, &format!("cat >/dev/null; {cmd}")).await;
    }
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"原始请求"}))
        .await;
    assert_eq!(
        events(&f, &g, false).await.last().unwrap()["type"],
        "finished"
    );
    assert!(request.await.unwrap().contains("原始请求"));
    let logs = f
        .q(json!({"type":"list_dev_logs","level":"warn","category":"system"}))
        .await;
    assert_eq!(logs.as_array().unwrap().len(), 6);
    assert!(logs.to_string().contains("超时") && logs.to_string().contains("2 MiB"));
}

#[tokio::test]
async fn stopping_during_http_hook_keeps_original_visible_reply() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f.session().await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    f.cmd(
        json!({"type":"put_lifecycle_hook","value":{"name":"慢请求","enabled":true,
        "event":"after_llm_reply","transport":"http","timeoutMs":30000,
        "url":format!("http://{}",listener.local_addr().unwrap())}}),
    )
    .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    tokio::time::timeout(std::time::Duration::from_secs(3), async {
        let (mut socket, _) = listener.accept().await.unwrap();
        socket.read_u8().await.unwrap();
        f.cmd(json!({"type":"stop_generation","sessionId":s["id"]}))
            .await;
        let seen = events(&f, &g, false).await;
        assert_eq!(seen.last().unwrap()["cancelled"], true);
        assert_eq!(seen.last().unwrap()["finishReason"], "cancelled");
        assert_eq!(f.story(&s).await[1]["content"], "回信");
    })
    .await
    .unwrap();
    request.await.unwrap();
}

#[tokio::test]
async fn oversized_http_reply_preserves_content_and_disabled_hook_does_not_run() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f.session().await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    for enabled in [false, true] {
        f.cmd(json!({"type":"put_lifecycle_hook","value":{"name":"输出限制","enabled":enabled,
            "event":"after_llm_reply","transport":"http","url":format!("http://{}", listener.local_addr().unwrap())}})).await;
    }
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let (mut socket, _) =
        tokio::time::timeout(std::time::Duration::from_secs(3), listener.accept())
            .await
            .unwrap()
            .unwrap();
    read_request(&mut socket).await;
    let body = json!({"content":"x".repeat(2*1024*1024)}).to_string();
    let _ = socket
        .write_all(format!("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n{body}").as_bytes())
        .await;
    drop(socket);
    let seen = events(&f, &g, false).await;
    assert_eq!(seen.last().unwrap()["type"], "finished");
    assert_eq!(f.story(&s).await[1]["content"], "回信");
    let logs = f
        .q(json!({"type":"list_dev_logs","level":"warn","category":"system"}))
        .await;
    assert_eq!(logs.as_array().unwrap().len(), 1);
    assert!(logs.to_string().contains("2 MiB"), "{logs}");
    request.await.unwrap();
}

#[tokio::test]
async fn interrupted_stream_keeps_partial_but_regeneration_never_replaces_on_error_or_stop() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    const PART: &str = "data: {\"choices\":[{\"delta\":{\"content\":\"未完的信\",\"reasoning_content\":\"构思\"}}]}\n\ndata: broken\n\n";
    let req = mock(&f, "open_ai_compat", PART, false).await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"读信"}))
        .await;
    let log = events(&f, &g, false).await;
    assert_eq!(log.last().unwrap()["finishReason"], "length");
    assert_eq!(log.last().unwrap()["userReverted"], false);
    req.await.unwrap();
    let old = f.story(&s).await;
    assert_eq!(old[1]["content"], "读信");
    assert_eq!(old[2]["content"], "未完的信");
    assert_eq!(old[2]["thinking"], "构思");
    assert_eq!(old[2]["meta"]["finishReason"], "length");
    for hold in [true, false] {
        let req = mock(
            &f,
            "open_ai_compat",
            if hold {
                "data: {\"choices\":[{\"delta\":{\"content\":\"重写\"}}]}\n\n"
            } else {
                PART
            },
            hold,
        )
        .await;
        let g = f
            .cmd(json!({"type":"regenerate_last","sessionId":sid,"guidance":"写诗"}))
            .await;
        assert_eq!(old, f.story(&s).await);
        let log = events(&f, &g, hold).await;
        let end = log.last().unwrap();
        assert_eq!(end["userReverted"], false);
        if hold {
            assert_eq!(end["cancelled"], true);
        } else {
            assert_eq!(end["type"], "failed");
        }
        assert_eq!(old, f.story(&s).await);
        assert!(req.await.unwrap().contains("写诗"));
    }
}

#[tokio::test]
async fn default_safe_mode_blocks_hooks_and_network_and_disables_imported_code() {
    let f = Fixture::new().await;
    let s = f.session().await;
    assert_eq!(f.q(json!({"type":"app_settings"})).await["safeMode"], true);
    assert_eq!(
        f.cmd(json!({"type":"put_app_settings","value":{}})).await["safeMode"],
        true
    );
    let hook=f.cmd(json!({"type":"put_lifecycle_hook","value":{"name":"外部命令","command":"missing","enabled":true}})).await;
    let doc = f
        .q(json!({"type":"export_resource","kind":"lifecycle_hook","id":hook["id"]}))
        .await;
    assert_eq!(
        f.cmd(json!({"type":"import_resource","json":doc})).await["enabled"],
        false
    );
    let req = mock(&f, "open_ai_compat", OPENAI, false).await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    events(&f, &g, false).await;
    req.await.unwrap();
    assert_eq!(
        f.q(json!({"type":"list_dev_logs","search":"安全模式已跳过"}))
            .await
            .as_array()
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        f.request(
            "command",
            json!({"type":"request_url","url":"http://localhost"})
        )
        .await["error"]["code"],
        "safe_mode.blocked"
    );
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    assert_eq!(
        f.cmd(json!({"type":"import_resource","json":doc})).await["enabled"],
        false
    );
    for url in [
        "file:///tmp/anything",
        "http://169.254.169.254",
        "http://[::ffff:a9fe:a9fe]",
    ] {
        assert_eq!(
            f.request("command", json!({"type":"request_url","url":url}))
                .await["error"]["code"],
            "input.invalid"
        );
    }
}

async fn js_hook(f: &Fixture, id: &str, event: &str, source: &str) -> Value {
    f.cmd(
        json!({"type":"put_lifecycle_hook","value":{"transport":"script","id":id,"name":id,
        "event":event,"script":source,"enabled":true}}),
    )
    .await
}

async fn wait_for_kv(f: &Fixture, id: &str, key: &str) -> Value {
    tokio::time::timeout(std::time::Duration::from_secs(5), async {
        loop {
            let value = f
                .q(json!({"type":"get_plugin_kv","pluginId":id,"key":key}))
                .await;
            if !value.is_null() {
                return value;
            }
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
    })
    .await
    .unwrap()
}

#[tokio::test]
async fn js_context_order_cache_and_commit_writes_survive_only_successful_turns() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(
        &f,
        "z",
        "before_prompt_assemble",
        r#"({contributions:[{tier:'static_prefix',content:'静态乙'}]})"#,
    )
    .await;
    js_hook(
        &f,
        "a",
        "before_prompt_assemble",
        r#"function handle(event, api) {
        api.kv.set('input',event);
        return { contributions: [
            {tier:'static_prefix',content:'静态甲'},
            {cacheTier:'dynamic_tail',content:'深度'+event.turnDepth}
        ]};
    }"#,
    )
    .await;
    js_hook(&f,"reply","after_llm_reply",r#"module.exports = (event, api) => {
        if (api.kv.get('input') || typeof process !== 'undefined' || typeof require !== 'undefined') throw Error();
        api.kv.set('count',(api.kv.get('count')||0)+1);
        api.kv.set('temporary',true);
        api.kv.delete('temporary');
        api.commitKv.set('turn',(api.commitKv.get('turn')||0)+1);
        return {content:event.content + api.commitKv.get('turn')};
    };"#).await;
    js_hook(
        &f,
        "rewind",
        "on_rewind",
        "(event,api)=>{api.kv.set(event.reason,event);return {}}",
    )
    .await;
    let mut system = None;
    for (i, command) in ["next_turn", "next_turn", "regenerate_last"]
        .iter()
        .enumerate()
    {
        let request = mock(&f, "open_ai_compat", OPENAI, false).await;
        let task = f.cmd(json!({"type":command,"sessionId":sid})).await;
        assert_eq!(
            events(&f, &task, false).await.last().unwrap()["type"],
            "finished"
        );
        let raw = request.await.unwrap();
        let body: Value = serde_json::from_str(raw.split_once("\r\n\r\n").unwrap().1).unwrap();
        let messages = body["messages"].as_array().unwrap();
        let prefix = messages[0]["content"].as_str().unwrap();
        assert!(
            prefix.contains("静态甲\n静态乙") && !prefix.contains("深度"),
            "{prefix}"
        );
        assert_eq!(system.get_or_insert(prefix.to_string()), prefix);
        let input = f
            .q(json!({"type":"get_plugin_kv","pluginId":"a","key":"input"}))
            .await;
        assert_eq!(input["event"], "before_prompt_assemble");
        assert_eq!(input["model"], "demo");
        assert_eq!(input["hookState"], Value::Null);
        assert_eq!(input["userInput"], "");
        assert_eq!(input["workId"], s["scenarioSnapshot"]["workId"]);
        assert_eq!(input["scenarioId"], s["scenarioSnapshot"]["id"]);
        assert!(input["recentMessages"].as_array().unwrap().len() <= 2);
        let tail = messages.last().unwrap()["content"].as_str().unwrap();
        assert!(
            tail.contains("<scene_context>")
                && tail.contains(&format!("深度{}", input["turnDepth"]))
        );
        assert_eq!(
            f.q(json!({"type":"list_plugin_kv","pluginId":"reply"}))
                .await,
            json!({"count":i+1})
        );
        assert_eq!(
            f.q(json!({"type":"get_plugin_kv","pluginId":"reply","sessionId":sid,"key":"turn"}))
                .await,
            [1, 2, 2][i]
        );
        assert_eq!(
            f.story(&s).await.as_array().unwrap().last().unwrap()["content"],
            ["回信1", "回信2", "回信2"][i]
        );
    }
    let event = wait_for_kv(&f, "rewind", "regenerate_last").await;
    assert_eq!(event["headCommitId"], f.story(&s).await[2]["commitId"]);
    assert_eq!(event["branchRefId"], s["activeBranchRefId"]);
    js_hook(
        &f,
        "abort",
        "before_llm_request",
        "(event,api)=>{api.commitKv.set('lost',1);return {abort:true}}",
    )
    .await;
    js_hook(
        &f,
        "error",
        "on_error",
        "(event,api)=>{api.kv.set('failed',event);return {abort:true}}",
    )
    .await;
    let task = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    assert_eq!(
        events(&f, &task, false).await.last().unwrap()["error"]["code"],
        "hook.aborted"
    );
    assert_eq!(
        wait_for_kv(&f, "error", "failed").await,
        json!({"event":"on_error","sessionId":sid,"error":{"code":"hook.aborted"},"hookState":null})
    );
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","sessionId":sid,"pluginId":"abort"}))
            .await,
        json!({})
    );
}

#[tokio::test]
async fn js_safe_mode_import_restore_and_limits_preserve_normal_generation() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let original = js_hook(
        &f,
        "test",
        "before_llm_request",
        "(event,api)=>{api.kv.set('ran',1);return {abort:true}}",
    )
    .await;
    assert_eq!(original["timeoutMs"], 2000);
    for source in [String::new(), "a".repeat(api::HOOK_LIMIT + 1)] {
        let response=f.request("command",json!({"type":"put_lifecycle_hook","value":{"name":"超限","transport":"script","script":source}})).await;
        assert_eq!(response["error"]["code"], "input.invalid");
    }
    let doc = f
        .q(json!({"type":"export_resource","kind":"lifecycle_hook","id":"test"}))
        .await;
    assert_eq!(
        f.cmd(json!({"type":"import_resource","json":doc})).await["enabled"],
        false
    );
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let task = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    assert_eq!(
        events(&f, &task, false).await.last().unwrap()["type"],
        "finished"
    );
    request.await.unwrap();
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"test"}))
            .await,
        json!({})
    );
    for (id, source, ms) in [
        ("test", "while(true) {}", 9000),
        (
            "timeout",
            "function handle(){while(true){for(let j=0;j<90000;j++){} } }",
            1,
        ),
        ("recursive", "function handle(){return handle()}", 2000),
        ("oversize", "({content:'好'.repeat(800000)})", 2000),
        ("buffer", "({data:new ArrayBuffer(100000000)})", 2000),
        (
            "invalid",
            "(e,a)=>{a.kv.set('partial',1);a.kv.set('large','x'.repeat(262145));return {}}",
            2000,
        ),
    ] {
        let value=f.cmd(json!({"type":"put_lifecycle_hook","value":{"id":id,"name":id,"enabled":true,"transport":"script","script":source,"timeoutMs":ms}})).await;
        assert_eq!(value["timeoutMs"], ms.min(5000));
    }
    f.cmd(json!({"type":"clear_dev_logs"})).await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let task = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    assert_eq!(
        events(&f, &task, false).await.last().unwrap()["type"],
        "finished"
    );
    request.await.unwrap();
    let logs = f
        .q(json!({"type":"list_dev_logs","search":"跳过 Hook","level":"warn"}))
        .await;
    assert_eq!(logs.as_array().unwrap().len(), 6, "{logs}");
    assert!(logs.to_string().contains("执行超时"));
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"invalid"}))
            .await,
        json!({})
    );
    let path = f.dir.join("js.db");
    f.cmd(json!({"type":"backup","path":path})).await;
    f.cmd(json!({"type":"restore","path":path})).await;
    assert!(
        f.q(json!({"type":"list_lifecycle_hooks"}))
            .await
            .as_array()
            .unwrap()
            .iter()
            .all(|h| h["enabled"] == false)
    );
}

#[tokio::test]
async fn js_rewind_notifications_identify_the_destination() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(
        &f,
        "timeline",
        "on_rewind",
        "function handle(e,a){a.kv.set(e.reason,e);return {}}",
    )
    .await;
    let root = f.story(&s).await[0].clone();
    let bookmark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"原点"}))
        .await;
    let user = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"第一步","skipReply":true}))
        .await;
    for (command, target) in [
        (
            json!({"type":"fork_branch","sessionId":sid,"nodeId":root["id"],"name":"另线"}),
            &root,
        ),
        (
            json!({"type":"switch_branch","sessionId":sid,"refId":s["activeBranchRefId"]}),
            &user,
        ),
        (
            json!({"type":"delete_from_node","sessionId":sid,"nodeId":user["id"]}),
            &root,
        ),
        (
            json!({"type":"restore_bookmark","refId":bookmark["id"]}),
            &root,
        ),
    ] {
        let result = f.cmd(command.clone()).await;
        let event = wait_for_kv(&f, "timeline", command["type"].as_str().unwrap()).await;
        assert_eq!(event["headCommitId"], target["commitId"]);
        assert_eq!(event["sessionId"], *sid);
        assert_eq!(
            event["branchRefId"],
            if result.is_null() { &s } else { &result }["activeBranchRefId"]
        );
    }
}

#[tokio::test]
async fn js_oversized_contributions_keep_latest_text_and_direction_inside_wire_budget() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"style":{"instructions":"简洁叙事。"}}}))
        .await;
    js_hook(
        &f,
        "extra",
        "before_prompt_assemble",
        r#"({contributions:[
        {tier:'static_prefix',content:'稳定'.repeat(5000)},
        {tier:'dynamic_tail',content:'可选'.repeat(5000)}]})"#,
    )
    .await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let mut profile = f
        .q(json!({"type":"get_resource","kind":"llm_profile","id":"test"}))
        .await;
    profile["contextWindow"] = json!(2800);
    profile["maxOutputTokens"] = json!(300);
    f.cmd(json!({"type":"put_llm_profile","value":profile}))
        .await;
    let text = "字".repeat(1750);
    let guidance = "保留灯光".repeat(50);
    let task=f.cmd(json!({"type":"send_message","sessionId":s["id"],"content":text,"outcomeBrief":guidance})).await;
    assert_eq!(
        events(&f, &task, false).await.last().unwrap()["type"],
        "finished"
    );
    let raw = request.await.unwrap();
    let body: Value = serde_json::from_str(raw.split_once("\r\n\r\n").unwrap().1).unwrap();
    let messages = body["messages"].to_string();
    assert!(messages.contains(&text) && messages.contains(&guidance));
    assert!(messages.chars().count() <= 2500);
}

#[tokio::test]
async fn js_error_notification_skips_cancellation_and_covers_preflight_and_broken_streams() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(
        &f,
        "error",
        "on_error",
        "(e,a)=>{a.kv.set(e.error.code,true);return {}}",
    )
    .await;
    let next = json!({"type":"next_turn","sessionId":s["id"]});
    let response = f.request("command", next.clone()).await;
    assert_eq!(response["error"]["code"], "model.missing");
    assert_eq!(wait_for_kv(&f, "error", "model.missing").await, true);
    let part = "data: {\"choices\":[{\"delta\":{\"content\":\"未完\"}}]}\n\n";
    for hold in [true, false] {
        let request = mock(&f, "open_ai_compat", part, hold).await;
        let task = f.cmd(next.clone()).await;
        let log = events(&f, &task, hold).await;
        assert_eq!(log.last().unwrap()["cancelled"], hold);
        request.await.unwrap();
    }
    tokio::time::timeout(std::time::Duration::from_secs(3), async {
        loop {
            let errors = f
                .q(json!({"type":"list_plugin_kv","pluginId":"error"}))
                .await;
            assert!(errors.get("job.cancelled").is_none());
            if errors.as_object().unwrap().len() == 2 {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
    })
    .await
    .unwrap();
}

#[tokio::test]
async fn sdk_request_pipeline_images_order_tools_shared_kv_and_wire_privacy() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"update_session","sessionId":s["id"],"enableAgentTools":true}))
        .await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true,"safeMode":false}}))
        .await;
    let asset = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"AQID"}))
        .await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let mut profile = f.q(json!({"type":"list_llm_profiles"})).await[0].clone();
    profile["baseUrl"] = json!(format!(
        "{}?api-version=2026",
        profile["baseUrl"].as_str().unwrap()
    ));
    profile["extraHeaders"] = json!({"X-Project":"visible","Authorization":"Bearer test-private","x-API-KEY":"custom-private","X-Goog-API-Key":"google-private"});
    profile["extraBodyJson"] = json!(r#"{"extra":{"a":1}}"#);
    let saved = f
        .cmd(json!({"type":"put_llm_profile","value":profile}))
        .await;
    assert!(!saved.to_string().contains("-private"));
    let saved = f
        .q(json!({"type":"get_resource","kind":"llm_profile","id":"test"}))
        .await;
    assert!(!saved.to_string().contains("-private"));
    f.cmd(json!({"type":"put_llm_profile","value":saved})).await;
    let first=r#"(e,a)=>{
        a.kv.set('event',e); a.commitKv.set('shared','yes');
        return {messages:[{role:'user',content:'first',images:[{mimeType:'image/png',assetId:'ASSET'}]}],
            tools:[{type:'function',function:{name:'demo'}}],bodyPatch:{stream:false,extra:{b:2}}};
    }"#.replace("ASSET",asset["id"].as_str().unwrap());
    let second = r#"(e,a)=>{
        if(!a.kv.get('event')||a.commitKv.get('shared')!=='yes'||e.tools[0].function.name!=='demo') throw Error();
        e.messages[0].content+='-second';
        e.messages[0].images.push({mimeType:'image/gif',base64:'BAUG'});
        return {messages:e.messages,bodyPatch:{extra:{c:3}}}
    }"#;
    let wire = r#"(e,a)=>{a.kv.set('wire',e);return {body:e.body.replace('"stream":true','"wireFlag":23,"stream":true').replace('first','\\u0066irst')}} "#;
    for (id, order, event, script) in [
        ("z", -1, "before_llm_request", first.as_str()),
        ("a", 2, "before_llm_request", second),
        ("raw", 0, "before_http_body", wire),
    ] {
        f.cmd(json!({"type":"put_lifecycle_hook","value":{"id":id,"name":id,"pluginId":"shared","order":order,"event":event,
            "enabled":true,"transport":"script","script":script}})).await;
    }
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let seen = events(&f, &g, false).await;
    assert_eq!(seen.last().unwrap()["type"], "finished", "{seen:?}");
    let raw = request.await.unwrap();
    let (headers, body) = raw.split_once("\r\n\r\n").unwrap();
    assert!(headers.contains("authorization: Bearer test-private"));
    assert!(headers.contains("content-type: application/json"));
    assert!(body.contains(r"\u0066irst-second"), "{body}");
    let logs = f.q(json!({"type":"list_dev_logs","category":"llm","level":"info","traceId":g["generationId"],"search":"endpoint:"})).await;
    assert_eq!(logs.as_array().unwrap().len(), 1, "{logs}");
    let details = logs[0]["details"].as_str().unwrap();
    for expected in [
        "/v1/chat/completions?api-version=2026",
        "protocol=OpenAiCompat/chat",
        "safeMode=false",
        "wire=modified",
        "replacedMsgs:true",
        "extraBody: [extra]",
        "bodyPatch: [extra, stream]",
        "1 [demo]",
        "[0] user 12c (+2 img)",
        "X-Project=visible",
        "Authorization=[REDACTED]",
    ] {
        assert!(details.contains(expected), "{expected}: {details}");
    }
    assert!(!details.contains("-private"), "{details}");
    assert!(details.contains(&format!("wireBytes={}", body.len())));
    assert_eq!(details.split_once("\nbody: ").unwrap().1, body);
    let body: Value = serde_json::from_str(body).unwrap();
    assert_eq!(body["wireFlag"], 23);
    assert_eq!(body["extra"], json!({"a":1,"b":2,"c":3}));
    assert_eq!(body["stream"], true);
    assert_eq!(body["tools"][0]["function"]["name"], "demo");
    assert_eq!(
        body["messages"][0]["content"][1]["image_url"]["url"],
        "data:image/png;base64,AQID"
    );
    assert_eq!(
        body["messages"][0]["content"][2]["image_url"]["url"],
        "data:image/gif;base64,BAUG"
    );
    let kv = f
        .q(json!({"type":"list_plugin_kv","pluginId":"shared"}))
        .await;
    assert_eq!(kv["event"]["traceId"], g["generationId"]);
    assert_eq!(kv["event"]["regenerate"], false);
    assert_eq!(kv["wire"]["generationId"], g["generationId"]);
    assert!(!kv.to_string().contains("-private") && kv["wire"].get("headers").is_none());
}

#[tokio::test]
async fn successful_stream_flush_does_not_replay_suppressed_delimiters() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(&f, "strip", "on_stream_delta",
        r#"e=>({emit:e.delta==='正文'?e.delta:'',emitThinking:e.thinkingDelta==='思考'?e.thinkingDelta:''})"#).await;
    let body = [("正文", "思考"), ("\"}}", "</tag>"), ("</tag>", "\"}}")]
        .into_iter()
        .map(|(content, thinking)| {
            format!(
                "data: {}\n\n",
                json!({"choices":[{"delta":{"content":content,"reasoning_content":thinking}}]})
            )
        })
        .collect::<String>()
        + "data: [DONE]\n\n";
    let req = mock(&f, "open_ai_compat", &body, false).await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let log = events(&f, &g, false).await;
    req.await.unwrap();
    let story = f.story(&s).await;
    for (kind, field, expected) in [
        ("delta", "content", "正文"),
        ("thinking_delta", "thinking", "思考"),
    ] {
        let text: String = log
            .iter()
            .filter(|e| e["type"] == kind)
            .map(|e| e["text"].as_str().unwrap())
            .collect();
        assert_eq!(text, expected, "{log:?}");
        assert_eq!(story[1][field], expected);
    }
}

#[tokio::test]
async fn after_reply_can_rescue_thinking_only_but_cannot_write_empty_nodes() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let body =
        "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"草稿\"}}]}\n\ndata: [DONE]\n\n";
    for (source, rescue) in [
        ("e=>({content:' '})", false),
        ("e=>({content:'修订'+e.thinking})", true),
    ] {
        js_hook(&f, "rescue", "after_llm_reply", source).await;
        let req = mock(&f, "open_ai_compat", body, false).await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let log = events(&f, &g, false).await;
        req.await.unwrap();
        let story = f.story(&s).await;
        if rescue {
            assert_eq!(log.last().unwrap()["type"], "finished", "{log:?}");
            assert_eq!(story[1]["content"], "修订草稿");
            assert_eq!(story[1]["thinking"], "草稿");
        } else {
            assert_eq!(
                log.last().unwrap()["error"]["code"],
                "generation.empty",
                "{log:?}"
            );
            assert_eq!(story.as_array().unwrap().len(), 1);
        }
    }
}

#[tokio::test]
async fn pooled_worker_reloads_commit_snapshots_and_expires_on_safe_mode_or_edit() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let source = r#"const local = api.commitKv;
        function handle() {
            globalThis.calls = (globalThis.calls || 0) + 1;
            const n = (local.get('n') || 0) + 1;
            local.set('n',n);
            return {content:globalThis.calls + ':' + n};
        }"#;
    let first = js_hook(&f, "pooled", "after_llm_reply", source).await;
    for (i, expected) in ["1:1", "2:2", "3:2", "1:3", "1:4", "edited"]
        .into_iter()
        .enumerate()
    {
        if i == 4 {
            for safe in [true, false] {
                f.cmd(json!({"type":"put_app_settings","value":{"safeMode":safe}}))
                    .await;
            }
        } else if i == 5 {
            let changed = js_hook(&f, "pooled", "after_llm_reply", "e=>({content:'edited'})").await;
            assert_ne!(changed["updatedAt"], first["updatedAt"]);
        }
        let req = mock(&f, "open_ai_compat", OPENAI, false).await;
        let command = if i == 2 {
            "regenerate_last"
        } else {
            "next_turn"
        };
        let g = f.cmd(json!({"type":command,"sessionId":s["id"]})).await;
        let log = events(&f, &g, false).await;
        req.await.unwrap();
        assert_eq!(log.last().unwrap()["type"], "finished", "{log:?}");
        assert_eq!(
            f.story(&s).await.as_array().unwrap().last().unwrap()["content"],
            expected
        );
    }
}

async fn pooled_reply(f: &Fixture, session: &Value) -> Value {
    let request = mock(f, "open_ai_compat", OPENAI, false).await;
    let generation = f
        .cmd(json!({"type":"next_turn","sessionId":session["id"]}))
        .await;
    let log = events(f, &generation, false).await;
    request.await.unwrap();
    assert_eq!(log.last().unwrap()["type"], "finished", "{log:?}");
    f.story(session)
        .await
        .as_array()
        .unwrap()
        .last()
        .unwrap()
        .clone()
}

#[tokio::test]
async fn pooled_workers_isolate_sessions_and_keep_each_session_hot() {
    let f = Fixture::new().await;
    let a = f.session().await;
    let b = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let script = format!(
        r#"e => {{
        const previous = String(globalThis.leaked);
        if (e.sessionId === {}) globalThis.leaked = "A";
        return {{content:previous}};
    }}"#,
        a["id"]
    );
    js_hook(&f, "isolated", "after_llm_reply", &script).await;
    assert_eq!(pooled_reply(&f, &a).await["content"], "undefined");
    assert_eq!(pooled_reply(&f, &b).await["content"], "undefined");
    assert_eq!(pooled_reply(&f, &a).await["content"], "A");
}

#[tokio::test]
async fn branch_switch_during_hook_discards_checked_out_worker() {
    switch_during_reply(true).await;
}

#[tokio::test]
async fn branch_switch_during_model_request_discards_late_hook_worker() {
    switch_during_reply(false).await;
}

async fn switch_during_reply(during_hook: bool) {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let probe = if during_hook {
        format!("if (!a.kv.get('ran')) a.http.request({{url:'{url}',method:'POST',body:'probe'}});")
    } else {
        f.cmd(json!({"type":"put_llm_profile","value":{"id":"test","name":"test","model":"demo","baseUrl":url,"isDefault":true}})).await;
        String::new()
    };
    let script = r#"(e,a)=>{
        globalThis.n = (globalThis.n || 0) + 1;
        PROBE
        a.kv.set('ran',true);
        return {content:String(globalThis.n)};
    }"#
    .replace("PROBE", &probe);
    js_hook(&f, "late", "after_llm_reply", &script).await;
    let model = if during_hook {
        Some(mock(&f, "open_ai_compat", OPENAI, false).await)
    } else {
        None
    };
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let (mut socket, _) =
        tokio::time::timeout(std::time::Duration::from_secs(5), listener.accept())
            .await
            .unwrap()
            .unwrap();
    read_request(&mut socket).await;
    let root = &f.story(&s).await[0]["id"];
    f.cmd(json!({"type":"fork_branch","sessionId":s["id"],"nodeId":root,"name":"另线"}))
        .await;
    socket.write_all(format!("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n{OPENAI}").as_bytes()).await.unwrap();
    socket.shutdown().await.unwrap();
    if let Some(model) = model {
        model.await.unwrap();
    }
    let log = events(&f, &g, false).await;
    assert_eq!(log.last().unwrap()["error"]["code"], "generation.stale");
    assert_eq!(wait_for_kv(&f, "late", "ran").await, true);
    assert_eq!(pooled_reply(&f, &s).await["content"], "1");
}

#[tokio::test]
async fn timeline_changes_drop_only_the_affected_sessions_workers() {
    let f = Fixture::new().await;
    let a = f.session().await;
    let b = f.session().await;
    let sid = &a["id"];
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(
        &f,
        "timeline",
        "after_llm_reply",
        "e=>({content:String(globalThis.n=(globalThis.n||0)+1)})",
    )
    .await;
    assert_eq!(pooled_reply(&f, &b).await["content"], "1");
    let first = pooled_reply(&f, &a).await;
    assert_eq!(first["content"], "1");
    let bookmark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"原点"}))
        .await;
    for command in [
        json!({"type":"fork_branch","sessionId":sid,"nodeId":first["id"],"name":"另线"}),
        json!({"type":"switch_branch","sessionId":sid,"refId":a["activeBranchRefId"]}),
        json!({"type":"delete_from_node","sessionId":sid,"nodeId":first["id"]}),
        json!({"type":"restore_bookmark","refId":bookmark["id"]}),
        json!({"type":"edit_node","sessionId":sid,"nodeId":first["id"],"content":"编辑"}),
    ] {
        f.cmd(command.clone()).await;
        assert_eq!(pooled_reply(&f, &a).await["content"], "1", "{command}");
    }
    assert_eq!(pooled_reply(&f, &b).await["content"], "2");
}

#[tokio::test]
async fn script_exception_is_visible_without_credentials_or_paths() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(
        &f,
        "broken",
        "after_llm_reply",
        r#"function handle(){
            if (globalThis.broken) return {content:'poisoned'};
            globalThis.broken = true;
            throw new TypeError("boom_xyz /home/private/file token=private_key " + "文".repeat(200));
        }"#,
    )
    .await;
    for _ in 0..2 {
        let req = mock(&f, "open_ai_compat", OPENAI, false).await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        events(&f, &g, false).await;
        req.await.unwrap();
    }
    let logs = f
        .q(json!({"type":"list_dev_logs","level":"warn","search":"跳过 Hook"}))
        .await;
    assert_eq!(logs.as_array().unwrap().len(), 2, "{logs}");
    for entry in logs.as_array().unwrap() {
        let summary = entry["summary"].as_str().unwrap();
        assert!(
            summary.contains("TypeError") && !summary.contains("boom_xyz"),
            "{entry}"
        );
        let details = entry["details"].as_str().unwrap();
        assert!(details.contains("boom_xyz"), "{entry}");
        assert!(details.chars().count() <= 160, "{entry}");
    }
    let snapshot = f
        .q(json!({"type":"diagnostics_snapshot"}))
        .await
        .to_string();
    assert!(
        snapshot.contains("TypeError") && !snapshot.contains("boom_xyz"),
        "{snapshot}"
    );
    let logs = logs.to_string();
    assert!(
        !logs.contains("private_key") && !logs.contains("/home/"),
        "{logs}"
    );
}

#[tokio::test]
async fn sdk_live_deltas_reuse_closure_flush_and_fall_back_on_error() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(&f,"a","on_stream_delta",r#"let count=0; function handle(e,a){
        if(e.done) return {emit:'!'+count+':'+e.hookState};
        count++;
        return {emit:e.delta.toUpperCase()+count,emitThinking:e.thinkingDelta.toUpperCase(),hookState:(e.hookState||0)+1};
    }"#).await;
    js_hook(&f, "b", "on_stream_delta", "e=>{throw Error()}").await;
    js_hook(
        &f,
        "c",
        "on_stream_delta",
        "(e,a)=>{a.commitKv.set('bad',1);return {emit:'lost',hookState:'x'.repeat(65537)}}",
    )
    .await;
    for _ in 0..2 {
        let req=mock(&f,"open_ai_compat",concat!(
            "data: {\"choices\":[{\"delta\":{\"content\":\"a\",\"reasoning_content\":\"think\"}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"content\":\"b\"}}]}\n\ndata: [DONE]\n\n"),false).await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let seen = events(&f, &g, false).await;
        req.await.unwrap();
        let chunks = seen
            .iter()
            .filter(|e| e["type"] == "delta")
            .map(|e| e["text"].as_str().unwrap())
            .collect::<Vec<_>>();
        assert_eq!(chunks, ["A1", "B2", "!2:2"], "{seen:?}");
        let story = f.story(&s).await;
        let node = story.as_array().unwrap().last().unwrap();
        assert_eq!(
            f.q(json!({"type":"list_plugin_kv","pluginId":"c","sessionId":s["id"]}))
                .await,
            json!({})
        );
        assert_eq!(node["content"], "A1B2!2:2");
        assert_eq!(node["thinking"], "THINK");
    }
    assert_eq!(
        f.q(json!({"type":"list_dev_logs","search":"跳过 Hook","level":"warn"}))
            .await
            .as_array()
            .unwrap()
            .len(),
        4
    );
}

#[tokio::test]
async fn sdk_script_http_uses_bounded_proxy_and_safe_mode_disables_all_new_events() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let script = r#"(e,a)=>{
        let r=a.http.request({url:'URL',method:'POST',headers:{'x-test':'yes'},body:'probe'});
        a.kv.set('response',r);return {body:e.body+'  '}
    }"#
    .replace("URL", &url);
    js_hook(&f, "proxy", "before_http_body", &script).await;
    js_hook(&f, "stream", "on_stream_delta", "e=>({emit:'blocked'})").await;
    let req = mock(&f, "open_ai_compat", OPENAI, false).await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    events(&f, &g, false).await;
    assert!(!req.await.unwrap().ends_with("  "));
    assert_eq!(
        f.story(&s).await.as_array().unwrap().last().unwrap()["content"],
        "回信"
    );
    assert!(
        tokio::time::timeout(std::time::Duration::from_millis(25), listener.accept())
            .await
            .is_err()
    );
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let server = serve(listener, "response", false);
    let req = mock(&f, "open_ai_compat", OPENAI, false).await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    events(&f, &g, false).await;
    assert!(req.await.unwrap().ends_with("  "));
    let raw = server.await.unwrap();
    assert!(
        raw.contains("x-test: yes") && raw.ends_with("probe") && !raw.contains("authorization:")
    );
    let r = wait_for_kv(&f, "proxy", "response").await;
    assert_eq!(r["status"], 200);
    assert_eq!(r["isBase64"], false);
    assert_eq!(r["body"], "response");
}

async fn wait_for_delta(f: &Fixture, task: &Value, text: &str) {
    tokio::time::timeout(std::time::Duration::from_secs(5), async {
        let mut cursor = task["cursor"].clone();
        loop {
            let page = f
                .q(json!({"type":"events","after":cursor,"waitMs":500}))
                .await;
            if page
                .as_array()
                .unwrap()
                .iter()
                .any(|r| r["event"]["text"] == text)
            {
                break;
            }
            if let Some(last) = page.as_array().unwrap().last() {
                cursor = last["cursor"].clone();
            }
        }
    })
    .await
    .unwrap();
}

#[tokio::test]
async fn sdk_stream_rechecks_safety_mid_reply_and_preserves_buffered_text() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(
        &f,
        "test",
        "on_stream_delta",
        r#"e=>({emit:e.delta.toUpperCase()})"#,
    )
    .await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"test","model":"test","providerKind":"open_ai_compat","baseUrl":format!("http://{}",listener.local_addr().unwrap())}})).await;
    let task = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let (mut socket, _) = listener.accept().await.unwrap();
    read_request(&mut socket).await;
    socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\ndata: {\"choices\":[{\"delta\":{\"content\":\"first\"}}]}\n\n").await.unwrap();
    wait_for_delta(&f, &task, "FIRST").await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":true}}))
        .await;
    socket
        .write_all(
            b"data: {\"choices\":[{\"delta\":{\"content\":\"second\"}}]}\n\ndata: [DONE]\n\n",
        )
        .await
        .unwrap();
    drop(socket);
    events(&f, &task, false).await;
    assert_eq!(f.story(&s).await[1]["content"], "FIRSTsecond");
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(
        &f,
        "test",
        "on_stream_delta",
        "e=>{if(e.done) throw Error();return {emit:''}}",
    )
    .await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let task = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    events(&f, &task, false).await;
    request.await.unwrap();
    assert_eq!(f.story(&s).await[2]["content"], "回信");
}

#[tokio::test]
async fn sdk_script_http_refuses_sixth_request_and_redacts_response_headers() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let script = r#"(e,a)=>{
        let count=0;
        for(let i=0;i<6;i++){
            try {
                const r=a.http.request({url:'URL',method:'POST',body:'ping'});
                if(r.isBase64 && r.body==='/w==' && !r.headers.authorization) count++;
            }catch(_){break}
        }
        return {content:e.content+count};
    }"#
    .replace("URL", &url);
    js_hook(&f, "proxy", "after_llm_reply", &script).await;
    let service = tokio::spawn(async move {
        for _ in 0..5 {
            let (mut socket, _) = listener.accept().await.unwrap();
            read_request(&mut socket).await;
            socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 1\r\nAuthorization: private\r\nConnection: close\r\n\r\n\xff").await.unwrap();
        }
        assert!(
            tokio::time::timeout(std::time::Duration::from_millis(100), listener.accept())
                .await
                .is_err()
        );
    });
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let task = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    events(&f, &task, false).await;
    request.await.unwrap();
    assert_eq!(f.story(&s).await[1]["content"], "回信5");
    service.await.unwrap();
}

#[tokio::test]
async fn stream_recovers_sentence_tails_only_on_interruption() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(
        &f,
        "buffer",
        "on_stream_delta",
        r#"let buf=''; function handle(e,a) {
        if (e.done) {a.kv.set('flushed',true);return {emit:''};}
        buf+=e.delta;
        const n=buf.indexOf('。')+1, emit=buf.slice(0,n);
        buf=buf.slice(n);
        return {emit};
    }"#,
    )
    .await;
    const FIRST: &str = "data: {\"choices\":[{\"delta\":{\"content\":\"前半\"}}]}\n\n";
    const SECOND: &str = "data: {\"choices\":[{\"delta\":{\"content\":\"句。尾段<thi\"}}]}\n\n";
    for (body, stop, expected) in [
        (format!("{FIRST}data: broken\n\n"), false, "前半"),
        (
            format!("{FIRST}{SECOND}data: broken\n\n"),
            false,
            "前半句。尾段<thi",
        ),
        (format!("{FIRST}{SECOND}"), true, "前半句。"),
        (
            format!("{FIRST}{SECOND}data: [DONE]\n\n"),
            false,
            "前半句。",
        ),
    ] {
        let req = mock(&f, "open_ai_compat", &body, stop).await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let log = events(&f, &g, stop).await;
        assert_eq!(log.last().unwrap()["type"], "finished", "{log:?}");
        req.await.unwrap();
        let story = f.story(&s).await;
        assert_eq!(
            story.as_array().unwrap().last().unwrap()["content"],
            expected
        );
        let kv = f
            .q(json!({"type":"list_plugin_kv","pluginId":"buffer"}))
            .await;
        assert_eq!(kv["flushed"] == true, body.contains("[DONE]"));
    }
}

#[tokio::test]
async fn uninstalled_hook_cannot_resume_stream_or_commit_staged_changes() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(&f,"gone","on_stream_delta",r#"(e,a)=>{a.kv.set('called',true);a.commitKv.set('pending',1);return {emit:e.delta.toUpperCase()}}"#).await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"test","model":"test","baseUrl":format!("http://{}",listener.local_addr().unwrap())}})).await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let (mut socket, _) = listener.accept().await.unwrap();
    read_request(&mut socket).await;
    socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\ndata: {\"choices\":[{\"delta\":{\"content\":\"a\"}}]}\n\n").await.unwrap();
    wait_for_kv(&f, "gone", "called").await;
    f.cmd(json!({"type":"uninstall_plugin","pluginId":"gone","clearKv":true}))
        .await;
    socket
        .write_all(b"data: {\"choices\":[{\"delta\":{\"content\":\"b\"}}]}\n\ndata: [DONE]\n\n")
        .await
        .unwrap();
    drop(socket);
    events(&f, &g, false).await;
    assert_eq!(f.story(&s).await[1]["content"], "Ab");
    for session in [Value::Null, s["id"].clone()] {
        assert_eq!(
            f.q(json!({"type":"list_plugin_kv","pluginId":"gone","sessionId":session}))
                .await,
            json!({})
        );
    }
}

#[tokio::test]
async fn structured_hook_messages_include_wire_escaping_in_final_budget() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"test","model":"demo","baseUrl":"http://localhost","contextWindow":2800,"maxOutputTokens":300}})).await;
    js_hook(
        &f,
        "oversize",
        "before_llm_request",
        r#"e=>({messages:[{role:'user',content:'\n'.repeat(1600)}]})"#,
    )
    .await;
    let task = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let log = events(&f, &task, false).await;
    assert_eq!(log.last().unwrap()["error"]["code"], "model.context");
}

async fn plugin_hook(f: &Fixture, id: &str, event: &str, script: &str) {
    f.cmd(
        json!({"type":"put_lifecycle_hook","value":{"pluginId":"notes","id":id,"name":id,
        "event":event,"transport":"script","enabled":true,"script":script}}),
    )
    .await;
}

#[tokio::test]
async fn shared_hook_state_is_per_turn_and_never_writes_plugin_storage() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    for (id, event, script) in [
        (
            "setup",
            "before_prompt_assemble",
            "e=>({hookState:e.hookState??'start'})",
        ),
        (
            "request",
            "before_llm_request",
            "e=>({hookState:e.hookState+'-request'})",
        ),
        (
            "body",
            "before_http_body",
            "e=>({hookState:e.hookState+'-wire'})",
        ),
        (
            "live",
            "on_stream_delta",
            "e=>({hookState:e.hookState+(e.done?'-done':'-'+e.delta)})",
        ),
        (
            "after-a",
            "after_llm_reply",
            "e=>({hookState:e.hookState+'-after'})",
        ),
        ("after-b", "after_llm_reply", "e=>({content:e.hookState})"),
    ] {
        plugin_hook(&f, id, event, script).await;
    }
    js_hook(
        &f,
        "standalone",
        "before_llm_request",
        "e=>({hookState:'private'})",
    )
    .await;
    js_hook(
        &f,
        "verify",
        "after_llm_reply",
        "e=>({content:e.hookState??e.content})",
    )
    .await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    for table in ["plugin_kv", "commit_plugin_kv"] {
        db.execute_batch(&format!(
            "CREATE TRIGGER reject_{table} BEFORE INSERT ON {table}
            BEGIN SELECT RAISE(ABORT, 'no transient KV writes'); END;"
        ))
        .unwrap();
    }
    for _ in 0..2 {
        let req = mock(&f, "open_ai_compat", OPENAI, false).await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let log = events(&f, &g, false).await;
        assert_eq!(log.last().unwrap()["type"], "finished", "{log:?}");
        req.await.unwrap();
        let story = f.story(&s).await;
        assert_eq!(
            story.as_array().unwrap().last().unwrap()["content"],
            "start-request-wire-回信-done-after"
        );
    }
    assert_eq!(
        f.q(json!({"type":"list_dev_logs","search":"跳过 Hook","level":"warn"}))
            .await,
        json!([])
    );
}

#[tokio::test]
async fn error_hooks_only_read_the_failed_turns_namespace() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":"http://127.0.0.1"}})).await;
    plugin_hook(
        &f,
        "abort",
        "before_llm_request",
        "e=>({hookState:{start:42},abort:true})",
    )
    .await;
    plugin_hook(&f, "a", "on_error", "e=>({hookState:'ignored'})").await;
    plugin_hook(
        &f,
        "b",
        "on_error",
        "(e,a)=>{a.kv.set('failed',e.hookState);return {}}",
    )
    .await;
    js_hook(
        &f,
        "other",
        "on_error",
        "(e,a)=>{a.kv.set('failed',e.hookState??'isolated');return {}}",
    )
    .await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    assert_eq!(
        events(&f, &g, false).await.last().unwrap()["error"]["code"],
        "hook.aborted"
    );
    assert_eq!(
        wait_for_kv(&f, "notes", "failed").await,
        json!({"start":42})
    );
    assert_eq!(wait_for_kv(&f, "other", "failed").await, "isolated");
}

#[tokio::test]
async fn plugin_asset_list_is_scoped_and_supports_image_only_messages() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    for (plugin, data) in [("notes", "AQID"), ("other", "BAUG"), ("", "BwgJ")] {
        let asset = f
            .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":data}))
            .await;
        if !plugin.is_empty() {
            f.cmd(
                json!({"type":"put_extension","value":{"id":format!("{plugin}-ui"),"name":plugin,
                "pluginId":plugin,"entryHtml":"<main/>","assetIds":[asset["id"]]}}),
            )
            .await;
        }
    }
    plugin_hook(&f,"image","before_llm_request",r#"(e,a)=>{
        a.assets.list().pop();
        const images=a.assets.list().map(assetId=>({mimeType:'image/png',assetId}));
        return {messages:[{role:'user',images},{role:'user',images:[{mimeType:'image/gif',base64:'Cg=='}]}]};
    }"#).await;
    js_hook(
        &f,
        "other",
        "before_llm_request",
        "(e,a)=>a.assets.list().length?{abort:true}:{}",
    )
    .await;
    let req = mock(&f, "open_ai_compat", OPENAI, false).await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let log = events(&f, &g, false).await;
    assert_eq!(log.last().unwrap()["type"], "finished", "{log:?}");
    let raw = req.await.unwrap();
    let body: Value = serde_json::from_str(raw.split_once("\r\n\r\n").unwrap().1).unwrap();
    assert_eq!(
        body["messages"],
        json!([
            {"role":"user","content":[{"type":"image_url","image_url":{"url":"data:image/png;base64,AQID"}}]},
            {"role":"user","content":[{"type":"image_url","image_url":{"url":"data:image/gif;base64,Cg=="}}]}
        ])
    );
}

#[tokio::test]
async fn invalid_inline_hook_images_fail_before_transport() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":"http://127.0.0.1"}})).await;
    for (mime, data) in [
        ("image/svg+xml", "AQID"),
        ("image/png", "?"),
        ("image/gif", ""),
    ] {
        let out = json!({"messages":[{"role":"user","images":[{"mimeType":mime,"base64":data}]}]});
        js_hook(&f, "img", "before_llm_request", &format!("e=>({out})")).await;
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let log = events(&f, &g, false).await;
        assert_eq!(
            log.last().unwrap()["error"]["code"],
            "input.invalid",
            "{log:?}"
        );
    }
}

#[tokio::test]
async fn next_turn_style_axes_update_rules_and_scene_tail() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let mut style = s["scenarioSnapshot"]["style"].clone();
    for i in 0..2 {
        if i == 1 {
            for (axis, selected) in style["axes"]
                .as_array_mut()
                .unwrap()
                .iter_mut()
                .zip(["second", "fast", "detailed", "semi"])
            {
                axis["selected"] = json!(selected);
            }
            f.cmd(json!({"type":"update_session","sessionId":s["id"],"styleOverride":style}))
                .await;
        }
        let request = mock(&f, "open_ai_compat", OPENAI, false).await;
        let task = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        events(&f, &task, false).await;
        let raw = request.await.unwrap();
        let body: Value = serde_json::from_str(raw.split_once("\r\n\r\n").unwrap().1).unwrap();
        let messages = body["messages"].as_array().unwrap();
        let system = messages[0]["content"].as_str().unwrap();
        let tail = messages.last().unwrap()["content"].as_str().unwrap();
        assert!(tail.starts_with("<scene_context>"));
        assert!(
            tail.contains("续写指引：紧接上一楼末尾自然推进，不重复前文已写内容，保留玩家决定权。")
        );
        let anchor = tail.lines().find(|l| l.starts_with("本轮约束")).unwrap();
        assert!(anchor.chars().count() <= api::STYLE_TAIL_ANCHOR_MAX_CHARS);
        assert!(
            anchor.ends_with(
                " · 禁否定对照与紫文 · 道具翻篇，停在具体事件或抉择点，禁景物静物收尾。"
            )
        );
        assert!(!system.contains("本轮约束"));
        if i == 0 {
            assert!(system.contains("严格防抢话") && system.contains("叙事速度采用标准推进"));
            assert!(anchor.contains("防抢话"));
        } else {
            assert!(!system.contains("严格防抢话"));
            for text in ["第二人称", "快推进", "1400–2200", "半抢话"] {
                assert!(system.contains(text));
                assert!(anchor.contains(text));
            }
        }
    }
    let story = f.story(&s).await;
    assert_eq!(story.as_array().unwrap().len(), 3);
    for node in &story.as_array().unwrap()[1..] {
        assert_eq!(node["content"], "回信");
        assert_ne!(node["role"], "user");
    }
}

#[tokio::test]
async fn stale_finish_after_prose_keeps_the_user_message() {
    let f = Fixture::new().await;
    let s = f.cmd(json!({"type":"create_session","inlineScenario":{},"styleId":"builtin-grounded-narrative"})).await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"test","model":"demo",
        "providerKind":"open_ai_compat","baseUrl":format!("http://{}", listener.local_addr().unwrap())}})).await;
    let task = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"寄信"}))
        .await;
    let (mut socket, _) = listener.accept().await.unwrap();
    read_request(&mut socket).await;
    socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\ndata: {\"choices\":[{\"delta\":{\"content\":\"first\"}}]}\n\n").await.unwrap();
    wait_for_delta(&f, &task, "first").await;
    let pending = f.story(&s).await;
    assert_eq!(
        pending.as_array().unwrap().last().unwrap()["content"],
        "寄信"
    );
    let mut style = s["styleOverride"].clone();
    style["axes"][1]["selected"] = json!("fast");
    f.cmd(json!({"type":"update_session","sessionId":s["id"],"styleOverride":style}))
        .await;
    socket.write_all(b"data: [DONE]\n\n").await.unwrap();
    drop(socket);

    let log = events(&f, &task, false).await;
    let end = log.last().unwrap();
    assert_eq!(end["type"], "failed");
    assert_eq!(end["error"]["code"], "generation.stale");
    assert_eq!(end["userReverted"], false);
    assert_eq!(f.story(&s).await, pending);
}

#[tokio::test]
async fn pending_reply_rejects_local_style_edits_but_accepts_display_changes() {
    let f = Fixture::new().await;
    let s = f.cmd(json!({"type":"create_session","inlineScenario":{},"styleId":"builtin-grounded-narrative"})).await;
    let mut style = s["styleOverride"].clone();
    for stale in [false, true] {
        let request = mock(
            &f,
            "open_ai_compat",
            "data: {\"choices\":[{\"delta\":{\"content\":\"迟到\"}}]}\n\n",
            true,
        )
        .await;
        let task = f
            .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"  "}))
            .await;
        if stale {
            style["axes"][1]["selected"] = json!("fast");
        } else {
            style["summary"] = json!("只改摘要");
        }
        let updated = f
            .cmd(json!({"type":"update_session","sessionId":s["id"],"styleOverride":style}))
            .await;
        assert_eq!(updated["styleId"], s["styleId"]);
        let log = events(&f, &task, true).await;
        let end = log.last().unwrap();
        if stale {
            assert_eq!(end["error"]["code"], "generation.stale");
        } else {
            assert_eq!(end["type"], "finished", "{log:?}");
        }
        assert!(!request.await.unwrap().contains("续写指引"));
        assert_eq!(f.story(&s).await.as_array().unwrap().len(), 1);
    }
}

#[tokio::test]
async fn tight_wire_budget_preserves_direction_and_static_hook_across_axes() {
    for with_hook in [false, true] {
        let f = Fixture::new().await;
        if with_hook {
            f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
                .await;
            js_hook(
                &f,
                "prefix",
                "before_prompt_assemble",
                r#"({contributions:[{tier:'static_prefix',content:'静态'.repeat(2500)}]})"#,
            )
            .await;
        }
        let mut prefix = None;
        let text = "字".repeat(if with_hook { 1500 } else { 2120 });
        let guidance = "保留灯光".repeat(50);
        let mut style = json!({"instructions":"简洁叙事。","axes":[{"label":"提醒","selected":"short","options":[
            {"id":"short","label":"简短","anchor":"简短"},
            {"id":"long","label":"详细","anchor":"字".repeat(api::STYLE_TAIL_ANCHOR_MAX_CHARS)}
        ]}]});
        let s = f
            .cmd(json!({"type":"create_session","inlineScenario":{"style":style}}))
            .await;
        for detailed in [false, true] {
            if detailed {
                style["axes"][0]["selected"] = json!("long");
                f.cmd(json!({"type":"update_session","sessionId":s["id"],"styleOverride":style}))
                    .await;
            }
            let request = mock(&f, "open_ai_compat", OPENAI, false).await;
            let mut profile = f
                .q(json!({"type":"get_resource","kind":"llm_profile","id":"test"}))
                .await;
            profile["contextWindow"] = json!(2800);
            profile["maxOutputTokens"] = json!(300);
            f.cmd(json!({"type":"put_llm_profile","value":profile}))
                .await;
            let task=f.cmd(json!({"type":"send_message","sessionId":s["id"],"content":text,"outcomeBrief":guidance})).await;
            let log = events(&f, &task, false).await;
            assert_eq!(log.last().unwrap()["type"], "finished", "{log:?}");
            let raw = request.await.unwrap();
            let body: Value = serde_json::from_str(raw.split_once("\r\n\r\n").unwrap().1).unwrap();
            let wire = body["messages"].to_string();
            assert!(wire.contains(&text) && wire.contains(&guidance));
            assert!(wire.chars().count() <= 2500);
            let system = body["messages"][0]["content"].as_str().unwrap();
            assert_eq!(
                prefix.get_or_insert(system.to_owned()).as_bytes(),
                system.as_bytes()
            );
            if with_hook {
                assert!(system.contains("静态") && wire.contains("本轮约束"));
            } else if detailed {
                assert!(!wire.contains("本轮约束"));
            }
        }
    }
}

#[tokio::test]
async fn quick_action_validates_scope_merges_hooks_and_isolates_bookmarks() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let action = json!({"id":"draft","label":"草稿","kind":"run_action","payload":"线索"});
    let mut pack = json!({"format":"velaria-plugin-v2","pluginId":"notes","name":"便笺",
    "hooks":[
        {"id":"a","order":1,"event":"on_quick_action","transport":"script",
         "script":"(e,a)=>({fillDraft:a.commitKv.get('draft')+a.kv.get('suffix')})"},
        {"id":"z","order":-1,"event":"on_quick_action","transport":"script",
         "script":"(e,a)=>{a.kv.set('suffix','。');a.commitKv.set('draft',e.payload);return {notice:e.pluginId+'/'+e.actionId}}"}
    ]});
    for actions in [
        json!([action, action]),
        json!([{"id":"p","label":"打开","kind":"open_panel"}]),
        json!([{"id":"f","label":"草稿","kind":"fill_draft","payload":" "}]),
        json!([{"id":"s","label":"发".repeat(21),"kind":"send_action","payload":"发"}]),
    ] {
        pack["quickActions"] = actions;
        assert_eq!(
            f.request("command", f.plugin_import(&pack)).await["error"]["code"],
            "input.invalid"
        );
    }
    pack["quickActions"] =
        json!([action,{"id":"send","label":"发送","kind":"send_action","payload":"看"}]);
    let mut invalid = pack.clone();
    invalid["hooks"] = json!([]);
    assert_eq!(
        f.request("command", f.plugin_import(&invalid)).await["error"]["message"],
        "声明 run_action 快捷动作的插件必须包含 on_quick_action 脚本 Hook"
    );
    f.cmd(f.plugin_import(&pack)).await;
    let run = json!({"type":"run_plugin_quick_action","pluginId":"notes","actionId":"draft","sessionId":sid});
    assert_eq!(
        f.request("command", run.clone()).await["error"]["code"],
        "safe_mode.blocked"
    );
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    assert_eq!(
        f.request("command", run.clone()).await["error"]["code"],
        "input.invalid"
    );
    f.cmd(json!({"type":"toggle_plugin","pluginId":"notes","enabled":true}))
        .await;
    let mut wrong = run.clone();
    wrong["actionId"] = json!("send");
    assert_eq!(
        f.request("command", wrong).await["error"]["code"],
        "input.invalid"
    );
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"原点"}))
        .await;
    let result = f.cmd(run).await;
    assert_eq!(result["notice"], "notes/draft");
    assert_eq!(result["fillDraft"], "线索。");
    let kv = json!({"type":"get_plugin_kv","pluginId":"notes","sessionId":sid,"key":"draft"});
    assert_eq!(f.q(kv.clone()).await, "线索");
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert!(f.q(kv).await.is_null());
    let raw = f
        .cmd(json!({"type":"export_plugin_package","outputPath":f.dir.join("out.velaplugin"),"pluginId":"notes"}))
        .await;
    let exported: Value = serde_json::from_slice(
        &storage::package::Reader::open(raw["path"].as_str().unwrap())
            .unwrap()
            .read("manifest.json")
            .unwrap(),
    )
    .unwrap();
    assert_eq!(exported["quickActions"], pack["quickActions"]);
}

#[tokio::test]
async fn phrase_ids_are_stable_and_safe_mode_alone_does_not_advance_sync_version() {
    let f = Fixture::new().await;
    let phrase = json!({"id":"same","label":"问","text":"在吗？"});
    for phrases in [
        json!(vec![phrase.clone(); 17]),
        json!([{"label":" ","text":"问"}]),
        json!([{"label":"问","text":""}]),
    ] {
        assert_eq!(
            f.request(
                "command",
                json!({"type":"put_app_settings","value":{"quickPhrases":phrases}})
            )
            .await["error"]["code"],
            "input.invalid"
        );
    }
    let mut settings=f.cmd(json!({"type":"put_app_settings","value":{"quickPhrases":[phrase,phrase,{"label":"答","text":"在"}]}})).await;
    let entries = settings["quickPhrases"].as_array().unwrap();
    assert_eq!(entries[0]["id"], "same");
    assert_ne!(entries[1]["id"], "same");
    assert!(!entries[2]["id"].as_str().unwrap().is_empty());
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let version = || {
        db.query_row(
            "SELECT updated_at FROM app_settings WHERE key='app'",
            [],
            |r| r.get::<_, i64>(0),
        )
        .unwrap()
    };
    let initial = version();
    assert!(initial > 0);
    settings["safeMode"] = json!(false);
    f.cmd(json!({"type":"put_app_settings","value":settings}))
        .await;
    assert_eq!(version(), initial);
    assert_eq!(f.q(json!({"type":"app_settings"})).await, settings);
}

#[tokio::test]
async fn empty_hook_tools_strip_profile_tools_on_first_request() {
    let f = Fixture::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let request = mock(&f, "open_ai_compat", OPENAI, false).await;
    let mut profile = f.q(json!({"type":"list_llm_profiles"})).await[0].clone();
    profile["extraBodyJson"] = json!(
        r#"{"tools":[{"type":"function","function":{"name":"demo"}}],"tool_choice":"required","toolConfig":{}}"#
    );
    f.cmd(json!({"type":"put_llm_profile","value":profile}))
        .await;
    js_hook(&f, "clear", "before_llm_request", "()=>({tools:[]})").await;
    let task = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let log = events(&f, &task, false).await;
    assert_eq!(log.last().unwrap()["type"], "finished", "{log:?}");
    let raw = request.await.unwrap();
    let body: Value = serde_json::from_str(raw.split_once("\r\n\r\n").unwrap().1).unwrap();
    for key in ["tools", "tool_choice", "toolConfig"] {
        assert!(body.get(key).is_none(), "{key} leaked into request");
    }
}

#[tokio::test]
async fn pseudo_stream_stop_during_hooks_saves_raw_regeneration() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let s = f.session().await;
    let initial = mock(&f, "open_ai_compat", OPENAI, false).await;
    let first = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    assert_eq!(events(&f, &first, false).await[0]["pseudoStream"], false);
    initial.await.unwrap();
    let model = TcpListener::bind("127.0.0.1:0").await.unwrap();
    f.cmd(json!({"type":"put_llm_profile","value":{"id":"test","name":"示例","model":"demo",
        "streamMode":"pseudo_stream","baseUrl":format!("http://{}",model.local_addr().unwrap()),"isDefault":true}})).await;
    let request = serve(
        model,
        r#"{"choices":[{"message":{"content":"新信"},"finish_reason":"stop"}]}"#,
        false,
    );
    js_hook(
        &f,
        "rewrite",
        "after_llm_reply",
        "e=>({content:'暂存修改',thinking:'临时推理',suggestions:['临时建议']})",
    )
    .await;
    let hook = TcpListener::bind("127.0.0.1:0").await.unwrap();
    f.cmd(json!({"type":"put_lifecycle_hook","value":{"name":"润色","enabled":true,"order":10,"timeoutMs":30000,
        "event":"after_llm_reply","transport":"http","url":format!("http://{}",hook.local_addr().unwrap())}})).await;
    let g = f
        .cmd(json!({"type":"regenerate_last","sessionId":s["id"]}))
        .await;
    let (mut socket, _) = tokio::time::timeout(std::time::Duration::from_secs(3), hook.accept())
        .await
        .unwrap()
        .unwrap();
    let body = read_request(&mut socket).await;
    assert!(String::from_utf8(body).unwrap().contains("暂存修改"));
    assert_eq!(
        f.cmd(json!({"type":"stop_generation","sessionId":s["id"]}))
            .await,
        true
    );
    // Hold the Hook connection open until the cancelled reply has been committed.
    let seen = tokio::time::timeout(std::time::Duration::from_secs(3), events(&f, &g, false))
        .await
        .unwrap();
    assert_eq!(seen[0]["pseudoStream"], true);
    assert_eq!(seen.last().unwrap()["cancelled"], true);
    assert_eq!(seen.last().unwrap()["finishReason"], "cancelled");
    let reply = &f.story(&s).await[1];
    assert_eq!(reply["content"], "新信");
    assert!(!reply.to_string().contains("临时"));
    assert!(request.await.unwrap().contains(r#""stream":false"#));
}

#[tokio::test]
async fn model_bindings_validate_and_only_changed_deletions_advance_the_clock() {
    let f = Fixture::new().await;
    let set = |v: Value| json!({"type":"put_app_settings","value":{"modelBindings":v}});
    for key in [
        "chat",
        "unknown",
        "plugin:missing",
        "plugin::ask",
        "plugin:notes:bad:extra",
        "plugin:notes:.bad",
        "plugin:notes:a b",
    ] {
        assert_eq!(
            f.request("command", set(json!({key:"p"}))).await["error"]["code"],
            "input.invalid"
        );
    }
    let many: serde_json::Map<_, _> = (0..129)
        .map(|i| (format!("plugin:test:s{i}"), json!("p")))
        .collect();
    assert_eq!(
        f.request("command", set(Value::Object(many))).await["error"]["code"],
        "input.invalid"
    );
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let clock = || {
        db.query_row(
            "SELECT updated_at FROM app_settings WHERE key='app'",
            [],
            |row| row.get::<_, i64>(0),
        )
        .unwrap()
    };
    for undo in [false, true] {
        for id in ["unbound", "bound"] {
            f.cmd(json!({"type":"put_llm_profile","value":{"id":id,"name":id}}))
                .await;
        }
        let log = f.q(json!({"type":"list_change_logs","limit":1})).await;
        f.cmd(set(
            json!({"historian":"bound","plugin:notes:ask":"bound","director":"missing"}),
        ))
        .await;
        let old = clock();
        f.cmd(json!({"type":"delete_resource","kind":"llm_profile","id":"unbound"}))
            .await;
        assert_eq!(clock(), old);
        if undo {
            f.cmd(json!({"type":"undo_change_log","id":log[0]["id"]}))
                .await;
        } else {
            f.cmd(json!({"type":"delete_resource","kind":"llm_profile","id":"bound"}))
                .await;
        }
        assert!(clock() > old);
        assert_eq!(
            f.q(json!({"type":"app_settings"})).await["modelBindings"],
            json!({"director":"missing"})
        );
    }
}

#[tokio::test]
async fn failed_send_reverts_only_the_new_user_and_keeps_error_hooks_live() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let send = json!({"type":"send_message","sessionId":sid,"content":"寄出第二封信"});
    let before = f.story(&s).await;
    assert_eq!(
        f.request("command", send.clone()).await["error"]["code"],
        "model.missing"
    );
    assert_eq!(f.story(&s).await, before);

    for (body, code) in [
        (
            "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"思考\"}}]}\n\ndata: [DONE]\n\n",
            "generation.empty",
        ),
        (
            "data: {\"choices\":[{\"finish_reason\":\"content_filter\"}]}\n\n",
            "provider.content_filter",
        ),
    ] {
        let request = mock(&f, "open_ai_compat", body, false).await;
        let g = f.cmd(send.clone()).await;
        let log = events(&f, &g, false).await;
        let end = log.last().unwrap();
        assert_eq!(end["type"], "failed");
        assert_eq!(end["error"]["code"], code);
        assert_eq!(end["userReverted"], true);
        assert_eq!(f.story(&s).await, before);
        request.await.unwrap();
    }

    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    js_hook(&f, "abort", "before_llm_request", "e=>({abort:true})").await;
    js_hook(
        &f,
        "error",
        "on_error",
        r#"(e,a)=>{
            let denied=0;
            for (const write of [()=>a.commitKv.set('bag',0),()=>a.commitKv.delete('bag')]) {
                try { write(); } catch(err) { if(String(err).includes("read-only")) denied++; }
            }
            a.kv.set('caught',{code:e.error.code,denied,bag:a.commitKv.get('bag')});
            return {};
        }"#,
    )
    .await;
    f.cmd(json!({"type":"put_plugin_kv","sessionId":sid,"pluginId":"error","key":"bag","value":7}))
        .await;
    let g = f.cmd(send).await;
    let log = events(&f, &g, false).await;
    assert_eq!(log.last().unwrap()["userReverted"], true);
    assert_eq!(
        wait_for_kv(&f, "error", "caught").await,
        json!({"code":"hook.aborted","denied":2,"bag":7})
    );
    assert_eq!(
        f.q(json!({"type":"get_plugin_kv","sessionId":sid,"pluginId":"error","key":"bag"}))
            .await,
        7
    );
    assert_eq!(f.story(&s).await, before);
}

#[tokio::test]
async fn zero_text_stop_reverts_only_an_unchanged_private_send() {
    let f = Fixture::new().await;
    // Leave HTTP unanswered so each intervening action precedes cancellation.
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    f.cmd(
        json!({"type":"put_llm_profile","value":{"name":"test","model":"demo",
        "baseUrl":format!("http://{}", listener.local_addr().unwrap())}}),
    )
    .await;
    let db = rusqlite::Connection::open(f.dir.join("stage.sqlite")).unwrap();
    for action in [
        "none", "bookmark", "fork", "sync", "edit", "append", "director", "media", "plugin",
    ] {
        let s = f.session().await;
        let sid = &s["id"];
        let before = f.story(&s).await;
        let g = f
            .cmd(json!({"type":"send_message","sessionId":sid,"content":"暂存信件"}))
            .await;
        let user = &f.story(&s).await[1];
        let commit = user["commitId"].as_str().unwrap();
        match action {
            "none" => (),
            "bookmark" => {
                f.cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"留档"}))
                    .await;
            }
            "fork" => {
                f.cmd(
                    json!({"type":"fork_branch","sessionId":sid,"nodeId":user["id"],"name":"另线"}),
                )
                .await;
                f.cmd(
                    json!({"type":"switch_branch","sessionId":sid,"refId":s["activeBranchRefId"]}),
                )
                .await;
            }
            "sync" => {
                db.execute("INSERT INTO synced_commits VALUES(?)", [commit])
                    .unwrap();
            }
            "edit" => {
                f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":user["id"],"content":"手动改写"})).await;
            }
            "append" => {
                f.cmd(json!({"type":"send_message","sessionId":sid,"content":"另存","skipReply":true})).await;
            }
            "director" => {
                f.cmd(json!({"type":"apply_directed_track","sessionId":sid,"track":{"steps":["对字迹"]}})).await;
            }
            "media" => {
                let lines = f.cmd(json!({"type":"prepare_audio_script","sessionId":sid,"nodeId":user["id"],"runDirector":false})).await;
                assert!(!lines.as_array().unwrap().is_empty());
            }
            "plugin" => {
                f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
                    .await;
                f.cmd(json!({"type":"put_plugin_kv","sessionId":sid,"pluginId":"notes","key":"k","value":1})).await;
            }
            _ => unreachable!(),
        }
        let pending = f.story(&s).await;
        assert_eq!(
            f.cmd(
                json!({"type":"stop_generation","sessionId":sid,"generationId":g["generationId"]})
            )
            .await,
            true
        );
        let log = events(&f, &g, false).await;
        let end = log.last().unwrap();
        assert_eq!(end["type"], "finished");
        assert_eq!(end["cancelled"], true);
        assert!(end["nodeId"].is_null());
        let reverted = action == "none";
        assert_eq!(end["userReverted"], reverted, "{action}");
        assert_eq!(f.story(&s).await, if reverted { before } else { pending });
        assert_eq!(
            db.query_row(
                "SELECT EXISTS(SELECT 1 FROM commits WHERE id=?)",
                [commit],
                |r| r.get::<_, bool>(0)
            )
            .unwrap(),
            !reverted
        );
        if reverted {
            assert_eq!(
                f.q(json!({"type":"search","text":"暂存信件"})).await,
                json!([])
            );
            assert!(
                db.query_row(
                    "SELECT rewound_from IS NULL FROM refs WHERE id=?",
                    [s["activeBranchRefId"].as_str().unwrap()],
                    |r| r.get::<_, bool>(0)
                )
                .unwrap()
            );
        }
    }
}

#[tokio::test]
async fn partial_send_stop_preserves_both_nodes() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let request = mock(
        &f,
        "open_ai_compat",
        "data: {\"choices\":[{\"delta\":{\"content\":\"半封信\"}}]}\n\n",
        true,
    )
    .await;
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"读信"}))
        .await;
    let log = events(&f, &g, true).await;
    let end = log.last().unwrap();
    assert_eq!(end["cancelled"], true);
    assert_eq!(end["userReverted"], false);
    let story = f.story(&s).await;
    assert_eq!(story[1]["content"], "读信");
    assert_eq!(story[2]["content"], "半封信");
    assert_eq!(end["nodeId"], story[2]["id"]);
    request.await.unwrap();
}

#[tokio::test]
async fn failed_reply_preserves_pre_patch_and_existing_history() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    for command in [
        json!({"type":"send_message","sessionId":sid,"content":"等一会","prePatch":{"advanceMinutes":25}}),
        json!({"type":"send_message","sessionId":sid,"content":"  "}),
        json!({"type":"next_turn","sessionId":sid}),
        json!({"type":"regenerate_last","sessionId":sid}),
    ] {
        if command["type"] == "regenerate_last" {
            f.cmd(json!({"type":"append_message","role":"character","sessionId":sid,"content":"回应"})).await;
        }
        let before = f.story(&s).await;
        let request = mock(&f, "open_ai_compat", "data: broken\n\n", false).await;
        let g = f.cmd(command.clone()).await;
        let log = events(&f, &g, false).await;
        let end = log.last().unwrap();
        assert_eq!(end["type"], "failed");
        assert_eq!(end["userReverted"], false);
        let story = f.story(&s).await;
        if command["prePatch"].is_null() {
            assert_eq!(story, before);
        }
        assert_eq!(story[1]["content"], "等一会");
        assert_eq!(
            f.q(json!({"type":"stage_state","sessionId":sid})).await["clock"]["elapsedMinutes"],
            25
        );
        request.await.unwrap();
    }
}

#[tokio::test]
async fn plugin_kv_events_follow_committed_writes_on_an_unchanged_head() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    f.cmd(f.plugin_import(&json!({
        "format":"velaria-plugin-v2","pluginId":"notes","name":"便笺",
        "quickActions":[{"id":"save","label":"保存","kind":"run_action"}],
        "hooks":[{"id":"save","event":"on_quick_action","transport":"script",
            "script":"(e,a)=>{a.commitKv.set('a',1);a.commitKv.set('b',2);return {}}"}]
    })))
    .await;
    f.cmd(json!({"type":"toggle_plugin","pluginId":"notes","enabled":true}))
        .await;
    let refs = json!({"type":"refs","kind":"branch","sessionId":sid});
    let before = f.q(refs.clone()).await;
    f.cmd(json!({"type":"delete_plugin_kv","pluginId":"notes","key":"missing"}))
        .await;
    f.cmd(json!({"type":"put_plugin_kv","pluginId":"notes","key":"x","value":3}))
        .await;
    f.cmd(json!({"type":"run_plugin_quick_action","sessionId":sid,"pluginId":"notes","actionId":"save"})).await;
    assert_eq!(f.q(refs).await, before);
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"notes","sessionId":sid}))
            .await,
        json!({"a":1,"b":2})
    );
    let rows = f.q(json!({"type":"events","after":0})).await;
    let changes: Vec<_> = rows
        .as_array()
        .unwrap()
        .iter()
        .map(|r| &r["event"])
        .filter(|e| e["type"] == "plugin_kv_changed")
        .collect();
    assert_eq!(
        changes,
        vec![
            &json!({"type":"plugin_kv_changed","pluginId":"notes","sessionId":null}),
            &json!({"type":"plugin_kv_changed","pluginId":"notes","sessionId":sid}),
        ]
    );
}
