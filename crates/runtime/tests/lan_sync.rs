mod common;
use common::Fixture;
use rusqlite::Connection;
use serde_json::{Value, json};

async fn host(f: &Fixture) -> Value {
    f.cmd(json!({"type":"start_lan_sync_host","deviceName":"书房"}))
        .await
}
async fn transfer(client: &Fixture, server: &Fixture, direction: &str) -> Value {
    let s = host(server).await;
    let result=client.cmd(json!({"type":"run_lan_sync","address":format!("127.0.0.1:{}",s["port"]),"pairingCode":s["pairingCode"],"direction":direction})).await;
    assert_eq!(result["peerName"], "书房");
    let status = server.q(json!({"type":"get_lan_sync_status"})).await;
    assert!(status["pairingCode"].is_null());
    assert!(
        tokio::net::TcpStream::connect(format!("127.0.0.1:{}", s["port"]))
            .await
            .is_err()
    );
    server.cmd(json!({"type":"stop_lan_sync_host"})).await;
    result
}

#[tokio::test]
async fn retired_builtin_style_syncs_only_after_user_edit() {
    let sender = Fixture::new().await;
    let receiver = Fixture::new().await;
    let source = Connection::open(sender.dir.join("stage.sqlite")).unwrap();
    let dest = Connection::open(receiver.dir.join("stage.sqlite")).unwrap();
    let id = "builtin-cinematic-drama";
    source
        .execute(
            "INSERT INTO narrative_styles(id,data,updated_at) VALUES(?1,json_object('id',?1,'name','旧版'),0)",
            [id],
        )
        .unwrap();

    let first = transfer(&receiver, &sender, "pull").await;
    assert_eq!(first["updatedResources"], 0);
    for sql in [
        "SELECT 1 FROM narrative_styles WHERE id=?",
        "SELECT 1 FROM change_logs WHERE resource_id=?",
        "SELECT 1 FROM sync_tombstones WHERE id=?",
    ] {
        assert!(!dest.prepare(sql).unwrap().exists([id]).unwrap(), "{sql}");
    }

    sender
        .cmd(json!({"type":"put_narrative_style","value":{"id":id,"name":"我的改写"}}))
        .await;
    let second = transfer(&receiver, &sender, "pull").await;
    assert_eq!(second["updatedResources"], 1);
    let name = dest
        .query_row(
            "SELECT data->>'name' FROM narrative_styles WHERE id=? AND updated_at>0 AND deleted_at IS NULL",
            [id],
            |row| row.get::<_, String>(0),
        )
        .unwrap();
    assert_eq!(name, "我的改写");
    let logs = receiver.q(json!({"type":"list_change_logs"})).await;
    assert_eq!(logs[0]["resourceId"], id);
    assert_eq!(logs[0]["source"], "sync");
}

#[tokio::test]
async fn unchanged_recall_settings_keep_sync_timestamp() {
    let f = Fixture::new().await;
    let put = json!({"type":"put_recall_settings","value":{"enableEmbedding":true}});
    f.cmd(put.clone()).await;
    let db = Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let timestamp = || {
        db.query_row(
            "SELECT updated_at FROM app_settings WHERE key='recall'",
            [],
            |row| row.get::<_, i64>(0),
        )
        .unwrap()
    };
    let first = timestamp();
    f.cmd(put).await;
    assert_eq!(timestamp(), first);
    f.cmd(json!({"type":"put_recall_settings","value":{"enableRerank":true}}))
        .await;
    assert!(timestamp() > first);
}

#[tokio::test]
async fn encrypted_round_trip_filters_sensitive_rows_and_only_sends_missing_assets() {
    let client = Fixture::new().await;
    let server = Fixture::new().await;
    let local = client.session().await;
    let remote = server.session().await;
    server
        .cmd(json!({"type":"put_app_settings","value":{"theme":"paper","safeMode":false}}))
        .await;
    server.cmd(json!({"type":"put_plugin_kv","sessionId":remote["id"],"pluginId":"p","key":"k","value":42})).await;
    let db = Connection::open(server.dir.join("stage.sqlite")).unwrap();
    db.execute("INSERT INTO secret_refs VALUES('private')", [])
        .unwrap();
    let upload =
        |encoded: &str| json!({"type":"upload_asset","mimeType":"image/png","base64":encoded});
    let hidden = server.cmd(upload("YWJj")).await;
    let asset = server.cmd(upload("ZGVmZw==")).await;
    let scratch=server.cmd(json!({"type":"create_session","sandbox":true,"inlineScenario":{"coverAssetId":hidden["id"]}})).await;
    for command in [
        json!({"type":"put_extension","value":{"id":"a","name":"e","entryHtml":"<main/>","enabled":true}}),
        json!({"type":"put_lifecycle_hook","value":{"id":"b","name":"h","transport":"script","script":"function handle(){}","enabled":true}}),
        json!({"type":"put_mcp_server","value":{"id":"c","name":"m","transport":"stdio","command":"tool","enabled":true}}),
    ] {
        server.cmd(command).await;
    }
    let first = transfer(&client, &server, "bidirectional").await;
    assert_eq!(first["pulledSessions"], 1);
    assert_eq!(first["pushedSessions"], 1);
    assert_eq!(first["transferredAssets"], 1);
    assert_eq!(first["transferredBytes"], 4);
    assert_eq!(client.story(&remote).await, server.story(&remote).await);
    assert_eq!(client.story(&local).await, server.story(&local).await);
    let settings = client.q(json!({"type":"app_settings"})).await;
    assert_eq!(settings["safeMode"], true);
    assert_eq!(settings["theme"], "paper");
    let dest = Connection::open(client.dir.join("stage.sqlite")).unwrap();
    for sql in [
        "SELECT 1 FROM secret_refs",
        "SELECT 1 FROM sessions WHERE sandbox=1",
        "SELECT 1 FROM providers WHERE kind IN ('extension','mcp','hook') AND data->>'enabled'=1",
    ] {
        assert!(!dest.prepare(sql).unwrap().exists([]).unwrap());
    }
    assert_eq!(
        dest.query_row(
            "SELECT count(*) FROM providers WHERE id IN ('a','b','c')",
            [],
            |r| r.get::<_, u32>(0)
        )
        .unwrap(),
        3
    );
    assert_eq!(
        dest.query_row(
            "SELECT value_json FROM commit_plugin_kv WHERE plugin_id='p'",
            [],
            |r| r.get::<_, String>(0)
        )
        .unwrap(),
        "42"
    );
    assert!(storage::assets::info(&dest, asset["id"].as_str().unwrap()).is_ok());
    assert!(storage::assets::info(&dest, hidden["id"].as_str().unwrap()).is_err());
    assert!(storage::story::get(&dest, scratch["id"].as_str().unwrap()).is_err());
    let repeated = transfer(&client, &server, "bidirectional").await;
    for k in [
        "pulledSessions",
        "pushedSessions",
        "updatedResources",
        "transferredAssets",
        "transferredBytes",
    ] {
        assert_eq!(repeated[k], 0, "{repeated}");
    }
}

#[tokio::test]
async fn fast_forward_and_divergence_preserve_both_heads_and_are_idempotent() {
    let a = Fixture::new().await;
    let b = Fixture::new().await;
    let s = a.session().await;
    let message = |text: &str| json!({"type":"send_message","sessionId":s["id"],"content":text,"skipReply":true});
    transfer(&b, &a, "pull").await;
    a.cmd(message("前进")).await;
    transfer(&a, &b, "push").await;
    assert_eq!(a.story(&s).await, b.story(&s).await);
    a.cmd(message("甲")).await;
    b.cmd(message("乙")).await;
    let left = a.story(&s).await;
    let right = b.story(&s).await;
    let result = transfer(&a, &b, "bidirectional").await;
    assert_eq!(result["conflictBranches"].as_array().unwrap().len(), 2);
    assert_eq!(a.story(&s).await, left);
    assert_eq!(b.story(&s).await, right);
    assert_eq!(
        transfer(&a, &b, "bidirectional").await["conflictBranches"],
        json!([])
    );
    let refs = a.q(json!({"type":"refs","sessionId":s["id"]})).await;
    assert_eq!(refs.as_array().unwrap().len(), 2);
    let fork = refs
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["name"].as_str().unwrap().starts_with("sync-书房-"))
        .unwrap();
    a.cmd(json!({"type":"switch_branch","sessionId":s["id"],"refId":fork["id"]}))
        .await;
    assert_eq!(a.story(&s).await, right);
}

#[tokio::test]
async fn wrong_code_exhausts_host_and_cancel_closes_pending_connection() {
    let a = Fixture::new().await;
    let b = Fixture::new().await;
    let s = host(&a).await;
    assert_eq!(s["pairingCode"].as_str().unwrap().len(), 6);
    let wrong = if s["pairingCode"] == "000000" {
        "000001"
    } else {
        "000000"
    };
    let address = format!("127.0.0.1:{}", s["port"]);
    for left in (0..3).rev() {
        let error = b
            .request(
                "command",
                json!({"type":"run_lan_sync","address":address,"pairingCode":wrong}),
            )
            .await;
        assert_eq!(error["error"]["code"], "sync.pairing");
        let status = a.q(json!({"type":"get_lan_sync_status"})).await;
        assert_eq!(status["attemptsRemaining"], left);
        if left == 0 {
            assert!(status["pairingCode"].is_null());
            assert_eq!(status["active"], false);
        }
    }
    assert!(tokio::net::TcpStream::connect(address).await.is_err());
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let runner=b.request("command",json!({"type":"run_lan_sync","address":listener.local_addr().unwrap().to_string(),"pairingCode":"123456"}));
    let stop = async {
        let _socket = listener.accept().await.unwrap();
        let tasks = b.q(json!({"type":"list_active_tasks"})).await;
        assert_eq!(tasks[0]["kind"], "lan_sync");
        b.cmd(json!({"type":"cancel_task","taskId":tasks[0]["taskId"]}))
            .await;
    };
    let (reply, ()) = tokio::join!(runner, stop);
    assert_eq!(reply["error"]["code"], "job.cancelled");
    assert_eq!(b.q(json!({"type":"list_active_tasks"})).await, json!([]));
}

#[tokio::test]
async fn newer_deletion_restoration_and_local_undo_keep_device_safety() {
    let a = Fixture::new().await;
    let b = Fixture::new().await;
    let actor = json!({"type":"put_character","value":{"id":"hero","name":"甲"}});
    a.cmd(actor).await;
    a.cmd(json!({"type":"put_app_settings","value":{"safeMode":false,"theme":"paper"}}))
        .await;
    a.cmd(json!({"type":"put_llm_profile","value":{"id":"test","name":"LLM","baseUrl":"http://localhost:8080","secretRef":"key-ref","extraHeaders":{"Authorization":"auth-value"}}})).await;
    let db = Connection::open(a.dir.join("stage.sqlite")).unwrap();
    let wire =
        serde_json::to_string(&storage::sync::export(&db, Default::default()).unwrap()).unwrap();
    assert!(!wire.contains("auth-value") && !wire.contains("key-ref"));
    transfer(&b, &a, "pull").await;
    assert_eq!(
        b.q(json!({"type":"list_scenarios"}))
            .await
            .as_array()
            .unwrap()
            .len(),
        1
    );
    let db = Connection::open(b.dir.join("stage.sqlite")).unwrap();
    let value: String = db
        .query_row("SELECT data FROM providers WHERE id='test'", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert!(!value.contains("auth-value") && !value.contains("key-ref"));
    let logs = b.q(json!({"type":"list_change_logs"})).await;
    let entry = logs
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["resourceId"] == "app")
        .unwrap();
    b.cmd(json!({"type":"put_app_settings","value":{"theme":"paper","safeMode":false}}))
        .await;
    b.cmd(json!({"type":"undo_change_log","id":entry["id"]}))
        .await;
    let app = b.q(json!({"type":"app_settings"})).await;
    assert_eq!(app["safeMode"], false);
    assert_eq!(app["theme"], "");
    a.cmd(json!({"type":"delete_resource","kind":"character","id":"hero"}))
        .await;
    transfer(&b, &a, "pull").await;
    assert_eq!(b.q(json!({"type":"list_characters"})).await, json!([]));
    let logs = b.q(json!({"type":"list_change_logs"})).await;
    assert_eq!(logs[0]["source"], "sync");
    assert_eq!(logs[0]["resourceId"], "hero");
    b.cmd(json!({"type":"undo_change_log","id":logs[0]["id"]}))
        .await;
    assert_eq!(
        b.q(json!({"type":"list_characters"})).await[0]["name"],
        "甲"
    );
    transfer(&b, &a, "push").await;
    assert_eq!(a.q(json!({"type":"list_trash"})).await, json!([]));
}

#[tokio::test]
async fn damaged_asset_is_rejected_before_history_is_applied() {
    let from = Fixture::new().await;
    let to = Fixture::new().await;
    let asset = from
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"YWJj"}))
        .await;
    from.session().await;
    let db = Connection::open(from.dir.join("stage.sqlite")).unwrap();
    db.execute(
        "UPDATE assets SET bytes=X'00' WHERE id=?",
        [asset["id"].as_str().unwrap()],
    )
    .unwrap();
    let s = host(&from).await;
    let result=to.request("command",json!({"type":"run_lan_sync","address":format!("127.0.0.1:{}",s["port"]),"pairingCode":s["pairingCode"],"direction":"pull"})).await;
    assert_eq!(result["error"]["code"], "sync.integrity");
    assert_eq!(to.q(json!({"type":"list_sessions"})).await, json!([]));
    let dest = Connection::open(to.dir.join("stage.sqlite")).unwrap();
    assert!(
        !dest
            .prepare("SELECT 1 FROM assets WHERE bytes=X'00'")
            .unwrap()
            .exists([])
            .unwrap()
    );
}

async fn memory() -> Fixture {
    Fixture {
        engine: runtime::Engine::open(":memory:".into()).await.unwrap(),
        dir: std::env::temp_dir().join(api::id()),
    }
}

#[tokio::test]
async fn fast_forward_preserves_independent_identity_and_forks_concurrent_renames() {
    let (a, b) = (memory().await, memory().await);
    let s = a.session().await;
    let sid = &s["id"];
    let rename =
        |name: &str| json!({"type":"update_session","sessionId":sid,"playerCustomName":name});
    transfer(&a, &b, "push").await;
    b.cmd(json!({"type":"send_message","sessionId":sid,"content":"续写","skipReply":true}))
        .await;
    a.cmd(rename("Alice")).await;
    let result = transfer(&a, &b, "bidirectional").await;
    assert_eq!(result["conflictBranches"], json!([]));
    assert_eq!(a.story(&s).await, b.story(&s).await);
    let sessions = json!({"type":"list_sessions"});
    for f in [&a, &b] {
        assert_eq!(f.q(sessions.clone()).await[0]["playerName"], "Alice");
    }
    a.cmd(rename("甲")).await;
    b.cmd(rename("乙")).await;
    assert_eq!(
        transfer(&a, &b, "bidirectional").await["conflictBranches"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
    assert_eq!(
        transfer(&b, &a, "bidirectional").await["conflictBranches"],
        json!([])
    );
    for (f, local, other) in [(&a, "甲", "乙"), (&b, "乙", "甲")] {
        assert_eq!(f.q(sessions.clone()).await[0]["playerName"], local);
        let refs = f.q(json!({"type":"refs","sessionId":sid})).await;
        let refs = refs.as_array().unwrap();
        assert_eq!(refs.len(), 2);
        let conflict = refs
            .iter()
            .find(|r| r["id"] != s["activeBranchRefId"])
            .unwrap();
        assert_eq!(
            f.cmd(json!({"type":"switch_branch","sessionId":sid,"refId":conflict["id"]}))
                .await["playerName"],
            other
        );
    }
}

#[tokio::test]
async fn bookmark_and_exported_commit_kv_are_immutable_for_direct_and_rewind_writes() {
    let (a, b) = (memory().await, memory().await);
    for f in [&a, &b] {
        f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
            .await;
    }
    let s = a.session().await;
    let sid = &s["id"];
    let put =
        |v| json!({"type":"put_plugin_kv","sessionId":sid,"pluginId":"h","key":"k","value":v});
    let get = json!({"type":"get_plugin_kv","sessionId":sid,"pluginId":"h","key":"k"});
    a.cmd(put(1)).await;
    let mark = a
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"快照"}))
        .await;
    a.cmd(put(2)).await;
    assert_eq!(a.q(get.clone()).await, 2);
    a.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(a.q(get.clone()).await, 1);
    a.cmd(json!({"type":"switch_branch","sessionId":sid,"refId":s["activeBranchRefId"]}))
        .await;
    a.cmd(json!({"type":"put_lifecycle_hook","value":{"id":"h","name":"回退","enabled":true,"transport":"script","event":"on_rewind","script":"(e,api)=>{api.commitKv.set('k',3);return {}}"}})).await;
    transfer(&a, &b, "push").await;
    assert_eq!(b.q(get.clone()).await, 2);
    let message = a
        .cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"撤回"}))
        .await;
    transfer(&a, &b, "push").await;
    a.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":message["id"]}))
        .await;
    tokio::time::timeout(std::time::Duration::from_secs(5), async {
        while a.q(get.clone()).await != 3 {
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
    })
    .await
    .unwrap();
    transfer(&b, &a, "bidirectional").await;
    assert_eq!(b.q(get).await, 3);
    assert_eq!(a.story(&s).await, b.story(&s).await);
}

#[tokio::test]
async fn rewinds_bookmarks_hooks_and_purged_records_do_not_resurrect() {
    let (a, b) = (memory().await, memory().await);
    let s = a.session().await;
    let sid = &s["id"];
    let dead = a
        .cmd(json!({"type":"create_session","inlineScenario":{"title":"废稿","openings":["旧"]}}))
        .await;
    let tail = a
        .cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"末楼"}))
        .await;
    let mark = a
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"末楼"}))
        .await;
    let hook = json!({"type":"put_lifecycle_hook","value":{"id":"h","name":"脚本","transport":"script","script":"()=>({})"}});
    a.cmd(hook.clone()).await;
    transfer(&b, &a, "pull").await;
    for command in [
        json!({"type":"delete_from_node","sessionId":sid,"nodeId":tail["id"]}),
        json!({"type":"delete_bookmark","refId":mark["id"]}),
        json!({"type":"delete_resource","kind":"lifecycle_hook","id":"h"}),
        json!({"type":"delete_resource","kind":"character","id":"test-actor"}),
        json!({"type":"delete_session","sessionId":dead["id"]}),
        json!({"type":"purge_trash"}),
    ] {
        a.cmd(command).await;
    }
    transfer(&a, &b, "bidirectional").await;
    transfer(&b, &a, "bidirectional").await;
    for f in [&a, &b] {
        assert_eq!(f.story(&s).await.as_array().unwrap().len(), 1);
        assert_eq!(
            f.q(json!({"type":"refs","sessionId":sid,"kind":"bookmark"}))
                .await,
            json!([])
        );
        for q in ["list_characters", "list_lifecycle_hooks", "list_trash"] {
            assert_eq!(f.q(json!({"type":q})).await, json!([]));
        }
        let sessions = f.q(json!({"type":"list_sessions"})).await;
        assert_eq!(sessions.as_array().unwrap().len(), 1);
        assert_eq!(sessions[0]["id"], *sid);
    }
    a.cmd(hook).await;
    transfer(&b, &a, "bidirectional").await;
    assert_eq!(
        b.q(json!({"type":"list_lifecycle_hooks"})).await[0]["id"],
        "h"
    );
}

#[tokio::test]
async fn app_modules_sync_in_both_directions_while_safety_stays_local() {
    let (a, b) = (memory().await, memory().await);
    let defaults = a.q(json!({"type":"app_settings"})).await;
    let mut modules = defaults.clone();
    for field in [
        "enableHistorian",
        "enableDirector",
        "enableAgentTools",
        "enableIllustrations",
        "enableVoice",
    ] {
        assert_eq!(defaults[field], false);
        modules[field] = json!(true);
    }
    assert_eq!(defaults["safeMode"], true);
    modules["safeMode"] = json!(false);
    modules["modelBindings"] = json!({"historian":"future-id","plugin:notes:chat":"a"});
    assert_eq!(
        a.cmd(json!({"type":"put_app_settings","value":modules}))
            .await,
        modules
    );
    assert_eq!(a.q(json!({"type":"app_settings"})).await, modules);
    transfer(&a, &b, "bidirectional").await;
    modules["safeMode"] = json!(true);
    assert_eq!(b.q(json!({"type":"app_settings"})).await, modules);

    b.cmd(json!({"type":"put_app_settings","value":defaults}))
        .await;
    transfer(&b, &a, "bidirectional").await;
    let mut local = defaults;
    local["safeMode"] = json!(false);
    assert_eq!(a.q(json!({"type":"app_settings"})).await, local);
}

#[tokio::test]
async fn safety_only_write_does_not_publish_an_appearance() {
    let (a, b) = (memory().await, memory().await);
    a.cmd(json!({"type":"put_app_settings","value":{"theme":"dark","fontSize":1.1,"quickPhrases":[{"label":"问","text":"你好"}]}}))
        .await;
    b.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    transfer(&a, &b, "bidirectional").await;
    for (f, safe) in [(&a, true), (&b, false)] {
        let settings = f.q(json!({"type":"app_settings"})).await;
        assert_eq!(settings["theme"], "dark");
        assert_eq!(settings["safeMode"], safe);
        assert!(settings["fontSize"].as_f64().unwrap() > 1.);
        assert_eq!(settings["quickPhrases"][0]["text"], "你好");
        assert!(
            !settings["quickPhrases"][0]["id"]
                .as_str()
                .unwrap()
                .is_empty()
        );
    }
    assert!(
        b.q(json!({"type":"events","after":0}))
            .await
            .as_array()
            .unwrap()
            .iter()
            .any(|r| r["event"]["type"] == "synced")
    );
}

async fn defaults(f: &Fixture, kind: &str) -> Vec<String> {
    f.q(json!({"type":format!("list_{kind}s")}))
        .await
        .as_array()
        .unwrap()
        .iter()
        .filter(|p| p["isDefault"] == true)
        .map(|p| p["id"].as_str().unwrap().to_owned())
        .collect()
}

#[tokio::test]
async fn default_switch_converges_and_undo_restores_displaced_profiles() {
    let (a, b) = (memory().await, memory().await);
    for kind in ["player_profile", "llm_profile"] {
        let put = |id: &str| {
            let v = json!({"id":id,"name":id,"isDefault":true});
            json!({"type":format!("put_{kind}"),"value":v})
        };
        a.cmd(put("old")).await;
        transfer(&a, &b, "push").await;
        a.cmd(put("new")).await;
        let log = a.q(json!({"type":"list_change_logs","limit":1})).await;
        transfer(&b, &a, "bidirectional").await;
        for f in [&a, &b] {
            assert_eq!(defaults(f, kind).await, ["new"]);
        }
        a.cmd(json!({"type":"undo_change_log","id":log[0]["id"]}))
            .await;
        transfer(&a, &b, "bidirectional").await;
        for f in [&a, &b] {
            assert_eq!(defaults(f, kind).await, ["old"]);
        }
        a.cmd(put("left")).await;
        b.cmd(put("right")).await;
        transfer(&a, &b, "bidirectional").await;
        let winner = defaults(&a, kind).await;
        assert_eq!(winner.len(), 1);
        assert_eq!(defaults(&b, kind).await, winner);
        transfer(&b, &a, "bidirectional").await;
        assert_eq!(defaults(&a, kind).await, winner);
        assert_eq!(defaults(&b, kind).await, winner);
    }
}

async fn candidates(f: &Fixture, s: &Value) -> [String; 2] {
    let asset = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"YWJj"}))
        .await;
    let db = Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let annotation = api::Annotation {
        id: api::id(),
        session_id: s["id"].as_str().unwrap().into(),
        node_id: f.story(s).await[0]["id"].as_str().unwrap().into(),
        kind: "illustration".into(),
        start_char: 0,
        end_char: 2,
        quote: "门铃".into(),
        status: "ready".into(),
        draft: Some(Default::default()),
        line: None,
    };
    storage::media::save(&db, &annotation).unwrap();
    std::array::from_fn(|_| {
        storage::media::add(
            &db,
            api::Media {
                annotation_id: annotation.id.clone(),
                asset_id: asset["id"].as_str().unwrap().into(),
                kind: api::MediaKind::Image,
                prompt: json!({}),
                ..Default::default()
            },
        )
        .unwrap()
        .id
    })
}

#[tokio::test]
async fn changed_annotations_and_existing_candidates_converge_with_one_selection() {
    let (a, b) = (Fixture::new().await, memory().await);
    let s = a.session().await;
    let nid = &a.story(&s).await[0]["id"];
    let lines=a.cmd(json!({"type":"prepare_audio_script","sessionId":s["id"],"nodeId":nid,"runDirector":false})).await;
    let [first, second] = candidates(&a, &s).await;
    transfer(&a, &b, "push").await;
    a.cmd(
        json!({"type":"update_audio_line","annotationId":lines[0]["id"],"spokenText":"台词已改"}),
    )
    .await;
    a.cmd(json!({"type":"toggle_media_favorite","mediaId":first}))
        .await;
    a.cmd(json!({"type":"set_media_nsfw","mediaId":first,"nsfw":true}))
        .await;
    a.cmd(json!({"type":"select_media_candidate","mediaId":first}))
        .await;
    b.cmd(json!({"type":"toggle_media_favorite","mediaId":second}))
        .await;
    transfer(&a, &b, "bidirectional").await;
    for f in [&a, &b] {
        let lines = f.q(json!({"type":"list_annotations","nodeId":nid})).await;
        assert!(
            lines
                .as_array()
                .unwrap()
                .iter()
                .any(|a| a["line"]["spokenText"] == "台词已改")
        );
        let items = f.q(json!({"type":"list_media_library"})).await;
        let selected = items
            .as_array()
            .unwrap()
            .iter()
            .filter(|m| m["isSelected"] == true)
            .collect::<Vec<_>>();
        assert_eq!(selected.len(), 1);
        assert_eq!(selected[0]["id"], first);
        assert_eq!(selected[0]["isFavorite"], true);
        assert_eq!(selected[0]["nsfwHint"], true);
    }
    let again = transfer(&b, &a, "bidirectional").await;
    assert_eq!(again["pulledSessions"], 0);
    assert_eq!(again["pushedSessions"], 0);
}

#[tokio::test]
async fn streaming_reply_survives_incoming_branch_bookmark_and_media() {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let (a, b) = (memory().await, Fixture::new().await);
    let s = a.session().await;
    let sid = &s["id"];
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    a.cmd(json!({"type":"put_llm_profile","value":{"id":"test","name":"test","model":"demo","baseUrl":format!("http://{}",listener.local_addr().unwrap())}})).await;
    transfer(&a, &b, "push").await;
    let generation = a.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    let (mut stream, _) = listener.accept().await.unwrap();
    let mut buf = vec![0; 65536];
    assert!(stream.read(&mut buf).await.unwrap() > 0);
    stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\ndata: {\"choices\":[{\"delta\":{\"content\":\"hello\"}}]}\n\n").await.unwrap();
    let nid = &b.story(&s).await[0]["id"];
    b.cmd(json!({"type":"fork_branch","sessionId":sid,"nodeId":nid,"name":"支线"}))
        .await;
    b.cmd(json!({"type":"send_message","sessionId":sid,"skipReply":true,"content":"支线剧情"}))
        .await;
    b.cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"支线书签"}))
        .await;
    candidates(&b, &s).await;
    transfer(&a, &b, "pull").await;
    stream.write_all(b"data: [DONE]\n\n").await.unwrap();
    stream.shutdown().await.unwrap();
    let mut cursor = generation["cursor"].clone();
    for _ in 0..12 {
        let events = a
            .q(json!({"type":"events","after":cursor,"waitMs":1000}))
            .await;
        for row in events.as_array().unwrap() {
            cursor = row["cursor"].clone();
            let event = &row["event"];
            assert_ne!(event["type"], "failed", "{event}");
            if event["type"] == "finished" {
                assert_eq!(a.story(&s).await[1]["content"], "hello");
                assert_eq!(
                    a.q(json!({"type":"refs","sessionId":sid}))
                        .await
                        .as_array()
                        .unwrap()
                        .len(),
                    3
                );
                assert_eq!(
                    a.q(json!({"type":"list_media_library"}))
                        .await
                        .as_array()
                        .unwrap()
                        .len(),
                    2
                );
                return;
            }
        }
    }
    panic!("generation did not finish");
}

#[tokio::test]
async fn equal_default_versions_break_ties_by_id_on_both_devices() {
    let (a, b) = (Fixture::new().await, Fixture::new().await);
    for (device, key) in [(&a, "z"), (&b, "a")] {
        for kind in ["player_profile", "llm_profile"] {
            device.cmd(json!({"type":format!("put_{kind}"),"value":{"id":key,"name":key,"isDefault":true}})).await;
        }
        let db = Connection::open(device.dir.join("stage.sqlite")).unwrap();
        db.execute_batch(
            "UPDATE player_profiles SET updated_at=100;
                          UPDATE providers SET updated_at=100 WHERE kind='llm';",
        )
        .unwrap();
    }
    for _ in 0..2 {
        transfer(&a, &b, "bidirectional").await;
        for device in [&a, &b] {
            assert_eq!(defaults(device, "player_profile").await, ["a"]);
            assert_eq!(defaults(device, "llm_profile").await, ["a"]);
        }
    }
}

#[tokio::test]
async fn undo_synced_default_switch_checks_the_displaced_player() {
    let (a, b) = (memory().await, memory().await);
    let player = |id: &str, name: &str, default| json!({"type":"put_player_profile","value":{"id":id,"name":name,"isDefault":default}});
    a.cmd(player("old", "旧", true)).await;
    a.cmd(player("new", "新", false)).await;
    transfer(&a, &b, "push").await;
    a.cmd(player("new", "新", true)).await;
    transfer(&a, &b, "push").await;
    let logs = b.q(json!({"type":"list_change_logs"})).await;
    let entry = logs
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["resourceId"] == "new")
        .unwrap();
    let undo = json!({"type":"undo_change_log","id":entry["id"]});
    b.cmd(player("old", "旧·改", false)).await;
    assert_eq!(
        b.request("command", undo.clone()).await["error"]["code"],
        "undo.conflict"
    );
    assert_eq!(defaults(&b, "player_profile").await, ["new"]);
    let latest = b.q(json!({"type":"list_change_logs","limit":1})).await;
    b.cmd(json!({"type":"undo_change_log","id":latest[0]["id"]}))
        .await;
    b.cmd(undo).await;
    transfer(&b, &a, "bidirectional").await;
    for f in [&a, &b] {
        assert_eq!(defaults(f, "player_profile").await, ["old"]);
        assert_eq!(
            f.q(json!({"type":"list_player_profiles"}))
                .await
                .as_array()
                .unwrap()
                .len(),
            2
        );
    }
}

#[tokio::test]
async fn rewind_keeps_offline_continuation_as_a_conflict_branch() {
    let (a, b) = (memory().await, memory().await);
    let s = a.session().await;
    let sid = &s["id"];
    let message =
        |text: &str| json!({"type":"send_message","sessionId":sid,"content":text,"skipReply":true});
    // Both replicas inherit an earlier rewind. Its stale marker must not
    // authorize the next rewind to discard an independent continuation.
    let earlier = a.cmd(message("早期草稿")).await;
    a.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":earlier["id"]}))
        .await;
    let original = a.story(&s).await;
    let tail = a.cmd(message("共同末楼")).await;
    transfer(&a, &b, "push").await;
    b.cmd(message("离线续写")).await;
    let continuation = b.story(&s).await;
    a.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":tail["id"]}))
        .await;
    let result = transfer(&a, &b, "bidirectional").await;
    let conflicts = result["conflictBranches"].as_array().unwrap();
    assert_eq!(conflicts.len(), 2);
    assert_eq!(a.story(&s).await, original);
    assert_eq!(b.story(&s).await, continuation);
    assert_eq!(
        transfer(&b, &a, "bidirectional").await["conflictBranches"],
        json!([])
    );
    let refs = a.q(json!({"type":"refs","sessionId":sid})).await;
    let fork = refs
        .as_array()
        .unwrap()
        .iter()
        .find(|r| conflicts.contains(&r["name"]))
        .unwrap();
    a.cmd(json!({"type":"switch_branch","sessionId":sid,"refId":fork["id"]}))
        .await;
    assert_eq!(a.story(&s).await, continuation);
}

#[tokio::test]
async fn selection_does_not_overwrite_offline_favorite_and_nsfw() {
    let (a, b) = (Fixture::new().await, memory().await);
    let s = a.session().await;
    let [first, second] = candidates(&a, &s).await;
    transfer(&a, &b, "push").await;
    for id in [&first, &second] {
        a.cmd(json!({"type":"toggle_media_favorite","mediaId":id}))
            .await;
        a.cmd(json!({"type":"set_media_nsfw","mediaId":id,"nsfw":true}))
            .await;
    }
    b.cmd(json!({"type":"select_media_candidate","mediaId":first}))
        .await;
    transfer(&a, &b, "bidirectional").await;
    for f in [&a, &b] {
        let items = f.q(json!({"type":"list_media_library"})).await;
        assert_eq!(items.as_array().unwrap().len(), 2);
        for item in items.as_array().unwrap() {
            assert_eq!(item["isSelected"], item["id"] == first);
            assert_eq!(item["isFavorite"], true);
            assert_eq!(item["nsfwHint"], true);
        }
    }
}

#[tokio::test]
async fn undo_default_switch_detects_later_edits_to_displaced_profile() {
    let f = memory().await;
    for id in ["old", "new"] {
        f.cmd(json!({"type":"put_llm_profile","value":{"id":id,"name":id,"isDefault":true}}))
            .await;
    }
    let logs = f.q(json!({"type":"list_change_logs","limit":1})).await;
    f.cmd(json!({"type":"put_llm_profile","value":{"id":"old","name":"已改名"}}))
        .await;
    let err = f
        .request(
            "command",
            json!({"type":"undo_change_log","id":logs[0]["id"]}),
        )
        .await;
    assert_eq!(err["error"]["code"], "undo.conflict");
    assert_eq!(defaults(&f, "llm_profile").await, ["new"]);
}

#[tokio::test]
async fn zero_delta_sync_of_backup_clones_freezes_shared_commits() {
    for direction in ["bidirectional", "pull"] {
        sync_backup_clones(direction).await;
    }
}

async fn sync_backup_clones(direction: &str) {
    let (a, b) = (Fixture::new().await, Fixture::new().await);
    let s = a.session().await;
    let path = a.dir.join("clone.sqlite");
    a.cmd(json!({"type":"backup","path":path})).await;
    b.cmd(json!({"type":"restore","path":path})).await;
    for f in [&a, &b] {
        f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
            .await;
    }
    let result = transfer(&a, &b, direction).await;
    assert_eq!(result["pushedSessions"], 0);
    assert_eq!(result["pulledSessions"], 0);
    a.cmd(json!({"type":"put_plugin_kv","sessionId":s["id"],"pluginId":"h","key":"k","value":42}))
        .await;
    transfer(&a, &b, "bidirectional").await;
    assert_eq!(
        b.q(json!({"type":"get_plugin_kv","sessionId":s["id"],"pluginId":"h","key":"k"}))
            .await,
        42
    );
}

#[tokio::test]
async fn plugin_directory_reload_export_gc_and_lan_keep_paths_local() {
    let f = Fixture::new().await;
    let peer = Fixture::new().await;
    let dir = f.dir.join("private-dev");
    std::fs::create_dir_all(dir.join("hooks")).unwrap();
    std::fs::create_dir(dir.join("assets")).unwrap();
    std::fs::write(dir.join("manifest.json"),json!({"format":"velaria-plugin-v2","pluginId":"dev.example","version":"1.0.0","name":"Demo",
        "extension":{"id":"panel"},"hooks":[{"id":"test","event":"on_stream_delta","order":-1,"transport":"script"}]}).to_string()).unwrap();
    std::fs::write(dir.join("ui.html"), "<main>hello</main>").unwrap();
    std::fs::write(dir.join("hooks/-1_test.js"), "e=>({emit:e.delta})").unwrap();
    std::fs::write(dir.join("assets/icon.png"), [1, 2, 3]).unwrap();
    let reload = json!({"type":"reload_plugin_from_dir","dir":dir,"pluginId":"dev.example"});
    assert_eq!(
        f.request("command", reload.clone()).await["error"]["code"],
        "safe_mode.blocked"
    );
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let installed = f.cmd(reload.clone()).await;
    assert_eq!(installed["enabled"], false);
    assert_eq!(installed["assetCount"], 1);
    let mut collision = json!({"type":"reload_plugin_from_dir","dir":dir});
    assert_eq!(
        f.request("command", collision.clone()).await["error"]["code"],
        "plugin.exists"
    );
    collision["replaceExisting"] = json!(true);
    assert_eq!(f.cmd(collision).await["pluginId"], "dev.example");
    f.cmd(json!({"type":"toggle_plugin","pluginId":"dev.example","enabled":true}))
        .await;
    let mut hook = f.q(json!({"type":"list_lifecycle_hooks"})).await[0].clone();
    hook["enabled"] = json!(false);
    f.cmd(json!({"type":"put_lifecycle_hook","value":hook}))
        .await;
    std::fs::write(dir.join("ui.html"), "<main>updated</main>").unwrap();
    let updated = f.cmd(reload).await;
    assert_eq!(updated["enabled"], true);
    assert_eq!(updated["pluginId"], "dev.example");
    assert_eq!(
        f.q(json!({"type":"list_lifecycle_hooks"})).await[0]["enabled"],
        false
    );
    assert_eq!(
        f.q(json!({"type":"list_extensions"})).await[0]["enabled"],
        true
    );
    assert_eq!(
        f.q(json!({"type":"list_plugins"})).await[0]["devDir"],
        json!(dir)
    );
    f.cmd(json!({"type":"garbage_collect_assets"})).await;
    let exported = f
        .cmd(json!({"type":"export_plugin_package","outputPath":f.dir.join("out.velaplugin"),"pluginId":"dev.example"}))
        .await;
    let mut zip = storage::package::Reader::open(exported["path"].as_str().unwrap()).unwrap();
    let raw = String::from_utf8(zip.read("manifest.json").unwrap()).unwrap();
    assert!(!raw.contains("devDir") && !raw.contains("private-dev"));
    let data: Value = serde_json::from_str(&raw).unwrap();
    assert_eq!(zip.read("ui.html").unwrap(), b"<main>updated</main>");
    assert_eq!(
        zip.read(data["assets"][0]["path"].as_str().unwrap())
            .unwrap(),
        [1, 2, 3]
    );
    let db = Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let wire =
        serde_json::to_string(&storage::sync::export(&db, Default::default()).unwrap()).unwrap();
    assert!(!wire.contains("devDir") && !wire.contains("private-dev"));
    transfer(&peer, &f, "pull").await;
    let list = peer.q(json!({"type":"list_plugins"})).await;
    assert!(list[0]["devDir"].is_null());
    assert_eq!(list[0]["enabled"], false);
    assert_eq!(
        peer.q(json!({"type":"list_lifecycle_hooks"})).await[0]["enabled"],
        false
    );
    assert_eq!(
        peer.q(json!({"type":"list_extensions"})).await[0]["enabled"],
        false
    );
}

#[tokio::test]
async fn plugin_sync_replaces_whole_package_and_undo_restores_one_ui() {
    let (a, b) = (Fixture::new().await, Fixture::new().await);
    for (f, v) in [(&a, "1"), (&b, "2")] {
        let pack = json!({"format":"velaria-plugin-v2","pluginId":"sample","version":v,"name":"test",
            "extension":{"id":format!("ui-{v}"),"entryHtml":"<main/>"},
            "hooks":[{"id":format!("hook-{v}"),"transport":"script","script":"e=>({})"}]});
        f.cmd(f.plugin_import(&pack)).await;
        tokio::time::sleep(std::time::Duration::from_millis(3)).await;
    }
    transfer(&a, &b, "bidirectional").await;
    assert_eq!(
        transfer(&b, &a, "bidirectional").await["updatedResources"],
        0
    );
    let list = json!({"type":"list_plugins"});
    for f in [&a, &b] {
        let plugins = f.q(list.clone()).await;
        assert_eq!(plugins.as_array().unwrap().len(), 1);
        assert_eq!(plugins[0]["extensionId"], "ui-2");
        assert_eq!(plugins[0]["hookIds"], json!(["hook-2"]));
        assert_eq!(plugins[0]["enabled"], false);
    }
    let log = a.q(json!({"type":"list_change_logs"})).await[0].clone();
    assert_eq!(log["kind"], "plugin");
    a.cmd(json!({"type":"undo_change_log","id":log["id"]}))
        .await;
    let prev = a.q(list).await;
    assert_eq!(prev[0]["extensionId"], "ui-1");
    assert_eq!(prev[0]["hookIds"], json!(["hook-1"]));
}

#[tokio::test]
async fn plugin_component_ownership_conflict_rolls_back_the_whole_replacement() {
    let (a, b) = (Fixture::new().await, Fixture::new().await);
    for (f, key, ui, hook) in [
        (&a, "keep", "original", "local"),
        (&a, "other", "other-ui", "taken"),
        (&b, "keep", "incoming", "taken"),
    ] {
        let pack = json!({"format":"velaria-plugin-v2","pluginId":key,"name":key,
            "extension":{"id":ui,"entryHtml":"<main/>"},
            "hooks":[{"id":hook,"transport":"script","script":"e=>({})"}]});
        f.cmd(f.plugin_import(&pack)).await;
        tokio::time::sleep(std::time::Duration::from_millis(2)).await;
    }
    let mut db = Connection::open(a.dir.join("stage.sqlite")).unwrap();
    let remote = Connection::open(b.dir.join("stage.sqlite")).unwrap();
    let before = a.q(json!({"type":"list_plugins"})).await;
    let delta = storage::sync::export(&remote, storage::sync::inventory(&db).unwrap()).unwrap();
    let tx = db.transaction().unwrap();
    assert!(storage::sync::apply(&tx, delta, "peer").is_err());
    tx.rollback().unwrap();
    assert_eq!(a.q(json!({"type":"list_plugins"})).await, before);
}

#[tokio::test]
async fn local_plugin_switches_cannot_overwrite_a_peer_upgrade() {
    let (a, b) = (Fixture::new().await, Fixture::new().await);
    for f in [&a, &b] {
        f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
            .await;
    }
    let install = |v| {
        let pack = json!({"format":"velaria-plugin-v2","pluginId":"sample","version":v,"name":"demo",
            "extension":{"id":"panel","entryHtml":"<main/>"},
            "hooks":[{"id":"hook","transport":"script","script":"e=>({})"}]});
        a.plugin_import(&pack)
    };
    let enable = json!({"type":"toggle_plugin","pluginId":"sample","enabled":true});
    a.cmd(install("1")).await;
    transfer(&a, &b, "bidirectional").await;
    a.cmd(enable.clone()).await;
    a.cmd(install("2")).await;
    tokio::time::sleep(std::time::Duration::from_millis(10)).await;
    b.cmd(enable).await;
    let mut hook = b.q(json!({"type":"list_lifecycle_hooks"})).await[0].clone();
    hook["enabled"] = json!(false);
    b.cmd(json!({"type":"put_lifecycle_hook","value":hook}))
        .await;
    transfer(&b, &a, "bidirectional").await;
    for f in [&a, &b] {
        assert_eq!(f.q(json!({"type":"list_plugins"})).await[0]["version"], "2");
    }
    assert_eq!(
        a.q(json!({"type":"list_plugins"})).await[0]["enabled"],
        true
    );
    assert_eq!(
        transfer(&a, &b, "bidirectional").await["updatedResources"],
        0
    );
}

#[tokio::test]
async fn commit_plugin_kv_assets_follow_session_scope() {
    let server = Fixture::new().await;
    let client = Fixture::new().await;
    server
        .cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let normal = server.session().await;
    let scratch = server
        .cmd(json!({"type":"create_session","sandbox":true,"inlineScenario":{"title":"试演"}}))
        .await;
    let upload = |data: &str| json!({"type":"upload_asset","mimeType":"image/png","base64":data});
    let shared = server.cmd(upload("YWJj")).await;
    let hidden = server.cmd(upload("ZGVmZw==")).await;
    for session in [&normal, &scratch] {
        server
            .cmd(
                json!({"type":"put_plugin_kv","sessionId":session["id"],"pluginId":"p","key":"card",
            "value":{"cardAssetId":shared["id"]}}),
            )
            .await;
    }
    server
        .cmd(
            json!({"type":"put_plugin_kv","sessionId":scratch["id"],"pluginId":"p","key":"draft",
        "value":[{"assetId":hidden["id"]}]}),
        )
        .await;
    server.cmd(json!({"type":"delete_plugin_kv","sessionId":normal["id"],"pluginId":"p","key":"removed"})).await;
    let gc = json!({"type":"garbage_collect_assets"});
    assert_eq!(server.cmd(gc.clone()).await, 0);
    let result = transfer(&client, &server, "bidirectional").await;
    assert_eq!(result["transferredAssets"], 1);
    assert_eq!(result["transferredBytes"], 3);
    assert_eq!(client.cmd(gc).await, 0);
    server
        .cmd(json!({"type":"delete_session","sessionId":scratch["id"]}))
        .await;
    for f in [&client, &server] {
        assert_eq!(
            f.q(json!({"type":"asset_info","assetId":shared["id"]}))
                .await["byteLength"],
            3
        );
        assert!(
            f.request("query", json!({"type":"asset_info","assetId":hidden["id"]}))
                .await["error"]
                .is_object()
        );
    }
}

#[tokio::test]
async fn sync_invalidates_generation_only_for_effective_style_changes() {
    let a = Fixture::new().await;
    let b = Fixture::new().await;
    let s = a.cmd(json!({"type":"create_session","inlineScenario":{},"styleId":"builtin-grounded-narrative"})).await;
    transfer(&b, &a, "pull").await;
    let db = Connection::open(b.dir.join("stage.sqlite")).unwrap();
    let read = || storage::story::get(&db, s["id"].as_str().unwrap()).unwrap();
    let version = || storage::story::edit_version(&db, &read()).unwrap();
    let initial = version();
    let mut style = s["styleOverride"].clone();
    for (field, change, expected) in [
        ("summary", json!("摘要"), initial),
        ("instructions", json!("新指令"), initial + 1),
        ("blocks", json!([]), initial + 2),
    ] {
        style[field] = change;
        a.cmd(json!({"type":"update_session","sessionId":s["id"],"styleOverride":style}))
            .await;
        transfer(&b, &a, "pull").await;
        assert_eq!(json!(read().style_override)[field], style[field]);
        assert_eq!(version(), expected);
    }
}

#[tokio::test]
async fn chronoweave_v7_sync_and_backup_preserve_commit_scoped_memory() {
    let (a, b) = (Fixture::new().await, Fixture::new().await);
    let s = a
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    let first=a.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "entities":[{"name":"林青","kind":"person","aliases":["青姐"],"description":"药师"},{"name":"山谷","kind":"location"}],
        "claims":[
            {"id":"visit","subjectEntityId":"青姐","kind":"event","objectEntityId":"山谷","modality":"plan","sceneTag":"北坡","eventTimeOffset":-17,"salience":0.83,"value":"上山","participants":[{"entityId":"我","role":"witness"}]},
            {"id":"arrive","subjectEntityId":"林青","kind":"event","value":"抵达"},
            {"kind":"state","predicate":"location","subjectEntityId":"林青","sequence":3,"value":"山谷"},
            {"kind":"state","predicate":"location","subjectEntityId":"林青","sequence":1,"value":"山脚"}],
        "knowledge":[{"entityId":"我","claimId":"arrive","via":"witnessed","sequence":2}],
        "edges":[{"fromClaimId":"visit","toClaimId":"arrive","kind":"enables","weight":0.63}]
    }})).await;
    assert_eq!(first["claims"].as_array().unwrap().len(), 3);
    assert_eq!(first["claims"][2]["value"], "山谷");
    let mark = a
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"原版"}))
        .await;
    transfer(&b, &a, "pull").await;
    let view = json!({"type":"stage_state","sessionId":sid});
    assert_eq!(b.q(view.clone()).await, first);
    let second=a.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{
        "entities":[{"name":"青姐","kind":"person","aliases":["青姨"],"description":"药师\n医馆主人"},{"name":"林青","kind":"location"}],
        "knowledge":[{"entityId":"我","claimId":first["claims"][1]["id"],"action":"revise","attitude":"doubts","believedValue":"迟到了"}],
        "invalidateEdgeIds":[first["edges"][0]["id"]]
    }})).await;
    assert_eq!(second["entities"][1]["description"], "药师\n医馆主人");
    assert_eq!(second["entities"][1]["aliases"], json!(["青姐", "青姨"]));
    assert_eq!(second["entities"].as_array().unwrap().len(), 4);
    assert_eq!(second["edges"], json!([]));
    assert_eq!(second["knowledge"][0]["belief"], "迟到了");
    assert_eq!(second["knowledge"][0]["via"], "witnessed");
    assert_eq!(second["knowledge"][0]["status"], "conflicted");
    transfer(&b, &a, "pull").await;
    assert_eq!(b.q(view.clone()).await, second);
    let path = b.dir.join("v7.sqlite");
    b.cmd(json!({"type":"backup","path":path})).await;
    b.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(b.q(view.clone()).await, first);
    b.cmd(json!({"type":"restore","path":path})).await;
    assert_eq!(b.q(view).await, second);
    let db = Connection::open(path).unwrap();
    for table in [
        "observations",
        "belief_revisions",
        "claim_edges",
        "claim_participants",
        "claim_edge_changes",
        "entity_aliases",
    ] {
        assert!(
            db.prepare(&format!("SELECT 1 FROM {table}"))
                .unwrap()
                .exists([])
                .unwrap()
        );
    }
}

#[tokio::test]
async fn director_and_clocks_follow_frozen_commits_across_sync() {
    let a = Fixture::new().await;
    let b = Fixture::new().await;
    let s = a.session().await;
    let sid = &s["id"];
    a.cmd(
        json!({"type":"commit_cognition","sessionId":sid,"patch":{"threads":[
            {"title":"查证","clockKind":"event_pressure","pressureMax":3,"pressureDelta":1}
        ]}}),
    )
    .await;
    let cmd = json!({"type":"director_state","sessionId":sid});
    let initial = a
        .cmd(
            json!({"type":"update_director_arc","sessionId":sid,"customCue":{
                "title":"线索","opening":"地面有痕迹。","core":"足迹叠在一起。","estimatedTurns":3
            }}),
        )
        .await;
    transfer(&b, &a, "pull").await;
    assert_eq!(b.q(cmd.clone()).await, initial);
    let updated = a
        .cmd(json!({"type":"apply_directed_track","sessionId":sid,"track":{"steps":["绕开脚印"]}}))
        .await;
    assert_ne!(
        updated["backstage"]["sourceCommitId"],
        initial["backstage"]["sourceCommitId"]
    );
    transfer(&b, &a, "pull").await;
    assert_eq!(b.q(cmd).await, updated);
}

#[tokio::test]
async fn frozen_game_assets_and_local_state_follow_session_sync() {
    let server = Fixture::new().await;
    let client = Fixture::new().await;
    let js = server
        .cmd(json!({"type":"upload_asset","mimeType":"text/javascript","base64":"KHt9KQ=="}))
        .await;
    let data = server
        .cmd(json!({"type":"upload_asset","mimeType":"application/json","base64":"W10="}))
        .await;
    let s=server.cmd(json!({"type":"create_session","inlineScenario":{"title":"同步","workId":"quest","openings":["开始"],
        "dataAssets":[{"name":"map","dataAssetId":data["id"]}],
        "scripts":[{"id":"map","name":"地图","event":"before_prompt_assemble","scriptAssetId":js["id"]}]}})).await;
    server.cmd(json!({"type":"commit_scenario_state","sessionId":s["id"],"kvPatch":[{"key":"room","value":42}]})).await;
    let result = transfer(&client, &server, "bidirectional").await;
    assert_eq!(result["transferredAssets"], 2);
    assert_eq!(
        client.cmd(json!({"type":"garbage_collect_assets"})).await,
        0
    );
    for a in [js, data] {
        assert_eq!(
            client
                .q(json!({"type":"asset_info","assetId":a["id"]}))
                .await["mimeType"],
            a["mimeType"]
        );
    }
    assert_eq!(
        client
            .q(json!({"type":"list_scenario_kv","sessionId":s["id"]}))
            .await,
        json!([{"key":"room","value":42}])
    );
}
