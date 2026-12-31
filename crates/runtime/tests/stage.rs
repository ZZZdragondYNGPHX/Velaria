mod common;
use common::Fixture;
use runtime::Engine;
use rusqlite::Connection;
use serde_json::{Value, json};

#[tokio::test]
async fn fresh_database_seed_reopen_and_reject_foreign_schema() {
    let mut f = Fixture::new().await;
    assert_eq!(f.q(json!({"type":"status"})).await["schemaVersion"], 9);
    let path = f.dir.join("stage.sqlite");
    let db = Connection::open(&path).unwrap();
    assert_eq!(
        db.query_row("PRAGMA journal_mode", [], |r| r.get::<_, String>(0))
            .unwrap(),
        "wal"
    );
    for t in ["story_fts", "cog_fts", "entities", "media"] {
        db.prepare(&format!("SELECT * FROM {t}")).unwrap();
    }
    assert!(
        !db.prepare("SELECT 1 FROM sqlite_schema WHERE name='jobs'")
            .unwrap()
            .exists([])
            .unwrap()
    );
    assert_eq!(f.q(json!({"type":"list_characters"})).await, json!([]));
    assert_eq!(f.q(json!({"type":"list_worlds"})).await, json!([]));
    let scenarios = f.q(json!({"type":"list_scenarios"})).await;
    assert_eq!(scenarios.as_array().unwrap().len(), 1);
    assert_eq!(scenarios[0]["title"], "重生高中之我的大脑有AI");
    f.cmd(json!({"type":"delete_resource","kind":"scenario","id":scenarios[0]["id"]}))
        .await;
    assert_eq!(
        Engine::open(path.to_string_lossy().into())
            .await
            .err()
            .unwrap()
            .code,
        "db.locked"
    );
    f.engine = Engine::open(":memory:".into()).await.unwrap();
    assert!(f.q(json!({"type":"list_characters"})).await.is_array());
    let reopened = Engine::open(path.to_string_lossy().into()).await.unwrap();
    assert_eq!(
        reopened
            .query(api::Query::ListScenarios {
                page: Default::default()
            })
            .await
            .unwrap(),
        json!([])
    );
    let other = f.dir.join("other.sqlite");
    Connection::open(&other)
        .unwrap()
        .execute("CREATE TABLE other(id INTEGER)", [])
        .unwrap();
    assert_eq!(
        Engine::open(other.to_string_lossy().into())
            .await
            .err()
            .unwrap()
            .code,
        "storage.version"
    );
}
#[tokio::test]
async fn reopen_refreshes_only_untouched_builtin_styles() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir
        .path()
        .join("stage.sqlite")
        .to_string_lossy()
        .into_owned();
    drop(Engine::open(path.clone()).await.unwrap());
    let db = Connection::open(&path).unwrap();
    let styles = || {
        db.prepare("SELECT data,updated_at,deleted_at FROM narrative_styles ORDER BY id")
            .unwrap()
            .query_map([], |row| {
                let data: String = row.get(0)?;
                Ok((
                    serde_json::from_str::<Value>(&data).unwrap(),
                    row.get::<_, i64>(1)?,
                    row.get::<_, Option<i64>>(2)?,
                ))
            })
            .unwrap()
            .collect::<Result<Vec<_>, _>>()
            .unwrap()
    };
    let logs = || {
        db.query_row("SELECT count(*) FROM change_logs", [], |r| {
            r.get::<_, i64>(0)
        })
        .unwrap()
    };
    let recipe = serde_json::to_value(&storage::style_catalog().recipes[0]).unwrap();
    assert_eq!(recipe["name"], "通用叙事");
    assert_eq!(styles(), [(recipe.clone(), 0, None)]);
    assert_eq!(logs(), 0);

    db.execute(
        "UPDATE narrative_styles SET data=json_set(data,'$.name','旧版','$.blocks',json('[]'))",
        [],
    )
    .unwrap();
    for id in [
        "builtin-cinematic-drama",
        "builtin-slice-of-life",
        "builtin-literary-interior",
        "builtin-mystery-noir",
    ] {
        db.execute(
            "INSERT INTO narrative_styles(id,data,updated_at) VALUES(?1,json_object('id',?1,'name','旧版','isDefault',json('false')),0)",
            [id],
        ).unwrap();
    }
    assert_eq!(styles().len(), 5);
    drop(Engine::open(path.clone()).await.unwrap());
    assert_eq!(styles(), [(recipe.clone(), 0, None)]);
    assert_eq!(logs(), 0);

    // A synced default can coexist with a zero-version, non-default factory row.
    db.execute("UPDATE narrative_styles SET data=json_set(data,'$.name','旧版','$.isDefault',json('false'))", []).unwrap();
    let kind = api::ResourceKind::NarrativeStyle;
    storage::templates::put(
        &db,
        kind,
        json!({"id":"builtin-cinematic-drama","name":"我的默认","isDefault":true}),
    )
    .unwrap();
    storage::templates::put(
        &db,
        kind,
        json!({"id":"builtin-mystery-noir","name":"已删除"}),
    )
    .unwrap();
    storage::templates::delete(&db, kind, "builtin-mystery-noir").unwrap();
    let mut expected = styles();
    assert!(expected[0].1 > 0 && expected[0].0["isDefault"] == true);
    assert!(expected[2].2.is_some());
    expected[1].0 = recipe;
    expected[1].0["isDefault"] = false.into();
    let prior_logs = logs();
    drop(Engine::open(path.clone()).await.unwrap());
    assert_eq!(styles(), expected);
    assert_eq!(logs(), prior_logs);

    storage::templates::put(
        &db,
        kind,
        json!({"id":"builtin-grounded-narrative","name":"手动修改"}),
    )
    .unwrap();
    let edited = styles();
    drop(Engine::open(path.clone()).await.unwrap());
    assert_eq!(styles(), edited);
    storage::templates::delete(&db, kind, "builtin-grounded-narrative").unwrap();
    db.execute(
        "UPDATE narrative_styles SET updated_at=0 WHERE id='builtin-grounded-narrative'",
        [],
    )
    .unwrap();
    let deleted = styles();
    drop(Engine::open(path).await.unwrap());
    assert_eq!(styles(), deleted);
}

#[tokio::test]
async fn resource_crud_page_defaults_fts_and_portable_json() {
    let f = Fixture::new().await;
    let mut p = f
        .cmd(json!({"type":"put_character","value":{"name":"林寻","profile":"归来的人"}}))
        .await;
    p["name"] = "林归".into();
    let updated = f.cmd(json!({"type":"put_character","value":p})).await;
    assert_eq!(p["createdAt"], updated["createdAt"]);
    assert_eq!(
        f.q(json!({"type":"get_resource","kind":"character","id":p["id"]}))
            .await["name"],
        "林归"
    );
    let s = f.session().await;
    let page = f
        .q(json!({"type":"list_characters","page":{"limit":1,"offset":1}}))
        .await;
    assert_eq!(page.as_array().unwrap().len(), 1);
    f.cmd(json!({"type":"delete_resource","kind":"character","id":p["id"]}))
        .await;
    assert_eq!(
        f.q(json!({"type":"search","text":"门铃"})).await[0]["kind"],
        "story"
    );
    for (kind, key) in [
        ("world", &s["scenarioSnapshot"]["world"]["id"]),
        ("character", &s["protagonistCharacterId"]),
    ] {
        let data = f
            .q(json!({"type":"export_resource","kind":kind,"id":key}))
            .await;
        let copy = f.cmd(json!({"type":"import_resource","json":data})).await;
        assert_ne!(copy["id"], *key);
        if kind == "world" {
            assert_eq!(copy["seedFacts"][0]["value"], "小岚");
        } else {
            assert!(copy.get("openings").is_none());
        }
    }
    assert!(
        !f.request("command", json!({"type":"import_resource","json":"{}"}))
            .await["error"]
            .is_null()
    );
}

#[tokio::test]
async fn immutable_prefix_fork_edit_bookmark_and_rollback() {
    let f = Fixture::new().await;
    let hero = json!({"title":"测试","cast":[{"name":"甲"}],"openings":["第一幕","第二幕"]});
    let s=f.cmd(json!({"type":"create_session","inlineScenario":hero,"openingIndex":1,"playerOverrideMode":"custom_profile","playerCustomName":"林归"})).await;
    let sid = &s["id"];
    let first = f.story(&s).await[0].clone();
    assert_eq!(first["content"], hero["openings"][1]);
    let db = Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let count = || {
        db.query_row("SELECT count(*) FROM story_nodes", [], |r| {
            r.get::<_, i64>(0)
        })
        .unwrap()
    };
    let user = f
        .cmd(json!({"type":"send_message","sessionId":sid,"content":"找到了。","skipReply":true}))
        .await;
    assert_eq!(user["speakerName"], "林归");
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"旧港"}))
        .await;
    assert_eq!(mark["headCommitId"], user["commitId"]);
    f.cmd(
        json!({"type":"append_message","sessionId":sid,"role":"character","content":"可算来了。"}),
    )
    .await;
    let fork = f
        .cmd(json!({"type":"fork_branch","sessionId":sid,"nodeId":user["id"],"name":"另一天"}))
        .await;
    assert_ne!(fork["activeBranchRefId"], s["activeBranchRefId"]);
    let nodes = f.story(&s).await;
    assert_eq!(nodes, json!([first, user]));
    assert_eq!(count(), 3);
    let edit = f
        .cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":user["id"],"content":"下雨了。"}))
        .await;
    assert_ne!(edit["id"], user["id"]);
    assert_eq!(f.story(&s).await[1], edit);
    f.cmd(json!({"type":"switch_branch","sessionId":sid,"refId":s["activeBranchRefId"]}))
        .await;
    assert_eq!(f.story(&s).await[1], user);
    f.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":user["id"]}))
        .await;
    assert_eq!(f.story(&s).await.as_array().unwrap().len(), 1);
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(f.story(&s).await, json!([first, user]));
    assert_eq!(count(), 4);
    assert_eq!(
        f.q(json!({"type":"refs","kind":"branch","sessionId":sid}))
            .await
            .as_array()
            .unwrap()
            .len(),
        3
    );
    f.cmd(json!({"type":"delete_session","sessionId":sid}))
        .await;
    assert_eq!(count(), 4);
    f.cmd(json!({"type":"purge_trash","kind":"session","id":sid}))
        .await;
    assert_eq!(count(), 0);
}
#[tokio::test]
async fn assets_backup_restore_and_invalid_backup_preserves_live_db() {
    let f = Fixture::new().await;
    let upload = json!({"type":"upload_asset","mimeType":"application/octet-stream","base64":"AQIDBA==","cache":true});
    let a = f.cmd(upload.clone()).await;
    assert_eq!(a, f.cmd(upload).await);
    let bytes = || {
        f.engine
            .asset_bytes(a["id"].as_str().unwrap().to_owned(), 1, 2)
    };
    assert_eq!(bytes().await.unwrap(), [2, 3]);
    let path = f.dir.join("backup.sqlite");
    f.cmd(json!({"type":"backup","path":path})).await;
    assert!(!path.with_extension("sqlite-wal").exists());
    assert_eq!(f.cmd(json!({"type":"clear_cache"})).await, 1);
    assert!(bytes().await.is_err());
    f.cmd(json!({"type":"restore","path":path})).await;
    assert_eq!(bytes().await.unwrap(), [2, 3]);
    let bad = f.dir.join("bad.sqlite");
    std::fs::write(&bad, b"bad").unwrap();
    assert!(
        !f.request("command", json!({"type":"restore","path":bad}))
            .await["error"]
            .is_null()
    );
    assert_eq!(bytes().await.unwrap(), [2, 3]);
}

#[tokio::test]
async fn media_and_vectors_follow_their_story_and_protect_referenced_assets() {
    use storage::{cognition, media};
    let f = Fixture::new().await;
    let s = f.session().await;
    let story = f.story(&s).await;
    let node = story[0]["id"].as_str().unwrap();
    let asset = f
        .cmd(json!({
            "type":"upload_asset","mimeType":"image/png","base64":"AQIDBA==","cache":true
        }))
        .await;
    let db = Connection::open(f.dir.join("stage.sqlite")).unwrap();
    let claim: String = db
        .query_row("SELECT id FROM claims", [], |r| r.get(0))
        .unwrap();
    cognition::put_vector(&db, &claim, "demo", &[0.5, -1.0]).unwrap();
    assert_eq!(cognition::vector(&db, &claim, "demo").unwrap(), [0.5, -1.0]);
    let annotation = api::Annotation {
        id: api::id(),
        node_id: node.into(),
        kind: "illustration".into(),
        start_char: 0,
        end_char: 2,
        quote: "门铃".into(),
        status: "ready".into(),
        draft: Some(Default::default()),
        session_id: s["id"].as_str().unwrap().into(),
        line: None,
    };
    media::save(&db, &annotation).unwrap();
    let item = api::Media {
        id: api::id(),
        annotation_id: annotation.id,
        asset_id: asset["id"].as_str().unwrap().into(),
        parent_media_id: None,
        kind: api::MediaKind::Image,
        prompt: json!({"text":"门铃"}),
        provider_name: "demo".into(),
        seed: Some(10),
        is_selected: true,
        is_favorite: false,
        ..Default::default()
    };
    let item = media::add(&db, item).unwrap();
    assert_eq!(
        media::library(
            &db,
            media::Filter {
                node_id: Some(node.into()),
                ..Default::default()
            },
            None
        )
        .unwrap()[0]
            .prompt,
        item.prompt
    );
    assert_eq!(f.cmd(json!({"type":"clear_cache"})).await, 0);
    f.cmd(json!({"type":"create_bookmark","sessionId":s["id"],"name":"保留插图"}))
        .await;
    let copy = f
        .cmd(json!({"type":"edit_node","sessionId":s["id"],"nodeId":node,"content":"雾。"}))
        .await;
    let detached = &media::list(&db, copy["id"].as_str().unwrap()).unwrap()[0];
    assert_eq!(detached.status, "detached");
    let copied = media::library(
        &db,
        media::Filter {
            node_id: Some(detached.node_id.clone()),
            ..Default::default()
        },
        None,
    )
    .unwrap();
    assert!(!copied[0].is_selected);
    assert!(media::candidate(&db, &item.id).unwrap().is_selected);
    f.cmd(json!({"type":"delete_session","sessionId":s["id"]}))
        .await;
    f.cmd(json!({"type":"purge_trash","kind":"session"})).await;
    for table in ["media", "annotations", "vectors", "cog_fts", "story_fts"] {
        let rows: i64 = db
            .query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0))
            .unwrap();
        assert_eq!(rows, 0, "{table}");
    }
    assert_eq!(f.cmd(json!({"type":"clear_cache"})).await, 1);
}

#[tokio::test]
async fn middle_edit_keeps_private_tail_and_copies_shared_world_path() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let say = |v: &str| json!({"type":"append_message","role":"user","content":v,"sessionId":sid});
    let a = f.cmd(say("最早的字")).await;
    f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"advanceMinutes":60,"claims":[{"subjectEntityId":"我","predicate":"location","value":"东港"}]}})).await;
    let b = f.cmd(say("第二句")).await;
    let edit = |v: &str| json!({"type":"edit_node","sessionId":sid,"nodeId":a["id"],"content":v});
    let private = f.cmd(edit("第一次改写")).await;
    assert_eq!(private["id"], a["id"]);
    let before = f.story(&s).await;
    assert_eq!(before[2], b);
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"旧版"}))
        .await;
    let tail = f.cmd(say("第三句")).await;
    let shared = f.cmd(edit("第二次改写")).await;
    assert_ne!(shared["id"], a["id"]);
    let after = f.story(&s).await;
    assert_eq!(after[2]["content"], b["content"]);
    assert_ne!(after[2]["id"], b["id"]);
    assert_eq!(after[3], tail);
    let view = json!({"type":"stage_state","sessionId":sid});
    let state = f.q(view.clone()).await;
    assert_eq!(state["clock"]["elapsedMinutes"], 60);
    assert!(state.to_string().contains("东港"));
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(f.story(&s).await, before);
    assert_eq!(f.q(view).await["claims"], state["claims"]);
}

#[tokio::test]
async fn only_built_in_pack_round_trips_through_public_commands_and_opens() {
    let f = Fixture::new().await;
    let builtin = f.q(json!({"type":"list_scenarios"})).await[0].clone();
    let sample = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../samples/重生高中之我的大脑有AI.vela"
    );
    let preview = f
        .q(json!({"type":"inspect_scenario_package","path":sample}))
        .await;
    assert_eq!(preview["existingScenarioId"], builtin["id"]);
    assert_eq!(preview["assetCount"], 2);
    assert_eq!(preview["hasUi"], true);
    assert_eq!(preview["hasScripts"], false);
    assert_eq!(preview["scriptCount"], 0);
    assert_eq!(preview["dataAssetCount"], 0);
    let result = f
        .cmd(json!({"type":"import_scenario_package","path":sample,"mode":"copy"}))
        .await;
    assert_ne!(result["id"], builtin["id"]);
    assert_eq!(result["workId"], builtin["workId"]);
    assert_eq!(result["cast"].as_array().unwrap().len(), 2);
    assert_eq!(result["trackers"].as_array().unwrap().len(), 7);
    assert_eq!(result["skills"].as_array().unwrap().len(), 2);
    assert!(result["world"].is_object());
    let s = f
        .cmd(json!({"type":"create_session","scenarioId":result["id"]}))
        .await;
    assert_eq!(s["scenarioSnapshot"]["defaultPlayerPreset"]["fixed"], true);
    assert_eq!(s["enableAgentTools"], false);
    assert_eq!(s["enableDirector"], false);
    assert_eq!(s["autoExtractMemory"], false);
    assert!(s["playerNote"].as_str().unwrap().contains("高一"));
    let state = f.q(json!({"type":"stage_state","sessionId":s["id"]})).await;
    assert_eq!(state["trackers"].as_array().unwrap().len(), 7);
    assert_eq!(state["threads"].as_array().unwrap().len(), 1);
    let entities = state["entities"].as_array().unwrap();
    let lin: Vec<_> = entities.iter().filter(|e| e["name"] == "林知遥").collect();
    assert_eq!(lin.len(), 1);
    assert_eq!(lin[0]["characterId"], "char-lin-zhiyao");
    assert!(!lin[0]["description"].as_str().unwrap().is_empty());
    let xu: Vec<_> = entities.iter().filter(|e| e["name"] == "许明远").collect();
    assert_eq!(xu.len(), 1);
    assert_eq!(xu[0]["characterId"], "char-xu-mingyuan");
    let claims = state["claims"].as_array().unwrap();
    for predicate in ["location", "relationship"] {
        assert!(
            claims
                .iter()
                .any(|c| c["subjectEntityId"] == lin[0]["id"] && c["predicate"] == predicate),
            "expected {predicate} claim bound to lead character entity"
        );
    }
    let full = f
        .q(json!({"type":"export_cognition","sessionId":s["id"],"perspective":"director"}))
        .await;
    assert_eq!(full["threads"].as_array().unwrap().len(), 2);
    for deadline in ["高一开学首周", "首次月考前"] {
        assert!(
            full["threads"]
                .as_array()
                .unwrap()
                .iter()
                .any(|t| t["summary"].as_str().unwrap().contains(deadline))
        );
        assert!(
            builtin["world"]["seedThreads"]
                .as_array()
                .unwrap()
                .iter()
                .any(|t| t["summary"].as_str().unwrap().contains(deadline))
        );
    }
    assert_eq!(state["uiBundleAssetId"], builtin["uiBundleAssetId"]);
    assert!(
        f.story(&s).await[0]["content"]
            .as_str()
            .unwrap()
            .contains("2019")
    );
    assert_eq!(
        f.q(json!({"type":"check_scenario_health","scenario":builtin}))
            .await,
        json!([])
    );
    for q in [
        "list_characters",
        "list_worlds",
        "list_skills",
        "list_player_profiles",
    ] {
        assert_eq!(f.q(json!({"type":q})).await, json!([]));
    }
    let styles = f.q(json!({"type":"list_narrative_styles"})).await;
    let catalog = f.q(json!({"type":"get_style_catalog"})).await;
    let components = catalog["components"].as_array().unwrap();
    assert_eq!(components.len(), 14);
    assert_eq!(catalog["recipes"].as_array().unwrap().len(), 1);
    assert_eq!(styles, catalog["recipes"]);
    let recipe = &styles[0];
    assert_eq!(recipe["id"], "builtin-grounded-narrative");
    assert_eq!(recipe["isDefault"], true);
    assert_eq!(recipe["axes"], catalog["axes"]);
    let axes = recipe["axes"].as_array().unwrap();
    let defaults: Vec<_> = axes
        .iter()
        .map(|a| (a["id"].as_str().unwrap(), a["selected"].as_str().unwrap()))
        .collect();
    assert_eq!(
        defaults,
        [
            ("pov", "auto"),
            ("pace", "standard"),
            ("length", "adaptive"),
            ("agency", "guard"),
            ("restatement", "no-restate"),
            ("difficulty", "realistic"),
            ("dialogue-ratio", "natural"),
        ]
    );
    let blocks = recipe["blocks"].as_array().unwrap();
    assert_eq!(blocks.len(), components.len());
    for (index, (block, component)) in blocks.iter().zip(components).enumerate() {
        for field in ["id", "title", "content"] {
            assert_eq!(block[field], component[field]);
        }
        assert_eq!(component["recommended"], index < 6);
        assert_eq!(block["enabled"], component["recommended"]);
    }
}

#[tokio::test]
async fn profile_modes_update_projection_and_sandbox_is_ephemeral() {
    let f = Fixture::new().await;
    let asset = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"AQID"}))
        .await;
    let p1 = f
        .cmd(json!({"type":"put_player_profile","value":{"name":"旧身份","isDefault":true}}))
        .await;
    let profile=f.cmd(json!({"type":"put_player_profile","value":{"name":"小北","note":"来自北方","appearance":"黑发",
        "avatarAssetId":asset["id"],"referenceAssetId":asset["id"],"isDefault":true}})).await;
    assert_eq!(
        f.q(json!({"type":"get_resource","kind":"player_profile","id":p1["id"]}))
            .await["isDefault"],
        false
    );
    let actor = f
        .cmd(json!({"type":"put_character","value":{"name":"值日生"}}))
        .await;
    let quick = f
        .cmd(json!({"type":"create_session","protagonistCharacterId":actor["id"]}))
        .await;
    assert_eq!(quick["playerName"], "小北");
    assert_eq!(quick["scenarioSnapshot"]["cast"][0], actor);
    assert_eq!(f.story(&quick).await, json!([]));
    assert_eq!(f.cmd(json!({"type":"append_message","sessionId":quick["id"],"role":"character","content":"你好"})).await["speakerName"],"值日生");
    let scenario = json!({"title":"临时排演","openings":["{{user}}见到了{{char}}"],"leadCharacterId":"b",
        "cast":[{"id":"a","name":"甲"},{"id":"b","name":"乙"}],
        "defaultPlayerPreset":{"name":"小白","note":"剧本背景","appearance":"白发","fixed":true},
        "style":{"name":"剧本风格","instructions":"原文"}});
    let sandbox = f
        .cmd(json!({"type":"create_session","inlineScenario":scenario,"sandbox":true}))
        .await;
    let sid = &sandbox["id"];
    assert_eq!(sandbox["playerName"], "小白");
    assert_eq!(f.story(&sandbox).await[0]["content"], "小白见到了乙");
    let sessions = f.q(json!({"type":"list_sessions"})).await;
    assert_eq!(sessions.as_array().unwrap().len(), 1);
    assert_eq!(sessions[0]["id"], quick["id"]);
    assert_eq!(
        f.q(json!({"type":"search","text":"临时排演"})).await,
        json!([])
    );
    let merged=f.cmd(json!({"type":"update_session","sessionId":sid,"playerProfileId":profile["id"],
        "playerOverrideMode":"merge_identity","styleId":"builtin-grounded-narrative",
        "epistemicMode":"omniscient","enableAgentTools":true,"autoExtractMemory":true,"enableDirector":true,"autoIllustrate":true})).await;
    assert_eq!(merged["playerNote"], "剧本背景");
    assert_eq!(merged["playerName"], "小北");
    assert_eq!(merged["playerAvatarAssetId"], asset["id"]);
    assert_eq!(merged["playerReferenceAssetId"], asset["id"]);
    assert_eq!(merged["styleOverride"]["id"], "builtin-grounded-narrative");
    for key in [
        "enableAgentTools",
        "autoExtractMemory",
        "enableDirector",
        "autoIllustrate",
    ] {
        assert_eq!(merged[key], true);
    }
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    let player = &state["entities"][2];
    assert_eq!(player["kind"], "player");
    assert_eq!(player["name"], "小北");
    assert_eq!(player["description"], "剧本背景\n黑发");
    let custom=f.cmd(json!({"type":"update_session","sessionId":sid,"styleId":"","playerOverrideMode":"custom_profile","playerProfileId":profile["id"]})).await;
    assert_eq!(custom["playerNote"], "来自北方");
    assert!(custom["styleOverride"].is_null());
    assert_eq!(custom["scenarioSnapshot"]["style"]["instructions"], "原文");
    let manual=f.cmd(json!({"type":"update_session","sessionId":sid,"playerOverrideMode":"custom_profile","playerCustomName":"小雨","playerCustomNote":"转校生","playerCustomAppearance":"短发"})).await;
    assert_eq!(manual["playerName"], "小雨");
    assert_eq!(manual["playerAppearance"], "短发");
    assert_eq!(f.story(&sandbox).await[0]["content"], "小白见到了乙");
    f.cmd(json!({"type":"delete_session","sessionId":sid}))
        .await;
    assert_eq!(f.q(json!({"type":"list_trash"})).await, json!([]));
    assert_eq!(
        f.q(json!({"type":"list_scenarios"}))
            .await
            .as_array()
            .unwrap()
            .len(),
        1
    );
    let db = Connection::open(f.dir.join("stage.sqlite")).unwrap();
    assert!(
        !db.prepare("SELECT 1 FROM sessions WHERE id=?")
            .unwrap()
            .exists([sid.as_str().unwrap()])
            .unwrap()
    );
}

#[tokio::test]
async fn scenario_upgrade_requires_a_live_unambiguous_match() {
    let f = Fixture::new().await;
    let path = f.dir.join("copies.vela");
    let draft = json!({"workId":"copies","title":"新版本","version":"2","openings":["开始"]});
    f.cmd(json!({"type":"export_scenario_package","scenario":draft,"outputPath":path}))
        .await;
    let inspect = json!({"type":"inspect_scenario_package","path":path});
    let upgrade = json!({"type":"import_scenario_package","path":path,"mode":"upgrade"});
    let targeted = |key: &Value| {
        let mut cmd = upgrade.clone();
        cmd["targetScenarioId"] = key.clone();
        cmd
    };
    let first = f
        .cmd(
            json!({"type":"put_scenario","value":{"workId":"copies","title":"初稿","version":"1"}}),
        )
        .await;
    let second = f.cmd(json!({"type":"import_scenario_package","path":path,"mode":"copy","targetScenarioId":first["id"]})).await;
    assert_ne!(first["id"], second["id"]);
    // A second write advances updated_at even if both copies were created within 1 ms.
    let second = f.cmd(json!({"type":"put_scenario","value":second})).await;
    let preview = f.q(inspect.clone()).await;
    let matches = preview["existingMatches"].as_array().unwrap();
    assert_eq!(matches.len(), 2);
    assert_eq!(preview["existingScenarioId"], second["id"]);
    assert_eq!(preview["existingTitle"], matches[0]["title"]);
    assert_eq!(preview["existingVersion"], matches[0]["version"]);
    assert_eq!(matches[1]["scenarioId"], first["id"]);
    assert!(matches[0]["updatedAt"].as_i64().unwrap() > matches[1]["updatedAt"].as_i64().unwrap());
    let rejected = f.request("command", upgrade.clone()).await;
    assert!(
        rejected["error"]["message"]
            .as_str()
            .unwrap()
            .contains("targetScenarioId")
    );
    for id in ["missing", "builtin-sample"] {
        assert_eq!(
            f.request("command", targeted(&json!(id))).await["error"]["code"],
            "input.invalid"
        );
    }
    assert_eq!(f.q(inspect.clone()).await, preview);
    let changed = f.cmd(targeted(&first["id"])).await;
    assert_eq!(changed["id"], first["id"]);
    assert_eq!(changed["version"], "2");
    assert_eq!(
        f.q(json!({"type":"get_resource","kind":"scenario","id":second["id"]}))
            .await,
        second
    );
    f.cmd(json!({"type":"delete_resource","kind":"scenario","id":first["id"]}))
        .await;
    assert_eq!(
        f.request("command", targeted(&first["id"])).await["error"]["code"],
        "input.invalid"
    );
    assert_eq!(
        f.q(inspect).await["existingMatches"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    assert_eq!(f.cmd(upgrade).await["id"], second["id"]);
}

#[tokio::test]
async fn draft_export_atomic_import_upgrade_and_snapshot_survive_purge() {
    let f = Fixture::new().await;
    let png = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"AQID"}))
        .await;
    let ui = f
        .cmd(json!({"type":"upload_asset","mimeType":"text/html","base64":"PGI+"}))
        .await;
    let saved=f.cmd(json!({"type":"put_scenario","value":{"title":"初稿","world":{"name":"原世界"},
        "cast":[{"name":"甲","voice":{"ttsProfileId":"local"}},{"name":"乙","appearance":{"avatarAssetId":png["id"]}}],
        "openings":["第一幕"],"skills":[{"name":"规则","instructions":"正文"}],"style":{"name":"风格","instructions":"克制"},
        "defaultPlayerPreset":{"name":"我","referenceAssetId":png["id"]},"coverAssetId":png["id"],
        "uiBundleAssetId":ui["id"],"trackers":[{"key":"hp","initialValue":3}]}})).await;
    assert_eq!(saved["workId"], saved["id"]);
    assert_eq!(saved["version"], "1.0.0");
    assert_eq!(saved["leadCharacterId"], saved["cast"][0]["id"]);
    let mut draft = saved.clone();
    draft["title"] = json!("未保存");
    let path = f.dir.join("draft.vela");
    let export =
        |s: &Value| json!({"type":"export_scenario_package","scenario":s,"outputPath":path});
    let mut ambiguous = export(&draft);
    ambiguous["scenarioId"] = saved["id"].clone();
    assert!(f.request("command", ambiguous).await["error"].is_object());
    let pack = f.cmd(export(&draft)).await;
    assert_eq!(pack["assetCount"], 2);
    let dest = Fixture::new().await;
    let inspect = json!({"type":"inspect_scenario_package","path":path});
    assert_eq!(dest.q(inspect.clone()).await["title"], "未保存");
    let upgrade = json!({"type":"import_scenario_package","path":path,"mode":"upgrade"});
    assert!(dest.request("command", upgrade.clone()).await["error"].is_object());
    assert!(
        dest.request("query", json!({"type":"asset_info","assetId":png["id"]}))
            .await["error"]
            .is_object()
    );
    let copy = json!({"type":"import_scenario_package","path":path,"mode":"copy"});
    let result = dest.cmd(copy.clone()).await;
    assert!(result["cast"][0]["voice"]["ttsProfileId"].is_null());
    assert!(result["style"].is_object());
    let key = &result["id"];
    let old = dest
        .cmd(json!({"type":"create_session","scenarioId":key}))
        .await;
    assert_eq!(dest.q(inspect.clone()).await["existingScenarioId"], *key);
    draft["version"] = json!("1.1.0");
    draft["cast"][0]["name"] = json!("新角色");
    draft["trackers"] = json!([]);
    f.cmd(export(&draft)).await;
    let changed = dest.cmd(upgrade).await;
    assert_eq!(changed["id"], *key);
    let again = dest.cmd(copy).await;
    assert_ne!(again["id"], *key);
    assert_eq!(changed["version"], "1.1.0");
    let fresh = dest
        .cmd(json!({"type":"create_session","scenarioId":key}))
        .await;
    assert_eq!(dest.story(&fresh).await[0]["speakerName"], "新角色");
    dest.cmd(json!({"type":"delete_session","sessionId":fresh["id"]}))
        .await;
    dest.cmd(json!({"type":"bulk_delete_resources","kind":"scenario","ids":[key,again["id"]]}))
        .await;
    assert_eq!(dest.cmd(json!({"type":"purge_trash"})).await, 3);
    assert_eq!(dest.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
    let state = dest
        .q(json!({"type":"stage_state","sessionId":old["id"]}))
        .await;
    assert_eq!(state["trackers"][0]["value"], 3);
    assert_eq!(state["uiBundleAssetId"], ui["id"]);
    assert_eq!(dest.cmd(json!({"type":"append_message","sessionId":old["id"],"role":"character","content":"再见"})).await["speakerName"],"甲");
    dest.cmd(json!({"type":"delete_session","sessionId":old["id"]}))
        .await;
    assert_eq!(dest.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
    dest.cmd(json!({"type":"purge_trash","kind":"session"}))
        .await;
    assert_eq!(dest.cmd(json!({"type":"garbage_collect_assets"})).await, 2);
}

#[tokio::test]
async fn trash_restoration_default_uniqueness_expiry_and_gc() {
    let mut f = Fixture::new().await;
    let asset = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"AgE=","cache":true}))
        .await;
    let p=f.cmd(json!({"type":"put_player_profile","value":{"name":"玩家","isDefault":true,"avatarAssetId":asset["id"]}})).await;
    let s=f.cmd(json!({"type":"create_session","inlineScenario":{"title":"待恢复","openings":["正文"]}})).await;
    f.cmd(json!({"type":"delete_resource","kind":"player_profile","id":p["id"]}))
        .await;
    f.cmd(json!({"type":"delete_session","sessionId":s["id"]}))
        .await;
    assert_eq!(f.q(json!({"type":"list_sessions"})).await, json!([]));
    assert_eq!(f.q(json!({"type":"list_player_profiles"})).await, json!([]));
    let trash = f.q(json!({"type":"list_trash"})).await;
    assert_eq!(trash.as_array().unwrap().len(), 2);
    for row in trash.as_array().unwrap() {
        let start = row["deletedAt"].as_i64().unwrap();
        assert!((start - storage::now() / 1000).abs() < 5);
        assert_eq!(row["expiresAt"], start + 30 * 86400);
    }
    assert_eq!(f.cmd(json!({"type":"clear_cache"})).await, 0);
    f.cmd(json!({"type":"put_player_profile","value":{"name":"新身份","isDefault":true}}))
        .await;
    for row in trash.as_array().unwrap() {
        f.cmd(json!({"type":"restore_trash","kind":row["kind"],"id":row["id"]}))
            .await;
    }
    assert_eq!(
        f.q(json!({"type":"get_resource","kind":"player_profile","id":p["id"]}))
            .await["isDefault"],
        false
    );
    assert_eq!(f.story(&s).await[0]["content"], "正文");
    f.cmd(json!({"type":"delete_session","sessionId":s["id"]}))
        .await;
    f.cmd(json!({"type":"delete_resource","kind":"player_profile","id":p["id"]}))
        .await;
    let other = f
        .cmd(json!({"type":"put_skill","value":{"name":"保留"}}))
        .await;
    f.cmd(json!({"type":"delete_resource","kind":"skill","id":other["id"]}))
        .await;
    let path = f.dir.join("stage.sqlite");
    f.engine = Engine::open(":memory:".into()).await.unwrap();
    {
        let db = Connection::open(&path).unwrap();
        for table in ["sessions", "player_profiles"] {
            db.execute(&format!("UPDATE {table} SET deleted_at=unixepoch()-30*86400-60 WHERE deleted_at IS NOT NULL"),[]).unwrap();
        }
    }
    f.engine = Engine::open(path.to_string_lossy().into()).await.unwrap();
    let trash = f.q(json!({"type":"list_trash"})).await;
    assert_eq!(trash.as_array().unwrap().len(), 1);
    assert_eq!(trash[0]["kind"], "skill");
    assert_eq!(
        f.q(json!({"type":"asset_info","assetId":asset["id"]}))
            .await["byteLength"],
        2
    );
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 1);
    assert_eq!(f.cmd(json!({"type":"purge_trash"})).await, 1);
    assert_eq!(
        f.q(json!({"type":"list_player_profiles"})).await[0]["name"],
        "新身份"
    );
}

#[tokio::test]
async fn health_checks_are_static_and_path_specific() {
    let f = Fixture::new().await;
    let db = Connection::open(f.dir.join("stage.sqlite")).unwrap();
    db.execute(
        "INSERT INTO assets VALUES('oversize','text/html',zeroblob(4194305),0,0)",
        [],
    )
    .unwrap();
    let query = json!({"type":"check_scenario_health","scenario":{
        "title":" ","openings":[" "],"cast":[{"name":"甲","profile":"{{user"},{"name":"甲"}],
        "leadCharacterId":"missing","uiBundleAssetId":"oversize","coverAssetId":"missing",
        "world":{"premise":"{{bad}}"},"skills":[{"name":"","instructions":" "}],
        "style":{"axes":[{"label":"视角","selected":"ok","options":[
            {"id":"ok","label":"有效","content":"{{user}}","anchor":"{{char}}"},
            {"id":"bad","label":"无效","content":"{{other}}","anchor":"{{user"}
        ]}]},
        "trackers":[{"key":"hp","min":10,"max":1},{"key":"hp","kind":"enum","options":[]}]
    }});
    let issues = f.q(query.clone()).await;
    assert_eq!(issues, f.q(query).await);
    let paths: Vec<_> = issues
        .as_array()
        .unwrap()
        .iter()
        .map(|v| v["path"].as_str().unwrap())
        .collect();
    for path in [
        "title",
        "openings",
        "cast[0].profile",
        "cast[1].name",
        "leadCharacterId",
        "uiBundleAssetId",
        "coverAssetId",
        "world.premise",
        "skills[0].name",
        "skills[0].instructions",
        "style.axes[0].options[1].content",
        "style.axes[0].options[1].anchor",
        "trackers[0].min",
        "trackers[1].key",
        "trackers[1].options",
    ] {
        assert!(paths.contains(&path), "{path} missing from {issues}");
    }
    assert!(
        !paths
            .iter()
            .any(|p| p.starts_with("style.axes[0].options[0]"))
    );
    assert_eq!(f.q(json!({"type":"list_dev_logs"})).await, json!([]));
}

#[tokio::test]
async fn top_ten_counts_shared_assets_once_per_owner_and_uses_utf8_bytes() {
    let f = Fixture::new().await;
    let asset = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"AQID"}))
        .await;
    let saved=f.cmd(json!({"type":"put_scenario","value":{"title":"统计","coverAssetId":asset["id"],"cast":[{"name":"甲","appearance":{"avatarAssetId":asset["id"],"referenceAssetId":asset["id"]}}]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","scenarioId":saved["id"]}))
        .await;
    f.cmd(json!({"type":"append_message","role":"user","sessionId":s["id"],"content":"你好"}))
        .await;
    for i in 0..12 {
        f.cmd(json!({"type":"put_scenario","value":{"title":format!("短剧{i}")}}))
            .await;
    }
    let stats = f.q(json!({"type":"storage_stats"})).await;
    let top = stats["topConsumers"].as_array().unwrap();
    assert_eq!(top.len(), 10);
    assert!(
        top.windows(2)
            .all(|w| w[0]["byteLength"].as_i64() >= w[1]["byteLength"].as_i64())
    );
    let db = Connection::open(f.dir.join("stage.sqlite")).unwrap();
    for (table, key, extra) in [("sessions", &s["id"], 9), ("scenarios", &saved["id"], 3)] {
        let bytes: i64 = db
            .query_row(
                &format!("SELECT length(CAST(data AS BLOB)) FROM {table} WHERE id=?"),
                [key.as_str().unwrap()],
                |r| r.get(0),
            )
            .unwrap();
        let owner = top.iter().find(|v| v["id"] == *key).unwrap();
        assert_eq!(owner["byteLength"], bytes + extra);
    }
}

#[tokio::test]
async fn diagnostic_snapshot_exposes_only_safe_provider_metadata_and_scrubs_crashes() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"演示模型","baseUrl":"http://localhost:8888","model":"internal-model","secretRef":"internal-ref",
        "extraHeaders":{"Authorization":"Bearer private-header"},"extraBodyJson":"{\"key\":\"private-body\"}"}})).await;
    std::fs::write(
        f.dir.join("last-crash.log"),
        "test crash\nAuthorization: Bearer plain-secret\npassword=raw-password",
    )
    .unwrap();
    f.cmd(json!({"type":"garbage_collect_assets"})).await;
    let snap = f.q(json!({"type":"diagnostics_snapshot"})).await;
    assert_eq!(snap["safeMode"], true);
    assert_eq!(snap["schemaVersion"], 9);
    assert_eq!(snap["activeTasks"], json!([]));
    assert!(!snap["recentLogs"].as_array().unwrap().is_empty());
    assert!(
        snap["lastCrashLog"]
            .as_str()
            .unwrap()
            .contains("test crash")
    );
    assert!(
        snap["providerSummary"]
            .as_array()
            .unwrap()
            .contains(&json!({"name":"演示模型","kind":"llm","enabled":true}))
    );
    for secret in [
        "internal-ref",
        "private-header",
        "private-body",
        "internal-model",
        "localhost",
        "plain-secret",
        "raw-password",
    ] {
        assert!(!snap.to_string().contains(secret));
    }
}

#[tokio::test]
async fn mode_changes_use_the_frozen_profile_and_preserve_custom_fields() {
    let f = Fixture::new().await;
    let a = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"AQID"}))
        .await;
    let p=f.cmd(json!({"type":"put_player_profile","value":{"name":"小秋","note":"来自海边","appearance":"短发","avatarAssetId":a["id"],"referenceAssetId":a["id"]}})).await;
    let s=f.cmd(json!({"type":"create_session","inlineScenario":{"defaultPlayerPreset":{"name":"夏","note":"剧本背景"}},
        "playerProfileId":p["id"],"playerOverrideMode":"merge_identity","playerCustomName":"秋","playerCustomAppearance":"长发"})).await;
    let sid = &s["id"];
    assert_eq!(s["playerNote"], "剧本背景");
    assert_eq!(s["playerProfileSnapshot"]["appearance"], "短发");
    f.cmd(json!({"type":"delete_resource","kind":"player_profile","id":p["id"]}))
        .await;
    f.cmd(json!({"type":"purge_trash","kind":"player_profile"}))
        .await;
    let custom = f
        .cmd(json!({"type":"update_session","sessionId":sid,"playerOverrideMode":"custom_profile"}))
        .await;
    assert_eq!(custom["playerNote"], "来自海边");
    assert_eq!(custom["playerAppearance"], "长发");
    f.cmd(json!({"type":"update_session","sessionId":sid,"playerOverrideMode":"merge_identity","playerCustomNote":"手填"})).await;
    let again=f.cmd(json!({"type":"update_session","sessionId":sid,"playerOverrideMode":"custom_profile","playerProfileId":p["id"]})).await;
    assert_eq!(again["playerName"], "秋");
    assert_eq!(again["playerNote"], "手填");
    assert_eq!(again["playerAppearance"], "长发");
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"秋"}))
        .await;
    f.cmd(json!({"type":"update_session","sessionId":sid,"playerProfileId":""}))
        .await;
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
    let loaded = f
        .cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(loaded["playerReferenceAssetId"], a["id"]);
    assert_eq!(loaded["playerAvatarAssetId"], a["id"]);
}

#[tokio::test]
async fn backup_and_reopen_remove_only_sandbox_content() {
    let mut f = Fixture::new().await;
    let mut assets = vec![];
    for data in ["AQID", "BAUG", "BwgJ"] {
        assets.push(
            f.cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":data}))
                .await["id"]
                .clone(),
        );
    }
    f.cmd(json!({"type":"create_session","inlineScenario":{"coverAssetId":assets[1]}}))
        .await;
    let sandbox=f.cmd(json!({"type":"create_session","sandbox":true,"inlineScenario":{"coverAssetId":assets[0],"cast":[{"name":"甲","appearance":{"avatarAssetId":assets[1]}}],"openings":["试演独有正文"]}})).await;
    let exclusive = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"CgsM"}))
        .await;
    let deleted = f.cmd(json!({"type":"create_session","sandbox":true,"inlineScenario":{
        "coverAssetId":exclusive["id"],"cast":[{"name":"乙","appearance":{"avatarAssetId":assets[1]}}]
    }})).await;
    f.cmd(json!({"type":"delete_session","sessionId":deleted["id"]}))
        .await;
    let check_assets = |db: &Connection| {
        assert!(storage::assets::info(db, exclusive["id"].as_str().unwrap()).is_err());
        assert!(storage::assets::info(db, assets[1].as_str().unwrap()).is_ok());
    };
    check_assets(&Connection::open(f.dir.join("stage.sqlite")).unwrap());
    let check = |db: Connection| {
        check_assets(&db);
        assert_eq!(
            db.query_row("SELECT count(*) FROM sessions WHERE sandbox=1", [], |r| r
                .get::<_, i64>(
                0
            ))
            .unwrap(),
            0
        );
        assert_eq!(
            db.query_row("SELECT count(*) FROM sessions", [], |r| r.get::<_, i64>(0))
                .unwrap(),
            1
        );
        assert!(
            !db.prepare("PRAGMA foreign_key_check")
                .unwrap()
                .exists([])
                .unwrap()
        );
        for (i, id) in assets.iter().enumerate() {
            assert_eq!(
                storage::assets::info(&db, id.as_str().unwrap()).is_ok(),
                i != 0
            );
        }
    };
    let path = f.dir.join("backup.db");
    f.cmd(json!({"type":"backup","path":path})).await;
    check(Connection::open(path).unwrap());
    assert_eq!(f.story(&sandbox).await[0]["content"], "试演独有正文");
    let live = f.dir.join("stage.sqlite");
    f.engine = Engine::open(":memory:".into()).await.unwrap();
    f.engine = Engine::open(live.to_string_lossy().into()).await.unwrap();
    check(Connection::open(live).unwrap());
}

#[tokio::test]
async fn invalid_openings_and_unrelated_work_cannot_replace_a_scenario() {
    let f = Fixture::new().await;
    let base=f.cmd(json!({"type":"put_scenario","value":{"title":"保留原稿","workId":"book","openings":["初稿"]}})).await;
    for (world, path) in [
        (json!({"calendar":{"hour":24}}), "world.calendar.hour"),
        (
            json!({"seedThreads":[{"title":"约定","ownerEntityId":"失踪"}]}),
            "world.seedThreads[0].ownerEntityId",
        ),
        (
            json!({"seedThreads":[{"title":"约定","involvedEntityIds":["失踪"]}]}),
            "world.seedThreads[0].involvedEntityIds[0]",
        ),
        (json!({}), ""),
    ] {
        let draft = json!({"workId":if path.is_empty() {"other"} else {"book"},"title":"新稿","openings":["开幕"],"world":world});
        if !path.is_empty() {
            let issues = f
                .q(json!({"type":"check_scenario_health","scenario":draft}))
                .await;
            assert!(
                issues
                    .as_array()
                    .unwrap()
                    .iter()
                    .any(|v| v["severity"] == "error" && v["path"] == path),
                "{issues}"
            );
        }
        let pack=f.cmd(json!({"type":"export_scenario_package","scenario":draft,"outputPath":f.dir.join("work.vela")})).await;
        let err = f
            .request(
                "command",
                json!({"type":"import_scenario_package","path":pack["path"],"mode":"upgrade"}),
            )
            .await;
        assert!(!err["error"].is_null(), "{err}");
        assert_eq!(
            f.q(json!({"type":"get_resource","kind":"scenario","id":base["id"]}))
                .await,
            base
        );
    }
}

#[tokio::test]
async fn player_seed_aliases_follow_the_session_identity() {
    let f = Fixture::new().await;
    let profile = f
        .cmd(json!({"type":"put_player_profile","value":{"name":"小林","isDefault":true}}))
        .await;
    for owner in ["我", "{{user}}"] {
        let draft = json!({"workId":"book","title":"开学","openings":["早安"],"world":{
            "name":"校园","seedFacts":[{"subject":"player","predicate":"location","value":"教室"}],
            "seedThreads":[{"title":"报道","ownerEntityId":owner,"involvedEntityIds":["{{user}}"]}]
        }});
        let issues = f
            .q(json!({"type":"check_scenario_health","scenario":draft}))
            .await;
        assert!(
            !issues
                .as_array()
                .unwrap()
                .iter()
                .any(|v| v["severity"] == "error"),
            "{issues}"
        );
        let pack=f.cmd(json!({"type":"export_scenario_package","scenario":draft,"outputPath":f.dir.join("work.vela")})).await;
        let copy = f
            .cmd(json!({"type":"import_scenario_package","path":pack["path"],"mode":"copy"}))
            .await;
        let key = &copy["id"];
        let upgraded = f
            .cmd(json!({"type":"import_scenario_package","path":pack["path"],"mode":"upgrade","targetScenarioId":key}))
            .await;
        assert_eq!(upgraded["id"], *key);
        for mode in ["scenario_preset", "merge_identity", "custom_profile"] {
            let mut cmd =
                json!({"type":"create_session","scenarioId":key,"playerOverrideMode":mode});
            if mode != "scenario_preset" {
                cmd["playerProfileId"] = profile["id"].clone();
            }
            let session = f.cmd(cmd).await;
            let state = f
                .q(json!({"type":"stage_state","sessionId":session["id"]}))
                .await;
            let player = &state["entities"][0];
            assert_eq!(player["kind"], "player");
            assert_eq!(player["name"], "小林");
            assert!(player["id"].is_string());
            assert_eq!(state["claims"][0]["subjectEntityId"], player["id"]);
            assert_eq!(state["threads"][0]["ownerEntityId"], player["id"]);
            assert_eq!(
                state["threads"][0]["involvedEntityIds"],
                json!([player["id"]])
            );
        }
    }
}

#[tokio::test]
async fn plugin_kv_namespaces_tombstones_and_branch_snapshots() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let put = |value| json!({"type":"put_plugin_kv","sessionId":sid,"pluginId":"p","key":"k","value":value});
    let list = json!({"type":"list_plugin_kv","pluginId":"p","sessionId":sid});
    let global = json!({"type":"list_plugin_kv","pluginId":"p"});
    assert_eq!(
        f.request("command", put(1)).await["error"]["code"],
        "safe_mode.blocked"
    );
    assert_eq!(
        f.request("query", list.clone()).await["error"]["code"],
        "safe_mode.blocked"
    );
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let too_big =
        json!({"type":"put_plugin_kv","pluginId":"p","key":"x","value":"x".repeat(256*1024)});
    assert_eq!(
        f.request("command", too_big).await["error"]["code"],
        "input.invalid"
    );
    f.cmd(json!({"type":"put_plugin_kv","pluginId":"p","key":"k","value":null}))
        .await;
    f.cmd(put(1)).await;
    assert_eq!(f.q(global.clone()).await, json!({"k":null}));
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"another","sessionId":sid}))
            .await,
        json!({})
    );
    let root = f.story(&s).await[0].clone();
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"第一幕"}))
        .await;
    let append = json!({"type":"send_message","sessionId":sid,"content":"后来","skipReply":true});
    let node = f.cmd(append.clone()).await;
    assert_eq!(f.q(list.clone()).await, json!({"k":1}));
    f.cmd(json!({"type":"delete_plugin_kv","pluginId":"p","sessionId":sid,"key":"k"}))
        .await;
    f.cmd(append.clone()).await;
    assert_eq!(f.q(list.clone()).await, json!({}));
    f.cmd(json!({"type":"fork_branch","sessionId":sid,"nodeId":root["id"],"name":"侧线"}))
        .await;
    f.cmd(append).await;
    f.cmd(put(2)).await;
    assert_eq!(f.q(list.clone()).await, json!({"k":2}));
    f.cmd(json!({"type":"switch_branch","sessionId":sid,"refId":s["activeBranchRefId"]}))
        .await;
    assert_eq!(f.q(list.clone()).await, json!({}));
    f.cmd(json!({"type":"delete_from_node","sessionId":sid,"nodeId":node["id"]}))
        .await;
    assert_eq!(f.q(list.clone()).await, json!({"k":1}));
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(f.q(list.clone()).await, json!({"k":1}));
    let path = f.dir.join("plugins.db");
    f.cmd(json!({"type":"backup","path":path})).await;
    f.cmd(json!({"type":"delete_plugin_kv","pluginId":"p","key":"k"}))
        .await;
    f.cmd(put(3)).await;
    f.cmd(json!({"type":"restore","path":path})).await;
    assert_eq!(f.q(list).await, json!({"k":1}));
    assert_eq!(f.q(global).await, json!({"k":null}));
    let sandbox = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"sandbox":true}))
        .await;
    f.cmd(json!({"type":"put_plugin_kv","pluginId":"temp","key":"k","value":1,"sessionId":sandbox["id"]})).await;
    f.cmd(json!({"type":"delete_session","sessionId":sandbox["id"]}))
        .await;
    let db = Connection::open(f.dir.join("stage.sqlite")).unwrap();
    assert_eq!(
        db.query_row(
            "SELECT count(*) FROM commit_plugin_kv WHERE plugin_id='temp'",
            [],
            |r| r.get::<_, i64>(0)
        )
        .unwrap(),
        0
    );
}

#[tokio::test]
async fn three_way_undo_restores_exact_snapshots_and_caps_history() {
    let f = Fixture::new().await;
    let logs = json!({"type":"list_change_logs"});
    assert_eq!(f.q(logs.clone()).await, json!([]));
    let put = |name: &str| json!({"type":"put_character","value":{"id":"actor","name":name}});
    let initial = f.cmd(put("初稿")).await;
    f.cmd(put("修订")).await;
    let history = f.q(logs.clone()).await;
    let undo = |i: usize| json!({"type":"undo_change_log","id":history[i]["id"]});
    f.cmd(put("更新")).await;
    let get = json!({"type":"get_resource","kind":"character","id":"actor"});
    assert_eq!(
        f.request("command", undo(0)).await["error"]["code"],
        "undo.conflict"
    );
    assert_eq!(f.q(get.clone()).await["name"], "更新");
    f.cmd(json!({"type":"undo_change_log","id":history[0]["id"],"force":true}))
        .await;
    assert_eq!(f.q(get).await, initial);
    f.cmd(undo(1)).await;
    assert_eq!(f.q(json!({"type":"list_trash"})).await[0]["id"], "actor");
    for (i, kind) in [
        "scenario",
        "world",
        "narrative_style",
        "skill",
        "player_profile",
    ]
    .iter()
    .enumerate()
    {
        let mut item = if *kind == "scenario" {
            json!({"title":"旧"})
        } else {
            json!({"name":"旧"})
        };
        let cmd = format!("put_{kind}");
        item["id"] = json!(format!("id-{i}"));
        let old = f.cmd(json!({"type":cmd,"value":item})).await;
        item[if *kind == "scenario" { "title" } else { "name" }] = json!("新");
        f.cmd(json!({"type":cmd,"value":item})).await;
        let last = f.q(json!({"type":"list_change_logs","limit":1})).await;
        assert_eq!(last.as_array().unwrap().len(), 1);
        assert_eq!(last[0]["kind"], *kind);
        f.cmd(json!({"type":"undo_change_log","id":last[0]["id"]}))
            .await;
        assert_eq!(
            f.q(json!({"type":"get_resource","kind":kind,"id":item["id"]}))
                .await,
            old
        );
    }
    for i in 0..105 {
        f.cmd(json!({"type":"put_skill","value":{"id":"rotate","name":format!("轮次{i}")}}))
            .await;
    }
    let history = f.q(logs).await;
    assert_eq!(history.as_array().unwrap().len(), 100);
    assert_eq!(history[0]["summary"], "轮次104");
    assert_eq!(history[99]["summary"], "轮次5");
}

#[tokio::test]
async fn undo_upgrade_guards_old_assets_until_restore() {
    let f = Fixture::new().await;
    let scenario = f.q(json!({"type":"list_scenarios"})).await[0].clone();
    let mut updated = scenario.clone();
    updated["title"] = json!("第二版");
    updated["uiBundleAssetId"] = serde_json::Value::Null;
    let data = f
        .cmd(json!({"type":"export_scenario_package","outputPath":f.dir.join("work.vela"),"scenario":updated}))
        .await;
    f.cmd(json!({"type":"import_scenario_package","path":data["path"],"mode":"upgrade"}))
        .await;
    let log = f.q(json!({"type":"list_change_logs"})).await;
    assert_eq!(log[0]["source"], "upgrade");
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
    f.cmd(json!({"type":"undo_change_log","id":log[0]["id"]}))
        .await;
    assert_eq!(
        f.q(json!({"type":"get_resource","kind":"scenario","id":scenario["id"]}))
            .await,
        scenario
    );
    f.cmd(json!({"type":"export_scenario_package","outputPath":f.dir.join("work.vela"),"scenarioId":scenario["id"]}))
        .await;
}

#[tokio::test]
async fn plugin_lifecycle_forces_opt_in_and_rolls_back_whole_groups() {
    let f = Fixture::new().await;
    let mut pack = json!({"format":"velaria-plugin-v2","pluginId":"org.test","name":"Demo","version":"1.0.0",
        "extension":{"id":"panel","enabled":true,"entryHtml":"<main/>","devDir":"/secret"},
        "hooks":[{"id":"one","transport":"script","enabled":true,"script":"e=>({})"}]});
    let import = |p: &Value| f.plugin_import(p);
    let toggle =
        |enabled: bool| json!({"type":"toggle_plugin","pluginId":"org.test","enabled":enabled});
    let summary = f.cmd(import(&pack)).await;
    assert_eq!(summary["enabled"], false);
    assert_eq!(summary["pluginId"], "org.test");
    assert_eq!(
        f.request("command", toggle(true)).await["error"]["code"],
        "safe_mode.blocked"
    );
    assert_eq!(
        f.request(
            "command",
            json!({"type":"check_plugin_update","pluginId":"org.test"})
        )
        .await["error"]["code"],
        "safe_mode.blocked"
    );
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    f.cmd(toggle(true)).await;
    assert_eq!(
        f.q(json!({"type":"list_lifecycle_hooks"})).await[0]["enabled"],
        true
    );
    assert_eq!(
        f.q(json!({"type":"list_extensions"})).await[0]["enabled"],
        true
    );
    let peek = f
        .q(json!({"type":"inspect_plugin_package","path":import(&pack)["path"]}))
        .await;
    assert_eq!(peek["existingVersion"], "1.0.0");
    assert_eq!(peek["hookCount"], 1);
    let mut other = pack.clone();
    other["pluginId"] = json!("another");
    other["extension"] = Value::Null;
    assert!(f.request("command", import(&other)).await["error"].is_object());
    pack["version"] = json!("2.0.0");
    pack["hooks"][0]["id"] = json!("two");
    let upgrade = f.cmd(import(&pack)).await;
    assert_eq!(upgrade["version"], "2.0.0");
    assert_eq!(upgrade["enabled"], true);
    assert_eq!(
        f.q(json!({"type":"list_lifecycle_hooks"})).await[0]["enabled"],
        false
    );
    let list = json!({"type":"list_plugins"});
    let next = f.q(list.clone()).await;
    assert_eq!(next[0]["hookIds"], json!(["two"]));
    assert!(next[0]["devDir"].is_null());
    let log = f.q(json!({"type":"list_change_logs"})).await[0].clone();
    f.cmd(json!({"type":"undo_change_log","id":log["id"]}))
        .await;
    assert_eq!(f.q(list.clone()).await[0]["hookIds"], json!(["one"]));
    let card = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"YWJj"}))
        .await;
    f.cmd(json!({"type":"put_plugin_kv","pluginId":"org.test","key":"k","value":{"cardAssetId":card["id"]}}))
        .await;
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
    f.cmd(json!({"type":"uninstall_plugin","pluginId":"org.test","clearKv":true}))
        .await;
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 1);
    assert_eq!(f.q(list.clone()).await, json!([]));
    assert_eq!(
        f.q(json!({"type":"list_plugin_kv","pluginId":"org.test"}))
            .await,
        json!({})
    );
    let log = f.q(json!({"type":"list_change_logs"})).await[0].clone();
    f.cmd(json!({"type":"undo_change_log","id":log["id"]}))
        .await;
    assert_eq!(f.q(list.clone()).await[0]["enabled"], true);
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":true}}))
        .await;
    assert_eq!(f.cmd(import(&pack)).await["enabled"], false);
    f.cmd(toggle(false)).await;
    assert_eq!(f.q(list).await[0]["enabled"], false);
}

#[tokio::test]
async fn partial_plugin_is_active_and_last_hook_removes_metadata() {
    let f = Fixture::new().await;
    let pack = json!({"format":"velaria-plugin-v2","pluginId":"sample","name":"test",
        "hooks":[{"id":"first","transport":"script","script":"e=>({})"},
        {"id":"last","transport":"script","script":"e=>({})"}]});
    let install = f.plugin_import(&pack);
    f.cmd(install.clone()).await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    f.cmd(json!({"type":"toggle_plugin","pluginId":"sample","enabled":true}))
        .await;
    let mut hook = f.q(json!({"type":"list_lifecycle_hooks"})).await[0].clone();
    hook["enabled"] = json!(false);
    f.cmd(json!({"type":"put_lifecycle_hook","value":hook}))
        .await;
    assert_eq!(
        f.q(json!({"type":"list_plugins"})).await[0]["enabled"],
        true
    );
    f.cmd(install.clone()).await;
    let hooks = f.q(json!({"type":"list_lifecycle_hooks"})).await;
    for item in hooks.as_array().unwrap() {
        assert_eq!(item["enabled"], item["id"] != hook["id"]);
    }
    f.cmd(json!({"type":"toggle_plugin","pluginId":"sample","enabled":false}))
        .await;
    assert_eq!(
        f.q(json!({"type":"list_plugins"})).await[0]["enabled"],
        false
    );
    for id in ["first", "last"] {
        f.cmd(json!({"type":"delete_resource","kind":"lifecycle_hook","id":id}))
            .await;
    }
    assert_eq!(f.q(json!({"type":"list_plugins"})).await, json!([]));
    assert_eq!(f.cmd(install).await["enabled"], false);
}

#[tokio::test]
async fn old_schema_versions_are_rejected_before_opening() {
    let f = Fixture::new().await;
    let path = f.dir.join("old.sqlite");
    f.cmd(json!({"type":"backup","path":path})).await;
    for version in ["1", "2", "3", "4", "5", "6", "7", "8"] {
        rusqlite::Connection::open(&path)
            .unwrap()
            .execute(
                "UPDATE app_settings SET data=?1 WHERE key='schema_version'",
                [version],
            )
            .unwrap();
        assert_eq!(
            runtime::Engine::open(path.to_string_lossy().into())
                .await
                .err()
                .unwrap()
                .code,
            "storage.version"
        );
    }
}

#[tokio::test]
async fn plugin_kv_protects_nested_assets_until_deleted() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    // A matching plugin ID must not charge global assets to the scenario.
    let plugin = f.q(json!({"type":"list_scenarios"})).await[0]["id"].clone();
    let stats = json!({"type":"storage_stats"});
    let before = f.q(stats.clone()).await;
    let upload = |data: &str| json!({"type":"upload_asset","mimeType":"image/png","base64":data});
    let card = f.cmd(upload("YWJj")).await;
    let item = f.cmd(upload("ZGVmZw==")).await;
    f.cmd(
        json!({"type":"put_plugin_kv","pluginId":plugin,"key":"cards",
        "value":{"current":{"cardAssetId":card["id"]},"items":[{"assetId":item["id"]}]}}),
    )
    .await;
    let after = f.q(stats.clone()).await;
    assert_eq!(after["topConsumers"], before["topConsumers"]);
    assert_eq!(after["reclaimableBytes"], 0);
    let gc = json!({"type":"garbage_collect_assets"});
    assert_eq!(f.cmd(gc.clone()).await, 0);
    f.cmd(json!({"type":"delete_plugin_kv","pluginId":plugin,"key":"cards"}))
        .await;
    assert_eq!(f.q(stats).await["reclaimableBytes"], 7);
    assert_eq!(f.cmd(gc).await, 2);
}

#[tokio::test]
async fn ui_assets_survive_pack_and_each_gc_owner_independently() {
    let source = Fixture::new().await;
    let image = source
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"AQIDBA=="}))
        .await;
    let draft = json!({"title":"地图","openings":["出发"],"uiAssets":[{"name":"map_bg","imageAssetId":image["id"]}]});
    let pack = source
        .cmd(json!({"type":"export_scenario_package","outputPath":source.dir.join("work.vela"),"scenario":draft}))
        .await;
    let dest = Fixture::new().await;
    let result = dest
        .cmd(json!({"type":"import_scenario_package","path":pack["path"],"mode":"copy"}))
        .await;
    let id = &result["id"];
    let db = Connection::open(dest.dir.join("stage.sqlite")).unwrap();
    let check_owner = |kind: &str| {
        let owners: String = db
            .query_row(
                "SELECT group_concat(kind) FROM asset_usage WHERE asset_id=?",
                [image["id"].as_str().unwrap()],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(owners, kind);
    };
    let gc = json!({"type":"garbage_collect_assets"});
    check_owner("scenario");
    assert_eq!(dest.cmd(gc.clone()).await, 0);
    let blank = json!({"id":id,"title":"空白","openings":["出发"]});
    dest.cmd(json!({"type":"put_scenario","value":blank})).await;
    check_owner("change_log");
    assert_eq!(dest.cmd(gc.clone()).await, 0);
    let logs = dest.q(json!({"type":"list_change_logs","limit":1})).await;
    dest.cmd(json!({"type":"undo_change_log","id":logs[0]["id"]}))
        .await;
    let session = dest
        .cmd(json!({"type":"create_session","scenarioId":id}))
        .await;
    assert_eq!(session["scenarioSnapshot"]["uiAssets"], draft["uiAssets"]);
    dest.cmd(json!({"type":"delete_resource","kind":"scenario","id":id}))
        .await;
    dest.cmd(json!({"type":"purge_trash","kind":"scenario"}))
        .await;
    check_owner("session");
    assert_eq!(dest.cmd(gc.clone()).await, 0);
    assert_eq!(
        dest.q(json!({"type":"asset_info","assetId":image["id"]}))
            .await,
        image
    );
    dest.cmd(json!({"type":"delete_session","sessionId":session["id"]}))
        .await;
    dest.cmd(json!({"type":"purge_trash","kind":"session"}))
        .await;
    assert_eq!(dest.cmd(gc).await, 1);
}

#[tokio::test]
async fn ui_assets_report_invalid_names_missing_and_non_image_links() {
    let f = Fixture::new().await;
    let html = f
        .cmd(json!({"type":"upload_asset","mimeType":"text/html","base64":"PGI+"}))
        .await;
    let s = json!({"title":"界面","openings":["开始"],"uiAssets":[
        {"name":" ","imageAssetId":"missing"},
        {"name":"图".repeat(65),"imageAssetId":html["id"]},
        {"name":"map","imageAssetId":"missing"},
        {"name":"map","imageAssetId":"missing"}
    ]});
    let issues = f
        .q(json!({"type":"check_scenario_health","scenario":s}))
        .await;
    for path in [
        "uiAssets[0].name",
        "uiAssets[1].name",
        "uiAssets[3].name",
        "uiAssets[0].imageAssetId",
        "uiAssets[1].imageAssetId",
    ] {
        assert!(
            issues
                .as_array()
                .unwrap()
                .iter()
                .any(|i| i["path"] == path && i["severity"] == "error"),
            "{issues}"
        );
    }
    assert!(
        f.request(
            "command",
            json!({"type":"export_scenario_package","outputPath":f.dir.join("work.vela"),"scenario":s})
        )
        .await["error"]
            .is_object()
    );
}

#[tokio::test]
async fn style_snapshots_defaults_undo_and_portable_copy() {
    let f = Fixture::new().await;
    let catalog = f.q(json!({"type":"get_style_catalog"})).await;
    let library = json!({"type":"list_narrative_styles"});
    let save = |value: &Value| json!({"type":"put_narrative_style","value":value});
    let mut style = catalog["recipes"][0].clone();
    style["id"] = "".into();
    style["name"] = "自定义风格".into();
    style["isDefault"] = false.into();
    let original = f.cmd(save(&style)).await;
    let mut style = original.clone();
    style["summary"] = json!("私有摘要");
    style["isDefault"] = true.into();
    style["axes"][3]["selected"] = "autowrite".into();
    assert_eq!(f.cmd(save(&style)).await, style);
    let styles = f.q(library.clone()).await;
    assert_eq!(
        styles
            .as_array()
            .unwrap()
            .iter()
            .filter(|s| s["isDefault"] == true)
            .collect::<Vec<_>>(),
        vec![&style]
    );
    let log = &f.q(json!({"type":"list_change_logs","limit":1})).await[0];
    let raw = f
        .q(json!({"type":"export_resource","kind":"narrative_style","id":style["id"]}))
        .await;
    let mut doc: Value = serde_json::from_str(raw.as_str().unwrap()).unwrap();
    assert_eq!(doc["resource"]["isDefault"], false);
    doc["resource"]["isDefault"] = true.into();
    doc["resource"]["deletedAt"] = 12.into();
    let copy = f
        .cmd(json!({"type":"import_resource","json":doc.to_string()}))
        .await;
    assert_ne!(copy["id"], style["id"]);
    assert!(copy["deletedAt"].is_null());
    assert_eq!(copy["isDefault"], false);
    assert_eq!(copy["axes"], style["axes"]);
    assert_eq!(copy["summary"], style["summary"]);
    f.cmd(json!({"type":"undo_change_log","id":log["id"]}))
        .await;
    let styles = f.q(library.clone()).await;
    assert!(styles.as_array().unwrap().contains(&original));
    assert!(styles.as_array().unwrap().contains(&catalog["recipes"][0]));

    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"styleId":style["id"]}))
        .await;
    assert_eq!(s["styleOverride"], original);
    let sid = &s["id"];
    let update = |v: &Value| json!({"type":"update_session","sessionId":sid,"styleOverride":v});
    let mut local = style.clone();
    local["deletedAt"] = 3.into();
    local["blocks"][0]["id"] = "".into();
    let edited = f.cmd(update(&local)).await;
    assert!(
        !edited["styleOverride"]["blocks"][0]["id"]
            .as_str()
            .unwrap()
            .is_empty()
    );
    assert!(edited["styleOverride"]["deletedAt"].is_null());
    assert_eq!(edited["styleOverride"]["isDefault"], false);
    assert_eq!(edited["styleId"], style["id"]);
    assert!(f.q(library).await.as_array().unwrap().contains(&original));
    local["blocks"][0]["title"] = " ".into();
    assert!(!f.request("command", update(&local)).await["error"].is_null());
    f.cmd(save(&style)).await;
    assert_eq!(
        f.q(json!({"type":"get_session","sessionId":sid})).await,
        edited
    );
    let refresh = f
        .cmd(json!({"type":"update_session","sessionId":sid,"styleId":style["id"]}))
        .await;
    assert_eq!(refresh["styleOverride"], style);
    let cleared = f
        .cmd(json!({"type":"update_session","sessionId":sid,"styleId":""}))
        .await;
    assert!(cleared["styleOverride"].is_null() && cleared["styleId"].is_null());
    assert_eq!(cleared["scenarioSnapshot"]["style"], catalog["recipes"][0]);
    assert_eq!(catalog, f.q(json!({"type":"get_style_catalog"})).await);
}

#[tokio::test]
async fn styles_validate_axis_and_option_names() {
    let f = Fixture::new().await;
    for (axis, message) in [
        (json!({"label":" "}), "请填写控制轴名称。"),
        (
            json!({"label":"速度","options":[]}),
            "控制轴至少需要一个选项。",
        ),
        (
            json!({"label":"速度","options":[{"label":" "}]}),
            "请填写控制轴选项名称。",
        ),
    ] {
        let command = json!({"type":"put_narrative_style","value":{"name":"风格","axes":[axis]}});
        assert_eq!(
            f.request("command", command).await["error"]["message"],
            message
        );
    }
}

#[tokio::test]
async fn styles_normalize_duplicate_ids_and_validate_override_source() {
    let f = Fixture::new().await;
    let style = json!({"name":"风格","axes":[
        {"id":"pace","label":"速度","selected":"missing","options":[
            {"id":"fast","label":"快"},{"id":"fast","label":"重复"},{"id":" ","label":"空白"}]},
        {"id":"pace","label":"自定义","options":[{"label":"默认"}]},
        {"label":"新轴","options":[{"id":"fast","label":"快"}]},
        {"id":"length","label":"篇幅","selected":"medium","options":[
            {"id":"concise","label":"短"},{"id":"medium","label":"中"}]}
    ],"blocks":[{"title":"一","id":"same"},{"title":"二","id":"same"},{"title":"三","id":" "}]});
    let saved = f
        .cmd(json!({"type":"put_narrative_style","value":style}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"style":style}}))
        .await;
    let id = saved["id"].as_str().unwrap();
    let update = |key: &str| json!({"type":"update_session","sessionId":s["id"],"styleId":key,"styleOverride":style});
    let local = f.cmd(update(&format!(" {id} "))).await;
    assert_eq!(local["styleId"], id);
    let raw = f
        .q(json!({"type":"export_resource","kind":"narrative_style","id":id}))
        .await;
    let mut doc: Value = serde_json::from_str(raw.as_str().unwrap()).unwrap();
    doc["resource"] = style.clone();
    let copy = f
        .cmd(json!({"type":"import_resource","json":doc.to_string()}))
        .await;
    for source in [
        &saved,
        &s["scenarioSnapshot"]["style"],
        &local["styleOverride"],
        &copy,
    ] {
        let axes = source["axes"].as_array().unwrap();
        for list in [axes, axes[0]["options"].as_array().unwrap()] {
            let ids = list
                .iter()
                .map(|v| v["id"].as_str().unwrap())
                .collect::<std::collections::HashSet<_>>();
            assert_eq!(ids.len(), list.len());
            assert!(ids.iter().all(|id| !id.trim().is_empty()));
        }
        assert_eq!(axes[0]["id"], "pace");
        assert_eq!(axes[0]["selected"], "fast");
        assert_eq!(axes[1]["selected"], axes[1]["options"][0]["id"]);
        assert_ne!(axes[1]["selected"], "");
        assert_eq!(axes[2]["selected"], "fast");
        assert_eq!(axes[3]["id"], "length");
        assert_eq!(axes[3]["selected"], "medium");
        let ids = source["blocks"]
            .as_array()
            .unwrap()
            .iter()
            .map(|b| b["id"].as_str().unwrap())
            .collect::<std::collections::HashSet<_>>();
        assert_eq!(source["blocks"][0]["id"], "same");
        assert_eq!(ids.len(), 3);
        assert!(ids.iter().all(|id| !id.trim().is_empty()));
    }
    assert!(f.cmd(update("  ")).await["styleId"].is_null());
    f.cmd(json!({"type":"delete_resource","kind":"narrative_style","id":id}))
        .await;
    for key in [id, "missing"] {
        assert_eq!(
            f.request("command", update(key)).await["error"]["code"],
            "record.missing"
        );
    }
}

#[tokio::test]
async fn scenario_ui_media_round_trip_and_survive_gc() {
    let f = Fixture::new().await;
    let dest = Fixture::new().await;
    let mut links = vec![];
    for (i, mime) in [
        "audio/mpeg",
        "audio/ogg",
        "audio/wav",
        "audio/webm",
        "audio/mp4",
        "audio/aac",
        "audio/flac",
        "image/svg+xml",
    ]
    .iter()
    .enumerate()
    {
        use base64::{Engine as _, engine::general_purpose::STANDARD};
        let a=f.cmd(json!({"type":"upload_asset","mimeType":mime,"base64":STANDARD.encode(format!("[{i}]"))})).await;
        links.push(json!({"name":mime,"imageAssetId":a["id"]}));
    }
    let path = f.dir.join("media.vela");
    let out=f.cmd(json!({"type":"export_scenario_package","scenario":{"title":"音频","uiAssets":links},"outputPath":path})).await;
    assert_eq!(out["assetCount"], links.len());
    let preview = dest
        .q(json!({"type":"inspect_scenario_package","path":path}))
        .await;
    assert_eq!(preview["totalAssetBytes"], links.len() * 3);
    let s = dest
        .cmd(json!({"type":"import_scenario_package","mode":"copy","path":path}))
        .await;
    assert_eq!(s["uiAssets"], json!(links));
    assert_eq!(dest.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
    for link in links {
        assert_eq!(
            dest.q(json!({"type":"asset_info","assetId":link["imageAssetId"]}))
                .await["mimeType"],
            link["name"]
        );
    }
}
