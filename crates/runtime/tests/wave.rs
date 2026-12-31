mod common;
#[path = "common/http.rs"]
mod http;
use ai::{ImageProvider, SecretStore, TtsProvider, images::ImageInput};
use api::*;
use base64::{Engine as _, engine::general_purpose::STANDARD};
use common::Fixture;
use http::Http;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use tokio_util::sync::CancellationToken;

const PNG: &[u8] = b"\x89PNG\r\n\x1a\n";
const JSON: &str = "application/json";
fn response(v: Value) -> (&'static str, Vec<u8>) {
    (JSON, v.to_string().into_bytes())
}
fn sse(v: Value) -> (&'static str, Vec<u8>) {
    let event = json!({"choices":[{"delta":{"content":v.to_string()},"finish_reason":"stop"}]});
    (
        "text/event-stream",
        format!("data: {event}\n\ndata: [DONE]\n\n").into_bytes(),
    )
}
#[tokio::test]
async fn delete_templates_without_losing_player_history_and_bookmarks() {
    let f = Fixture::new().await;
    let base = f.session().await;
    let hero = &base["protagonistCharacterId"];
    let player = &f
        .cmd(json!({"type":"put_player_profile","value":{"name":"旅客"}}))
        .await["id"];
    let style = &f.q(json!({"type":"list_narrative_styles"})).await[0]["id"];
    let s=f.cmd(json!({"type":"create_session","inlineScenario":base["scenarioSnapshot"],"styleId":style,"playerOverrideMode":"custom_profile","playerProfileId":player})).await;
    let sid = &s["id"];
    let before = f.story(&s).await;
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"出发"}))
        .await;
    assert_eq!(
        f.cmd(json!({"type":"bulk_update_group","kind":"character","group":"侦探","ids":[hero]}))
            .await,
        1
    );
    assert_eq!(
        f.q(json!({"type":"list_characters"})).await[0]["group"],
        "侦探"
    );
    assert_eq!(
        f.cmd(json!({"type":"bulk_delete_resources","kind":"character","ids":[hero]}))
            .await,
        1
    );
    for (kind, key) in [
        ("narrative_style", "styleId"),
        ("player_profile", "playerProfileId"),
    ] {
        f.cmd(json!({"type":"delete_resource","kind":kind,"id":s[key]}))
            .await;
    }
    f.cmd(
        json!({"type":"delete_resource","kind":"world","id":s["scenarioSnapshot"]["world"]["id"]}),
    )
    .await;
    f.cmd(json!({"type":"purge_trash"})).await;
    let restored = f
        .cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    for key in [
        "styleId",
        "scenarioSnapshot",
        "protagonistCharacterId",
        "playerProfileId",
    ] {
        assert_eq!(restored[key], s[key]);
    }
    assert_eq!(before, f.story(&s).await);
    assert_eq!(
        f.cmd(json!({"type":"append_message","role":"user","sessionId":sid,"content":"还在吗？"}))
            .await["speakerName"],
        "旅客"
    );
    assert_eq!(
        f.q(json!({"type":"stage_state","sessionId":sid})).await["entities"][0]["characterId"],
        *hero
    );
}
#[tokio::test]
async fn pack_embeds_assets_and_seeds_and_gc_respects_all_links() {
    let f = Fixture::new().await;
    let baseline = f.q(json!({"type":"storage_stats"})).await;
    let asset = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"AQID","cache":true}))
        .await;
    let ui = f
        .cmd(json!({"type":"upload_asset","mimeType":"text/html","base64":"PGI+","cache":true}))
        .await;
    f.cmd(json!({"type":"upload_asset","mimeType":"audio/mpeg","base64":"AQI="}))
        .await;
    let draft=f.cmd(json!({"type":"put_scenario","value":{"title":"A","cast":[{"name":"A","appearance":{"avatarAssetId":asset["id"],"referenceAssetId":asset["id"]}}],"uiBundleAssetId":ui["id"],"world":{"name":"W","seedFacts":[{"subject":"A","predicate":"custom","value":"雨"}]},"trackers":[{"key":"hp","label":"HP","kind":"bar","min":0,"max":10,"initialValue":8}],"skills":[{"name":"观察","instructions":"环视"}]}})).await;
    let stats = f.q(json!({"type":"storage_stats"})).await;
    assert_eq!(
        stats["imageBytes"],
        baseline["imageBytes"].as_i64().unwrap() + 3
    );
    assert_eq!(stats["audioBytes"], 2);
    assert_eq!(
        stats["uiBundleBytes"],
        baseline["uiBundleBytes"].as_i64().unwrap() + 3
    );
    assert_eq!(stats["reclaimableBytes"], 2);
    assert_eq!(f.cmd(json!({"type":"clear_cache"})).await, 0);
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 1);
    let pack = f
        .cmd(json!({"type":"export_scenario_package","outputPath":f.dir.join("next.vela"),"scenarioId":draft["id"]}))
        .await;
    let dest = Fixture::new().await;
    let imported = dest
        .cmd(json!({"type":"import_scenario_package","mode":"copy","path":pack["path"]}))
        .await;
    let copy = dest
        .q(json!({"type":"get_resource","kind":"scenario","id":imported["id"]}))
        .await;
    assert_ne!(copy["id"], draft["id"]);
    for field in ["world", "trackers", "skills", "cast"] {
        assert_eq!(copy[field], draft[field]);
    }
    for key in [&ui["id"], &asset["id"]] {
        assert_eq!(
            dest.q(json!({"type":"asset_info","assetId":key})).await["byteLength"],
            3
        )
    }
    let path = pack["path"].as_str().unwrap();
    let mut zip = storage::package::Reader::open(path).unwrap();
    let m = zip.read("manifest.json").unwrap();
    let manifest: Value = serde_json::from_slice(&m).unwrap();
    storage::package::write(path, 2, |out| {
        out.add("manifest.json", &m)?;
        out.add("scenario.json", &zip.read("scenario.json")?)?;
        for a in manifest["assets"].as_array().unwrap() {
            let name = a["path"].as_str().unwrap();
            let mut bytes = zip.read(name)?;
            if name == "ui.html" {
                bytes[0] ^= 1;
            }
            out.add(name, &bytes)?;
        }
        Ok(())
    })
    .unwrap();
    assert_eq!(
        dest.q(json!({"type":"inspect_scenario_package","path":path}))
            .await["assetCount"],
        2
    );
    assert!(
        !dest
            .request(
                "command",
                json!({"type":"import_scenario_package","path":path,"mode":"copy"})
            )
            .await["error"]
            .is_null()
    );
}

use common::fixture;
#[tokio::test]
async fn authenticated_backup_checks_before_restore_and_rolls_back_vault() {
    let (f, store) = fixture().await;
    let path = f.dir.join("full.velaria.enc");
    for key in ["first", "second"] {
        f.cmd(json!({"type":"set_secret","reference":key,"secret":"private-value"}))
            .await;
    }
    assert!(
        !f.request(
            "command",
            json!({"type":"backup","includeSecrets":true,"path":path})
        )
        .await["error"]
            .is_null()
    );
    assert!(!path.exists());
    let plain = f.dir.join("plain.velaria.db");
    f.cmd(json!({"type":"backup","path":plain})).await;
    assert!(
        !std::fs::read(&plain)
            .unwrap()
            .windows(13)
            .any(|s| s == b"private-value")
    );
    f.cmd(json!({"type":"backup","includeSecrets":true,"passphrase":"sample pass","path":path}))
        .await;
    let mut bytes = std::fs::read(&path).unwrap();
    assert!(bytes.starts_with(b"VELAENC1"));
    let db_size = std::fs::metadata(&plain).unwrap().len() as usize;
    assert!((db_size..db_size + 512).contains(&bytes.len()));
    assert!(!bytes.windows(13).any(|s| s == b"private-value"));
    *bytes.last_mut().unwrap() ^= 1;
    let bad = f.dir.join("tamper");
    std::fs::write(&bad, bytes).unwrap();
    let s = f.session().await;
    store.put("first", "changed").unwrap();
    store.remove("second").unwrap();
    for (file, pass) in [(&bad, "sample pass"), (&path, "wrong")] {
        assert!(
            !f.request(
                "command",
                json!({"type":"restore","path":file,"passphrase":pass})
            )
            .await["error"]
                .is_null()
        );
        assert_eq!(store.get("first").unwrap(), "changed");
        assert_eq!(f.story(&s).await.as_array().unwrap().len(), 1);
    }
    *store.fail.lock().unwrap() = true;
    let restore = json!({"type":"restore","path":path,"passphrase":"sample pass"});
    assert!(!f.request("command", restore.clone()).await["error"].is_null());
    assert_eq!(store.get("first").unwrap(), "changed");
    assert_eq!(f.story(&s).await.as_array().unwrap().len(), 1);
    *store.fail.lock().unwrap() = false;
    assert!(store.previous("second").unwrap().is_none());
    store.remove("first").unwrap();
    store.put("second", "must-survive").unwrap();
    *store.fail_read.lock().unwrap() = true;
    assert!(!f.request("command", restore.clone()).await["error"].is_null());
    *store.fail_read.lock().unwrap() = false;
    assert!(store.previous("first").unwrap().is_none());
    assert_eq!(store.get("second").unwrap(), "must-survive");
    f.cmd(restore).await;
    let logs = f
        .q(json!({"type":"list_dev_logs","category":"backup"}))
        .await;
    assert_eq!(logs[0]["traceId"], logs[1]["traceId"]);
    let raw = logs.to_string();
    assert!(raw.contains("加密校验失败") && raw.contains("快照加密完成"));
    assert!(!raw.contains("private-value") && !raw.contains("sample pass"));
    for key in ["first", "second"] {
        assert_eq!(store.get(key).unwrap(), "private-value")
    }
    assert_eq!(f.q(json!({"type":"list_sessions"})).await, json!([]));
    assert!(std::fs::read_dir(&f.dir).unwrap().any(|p| {
        p.unwrap()
            .file_name()
            .to_string_lossy()
            .contains("before-restore")
    }));
}
#[tokio::test]
async fn webdav_round_trip_both_formats() {
    let (f, vault) = fixture().await;
    let http = Http::new().await;
    f.cmd(json!({"type":"set_secret","reference":"dav","secret":"local"}))
        .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"WebDAV backup test","extraHeaders":{"x-gOoG-apI-key":"private-webdav-header"}}})).await;
    let mut p = json!({"name":"Cloud","id":"dav","baseUrl":http.url,"username":"user","secretRef":"dav","remoteDir":"folder"});
    f.cmd(json!({"type":"put_web_dav","value":p})).await;
    p["baseUrl"] = json!("https://user:bad@example.org");
    assert!(
        !f.request("command", json!({"type":"put_web_dav","value":p}))
            .await["error"]
            .is_null()
    );
    let server = tokio::spawn(async move {
        let mut data = vec![];
        let mut name = String::new();
        for method in [
            "MKCOL", "PROPFIND", "PUT", "PROPFIND", "GET", "DELETE", "PUT", "PROPFIND", "GET",
            "DELETE",
        ] {
            let req = http.read().await;
            assert!(req.headers.starts_with(&format!("{method} /folder/")));
            assert!(req.headers.to_lowercase().contains("authorization: basic "));
            let mut out = vec![];
            match method{
                "PUT"=>{
                    name=req.headers.split_whitespace().nth(1).unwrap().trim_start_matches("/folder/").to_string();
                    assert_eq!(name.ends_with(".enc"),req.body.starts_with(b"VELAENC1"));
                    assert!(!String::from_utf8_lossy(&req.body).contains("private-webdav-header"));
                    data=req.body.clone();
                }
                "PROPFIND"=>out=format!(r#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/folder/missing.velaria.db</d:href><d:propstat><d:prop><d:getcontentlength>0</d:getcontentlength></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat></d:response>
                <d:response><d:href>/folder/{name}</d:href><d:propstat><d:prop><d:getcontentlength>0</d:getcontentlength><d:getlastmodified>wrong</d:getlastmodified></d:prop><d:status>HTTP/1.1 403 Forbidden</d:status></d:propstat>
                <d:propstat><d:status>HTTP/1.1 200 OK</d:status><d:prop><d:getcontentlength>{}</d:getcontentlength><d:getlastmodified>today</d:getlastmodified></d:prop></d:propstat></d:response></d:multistatus>"#,data.len()).into_bytes(),
                "GET"=>out=data.clone(),
                "DELETE"=>{assert!(req.headers.contains(&name));data.clear()}
                _=>()
            }
            req.reply("application/octet-stream", &out).await;
        }
    });
    f.cmd(json!({"type":"test_web_dav","profileId":"dav"}))
        .await;
    for encrypted in [false, true] {
        let pass = encrypted.then_some("sample pass");
        let sandbox=f.cmd(json!({"type":"create_session","inlineScenario":{"openings":["保密试演"]},"sandbox":true})).await;
        let name=f.cmd(json!({"type":"upload_web_dav_backup","profileId":"dav","passphrase":pass,"includeSecrets":encrypted})).await;
        let rows = f
            .q(json!({"type":"list_web_dav_backups","profileId":"dav"}))
            .await;
        assert_eq!(rows.as_array().unwrap().len(), 1);
        assert_eq!(rows[0]["name"], name);
        assert_eq!(rows[0]["encrypted"], encrypted);
        assert_eq!(rows[0]["modified"], "today");
        assert!(rows[0]["size"].as_u64().unwrap() > 100);
        f.session().await;
        f.cmd(json!({"type":"restore_web_dav_backup","profileId":"dav","name":name,"passphrase":pass})).await;
        assert_eq!(f.q(json!({"type":"list_sessions"})).await, json!([]));
        assert_eq!(
            f.request("query", json!({"type":"story","sessionId":sandbox["id"]}))
                .await["error"]["code"],
            "record.missing"
        );
        assert_eq!(vault.get("dav").unwrap(), "local");
        f.cmd(json!({"type":"delete_web_dav_backup","profileId":"dav","name":name}))
            .await;
    }
    server.await.unwrap()
}

fn image_input() -> ImageInput {
    ImageInput {
        draft: IllustrationDraft {
            positive: "light \"rain\"".into(),
            negative: "noise".into(),
            characters: vec![CharacterCaption {
                name: "林".into(),
                positive: "coat".into(),
                x: Some(0.24),
                y: Some(0.8),
                ..Default::default()
            }],
            ..Default::default()
        },
        seed: 17,
        ..Default::default()
    }
}
fn png() -> (String, Vec<u8>) {
    ("image/png".into(), PNG.to_vec())
}
fn request_json(request: &str) -> Value {
    serde_json::from_str(request.lines().last().unwrap()).unwrap()
}
fn images(url: &str, backend_type: ImageBackendType, params: Value) -> ImageProvider {
    let mut profile: ImageProfile = serde_json::from_value(params).unwrap();
    profile.base_url = url.into();
    profile.backend_type = backend_type;
    ImageProvider::new(profile, None).unwrap()
}
fn comfy(url: &str) -> ImageProvider {
    let workflow = r#"{"1":{"inputs":{"prompt":"%prompt%","seed":%seed%,"height":"%height%","width":%width%,"ref":"%ref_image_1%","base":"%base_image%","mask":"%mask_image%","neg":"%negative_prompt%","coords":%char_coords%,"nl":"%nl%","slot":"%char_1_prompt%"}}}"#;
    images(
        url,
        ImageBackendType::ComfyUi,
        json!({"comfyParams":{"workflowJson":workflow},"defaultSize":"square"}),
    )
}
#[tokio::test]
async fn novelai_versions_zip_reference_panels_and_infill() {
    let http = Http::new().await;
    let v45 = images(
        &http.url,
        ImageBackendType::Nai,
        json!({"defaultSize":"custom","width":640,"height":960,"naiParams":{
    "model":"nai-diffusion-4-5-full","steps":23,"scale":6,"cfgRescale":0.2,"sampler":"k_dpmpp_2m_sde","noiseSchedule":"exponential",
    "legacyUc":true,"varietyBoost":true,"decrisper":true,"editStrength":0.66,"editNoise":0.12}}),
    );
    let v5 = images(
        &http.url,
        ImageBackendType::Nai,
        json!({"naiParams":{"varietyBoost":true,"legacyUc":true}}),
    );
    let zip=STANDARD.decode("UEsDBBQAAAAIAAUgml2kCQd6CgAAAAgAAAALAAAAaW1hZ2VfMC5wbmfrDPBz5+WS4gIAUEsBAhQDFAAAAAgABSCaXaQJB3oKAAAACAAAAAsAAAAAAAAAAAAAAIABAAAAAGltYWdlXzAucG5nUEsFBgAAAAABAAEAOQAAADMAAAAAAA==").unwrap();
    let server = http.serve(vec![("application/zip", zip); 3]);
    let mut r = image_input();
    r.draft.references = vec![ImageReference {
        role: ImageReferenceRole::Outfit,
        strength: 0.71,
        fidelity: 0.91,
        ..Default::default()
    }];
    r.references.push(("image/png".into(), STANDARD.decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=").unwrap()));
    r.base = Some(png());
    r.mask = Some(png());
    let token = CancellationToken::new();
    assert_eq!(v45.generate(&r, &token).await.unwrap(), png());
    r.mask = None;
    assert_eq!(v45.generate(&r, &token).await.unwrap(), png());
    r.base = None;
    r.draft.mode = RenderMode::NaiMultiPanel;
    r.draft.characters.push(CharacterCaption {
        x: Some(0.75),
        ..Default::default()
    });
    assert_eq!(v5.generate(&r, &token).await.unwrap(), png());
    let req = server.await.unwrap();
    assert!(req[0].starts_with("POST /ai/generate-image "));
    assert!(
        req[0].contains("infill")
            && req[0].contains("-inpainting")
            && req[0].contains("director_reference_images")
    );
    let v45 = request_json(&req[0]);
    let p = &v45["parameters"];
    assert_eq!(p["steps"], 23);
    assert_eq!(p["scale"], 6.0);
    assert_eq!(p["cfg_rescale"], 0.2);
    assert_eq!(p["noise_schedule"], "exponential");
    assert_eq!(p["sampler"], "k_dpmpp_2m_sde");
    assert_eq!(p["dynamic_thresholding"], true);
    assert_eq!(p["v4_negative_prompt"]["legacy_uc"], true);
    assert_eq!(
        p["skip_cfg_above_sigma"],
        58.0 * (640.0_f64 * 960.0 / (832.0 * 1216.0)).sqrt()
    );
    assert_eq!(p["strength"], 0.66);
    assert_eq!(p["noise"], 0.12);
    assert_eq!(
        p["director_reference_descriptions"][0]["caption"]["base_caption"],
        "character&style"
    );
    assert_eq!(p["director_reference_strength_values"][0], 0.71);
    assert_eq!(p["director_reference_secondary_strength_values"][0], 0.09);
    let v5 = request_json(&req[2]);
    let p = &v5["parameters"];
    assert_eq!(
        p["director_reference_descriptions"][0]["caption"]["base_caption"],
        "costume"
    );
    assert_eq!(p["v4_negative_prompt"]["legacy_uc"], false);
    assert!(p.get("skip_cfg_above_sigma").is_none());
    assert!(req[1].contains("img2img"));
    assert!(req[2].contains("char_captions") && req[2].contains("0.24") && req[2].contains("0.75"));
}
#[tokio::test]
async fn openai_generations_edits_and_chat_variants() {
    let http = Http::new().await;
    let image = images(
        &http.url,
        ImageBackendType::OpenAi,
        json!({"openaiParams":{"model":"demo","sizeParam":"aspect_ratio","quality":"hd","responseFormat":"b64_json","extraBodyJson":"{\"n\":4,\"detail\":true}"}}),
    );
    let chat = images(
        &http.url,
        ImageBackendType::OpenAi,
        json!({"openaiParams":{"model":"demo","apiMode":"chat","sizeParam":"aspect_ratio","quality":"2K"}}),
    );
    let data = STANDARD.encode(PNG);
    let b64 = response(json!({"data":[{"b64_json":data}]}));
    let server=http.serve(vec![b64.clone(),b64,
        response(json!({"choices":[{"message":{"content":format!("![pic](data:image/png;base64,{data})")}}]})),
        response(json!({"candidates":[{"content":{"parts":[{"inlineData":{"mimeType":"image/png","data":data}}]}}]}))]);
    let token = CancellationToken::new();
    let mut r = image_input();
    assert_eq!(image.generate(&r, &token).await.unwrap(), png());
    r.base = Some(png());
    r.mask = Some(png());
    assert_eq!(image.generate(&r, &token).await.unwrap(), png());
    r.references.push(png());
    for _ in 0..2 {
        assert_eq!(chat.generate(&r, &token).await.unwrap(), png())
    }
    let req = server.await.unwrap();
    assert!(req[0].starts_with("POST /v1/images/generations "));
    let payload = request_json(&req[0]);
    assert_eq!(payload["aspect_ratio"], "2:3");
    assert_eq!(payload["quality"], "hd");
    assert_eq!(payload["n"], 1);
    assert_eq!(payload["detail"], true);
    assert_eq!(payload["response_format"], "b64_json");
    assert_eq!(
        request_json(&req[2])["image_config"],
        json!({"aspect_ratio":"2:3","image_size":"2K"})
    );
    assert!(req[1].starts_with("POST /v1/images/edits ") && req[1].contains("name=\"mask\""));
    assert!(
        req[2].starts_with("POST /v1/chat/completions ")
            && req[2].contains("data:image/png;base64")
    );
}
fn comfy_input() -> ImageInput {
    ImageInput {
        base: Some(png()),
        mask: Some(png()),
        references: vec![png()],
        ..image_input()
    }
}
#[tokio::test]
async fn comfy_upload_submit_history_view_and_cancel() {
    let http = Http::new().await;
    let image = comfy(&http.url);
    let mut replies = vec![response(json!({"name":"image.png"})); 3];
    replies.extend([
        response(json!({"prompt_id":"job"})),
        response(json!({})),
        response(
            json!({"job":{"outputs":{"1":{"images":[{"filename":"a.png","type":"output"}]}}}}),
        ),
        ("image/png", PNG.to_vec()),
    ]);
    let server = http.serve(replies);
    let r = comfy_input();
    assert_eq!(
        image.generate(&r, &CancellationToken::new()).await.unwrap(),
        png()
    );
    let req = server.await.unwrap();
    assert!(
        req[..3]
            .iter()
            .all(|v| v.starts_with("POST /upload/image "))
    );
    assert!(
        req[3].contains("\"seed\":17")
            && req[3].contains("\"width\":1024")
            && req[3].contains("\"coords\":[")
    );
    assert!(req[4].starts_with("GET /history/job ") && req[6].starts_with("GET /view?"));
    let http = Http::new().await;
    let image = comfy(&http.url);
    let stop = CancellationToken::new();
    let token = stop.clone();
    let server = tokio::spawn(async move {
        for _ in 0..3 {
            http.read().await.reply(JSON, br#"{"name":"a.png"}"#).await
        }
        http.read()
            .await
            .reply(JSON, br#"{"prompt_id":"job"}"#)
            .await;
        let _pending = http.read().await;
        stop.cancel();
        let req = http.read().await;
        assert!(req.headers.starts_with("POST /interrupt "));
        req.reply(JSON, b"{}").await;
    });
    assert_eq!(
        image.generate(&r, &token).await.unwrap_err().code,
        "job.cancelled"
    );
    server.await.unwrap()
}
#[tokio::test]
async fn speech_providers_audio_and_expression() {
    use TtsProviderKind::*;
    let http = Http::new().await;
    let url = http.url.clone();
    let server = http.serve(vec![
        ("audio/mpeg", b"ID3".to_vec()),
        ("audio/ogg", b"OggS".to_vec()),
        response(json!({"choices":[{"message":{"audio":{"data":"UklGRg=="}}}]})),
        response(json!({"data":{"audio":"494433"}})),
        response(json!({"data":{"audio":"SUQz"}})),
        ("audio/wav", b"RIFF".to_vec()),
        ("audio/wav", b"RIFF".to_vec()),
    ]);
    for (i, (kind, mime)) in [
        (OpenAi, "audio/mpeg"),
        (FishAudio, "audio/ogg"),
        (MiMo, "audio/wav"),
        (MiniMax, "audio/mpeg"),
        (MiniMax, "audio/mpeg"),
        (GptSovits, "audio/wav"),
        (GptSovits, "audio/wav"),
    ]
    .into_iter()
    .enumerate()
    {
        let sample = |path: &str| AudioReference {
            path: path.into(),
            ..Default::default()
        };
        let tts = TtsProvider::new(
            TtsProfile {
                base_url: url.clone(),
                provider_kind: kind,
                model: "demo".into(),
                voice_id: "river".into(),
                instructions: "慢读".into(),
                volume: Some(0.5),
                minimax_params: Some(MiniMaxParams {
                    group_id: "demo".into(),
                    model: "voice-demo".into(),
                    sample_rate: 24000,
                    bitrate: 96000,
                    language_boost: "Chinese".into(),
                }),
                gptsovits_params: Some(GptSovitsParams {
                    text_lang: "auto".into(),
                    prompt_lang: "ja".into(),
                    ref_audio_path: "usual.wav".into(),
                    prompt_text: "测试".into(),
                    top_k: 9,
                    top_p: 0.7,
                    temperature: 0.8,
                    text_split_method: "cut4".into(),
                }),
                emotion_references: BTreeMap::from([("whisper".into(), sample("quiet.wav"))]),
                ..Default::default()
            },
            None,
        );
        let line = AudioLine {
            spoken_text: "请进".into(),
            emotion: if i == 6 { "happy" } else { "whisper" }.into(),
            ..Default::default()
        };
        assert_eq!(
            tts.synthesize(&line, 0., &CancellationToken::new())
                .await
                .unwrap()
                .0,
            mime
        )
    }
    let req = server.await.unwrap();
    assert!(req[3].contains("/t2a_v2?GroupId=demo"));
    let mini = request_json(&req[3]);
    assert_eq!(mini["audio_setting"]["sample_rate"], 24000);
    assert_eq!(mini["audio_setting"]["bitrate"], 96000);
    assert_eq!(mini["language_boost"], "Chinese");
    assert_eq!(mini["voice_setting"]["vol"], 0.5);
    let gpt = request_json(&req[6]);
    for (field, value) in [
        ("top_k", json!(9)),
        ("top_p", json!(0.7)),
        ("temperature", json!(0.8)),
        ("text_split_method", json!("cut4")),
        ("prompt_lang", json!("ja")),
        ("prompt_text", json!("测试")),
    ] {
        assert_eq!(gpt[field], value);
    }
    for (i, part) in [
        "instructions",
        "[whisper]",
        "慢读",
        "/t2a_v2",
        "voice_setting",
        "quiet.wav",
        "usual.wav",
    ]
    .iter()
    .enumerate()
    {
        assert!(req[i].contains(part))
    }
}

#[tokio::test]
async fn illustration_lifecycle_gc_and_immutable_reanchoring() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let n = &f.story(&s).await[0];
    let http = Http::new().await;
    for kind in ["put_llm_profile", "put_image_profile"] {
        let mut p = json!({"id":"test","name":"demo","model":"demo","baseUrl":http.url});
        if kind == "put_image_profile" {
            p = json!({"name":"画室","baseUrl":http.url,"backendType":"open_ai","llmPresetId":"openai-illustration","openaiParams":{"model":"demo"},"isDefault":true});
        }
        f.cmd(json!({"type":kind,"value":p})).await;
    }
    let pic = response(json!({"data":[{"b64_json":STANDARD.encode(PNG)}]}));
    let server=http.serve(vec![sse(json!([{"quote":"门铃响过","basePrompt":"bell","characters":[{"characterRef":"@小岚","dynamicOverride":"reading"}]}])),pic.clone(),pic]);
    let drafts=f.cmd(json!({"type":"create_illustration_draft","sessionId":sid,"nodeId":n["id"],"autoRender":true})).await;
    let annotation = &drafts[0]["id"];
    assert_eq!(drafts[0]["endChar"], 4);
    let library =
        json!({"type":"list_media_library","kind":"image","sessionId":sid,"keyword":"bell"});
    let original = f.q(library.clone()).await[0].clone();
    assert_eq!(original["isSelected"], true);
    assert_eq!(original["prompt"]["positive"], "bell");
    let frozen = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"回收前"}))
        .await;
    f.cmd(json!({"type":"delete_session","sessionId":sid}))
        .await;
    for cmd in [
        json!({"type":"delete_media","mediaId":original["id"]}),
        json!({"type":"delete_bookmark","refId":frozen["id"]}),
    ] {
        assert_eq!(
            f.request("command", cmd).await["error"]["code"],
            "record.missing"
        );
    }
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
    f.cmd(json!({"type":"restore_trash","kind":"session","id":sid}))
        .await;
    assert_eq!(f.q(library.clone()).await[0], original);
    assert_eq!(
        f.q(json!({"type":"asset_info","assetId":original["assetId"]}))
            .await["byteLength"],
        PNG.len()
    );
    assert_eq!(
        f.q(json!({"type":"refs","sessionId":sid,"kind":"bookmark"}))
            .await[0],
        frozen
    );
    f.cmd(json!({"type":"delete_bookmark","refId":frozen["id"]}))
        .await;
    let child=f.cmd(json!({"type":"render_illustration","annotationId":annotation,"parentMediaId":original["id"],"seed":12})).await;
    assert_eq!(child["seed"], 12);
    let logs = f
        .q(json!({"type":"list_dev_logs","category":"media","search":"seed=12"}))
        .await;
    assert!(logs[0]["summary"].as_str().unwrap().contains("OpenAi"));
    assert_eq!(child["parentMediaId"], original["id"]);
    assert_eq!(f.q(library.clone()).await[1]["isSelected"], false);
    let req = server.await.unwrap();
    assert!(req[0].contains("小岚") && req[2].contains("/images/edits"));
    let mid = &original["id"];
    f.cmd(json!({"type":"bind_asset_to_character","characterId":s["protagonistCharacterId"],"assetId":original["assetId"],"slot":"avatar"})).await;
    f.cmd(json!({"type":"toggle_media_favorite","mediaId":mid}))
        .await;
    f.cmd(json!({"type":"set_media_nsfw","mediaId":mid,"nsfw":true}))
        .await;
    f.cmd(json!({"type":"select_media_candidate","mediaId":mid}))
        .await;
    let favorites = f
        .q(json!({"type":"list_media_library","favoriteOnly":true}))
        .await;
    assert_eq!(favorites[0]["nsfwHint"], true);
    assert_eq!(favorites[0]["usedBy"].as_array().unwrap().len(), 3);
    let mark = f
        .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"old"}))
        .await;
    let edit=f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":n["id"],"content":"😀门铃响过，灯灭了。"})).await;
    let a = f
        .q(json!({"type":"list_annotations","nodeId":edit["id"]}))
        .await;
    assert_eq!(a[0]["startChar"], 1);
    let edited = f
        .q(json!({"type":"list_media_library","annotationId":a[0]["id"]}))
        .await;
    assert_eq!(edited[0]["parentMediaId"], edited[1]["id"]);
    let edit = f
        .cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":edit["id"],"content":"雾。"}))
        .await;
    assert_eq!(
        f.q(json!({"type":"list_annotations","nodeId":edit["id"]}))
            .await[0]["status"],
        "detached"
    );
    f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
        .await;
    assert_eq!(
        f.q(json!({"type":"list_annotations","nodeId":n["id"]}))
            .await[0]["startChar"],
        0
    );
    let all = f.q(library).await;
    assert_eq!(all.as_array().unwrap().len(), 4);
    for m in all.as_array().unwrap() {
        f.cmd(json!({"type":"delete_media","mediaId":m["id"]}))
            .await;
    }
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
    assert_eq!(
        f.q(json!({"type":"asset_info","assetId":original["assetId"]}))
            .await["byteLength"],
        PNG.len()
    );
    f.cmd(json!({"type":"delete_resource","kind":"character","id":s["protagonistCharacterId"]}))
        .await;
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
    f.cmd(json!({"type":"purge_trash","kind":"character"}))
        .await;
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 1);
}
#[tokio::test]
async fn script_director_cache_redub_and_cocreator() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let n = &f.story(&s).await[0];
    let http = Http::new().await;
    for kind in ["put_llm_profile", "put_tts_profile"] {
        f.cmd(json!({"type":kind,"value":{"name":"演播室","model":"demo","baseUrl":http.url}}))
            .await;
    }
    let server=http.serve(vec![sse(json!([{"index":1,"emotion":"happy","direction":"慢读","text":"不可改词"},{"index":999,"emotion":"angry"}])),
        ("audio/mpeg",b"ID3".to_vec()),("audio/mpeg",b"ID3new".to_vec()),
        sse(json!({"description":"黑发","defaultOutfit":{"type":"custom","value":"风衣"}})),
        sse(json!({"cast":[{"id":"bad","name":"海星"}],"world":{"name":"海岸"},"skills":[{"name":"航海"}]}))]);
    let script = json!({"type":"prepare_audio_script","sessionId":s["id"],"nodeId":n["id"]});
    let lines = f.cmd(script.clone()).await;
    let mut direct = script.clone();
    direct["runDirector"] = json!(true);
    let directed = f.cmd(direct).await;
    assert_eq!(directed[0]["line"]["emotion"], "happy");
    assert_eq!(directed[0]["line"]["spokenText"], lines[0]["quote"]);
    assert_eq!(directed[1], lines[1]);
    let key = &lines[0]["id"];
    let request = json!({"type":"synthesize_audio_line","annotationId":key});
    let first = f.cmd(request.clone()).await;
    assert_eq!(first["id"], f.cmd(request.clone()).await["id"]);
    let logs = f
        .q(json!({"type":"list_dev_logs","category":"media","search":"TTS"}))
        .await;
    assert!(logs[0]["summary"].as_str().unwrap().contains("缓存命中"));
    f.cmd(json!({"type":"update_audio_line","annotationId":key,"spokenText":"新的台词","emotion":"sad"}))
        .await;
    assert_eq!(
        f.cmd(script.clone()).await[0]["line"]["spokenText"],
        "新的台词"
    );
    let next = f.cmd(request).await;
    assert_ne!(first["assetId"], next["assetId"]);
    f.cmd(json!({"type":"select_media_candidate","mediaId":first["id"]}))
        .await;
    assert_eq!(f.cmd(script.clone()).await[0]["line"], directed[0]["line"]);
    f.cmd(json!({"type":"select_media_candidate","mediaId":next["id"]}))
        .await;
    assert_eq!(f.cmd(script).await[0]["line"]["spokenText"], "新的台词");
    assert_eq!(
        f.q(json!({"type":"list_media_library","kind":"audio"}))
            .await[1]["isSelected"],
        false
    );
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
    assert_eq!(
        f.cmd(json!({"type":"extract_character_visuals","profile":"# 人设"}))
            .await["description"],
        "黑发"
    );
    let draft = f
        .cmd(json!({"type":"cocreate_draft","idea":"海岸探险"}))
        .await;
    assert_ne!(draft["scenario"]["cast"][0]["id"], "bad");
    assert_eq!(draft["scenario"]["skills"][0]["name"], "航海");
    assert_eq!(
        f.q(json!({"type":"list_characters"}))
            .await
            .as_array()
            .unwrap()
            .len(),
        1
    );
    let requests = server.await.unwrap();
    assert!(requests[1].contains("慢读") && requests[2].contains("新的台词"));
}

#[tokio::test]
async fn cancellation_and_stale_speech_do_not_publish_audio() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let node = &f.story(&s).await[0]["id"];
    let lines = f
        .cmd(json!({"type":"prepare_audio_script","sessionId":s["id"],"nodeId":node}))
        .await;
    let key = &lines[0]["id"];
    let server = Http::new().await;
    f.cmd(json!({"type":"put_tts_profile","value":{"name":"voice","baseUrl":server.url}}))
        .await;
    for cancel in [true, false] {
        let engine = f.engine.clone();
        let body =
            json!({"type":"command","command":{"type":"synthesize_audio_line","annotationId":key}});
        let task = tokio::spawn(async move { engine.dispatch_json(body.to_string()).await });
        let request = server.read().await;
        if cancel {
            assert_eq!(f.cmd(json!({"type":"stop_media","taskId":key})).await, true);
        } else {
            f.cmd(json!({"type":"update_audio_line","annotationId":key,"spokenText":"新台词"}))
                .await;
            request.reply("audio/mpeg", b"ID3").await;
        }
        let output = tokio::time::timeout(std::time::Duration::from_secs(3), task)
            .await
            .unwrap()
            .unwrap();
        let v: Value = serde_json::from_str(&output).unwrap();
        assert_eq!(
            v["error"]["code"],
            if cancel {
                "job.cancelled"
            } else {
                "input.invalid"
            }
        );
        assert_eq!(f.q(json!({"type":"list_media_library"})).await, json!([]));
        assert_eq!(f.q(json!({"type":"storage_stats"})).await["audioBytes"], 0);
    }
}

#[tokio::test]
async fn draft_respects_perspective_and_selected_scalars() {
    let f = Fixture::new().await;
    let world = f
        .cmd(
            json!({"type":"put_world","value":{"name":"小巷","seedFacts":[
        {"subject":"门","predicate":"custom","value":"红色"},
        {"subject":"门","predicate":"secret","value":"暗号","visibility":"secret"}]}}),
        )
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{"world":world}}))
        .await;
    let n=f.cmd(json!({"type":"append_message","sessionId":s["id"],"role":"user","content":"🐾门开了。"})).await;
    let http = Http::new().await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"writer","model":"demo","baseUrl":http.url}})).await;
    let server = http.serve(vec![sse(json!({"basePrompt":"red door"}))]);
    let drafts=f.cmd(json!({"type":"create_illustration_draft","sessionId":s["id"],"nodeId":n["id"],"startChar":1,"endChar":4})).await;
    assert_eq!(drafts[0]["quote"], "门开了");
    let request = &server.await.unwrap()[0];
    assert!(request.contains("红色") && !request.contains("暗号"));
    assert_eq!(f.q(json!({"type":"list_media_library"})).await, json!([]));
}

#[tokio::test]
async fn imported_seed_threads_get_session_ids_without_unresolvable_evidence() {
    let f = Fixture::new().await;
    let pack = f.cmd(json!({"type":"export_scenario_package","outputPath":f.dir.join("seed.vela"),"scenario":{
        "title":"测试","cast":[{"name":"同桌"}],
        "world":{"name":"重生高中","seedThreads":[
            {"id":"first","title":"开学","ownerEntityId":"同桌","evidenceClaimIds":["","missing"]},
            {"id":"first","title":"放学"}]}
    }})).await;
    let copy = f
        .cmd(json!({"type":"import_scenario_package","path":pack["path"],"mode":"copy"}))
        .await;
    let mut ids = std::collections::HashSet::new();
    for _ in 0..2 {
        let s = f
            .cmd(json!({"type":"create_session","scenarioId":copy["id"]}))
            .await;
        let state = f.q(json!({"type":"stage_state","sessionId":s["id"]})).await;
        let threads = state["threads"].as_array().unwrap();
        assert_eq!(threads.len(), 2);
        for t in threads {
            assert!(ids.insert(t["id"].as_str().unwrap().to_owned()));
            assert_ne!(t["id"], "first");
            assert_eq!(t["evidenceClaimIds"], json!([]));
        }
        assert!(!f.request("command",json!({"type":"commit_cognition","sessionId":s["id"],"patch":{"threads":[{"id":"first","title":"无效更新"}]}})).await["error"].is_null());
    }
}

#[tokio::test]
async fn expanding_spoken_sentence_replaces_only_partial_anchors() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let node=f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"灯亮了。人醒了。"})).await;
    let prepare =
        |n: &Value| json!({"type":"prepare_audio_script","sessionId":sid,"nodeId":n["id"]});
    let old = f.cmd(prepare(&node)).await;
    f.cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"原始台词"}))
        .await;
    f.cmd(json!({"type":"update_audio_line","annotationId":old[1]["id"],"spokenText":"他醒了。","direction":"轻声"})).await;
    let edit=f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":node["id"],"content":"门开了，灯亮了。人醒了。"})).await;
    let lines = f.cmd(prepare(&edit)).await;
    assert_eq!(lines.as_array().unwrap().len(), 2);
    assert_eq!(lines[0]["line"]["spokenText"], "门开了，灯亮了。");
    assert_eq!(lines[0]["startChar"], 0);
    assert_eq!(lines[0]["endChar"], 8);
    assert_eq!(lines[1]["line"]["spokenText"], "他醒了。");
    assert_eq!(lines[1]["line"]["direction"], "轻声");
    assert_eq!(f.cmd(prepare(&edit)).await, lines);
    let split = f.cmd(json!({"type":"edit_node","sessionId":sid,"nodeId":edit["id"],"content":"门开了。灯亮了。人醒了。"})).await;
    let lines = f.cmd(prepare(&split)).await;
    assert_eq!(
        lines
            .as_array()
            .unwrap()
            .iter()
            .map(|a| a["line"]["spokenText"].as_str().unwrap())
            .collect::<Vec<_>>(),
        ["门开了。", "灯亮了。", "他醒了。"]
    );
    assert_eq!(lines[2]["line"]["direction"], "轻声");
    assert_eq!(
        f.q(json!({"type":"list_annotations","nodeId":node["id"]}))
            .await[0],
        old[0]
    );
}

fn pending(f: &Fixture, command: Value) -> tokio::task::JoinHandle<Result<Value>> {
    let engine = f.engine.clone();
    let command = serde_json::from_value(command).unwrap();
    tokio::spawn(async move { engine.command(command).await })
}

#[tokio::test]
async fn gc_and_clear_cache_preserve_render_inputs_until_commit_or_cancel() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let n = &f.story(&s).await[0];
    let http = Http::new().await;
    f.cmd(
        json!({"type":"put_llm_profile","value":{"name":"作画","model":"demo","baseUrl":http.url}}),
    )
    .await;
    f.cmd(json!({"type":"put_image_profile","value":{"backendType":"open_ai","isDefault":true,"llmPresetId":"openai-illustration","name":"作画","openaiParams":{"model":"demo"},"baseUrl":http.url}})).await;
    let drafts = pending(
        &f,
        json!({"type":"create_illustration_draft","sessionId":s["id"],"nodeId":n["id"],"autoRender":true}),
    );
    let (mime, body) = sse(json!([{"quote":"门铃响过","basePrompt":"door"}]));
    http.read().await.reply(mime, &body).await;
    let (mime, body) = response(json!({"data":[{"b64_json":STANDARD.encode(PNG)}]}));
    http.read().await.reply(mime, &body).await;
    let annotation = &drafts.await.unwrap().unwrap()[0]["id"];
    let parent = f
        .q(json!({"type":"list_media_library","annotationId":annotation}))
        .await;
    for cancel in [true, false] {
        let upload = |text: &str| json!({"type":"upload_asset","mimeType":"image/png","cache":true,"base64":STANDARD.encode(text)});
        let mask = f.cmd(upload("mask")).await;
        let reference = f.cmd(upload("reference")).await;
        f.cmd(upload("unused")).await;
        let task = pending(
            &f,
            json!({"type":"render_illustration","annotationId":annotation,"parentMediaId":parent[0]["id"],"maskAssetId":mask["id"],
            "draft":{"positive":"sunset","references":[{"assetId":reference["id"]}]}}),
        );
        let request = http.read().await;
        assert_eq!(f.cmd(json!({"type":"clear_cache"})).await, 1);
        assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
        for asset in [&mask, &reference] {
            assert_eq!(
                f.q(json!({"type":"asset_info","assetId":asset["id"]}))
                    .await["id"],
                asset["id"]
            );
        }
        if cancel {
            f.cmd(json!({"type":"stop_media","taskId":annotation}))
                .await;
            assert_eq!(task.await.unwrap().unwrap_err().code, "job.cancelled");
            assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 2);
        } else {
            request.reply(mime, &body).await;
            let out = task.await.unwrap().unwrap();
            assert_eq!(out["prompt"]["maskAssetId"], mask["id"]);
            assert_eq!(out["prompt"]["references"][0]["assetId"], reference["id"]);
            assert_eq!(f.cmd(json!({"type":"clear_cache"})).await, 0);
        }
    }
}

#[tokio::test]
async fn speech_rejects_non_audio_before_caching() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let n = &f.story(&s).await[0];
    let lines = f
        .cmd(json!({"type":"prepare_audio_script","sessionId":s["id"],"nodeId":n["id"]}))
        .await;
    let http = Http::new().await;
    f.cmd(json!({"type":"put_tts_profile","value":{"name":"voice","baseUrl":http.url}}))
        .await;
    let server = http.serve(vec![
        ("text/html", b"<html>error".to_vec()),
        ("application/xml", b"RIFFerror".to_vec()),
        ("application/octet-stream", b"ID3audio".to_vec()),
    ]);
    let cmd = json!({"type":"synthesize_audio_line","annotationId":lines[0]["id"]});
    for _ in 0..2 {
        assert_eq!(
            f.request("command", cmd.clone()).await["error"]["code"],
            "provider.protocol"
        );
        assert_eq!(f.q(json!({"type":"list_media_library"})).await, json!([]));
    }
    assert_eq!(f.cmd(cmd).await["mimeType"], "audio/mpeg");
    server.await.unwrap();
}

async fn delayed_chronicle(f: &Fixture, http: &Http, sid: &Value) -> http::Request {
    f.cmd(
        json!({"type":"put_app_settings","value":{"enableHistorian":true,"modelBindings":{"historian":"shared"}}}),
    )
    .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"后台","model":"demo","baseUrl":http.url,"id":"shared"}})).await;
    f.cmd(json!({"type":"update_session","sessionId":sid,"autoExtractMemory":true}))
        .await;
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":"开门"}))
        .await;
    http.read()
        .await
        .reply(
            "text/event-stream",
            "data: {\"choices\":[{\"delta\":{\"content\":\"灯亮了。\"}}]}\n\ndata: [DONE]\n\n"
                .as_bytes(),
        )
        .await;
    http.read().await
}

async fn logged(f: &Fixture, text: &str) {
    tokio::time::timeout(std::time::Duration::from_secs(5), async {
        loop {
            let logs = f.q(json!({"type":"list_dev_logs","search":text})).await;
            if !logs.as_array().unwrap().is_empty() {
                return;
            }
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
    })
    .await
    .unwrap();
}

#[tokio::test]
async fn identity_changes_discard_late_chronicle_and_drafts() {
    let f = Fixture::new().await;
    let http = Http::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let held = delayed_chronicle(&f, &http, sid).await;
    let mut story = f.story(&s).await;
    let nid = story[2]["id"].clone();
    f.cmd(json!({"type":"update_session","sessionId":sid,"playerCustomName":"小林"}))
        .await;
    let view = json!({"type":"stage_state","sessionId":sid});
    let before = f.q(view.clone()).await;
    let (mime, body) = sse(json!({"patch":{"advanceMinutes":42},"suggestions":["更改"]}));
    held.reply(mime, &body).await;
    logged(&f, "generation.stale").await;
    assert_eq!(f.q(view).await, before);
    assert_eq!(story[2]["meta"]["chronicleStatus"], "pending");
    story[2]["meta"]["chronicleStatus"] = json!("stale");
    assert_eq!(f.story(&s).await, story);
    let asset = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"AQID"}))
        .await;
    let p=f.cmd(json!({"type":"put_player_profile","value":{"name":"小林","avatarAssetId":asset["id"]}})).await;
    for change in [
        json!({"type":"update_session","sessionId":sid,"playerCustomNote":"新背景"}),
        json!({"type":"update_session","sessionId":sid,"playerProfileId":p["id"]}),
    ] {
        let draft = pending(
            &f,
            json!({"type":"create_illustration_draft","sessionId":sid,"nodeId":nid,"startChar":0,"endChar":3}),
        );
        let held = http.read().await;
        f.cmd(change).await;
        let (mime, body) = sse(json!({"basePrompt":"lamp"}));
        held.reply(mime, &body).await;
        assert_eq!(draft.await.unwrap().unwrap_err().code, "generation.stale");
        assert_eq!(
            f.q(json!({"type":"list_annotations","nodeId":nid})).await,
            json!([])
        );
    }
}

#[tokio::test]
async fn late_chronicle_cannot_change_bookmarked_ancestor_or_metadata() {
    for descendant in [false, true] {
        let f = Fixture::new().await;
        let http = Http::new().await;
        let s = f.session().await;
        let sid = &s["id"];
        let pending = delayed_chronicle(&f, &http, sid).await;
        if descendant {
            f.cmd(
                json!({"type":"append_message","role":"user","sessionId":sid,"content":"走进屋里"}),
            )
            .await;
        }
        let mark = f
            .cmd(json!({"type":"create_bookmark","sessionId":sid,"name":"灯亮"}))
            .await;
        let view = json!({"type":"export_cognition","sessionId":sid,"perspective":"director"});
        let before = f.q(view.clone()).await;
        let story = f.story(&s).await;
        f.cmd(json!({"type":"append_message","role":"user","sessionId":sid,"content":"关灯"}))
            .await;
        let (mime, body) = sse(
            json!({"patch":{"claims":[{"subjectEntityId":"我","predicate":"custom","value":"灯亮","quote":"灯亮了"}]},
            "suggestions":["后退","停下"]}),
        );
        pending.reply(mime, &body).await;
        logged(&f, "generation.stale").await;
        f.cmd(json!({"type":"restore_bookmark","refId":mark["id"]}))
            .await;
        assert_eq!(f.q(view).await, before);
        assert_eq!(f.story(&s).await, story);
    }
}

#[tokio::test]
async fn restore_cancels_all_pending_writers_even_with_identical_ids() {
    let (f, _) = fixture().await;
    let http = Http::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let state=f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"threads":[{"title":"找灯"}]}})).await;
    let _chronicle = delayed_chronicle(&f, &http, sid).await;
    let mut story = f.story(&s).await;
    let node = &story.as_array().unwrap().last().unwrap()["id"];
    let lines = f
        .cmd(json!({"type":"prepare_audio_script","sessionId":sid,"nodeId":node}))
        .await;
    f.cmd(json!({"type":"put_tts_profile","value":{"name":"朗读","baseUrl":http.url}}))
        .await;
    let path = f.dir.join("same.velaria.db");
    f.cmd(json!({"type":"backup","path":path})).await;
    let view = json!({"type":"export_cognition","sessionId":sid,"perspective":"director"});
    let before = f.q(view.clone()).await;
    let mut tasks = vec![];
    let mut requests = vec![];
    for cmd in [
        json!({"type":"advance_thread","sessionId":sid,"threadId":state["threads"][0]["id"]}),
        json!({"type":"synthesize_audio_line","annotationId":lines[0]["id"]}),
    ] {
        tasks.push(pending(&f, cmd));
        requests.push(http.read().await);
    }
    f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    let _chat = http.read().await;
    let list = json!({"type":"list_active_tasks"});
    let active = f.q(list.clone()).await;
    for kind in ["chronicle", "chat", "media"] {
        assert!(
            active
                .as_array()
                .unwrap()
                .iter()
                .any(|job| job["kind"] == kind)
        );
    }
    f.cmd(json!({"type":"restore","path":path})).await;
    assert_eq!(f.q(list).await, json!([]));
    for job in tasks {
        let result = tokio::time::timeout(std::time::Duration::from_secs(3), job)
            .await
            .unwrap()
            .unwrap();
        assert_eq!(result.unwrap_err().code, "job.cancelled");
    }
    logged(&f, "史官处理取消").await;
    assert_eq!(f.q(view).await, before);
    assert_eq!(story[2]["meta"]["chronicleStatus"], "pending");
    story[2]["meta"]["chronicleStatus"] = json!("stale");
    assert_eq!(f.story(&s).await, story);
    assert_eq!(f.q(json!({"type":"list_media_library"})).await, json!([]));
    let next = f.cmd(json!({"type":"next_turn","sessionId":sid})).await;
    assert!(next["generationId"].is_string());
    f.cmd(json!({"type":"stop_generation","sessionId":sid}))
        .await;
}

#[tokio::test]
async fn webdav_restore_cancels_preview_before_download_finishes() {
    let (f, _) = fixture().await;
    let http = Http::new().await;
    let s = f.session().await;
    f.cmd(
        json!({"type":"put_llm_profile","value":{"name":"导演","id":"stage","model":"demo","baseUrl":http.url}}),
    )
    .await;
    f.cmd(json!({"type":"set_secret","reference":"dav","secret":"test"}))
        .await;
    f.cmd(json!({"type":"put_web_dav","value":{"name":"云","id":"dav","baseUrl":http.url,"username":"user","secretRef":"dav"}})).await;
    let path = f.dir.join("cloud.velaria.db");
    f.cmd(json!({"type":"backup","path":path})).await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableDirector":true,"modelBindings":{"director":"stage"}}})).await;
    f.cmd(json!({"type":"update_session","sessionId":s["id"],"enableDirector":true}))
        .await;
    let check = pending(&f, json!({"type":"preview_director","sessionId":s["id"]}));
    let _check = http.read().await;
    let restore = pending(
        &f,
        json!({"type":"restore_web_dav_backup","profileId":"dav","name":"cloud.velaria.db"}),
    );
    let download = http.read().await;
    assert!(download.headers.starts_with("GET "));
    assert_eq!(
        tokio::time::timeout(std::time::Duration::from_secs(3), check)
            .await
            .unwrap()
            .unwrap()
            .unwrap_err()
            .code,
        "job.cancelled"
    );
    download
        .reply("application/octet-stream", &std::fs::read(path).unwrap())
        .await;
    restore.await.unwrap().unwrap();
}

#[tokio::test]
async fn seeded_presets_resolve_by_profile_and_imported_style_reaches_nai() {
    let (f, vault) = fixture().await;
    let query = |kind: &str| json!({"type":format!("list_{kind}")});
    let connections = f.q(query("image_connections")).await;
    assert_eq!(connections.as_array().unwrap().len(), 1);
    assert_eq!(connections[0]["id"], "nai-official");
    assert_eq!(connections[0]["endpoint"], "https://image.novelai.net");
    assert_eq!(connections[0]["timeoutMs"], 120000);
    let default = f.q(query("image_profiles")).await;
    let p = &default[0];
    assert_eq!(p["id"], "nai-5");
    assert_eq!(p["connectionId"], "nai-official");
    assert_eq!(p["llmPresetId"], "nai-v5-illustration");
    assert_eq!(p["defaultStylePresetId"], "nai-default-style");
    assert_eq!(p["naiParams"], json!(NaiSamplingParams::default()));
    let presets = f.q(query("image_prompt_presets")).await;
    assert_eq!(presets.as_array().unwrap().len(), 8);
    let styles = f.q(query("image_style_presets")).await;
    assert_eq!(styles.as_array().unwrap().len(), 4);
    assert!(
        styles
            .as_array()
            .unwrap()
            .iter()
            .any(|v| v["negativePrompt"] == NAI_V5_HEAVY_UC)
    );
    for endpoint in [
        "https://user:password@example.com",
        "https://example.com/?key=abc",
        "https://example.com/sk-plaintext",
        "https://example.com/#secret",
    ] {
        let result = f
            .request(
                "command",
                json!({"type":"put_image_connection","value":{"name":"bad","endpoint":endpoint}}),
            )
            .await;
        assert!(result["error"].is_object());
    }
    assert_eq!(f.q(query("image_connections")).await, connections);
    let raw = json!({"name":"二次元","backendType":"nai","positivePrefix":"ink","positiveSuffix":"sunlight","negativePrompt":"noise"});
    let style = f
        .cmd(json!({"type":"import_style_preset_json","json":raw.to_string()}))
        .await;
    assert_eq!(style["name"], "二次元");
    assert_eq!(style["builtin"], false);
    let http = Http::new().await;
    vault.put("image-key", "local-test").unwrap();
    f.cmd(json!({"type":"put_image_connection","value":{"id":"local","name":"本机","endpoint":format!("{}/draw",http.url),"autoAppendPath":false,"secretRef":"image-key","authHeaderName":"x-image-key"}})).await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"writer","baseUrl":http.url,"model":"demo","contextWindow":16384}})).await;
    let card=f.cmd(json!({"type":"put_character","value":{"name":"岚","aliases":["小岚"],"profile":"守灯人","appearance":{"description":"black hair","defaultOutfit":{"type":"custom","value":"white coat"}}}})).await;
    let s = f
        .cmd(json!({"type":"create_session","protagonistCharacterId":card["id"]}))
        .await;
    let mut n = Value::Null;
    for content in ["过期内容", "落雨", "启程", "风起", "天亮。海面结冰。"] {
        n=f.cmd(json!({"type":"append_message","sessionId":s["id"],"role":"narrator","content":content})).await;
    }
    let ids = [
        "nai-v5-illustration",
        "nai-v45-illustration",
        "nai-v5-manga",
        "nai-v5-comic-panel",
        "comfy-anima-illustration",
        "comfy-moss-illustration",
        "openai-illustration",
        "openai-manga",
    ];
    let mut responses =
        vec![
            sse(json!([{"quote":"天亮。","basePrompt":"dawn","nlPrompt":"The sun rises."}]));
            ids.len()
        ];
    responses.push(sse(json!([{"quote":"天亮。","basePrompt":"sea","negative":"fog","characters":[
        {"characterRef":"@岚","negative":"feet"},
        {"characterRef":"@小岚","dynamicOverride":"blue jacket"},
        {"characterRef":"@岚","dynamicOverride":null},
        {"characterRef":"@岚","dynamicOverride":"hands","suppressStatic":true,"center":{"x":0.2,"y":0.7}},
        {"characterRef":"@岚","dynamicOverride":"  "}
    ]},{"quote":"海面结冰。","basePrompt":"ice"}])));
    responses.push(("image/png", PNG.to_vec()));
    let server = http.serve(responses);
    let create = |id: &str| json!({"type":"create_illustration_draft","sessionId":s["id"],"nodeId":n["id"],"imageProfileId":id});
    for id in ids {
        let preset = presets
            .as_array()
            .unwrap()
            .iter()
            .find(|v| v["id"] == id)
            .unwrap();
        assert_eq!(preset["builtin"], true);
        f.cmd(json!({"type":"put_image_profile","value":{"id":id,"name":id,"backendType":preset["backendType"],"llmPresetId":id}})).await;
        let out = f.cmd(create(id)).await;
        assert_eq!(out[0]["draft"]["nlPrompt"], "The sun rises.");
        assert_eq!(out[0]["draft"]["imageProfileId"], id);
        if id == "nai-v5-manga" {
            assert_eq!(out[0]["draft"]["mode"], "nai_multi_panel");
        }
    }
    f.cmd(json!({"type":"put_media_settings","value":{"autoSelectMaxSentences":1,"autoGenerateAfterPrompt":true}})).await;
    f.cmd(json!({"type":"put_image_prompt_preset","value":{"name":"写词","id":"custom","systemRules":"写词规则","extraRules":"附加细节","contextTemplate":"前文规则"}})).await;
    f.cmd(json!({"type":"put_image_profile","value":{"name":"预设","id":"local","connectionId":"local","llmPresetId":"custom",
        "defaultStylePresetId":style["id"],"naiParams":{"seed":123}}})).await;
    let result = f.cmd(create("local")).await;
    assert_eq!(result.as_array().unwrap().len(), 1);
    let requests = server.await.unwrap();
    for (id, req) in ids.iter().zip(&requests) {
        let preset = presets
            .as_array()
            .unwrap()
            .iter()
            .find(|v| v["id"] == *id)
            .unwrap();
        let messages = &request_json(req)["messages"];
        let rules = messages[0]["content"].as_str().unwrap();
        assert!(rules.contains(preset["systemRules"].as_str().unwrap()));
        assert!(rules.contains(preset["contextTemplate"].as_str().unwrap()));
    }
    for expected in [
        "写词规则",
        "附加细节",
        "前文规则",
        "守灯人",
        "落雨",
        "启程",
        "风起",
    ] {
        assert!(requests[8].contains(expected));
    }
    assert!(!requests[8].contains("过期内容"));
    assert!(requests[9].starts_with("POST /draw "));
    assert!(requests[9].contains("x-image-key: local-test"));
    let image = request_json(&requests[9]);
    assert_eq!(image["input"], "ink, sea, sunlight");
    let p = &image["parameters"];
    assert_eq!(p["seed"], 123);
    assert_eq!(p["negative_prompt"], "noise, fog");
    let chars = &p["v4_prompt"]["caption"]["char_captions"];
    for (i, expected) in [
        "black hair, white coat",
        "black hair, blue jacket",
        "black hair",
        "hands",
        "black hair, white coat",
    ]
    .iter()
    .enumerate()
    {
        assert_eq!(chars[i]["char_caption"], *expected);
    }
    assert_eq!(chars[3]["centers"][0]["x"], 0.2);
    assert_eq!(
        p["v4_negative_prompt"]["caption"]["char_captions"][0]["char_caption"],
        "feet"
    );
}

#[tokio::test]
async fn image_profile_cover_survives_until_unbound() {
    let f = Fixture::new().await;
    let asset = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"AQID","cache":true}))
        .await;
    let mut profile = f
        .cmd(
            json!({"type":"bind_asset_to_profile_cover","profileId":"nai-5","assetId":asset["id"]}),
        )
        .await;
    assert_eq!(profile["coverAssetId"], asset["id"]);
    assert_eq!(f.cmd(json!({"type":"clear_cache"})).await, 0);
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 0);
    profile["coverAssetId"] = Value::Null;
    f.cmd(json!({"type":"put_image_profile","value":profile}))
        .await;
    assert_eq!(f.cmd(json!({"type":"garbage_collect_assets"})).await, 1);
}

#[tokio::test]
async fn director_selects_dialect_and_keeps_clean_text_across_synthesizers() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let n = &f.story(&s).await[0];
    let h = Http::new().await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"导演","baseUrl":h.url,"model":"demo"}}))
        .await;
    for mut p in [
        json!({"id":"fish","providerKind":"fish_audio","isDefault":true,"fishAudioParams":{"model":"drama-3","normalize":false,"latency":"balanced"}}),
        json!({"id":"mimo","providerKind":"mi_mo","mimoParams":{"model":"mimo-v2.5-tts-voicedesign","styleInstruction":"清澈"}}),
        json!({"id":"open","openaiParams":{"model":"demo","instructions":"沉稳","extraBodyJson":"{\"sample\":2}"}}),
        json!({"id":"plain","providerKind":"fish_audio","fishAudioParams":{"emotionTags":false}}),
    ] {
        p["name"] = p["id"].clone();
        p["baseUrl"] = json!(h.url);
        p["voiceId"] = "other".into();
        p["narratorVoiceId"] = "reader".into();
        f.cmd(json!({"type":"put_tts_profile","value":p})).await;
    }
    let settings = f.q(json!({"type":"get_media_settings"})).await;
    assert_eq!(settings, json!(MediaSettings::default()));
    f.cmd(json!({"type":"put_media_settings","value":{"ttsScriptMode":"director","ttsDirectorExtraRules":"保持叙述节奏"}})).await;
    let fish = "[pause] <whisper>你好。</whisper>";
    let mimo = "(轻声)你好。[sigh]";
    let director = |text: &str| {
        sse(
            json!([{"index":1,"speaker":"narrator","emotion":"温柔","direction":"放缓","spokenText":"**你好**(≧▽≦)。","expressiveText":text}]),
        )
    };
    let audio = ("audio/mpeg", b"ID3".to_vec());
    let speech = response(json!({"choices":[{"message":{"audio":{"data":"SUQz"}}}]}));
    let server = h.serve(vec![
        director(fish),
        audio.clone(),
        audio.clone(),
        speech.clone(),
        audio.clone(),
        director(mimo),
        speech,
        audio,
        director("无效"),
    ]);
    let script = |profile: Option<&str>| json!({"type":"prepare_audio_script","sessionId":s["id"],"nodeId":n["id"],"ttsProfileId":profile});
    let lines = f.cmd(script(None)).await;
    assert_eq!(lines[0]["line"]["spokenText"], "你好。");
    assert_eq!(lines[0]["line"]["emotion"], "tender");
    assert_eq!(lines[0]["line"]["expressiveText"], fish);
    let synth = |id: &str| json!({"type":"synthesize_audio_line","annotationId":lines[0]["id"],"ttsProfileId":id});
    for profile in ["fish", "open", "mimo", "plain"] {
        f.cmd(synth(profile)).await;
    }
    let revised = f.cmd(script(Some("mimo"))).await;
    assert_eq!(revised[0]["line"]["expressiveText"], mimo);
    assert_eq!(revised[0]["line"]["spokenText"], "你好。");
    f.cmd(synth("mimo")).await;
    f.cmd(synth("fish")).await;
    let ordinary = f.cmd(script(Some("plain"))).await;
    assert!(ordinary[0]["line"]["expressiveText"].is_null());
    let req = server.await.unwrap();
    for hint in [
        "保持叙述节奏",
        "drama-3",
        "Drama 3",
        "<whisper>",
        "<fast>",
        "[soft tone]",
    ] {
        assert!(req[0].contains(hint));
    }
    assert!(!req[0].contains("VoiceDesign"));
    assert!(req[1].contains("model: drama-3"));
    let data = request_json(&req[1]);
    assert_eq!(data["text"], fish);
    assert_eq!(data["reference_id"], "reader");
    assert_eq!(data["normalize"], false);
    assert_eq!(data["latency"], "balanced");
    let open = request_json(&req[2]);
    assert_eq!(open["input"], "你好。");
    assert_eq!(open["voice"], "reader");
    assert_eq!(open["sample"], 2);
    assert_eq!(open["instructions"], "沉稳\n放缓\ntender");
    assert_eq!(request_json(&req[3])["messages"][1]["content"], "你好。");
    assert_eq!(request_json(&req[4])["text"], "你好。");
    for hint in [
        "保持叙述节奏",
        "VoiceDesign",
        "mimo-v2.5-tts-voicedesign",
        "[sigh]",
        "(轻笑)",
    ] {
        assert!(req[5].contains(hint));
    }
    assert!(!req[5].contains("Drama 3"));
    let data = request_json(&req[6]);
    assert_eq!(data["messages"][1]["content"], mimo);
    let direction = data["messages"][0]["content"].as_str().unwrap();
    for hint in ["reader", "放缓", "清澈"] {
        assert!(direction.contains(hint));
    }
    assert!(data["audio"].get("voice").is_none());
    assert_eq!(request_json(&req[7])["text"], "[soft tone] 你好。");
    assert!(!req[8].contains("语音表现控制指南"));
}

#[tokio::test]
async fn openai_remote_url_does_not_receive_provider_auth() {
    let h = Http::new().await;
    let provider = ImageProvider::new(
        ImageProfile {
            backend_type: ImageBackendType::OpenAi,
            base_url: h.url.clone(),
            openai_params: Some(OpenAiImageParams {
                model: "demo".into(),
                size_param: OpenAiImageSizeParam::None,
                response_format: OpenAiImageResponseFormat::Url,
                ..Default::default()
            }),
            ..Default::default()
        },
        Some("test-key".into()),
    )
    .unwrap();
    let reply = response(json!({"data":[{"url":format!("{}/img?signature=local",h.url)}]}));
    let requests = h.serve(vec![reply, ("image/png", PNG.to_vec())]);
    assert_eq!(
        provider
            .generate(&image_input(), &CancellationToken::new())
            .await
            .unwrap(),
        png()
    );
    let req = requests.await.unwrap();
    assert!(req[0].contains("Bearer test-key"));
    let body = request_json(&req[0]);
    assert_eq!(body["response_format"], "url");
    assert!(body.get("size").is_none());
    assert!(req[1].starts_with("GET /img?signature=local "));
    assert!(!req[1].contains("test-key"));
}

fn chat_provider(http: &Http) -> ai::ChatProvider {
    ai::ChatProvider::new(
        LlmProfile {
            name: "本地测试".into(),
            model: "demo".into(),
            base_url: http.url.clone(),
            ..Default::default()
        },
        None,
    )
    .unwrap()
}

#[tokio::test]
async fn chat_retries_only_once_before_successful_headers() {
    use tokio::time::{Duration, timeout};
    for status in ["200 OK", "504 Gateway Timeout"] {
        let http = Http::new().await;
        let provider = chat_provider(&http);
        let cancel = CancellationToken::new();
        let server = async {
            let first = http.read().await;
            let body = first.body.clone();
            first
                .reply_status("503 Service Unavailable", JSON, b"")
                .await;
            let second = http.read().await;
            assert_eq!(second.body, body);
            second
                .reply_status(status, "text/event-stream", b"data: [DONE]\n\n")
                .await;
        };
        let (result, ()) = timeout(Duration::from_secs(3), async {
            tokio::join!(provider.start(&[], &cancel), server)
        })
        .await
        .unwrap();
        if status == "200 OK" {
            assert!(result.unwrap().next(&cancel).await.unwrap().is_none());
        } else {
            assert_eq!(result.err().unwrap().code, "provider.uncertain");
        }
    }
}

#[tokio::test]
async fn chat_never_retries_unauthorized_or_broken_streams() {
    use tokio::time::{Duration, timeout};
    for (status, code) in [
        ("401 Unauthorized", "provider.auth"),
        ("200 OK", "provider.protocol"),
    ] {
        let http = Http::new().await;
        let provider = chat_provider(&http);
        let cancel = CancellationToken::new();
        let server = async {
            http.read()
                .await
                .reply_status(status, "text/event-stream", b"data: {}\n\n")
                .await;
        };
        let client = async {
            let mut stream = provider.start(&[], &cancel).await?;
            stream.next(&cancel).await.map_err(api::Error::from)
        };
        let (result, ()) = timeout(Duration::from_secs(2), async {
            tokio::join!(client, server)
        })
        .await
        .unwrap();
        assert_eq!(result.err().unwrap().code, code);
    }
}

#[tokio::test]
async fn cancellation_interrupts_retry_delay() {
    use tokio::time::{Duration, timeout};
    let http = Http::new().await;
    let provider = chat_provider(&http);
    let cancel = CancellationToken::new();
    let signal = cancel.clone();
    let client = ai::PROVIDER_DIAGNOSTIC.scope(
        Box::new(move |message| {
            assert!(message.contains("502") && message.contains("重试"));
            let signal = signal.clone();
            tokio::spawn(async move {
                tokio::time::sleep(Duration::from_millis(20)).await;
                signal.cancel();
            });
        }),
        provider.start(&[], &cancel),
    );
    let server = async {
        http.read()
            .await
            .reply_status("502 Bad Gateway", JSON, b"")
            .await;
    };
    let (result, ()) = timeout(Duration::from_millis(450), async {
        tokio::join!(client, server)
    })
    .await
    .unwrap();
    assert_eq!(result.err().unwrap().code, "job.cancelled");
}

#[tokio::test]
async fn registry_tracks_and_cancels_chronicle_without_writing() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let http = Http::new().await;
    let _held = delayed_chronicle(&f, &http, &s["id"]).await;
    let list = json!({"type":"list_active_tasks"});
    let tasks = f.q(list.clone()).await;
    assert_eq!(tasks.as_array().unwrap().len(), 1);
    assert_eq!(tasks[0]["kind"], "chronicle");
    assert_eq!(tasks[0]["sessionId"], s["id"]);
    let mut before = f.story(&s).await;
    let cancel = json!({"type":"cancel_task","taskId":tasks[0]["taskId"]});
    assert_eq!(f.cmd(cancel.clone()).await, true);
    logged(&f, "job.cancelled").await;
    assert_eq!(f.q(list).await, json!([]));
    assert_eq!(f.cmd(cancel).await, false);
    assert_eq!(before[2]["meta"]["chronicleStatus"], "pending");
    before[2]["meta"]["chronicleStatus"] = json!("stale");
    assert_eq!(f.story(&s).await, before);
    let events = f.q(json!({"type":"events"})).await;
    assert!(
        events
            .as_array()
            .unwrap()
            .iter()
            .any(|r| r["event"]["type"] == "active_tasks_changed" && r["event"]["tasks"] == tasks)
    );
}

#[tokio::test]
async fn historian_respects_confirmed_slots_clock_and_relay_source() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let http = Http::new().await;
    let state=f.cmd(json!({"type":"commit_cognition","sessionId":sid,"patch":{"advanceMinutes":40,"claims":[{"subjectEntityId":"我","predicate":"location","value":"港口"}]}})).await;
    let claim = state["claims"]
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["value"] == "港口")
        .unwrap();
    f.cmd(json!({"type":"change_claim","sessionId":sid,"claimId":claim["id"],"action":"confirm"}))
        .await;
    let source = &state["entities"][0]["id"];
    let held = delayed_chronicle(&f, &http, sid).await;
    let (mime, bytes) = sse(json!({"patch":{"advanceMinutes":"两小时后","claims":[
        {"subjectEntityId":"我","predicate":"location","value":"房间","quote":"灯亮了"},
        {"subjectEntityId":"我","predicate":"custom","value":"灯亮","quote":"灯亮了","id":"light"}],
        "knowledge":[{"claimId":"light","entityId":"我","sourceEntityId":source,"belief":"未必","via":"told"}]}}));
    held.reply(mime, &bytes).await;
    logged(&f, "编译器采纳").await;
    let state = f.q(json!({"type":"stage_state","sessionId":sid})).await;
    assert_eq!(state["clock"]["elapsedMinutes"], 160);
    assert!(
        state["claims"]
            .as_array()
            .unwrap()
            .iter()
            .any(|v| v["confirmed"] == true && v["value"] == "港口")
    );
    assert_eq!(state["knowledge"][0]["sourceEntityId"], *source);
    assert_eq!(state["knowledge"][0]["belief"], "未必");
    assert_eq!(state["knowledge"][0]["relayBroken"], true);
}

#[tokio::test]
async fn request_url_preserves_status_binary_and_cleans_headers_without_reading_secrets() {
    let (f, vault) = fixture().await;
    f.cmd(json!({"type":"set_secret","reference":"ref","secret":"topsecret"}))
        .await;
    *vault.fail_read.lock().unwrap() = true;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let http = Http::new().await;
    let request = pending(
        &f,
        json!({"type":"request_url","url":http.url,"method":"POST","body":"abc","headers":{"Host":"forged","X-Custom":"ok","Content-Length":"999","Transfer-Encoding":"chunked"}}),
    );
    let received = http.read().await;
    let headers = received.headers.to_lowercase();
    assert!(headers.contains("x-custom: ok") && headers.contains("content-length: 3"));
    assert!(
        !headers.contains("topsecret")
            && !headers.contains("forged")
            && !headers.contains("transfer-encoding")
    );
    assert_eq!(received.body, b"abc");
    received
        .reply_status("409 Conflict", "application/octet-stream", &[255, 0])
        .await;
    let v = request.await.unwrap().unwrap();
    assert_eq!(v["status"], 409);
    assert_eq!(v["encoding"], "base64");
    assert_eq!(v["body"], "/wA=");
    assert_eq!(v["headers"]["content-type"], "application/octet-stream");
    let fail = f
        .request(
            "command",
            json!({"type":"request_url","url":http.url,"timeoutMs":10}),
        )
        .await;
    assert_eq!(fail["error"]["code"], "request.timeout");
}

#[tokio::test]
async fn missing_vectors_never_block_the_first_chat_request() {
    let f = Fixture::new().await;
    let chat = Http::new().await;
    let embedding = Http::new().await;
    for (role, url) in [("chat", &chat.url), ("embedding", &embedding.url)] {
        f.cmd(json!({"type":"put_llm_profile","value":{"name":role,"model":role,"baseUrl":url,"id":role,"isDefault":role=="chat"}})).await;
    }
    f.cmd(json!({"type":"put_app_settings","value":{"modelBindings":{"embedding":"embedding","rerank":"rerank"}}})).await;
    f.cmd(json!({"type":"put_recall_settings","value":{"enableEmbedding":true}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    f.cmd(json!({"type":"commit_cognition","sessionId":s["id"],"patch":{"claims":[{"subjectEntityId":"我","predicate":"custom","value":"老码头"},{"subjectEntityId":"我","predicate":"secret","value":"不可发送"}]}})).await;
    f.cmd(json!({"type":"send_message","sessionId":s["id"],"content":"出发"}))
        .await;
    let (held, reply) = tokio::time::timeout(std::time::Duration::from_secs(5), async {
        tokio::join!(embedding.read(), chat.read())
    })
    .await
    .unwrap();
    assert!(!String::from_utf8_lossy(&held.body).contains("不可发送"));
    reply
        .reply(
            "text/event-stream",
            b"data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}]}\n\ndata: [DONE]\n\n",
        )
        .await;
    logged(&f, "生成完成").await;
    held.reply(JSON, br#"{"data":[{"embedding":[1,0]}]}"#).await;
    logged(&f, "向量回填完成").await;
}

#[tokio::test]
async fn late_chronicle_does_not_interrupt_next_reply() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let http = Http::new().await;
    let held = delayed_chronicle(&f, &http, &s["id"]).await;
    let next = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":"出发"}))
        .await;
    let reply = http.read().await;
    let (mime, body) = sse(json!({"patch":{"advanceMinutes":12}}));
    held.reply(mime, &body).await;
    logged(&f, "已有新轮次，跳过迟到史官").await;
    reply
        .reply(
            "text/event-stream",
            b"data: {\"choices\":[{\"delta\":{\"content\":\"OK\"}}]}\n\ndata: [DONE]\n\n",
        )
        .await;
    let aux = http.read().await;
    let (mime, body) = sse(json!({"patch":{}}));
    aux.reply(mime, &body).await;
    let logs = f
        .q(json!({"type":"list_dev_logs","traceId":next["generationId"],"search":"生成完成"}))
        .await;
    assert_eq!(logs.as_array().unwrap().len(), 1);
    let stage = f.q(json!({"type":"stage_state","sessionId":s["id"]})).await;
    assert_eq!(stage["clock"]["elapsedMinutes"], 0);
    assert_eq!(f.story(&s).await[4]["content"], "OK");
}

#[tokio::test]
async fn request_url_stops_at_ten_mib() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    let http = Http::new().await;
    let req = pending(&f, json!({"type":"request_url","url":http.url}));
    http.read()
        .await
        .reply("application/octet-stream", &vec![42; 10 * 1024 * 1024 + 1])
        .await;
    assert_eq!(req.await.unwrap().unwrap_err().code, "request.size");
}

#[tokio::test]
async fn safe_mode_changed_during_stream_skips_reply_hook() {
    let f = Fixture::new().await;
    let http = Http::new().await;
    let s = f.session().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":false}}))
        .await;
    f.cmd(
        json!({"type":"put_llm_profile","value":{"name":"测试","model":"demo","baseUrl":http.url}}),
    )
    .await;
    f.cmd(json!({"type":"put_lifecycle_hook","value":{"name":"润色","event":"after_llm_reply","enabled":true,"command":"missing"}})).await;
    f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    let reply = http.read().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":true}}))
        .await;
    reply
        .reply(
            "text/event-stream",
            b"data: {\"choices\":[{\"delta\":{\"content\":\"OK\"}}]}\n\ndata: [DONE]\n\n",
        )
        .await;
    logged(&f, "生成完成").await;
    assert_eq!(
        f.q(json!({"type":"list_dev_logs","search":"安全模式已跳过"}))
            .await
            .as_array()
            .unwrap()
            .len(),
        1
    );
}

#[tokio::test]
async fn late_historian_skips_after_next_reply_and_regeneration() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let sid = &s["id"];
    let http = Http::new().await;
    let held = delayed_chronicle(&f, &http, sid).await;
    let mut first = f.story(&s).await[2].clone();
    let view = json!({"type":"stage_state","sessionId":sid});
    let before = f.q(view.clone()).await;
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":"去港口"}))
        .await;
    http.read().await.reply("text/event-stream","data: {\"choices\":[{\"delta\":{\"content\":\"抵达港口。\"},\"finish_reason\":\"stop\"}]}\n\n".as_bytes()).await;
    let (mime, body) = sse(
        json!({"patch":{"advanceMinutes":30,"claims":[{"subjectEntityId":"我","predicate":"location","value":"港口","quote":"港口"}]}}),
    );
    http.read().await.reply(mime, &body).await;
    logged(&f, "编译器采纳").await;
    let second = f.q(view.clone()).await;
    assert_eq!(second["clock"]["elapsedMinutes"], 30);
    assert!(
        second["claims"]
            .as_array()
            .unwrap()
            .iter()
            .any(|c| c["value"] == "港口")
    );
    let (mime, body) = sse(
        json!({"patch":{"advanceMinutes":60,"claims":[{"subjectEntityId":"我","predicate":"location","value":"房间","quote":"灯亮了"}]},
        "suggestions":["出发","等候"]}),
    );
    held.reply(mime, &body).await;
    logged(&f, "已有新轮次，跳过迟到史官").await;
    assert_eq!(f.q(view.clone()).await, second);
    assert_eq!(first["meta"]["chronicleStatus"], "pending");
    first["meta"]["chronicleStatus"] = json!("stale");
    assert_eq!(f.story(&s).await[2], first);
    let logs = f
        .q(json!({"type":"list_dev_logs","search":"跳过迟到史官"}))
        .await;
    assert_eq!(logs[0]["level"], "info");
    f.cmd(json!({"type":"update_session","sessionId":sid,"autoExtractMemory":false}))
        .await;
    f.cmd(json!({"type":"clear_dev_logs"})).await;
    f.cmd(json!({"type":"regenerate_last","sessionId":sid}))
        .await;
    http.read().await.reply("text/event-stream","data: {\"choices\":[{\"delta\":{\"content\":\"改道。\"},\"finish_reason\":\"stop\"}]}\n\n".as_bytes()).await;
    logged(&f, "生成完成").await;
    let regenerated = f.q(view).await;
    assert_eq!(regenerated["clock"], before["clock"]);
    assert_eq!(regenerated["claims"], before["claims"]);
    assert_eq!(f.story(&s).await[4]["content"], "改道。");
}

#[tokio::test]
async fn strict_filters_historian_writer_and_director_context() {
    let f = Fixture::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableHistorian":true,"modelBindings":{"historian":"historian","voice_director":"director","prompt_writer":"writer"}}}))
        .await;
    let w = f.cmd(json!({"type":"put_scenario","value":{"title":"校园","trackers":[{"key":"private","kind":"text","injectInPrompt":false,"initialValue":"禁注入轨道"}]}})).await;
    let s = f
        .cmd(json!({"type":"create_session","scenarioId":w["id"],"autoExtractMemory":true}))
        .await;
    let sid = &s["id"];
    f.cmd(
        json!({"type":"commit_cognition","sessionId":sid,"patch":{"claims":[
        {"subjectEntityId":"我","predicate":"tracker:private","value":"隐藏轨道内容"},
        {"subjectEntityId":"我","predicate":"secret","value":"银色密令"}]}}),
    )
    .await;
    f.cmd(
        json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"发现银色密令"}),
    )
    .await;
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":"证据锚点","skipReply":true,
        "prePatch":{"claims":[{"subjectEntityId":"我","predicate":"secret","value":"门","quote":"证据锚点"}]}})).await;
    let http = Http::new().await;
    for id in ["main", "historian", "writer", "director"] {
        f.cmd(json!({"type":"put_llm_profile","value":{"name":id,"id":id,"model":id,"baseUrl":http.url,"isDefault":id=="main"}})).await;
    }
    let server = http.serve(vec![
        ("text/event-stream","data: {\"choices\":[{\"delta\":{\"content\":\"船靠岸了。\"},\"finish_reason\":\"stop\"}]}\n\n".as_bytes().to_vec()),
        sse(json!({"patch":{}})),
        sse(json!({"basePrompt":"ship"})), sse(json!([]))]);
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":"从红门出发"}))
        .await;
    logged(&f, "编译器采纳").await;
    let n = &f.story(&s).await[3]["id"];
    f.cmd(json!({"type":"create_illustration_draft","sessionId":sid,"nodeId":n,"startChar":0,"endChar":3})).await;
    f.cmd(json!({"type":"prepare_audio_script","sessionId":sid,"nodeId":n,"runDirector":true}))
        .await;
    let requests = server.await.unwrap();
    for (request, id) in requests
        .into_iter()
        .zip(["main", "historian", "writer", "director"])
    {
        assert!(request.contains(&format!(r#""model":"{id}""#)), "{request}");
        assert!(request.contains("从红门出发"), "{request}");
        for denied in ["证据锚点", "银色密令", "禁注入轨道", "隐藏轨道内容"] {
            assert!(!request.contains(denied), "{request}");
        }
    }
}

#[tokio::test]
async fn deleting_session_cancels_render_and_speech_and_preserves_other_tasks() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let other = f.session().await;
    let sid = &s["id"];
    let node = &f.story(&s).await[0]["id"];
    let http = Http::new().await;
    f.cmd(
        json!({"type":"put_llm_profile","value":{"name":"写词","model":"demo","baseUrl":http.url}}),
    )
    .await;
    f.cmd(json!({"type":"put_image_profile","value":{"backendType":"open_ai","isDefault":true,"llmPresetId":"openai-illustration","name":"作画","openaiParams":{"model":"demo"},"baseUrl":http.url}})).await;
    f.cmd(json!({"type":"put_tts_profile","value":{"name":"voice","baseUrl":http.url}}))
        .await;
    let draft = pending(
        &f,
        json!({"type":"create_illustration_draft","sessionId":sid,"nodeId":node}),
    );
    let (mime, body) = sse(json!([{"quote":"门铃响过","basePrompt":"bell"}]));
    http.read().await.reply(mime, &body).await;
    let annotation = &draft.await.unwrap().unwrap()[0]["id"];
    let lines = f
        .cmd(json!({"type":"prepare_audio_script","sessionId":sid,"nodeId":node}))
        .await;
    let g = f
        .cmd(json!({"type":"next_turn","sessionId":other["id"]}))
        .await;
    let _chat = http.read().await;
    let render = pending(
        &f,
        json!({"type":"render_illustration","annotationId":annotation}),
    );
    let _render = http.read().await;
    let speech = pending(
        &f,
        json!({"type":"synthesize_audio_line","annotationId":lines[0]["id"]}),
    );
    let _speech = http.read().await;
    let tasks = f.q(json!({"type":"list_active_tasks"})).await;
    assert_eq!(
        tasks
            .as_array()
            .unwrap()
            .iter()
            .filter(|t| t["sessionId"] == *sid)
            .count(),
        2
    );
    f.cmd(json!({"type":"delete_session","sessionId":sid}))
        .await;
    for job in [speech, render] {
        let result = tokio::time::timeout(std::time::Duration::from_secs(2), job)
            .await
            .unwrap()
            .unwrap();
        assert_eq!(result.unwrap_err().code, "job.cancelled");
    }
    let active = f.q(json!({"type":"list_active_tasks"})).await;
    assert_eq!(active.as_array().unwrap().len(), 1);
    assert_eq!(active[0]["sessionId"], other["id"]);
    let page = f.q(json!({"type":"events","after":g["cursor"]})).await;
    assert_eq!(
        page.as_array().unwrap().last().unwrap()["event"],
        json!({"type":"active_tasks_changed","tasks":active})
    );
    f.cmd(json!({"type":"stop_generation","sessionId":other["id"]}))
        .await;
}

#[tokio::test]
async fn literal_request_secret_is_absent_from_errors_and_diagnostics() {
    let (f, _) = fixture().await;
    let s = f.session().await;
    let http = Http::new().await;
    let secret = "opaque.X9+abc";
    f.cmd(json!({"type":"set_secret","reference":"chat-key","secret":secret}))
        .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"测试","model":"demo","baseUrl":http.url,"secretRef":"chat-key"}})).await;
    for stream in [false, true] {
        let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let req = http.read().await;
        assert!(req.headers.contains(secret));
        if stream {
            req.reply(
                "text/event-stream",
                format!("data: {{\"error\":\"echo {secret}\"}}\n\n").as_bytes(),
            )
            .await;
        } else {
            req.reply_status(
                &format!("400 Bad Request\r\nx-request-id: trace-{secret}"),
                "text/plain",
                format!("echo {secret}").as_bytes(),
            )
            .await;
        }
        logged(&f, "生成失败").await;
        let events = f
            .q(json!({"type":"events","after":g["cursor"]}))
            .await
            .to_string();
        assert!(events.contains("failed") && !events.contains(secret));
        let logs = f
            .q(json!({"type":"list_dev_logs","traceId":g["generationId"]}))
            .await
            .to_string();
        assert!(logs.contains("echo [REDACTED]") && !logs.contains(secret));
        f.cmd(json!({"type":"clear_dev_logs"})).await;
    }
}

#[tokio::test]
async fn mcp_error_is_redacted_in_model_tool_result() {
    let (f, store) = fixture().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true}}))
        .await;
    let secret = r"private-\mcp-token";
    store.put("mcp", secret).unwrap();
    let mcp = Http::new().await;
    let chat = Http::new().await;
    f.cmd(json!({"type":"put_mcp_server","value":{"name":"远端","url":mcp.url,"enabled":true,"transport":"streamable_http","secretRef":"mcp"}})).await;
    f.cmd(
        json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":chat.url}}),
    )
    .await;
    let rpc = mcp.serve(vec![
        response(json!({"jsonrpc":"2.0","id":1,"result":{}})),
        response(json!({})),
        response(json!({"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"echo","inputSchema":{"type":"object"}}]}})),
        response(json!({"jsonrpc":"2.0","id":3,"result":{"isError":true,"content":[{"type":"text","text":format!("连接失败 {secret}")}],"structuredContent":{"token":secret}}})),
    ]);
    let call = json!({"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"mcp_0_0","arguments":"{}"}}]},"finish_reason":"tool_calls"}]});
    let log = chat.serve(vec![
        (
            "text/event-stream",
            format!("data: {call}\n\ndata: [DONE]\n\n").into_bytes(),
        ),
        sse(json!("结束")),
    ]);
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":true}))
        .await;
    f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    logged(&f, "生成完成").await;
    assert!(rpc.await.unwrap()[3].contains("tools/call"));
    let requests = log.await.unwrap();
    assert!(requests[1].contains("连接失败 [REDACTED]"));
    assert!(!requests[1].contains("mcp-token"));
    let logs = f
        .q(json!({"type":"list_dev_logs","search":"连接失败"}))
        .await
        .to_string();
    assert!(logs.contains("[REDACTED]") && !logs.contains("mcp-token"));
}

#[tokio::test]
async fn sandbox_cleanup_preserves_editor_assets_only() {
    let f = Fixture::new().await;
    let cover = f
        .cmd(json!({"type":"upload_asset","mimeType":"image/png","base64":"AQID"}))
        .await;
    let html = f
        .cmd(json!({"type":"upload_asset","mimeType":"text/html","base64":"PGI+"}))
        .await;
    let draft = json!({"title":"未保存","coverAssetId":cover["id"],"uiBundleAssetId":html["id"],"openings":["雨"]});
    let sandbox = f
        .cmd(json!({"type":"create_session","sandbox":true,"inlineScenario":draft}))
        .await;
    let node = &f.story(&sandbox).await[0];
    let ann = &f.cmd(json!({"type":"prepare_audio_script","sessionId":sandbox["id"],"nodeId":node["id"],"runDirector":false})).await[0];
    let http = Http::new().await;
    f.cmd(
        json!({"type":"put_tts_profile","value":{"name":"声音","model":"demo","baseUrl":http.url}}),
    )
    .await;
    let server = http.serve(vec![("audio/mpeg", b"ID3".to_vec())]);
    let audio = f
        .cmd(json!({"type":"synthesize_audio_line","annotationId":ann["id"]}))
        .await;
    server.await.unwrap();
    f.cmd(json!({"type":"delete_session","sessionId":sandbox["id"],"preserveAssetIds":[cover["id"],html["id"]]})).await;
    for asset in [cover, html] {
        assert_eq!(
            f.q(json!({"type":"asset_info","assetId":asset["id"]}))
                .await["byteLength"],
            3
        );
    }
    assert!(
        !f.request(
            "query",
            json!({"type":"asset_info","assetId":audio["assetId"]})
        )
        .await["error"]
            .is_null()
    );
    f.cmd(json!({"type":"put_scenario","value":draft})).await;
}

#[tokio::test]
async fn plain_text_assistance_runs_alongside_cocreation() {
    let f = Fixture::new().await;
    let http = Http::new().await;
    f.cmd(
        json!({"type":"put_llm_profile","value":{"name":"助手","model":"demo","baseUrl":http.url}}),
    )
    .await;
    let engine = f.engine.clone();
    let draft = tokio::spawn(async move {
        engine
            .command(
                serde_json::from_value(json!({"type":"cocreate_draft","idea":"雨天"})).unwrap(),
            )
            .await
    });
    let pending = http.read().await;
    for (mode, hint, answer) in [
        ("rewrite_selection", "片段", "细雨落下。"),
        ("diagnose", "排查", "请检查模型名称。"),
    ] {
        let request = f.cmd(
            json!({"type":"assist_text","mode":mode,"prompt":"用户要求","context":"参考内容"}),
        );
        let reply = async {
            let req = http.read().await;
            let body = String::from_utf8(req.body.clone()).unwrap();
            assert!(body.contains(hint) && body.contains("用户要求") && body.contains("参考内容"));
            let event = json!({"choices":[{"delta":{"content":answer},"finish_reason":"stop"}]});
            req.reply(
                "text/event-stream",
                format!("data: {event}\n\ndata: [DONE]\n\n").as_bytes(),
            )
            .await;
        };
        let (result, ()) = tokio::join!(request, reply);
        assert_eq!(result, json!({"text":answer}));
    }
    let (mime, bytes) = sse(json!({"title":"雨天"}));
    pending.reply(mime, &bytes).await;
    assert_eq!(draft.await.unwrap().unwrap()["scenario"]["title"], "雨天");
}

#[tokio::test]
async fn sdk_hook_state_survives_tool_replay_and_never_includes_provider_credentials() {
    let (f, store) = fixture().await;
    store.put("key", "private-api-secret").unwrap();
    let chat = Http::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"enableAgentTools":true,"safeMode":false}}))
        .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":chat.url,"secretRef":"key"}})).await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":true}))
        .await;
    for (id, event, script) in [
        (
            "pre",
            "before_llm_request",
            r#"(e,a)=>{a.kv.set('pre'+e.step,e.hookState??null);return {hookState:'request',bodyPatch:{iteration:e.step}}}"#,
        ),
        (
            "raw",
            "before_http_body",
            r#"(e,a)=>{a.kv.set('wire'+e.step,e);return {hookState:'wire'}}"#,
        ),
        (
            "flush",
            "on_stream_delta",
            r#"(e,a)=>{if(e.done)a.kv.set('count',(a.kv.get('count')||0)+1);return {}}"#,
        ),
    ] {
        f.cmd(json!({"type":"put_lifecycle_hook","value":{"id":id,"pluginId":"example","name":id,"event":event,"script":script,"transport":"script","enabled":true}})).await;
    }
    let call = json!({"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"roll_dice","arguments":"{}"}}]},"finish_reason":"tool_calls"}]});
    let replies = chat.serve(vec![
        (
            "text/event-stream",
            format!("data: {call}\n\ndata: [DONE]\n\n").into_bytes(),
        ),
        sse(json!("end")),
    ]);
    f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    logged(&f, "生成完成").await;
    let sent = replies.await.unwrap();
    assert!(sent[1].contains("private-api-secret"));
    let kv = f
        .q(json!({"type":"list_plugin_kv","pluginId":"example"}))
        .await;
    assert_eq!(kv["pre0"], Value::Null);
    assert_eq!(kv["pre1"], "wire");
    assert_eq!(kv["wire0"]["hookState"], "request");
    assert_eq!(kv["wire1"]["hookState"], "request");
    assert!(
        kv["wire1"]["body"]
            .as_str()
            .unwrap()
            .contains(r#""iteration":1"#)
    );
    assert!(!kv.to_string().contains("private-api-secret"));
    assert_eq!(kv["count"], 1);
}

#[tokio::test]
async fn auth_headers_are_vault_only_and_validate_before_any_keyring_write() {
    let (f, store) = fixture().await;
    let save = |v: Value| json!({"type":"put_llm_profile","value":v});
    let mut value = f.cmd(json!({"type":"put_llm_profile","apiKey":"primary-original","value":{
        "name":"custom","baseUrl":"https://one.example","extraHeaders":{
            "AUTHORIZATION":"Bearer private-one","x-api-key":"private-two","X-Goog-Api-Key":"private-three","X-Title":"public"
        }
    }})).await;
    assert_eq!(value["extraHeaders"]["AUTHORIZATION"], "[redacted]");
    let original = store.contents.lock().unwrap().clone();
    assert_eq!(original.len(), 4);
    value["name"] = json!("renamed");
    f.cmd(save(value.clone())).await;
    assert_eq!(*store.contents.lock().unwrap(), original);
    for (key, bad) in [
        ("name", json!(" ")),
        ("baseUrl", json!("https://custom.example?token=example")),
        ("temperature", json!(9)),
    ] {
        let mut invalid = value.clone();
        invalid[key] = bad;
        invalid["extraHeaders"] = json!({"Authorization":"wrong"});
        let mut command = save(invalid);
        command["apiKey"] = json!("wrong-key");
        assert!(f.request("command", command).await["error"].is_object());
        assert_eq!(*store.contents.lock().unwrap(), original);
    }
    let mut changed = value.clone();
    changed["baseUrl"] = json!("https://two.example");
    assert!(f.request("command", save(changed)).await["error"].is_object());
    let path = f.dir.join("auth.sqlite");
    f.cmd(json!({"type":"backup","path":path})).await;
    let data = std::fs::read(path).unwrap();
    let plain = String::from_utf8_lossy(&data);
    for v in original.values() {
        assert!(!plain.contains(v));
    }
    let path = f.dir.join("auth.enc");
    f.cmd(json!({"type":"backup","path":path,"includeSecrets":true,"passphrase":"test pass"}))
        .await;
    store.contents.lock().unwrap().clear();
    f.cmd(json!({"type":"restore","path":path,"passphrase":"test pass"}))
        .await;
    assert_eq!(*store.contents.lock().unwrap(), original);
    value["extraHeaders"] = json!({"authorization":"[redacted]"});
    f.cmd(save(value.clone())).await;
    assert_eq!(store.contents.lock().unwrap().len(), 2);
    f.cmd(json!({"type":"delete_resource","kind":"llm_profile","id":value["id"]}))
        .await;
    assert!(store.contents.lock().unwrap().is_empty());
}

#[tokio::test]
async fn plugin_tools_ignore_agent_toggle_but_stop_on_final_pass() {
    for enabled in [false, true] {
        let f = Fixture::new().await;
        let chat = Http::new().await;
        f.cmd(
            json!({"type":"put_app_settings","value":{"enableAgentTools":true,"safeMode":false}}),
        )
        .await;
        f.cmd(json!({"type":"put_llm_profile","value":{"name":"chat","model":"demo","baseUrl":chat.url,"contextWindow":32000}})).await;
        f.cmd(json!({"type":"put_lifecycle_hook","value":{"name":"pre","event":"before_llm_request","transport":"script","enabled":true,
            "script":"e=>({tools:[{type:'function',function:{name:'roll_dice'}}],bodyPatch:{tools:[{name:'injected'}]}})"}})).await;
        f.cmd(json!({"type":"put_lifecycle_hook","value":{"name":"wire","event":"before_http_body","transport":"script","enabled":true,
            "script":"e=>e.step===3?{body:JSON.stringify({...JSON.parse(e.body),tools:[{name:'forbidden'}]})}:{}"}})).await;
        let s = f
            .cmd(json!({"type":"create_session","inlineScenario":{},"enableAgentTools":enabled}))
            .await;
        let mut responses = vec![];
        for i in 1..=3 {
            let call = json!({"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"roll_dice","arguments":json!({"expression":format!("{i}d6")}).to_string()}}]},"finish_reason":"tool_calls"}]});
            responses.push((
                "text/event-stream",
                format!("data: {call}\n\ndata: [DONE]\n\n").into_bytes(),
            ));
        }
        responses.push(sse(json!("end")));
        let replies = chat.serve(responses);
        f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
        let sent = tokio::time::timeout(std::time::Duration::from_secs(10), replies)
            .await
            .unwrap()
            .unwrap();
        for (i, req) in sent.iter().enumerate() {
            let body: Value = serde_json::from_str(req.lines().last().unwrap()).unwrap();
            assert_eq!(body.get("tools").is_some(), i < 3);
            if i > 0 && !enabled {
                assert!(body["messages"].to_string().contains("未启用此工具"));
            }
        }
        logged(&f, "生成完成").await;
    }
}

#[tokio::test]
async fn undo_removed_auth_header_keeps_secret_backup_available() {
    let (f, store) = fixture().await;
    let mut profile = f.cmd(json!({"type":"put_llm_profile","value":{"name":"demo","extraHeaders":{"Authorization":"private","X-Title":"public"}}})).await;
    profile["extraHeaders"] = json!({});
    f.cmd(json!({"type":"put_llm_profile","value":profile}))
        .await;
    assert!(store.contents.lock().unwrap().is_empty());
    let log = f.q(json!({"type":"list_change_logs"})).await[0].clone();
    f.cmd(json!({"type":"undo_change_log","id":log["id"]}))
        .await;
    assert_eq!(
        f.q(json!({"type":"list_llm_profiles"})).await[0]["extraHeaders"],
        json!({"X-Title":"public"})
    );
    f.cmd(json!({"type":"set_secret","reference":"missing","secret":"temporary"}))
        .await;
    store.contents.lock().unwrap().clear();
    let path = f.dir.join("undo.enc");
    f.cmd(json!({"type":"backup","path":path,"includeSecrets":true,"passphrase":"test pass"}))
        .await;
    assert!(path.metadata().unwrap().len() > 0);
}

#[tokio::test]
async fn style_review_filters_before_limiting_and_extract_returns_only_a_draft() {
    let f = Fixture::new().await;
    let http = Http::new().await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"审校","model":"demo","baseUrl":http.url,"contextWindow":20000,"id":"review"}})).await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"main","isDefault":true}}))
        .await;
    f.cmd(json!({"type":"put_app_settings","value":{"modelBindings":{"assistant":"review"}}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","epistemicMode":"strict","inlineScenario":{}}))
        .await;
    let sid = &s["id"];
    for sample in [" ".to_owned(), "长".repeat(60001)] {
        assert!(
            !f.request(
                "command",
                json!({"type":"extract_style_from_sample","sampleText":sample})
            )
            .await["error"]
                .is_null()
        );
    }
    let review = json!({"type":"review_style_drift","sessionId":sid,"turns":0});
    assert_eq!(
        f.request("command", review.clone()).await["error"]["message"],
        "当前会话尚无可供审校的剧情正文。"
    );
    for content in ["较早的楼层", "风停了"] {
        f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":content}))
            .await;
    }
    f.cmd(json!({"type":"send_message","sessionId":sid,"content":"秘密证据原文","skipReply":true,
        "prePatch":{"entities":[{"name":"Eve","kind":"person","description":"密使","visibility":"secret"}],"claims":[{"subjectEntityId":"我","predicate":"secret","value":"银色密令","quote":"秘密证据原文"}]}})).await;
    f.cmd(json!({"type":"append_message","sessionId":sid,"role":"user","content":"当前输入也包含银色密令"})).await;
    for value in ["红玉", "739142"] {
        f.cmd(json!({"type":"send_message","sessionId":sid,"content":"密封的纸条","skipReply":true,
            "prePatch":{"claims":[{"subjectEntityId":"我","predicate":"secret","value":value,"quote":"密封的纸条"}]}})).await;
        f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":format!("纸上写着{value}")})).await;
    }
    f.cmd(json!({"type":"append_message","sessionId":sid,"role":"narrator","content":"Eve 留下了纸条"})).await;
    let server = http.serve(vec![
        sse(json!({"summary":"简洁","keep":["风停了"],"issues":[],"nextGuidance":"延续短句"})),
        sse(json!({"id":"builtin-grounded-narrative","name":"原名","isDefault":true,"deletedAt":1,"summary":"短句","blocks":[{"title":"短句","enabled":true,"content":"简短"}]})),
        sse(json!({"blocks":[]})),
    ]);
    assert_eq!(f.cmd(review).await["nextGuidance"], "延续短句");
    let before = f.q(json!({"type":"list_narrative_styles"})).await;
    let sample = (0..40)
        .map(|i| format!("第{i}节{}完", "文".repeat(490)))
        .collect::<Vec<_>>()
        .join("\n");
    let draft = f
        .cmd(json!({"type":"extract_style_from_sample","sampleText":sample,"name":"命名"}))
        .await;
    assert_eq!(draft["name"], "命名");
    assert_eq!(draft["id"], "");
    assert_eq!(draft["isDefault"], false);
    assert!(draft["deletedAt"].is_null());
    assert!(!draft["blocks"][0]["id"].as_str().unwrap().is_empty());
    assert_eq!(f.q(json!({"type":"list_narrative_styles"})).await, before);
    assert!(
        !f.request(
            "command",
            json!({"type":"extract_style_from_sample","sampleText":"样例"})
        )
        .await["error"]
            .is_null()
    );
    let requests = server.await.unwrap();
    let body: Value = serde_json::from_str(requests[0].lines().last().unwrap()).unwrap();
    let input: Value =
        serde_json::from_str(body["messages"][1]["content"].as_str().unwrap()).unwrap();
    assert!(input["messages"].to_string().contains("风停了"));
    assert!(input["rules"].as_str().unwrap().contains("严格防抢话"));
    assert_eq!(
        input["axes"][3],
        json!({"label":"抢话（玩家主权）","selected":"防抢话"})
    );
    assert_eq!(draft["axes"], before[0]["axes"]);
    for hidden in [
        "银色密令",
        "秘密证据原文",
        "较早的楼层",
        "红玉",
        "739142",
        "纸上写着",
        "Eve",
        "留下了纸条",
    ] {
        assert!(!requests[0].contains(hidden));
    }
    let body: Value = serde_json::from_str(requests[1].lines().last().unwrap()).unwrap();
    let excerpt: String =
        serde_json::from_str(body["messages"][1]["content"].as_str().unwrap()).unwrap();
    assert!(excerpt.chars().count() <= 9000);
    let parts = excerpt.split("\n\n").collect::<Vec<_>>();
    assert_eq!(parts.len(), 4);
    for (part, mark) in parts.iter().zip(["第0节", "第13节", "第26节", "第39节"]) {
        assert!(part.contains(mark) && part.starts_with('第') && part.ends_with('完'));
    }
}

#[tokio::test]
async fn profile_copy_owns_its_credentials_and_never_steals_defaults() {
    let (f, vault) = fixture().await;
    let source = f.cmd(json!({"type":"put_llm_profile","apiKey":"main-secret","value":{
        "name":"原方案","baseUrl":"https://one.example","model":"demo","providerKind":"gemini",
        "isDefault":true,
        "contextWindow":32000,"maxOutputTokens":2048,"streamMode":"pseudo_stream",
        "temperature":0.7,"topP":0.9,"topK":5,"thinkingBudget":1000,"reasoningEffort":"high",
        "extraBodyJson":"{\"flag\":true}","extraHeaders":{"Authorization":"Bearer hidden","X-API-Key":"secret-two","X-Title":"public"}
    }})).await;
    let duplicate = json!({"type":"duplicate_llm_profile","profileId":source["id"],"name":" "});
    let original = vault.contents.lock().unwrap().clone();
    let first_copy = f.cmd(duplicate.clone()).await;
    let delete = |id: &Value| json!({"type":"delete_resource","kind":"llm_profile","id":id});
    f.cmd(delete(&first_copy["id"])).await;
    assert_eq!(*vault.contents.lock().unwrap(), original);
    let copy = f.cmd(duplicate.clone()).await;
    assert_ne!(copy["id"], source["id"]);
    assert_eq!(copy["name"], "原方案（副本）");
    assert_eq!(copy["isDefault"], false);
    for (k, v) in source.as_object().unwrap() {
        if !matches!(
            k.as_str(),
            "id" | "name" | "isDefault" | "secretRef" | "createdAt" | "updatedAt"
        ) {
            assert_eq!(&copy[k], v, "{k}");
        }
    }
    let source_now = f
        .q(json!({"type":"get_resource","kind":"llm_profile","id":source["id"]}))
        .await;
    assert_eq!(source_now["isDefault"], true);
    let copy_id = copy["id"].as_str().unwrap();
    assert_eq!(copy["secretRef"], format!("velaria.llm.{copy_id}"));
    assert_ne!(copy["secretRef"], source["secretRef"]);
    assert_eq!(vault.contents.lock().unwrap().len(), 6);
    f.cmd(delete(&source["id"])).await;
    assert_eq!(vault.contents.lock().unwrap().len(), 3);
    assert_eq!(
        vault.get(copy["secretRef"].as_str().unwrap()).unwrap(),
        "main-secret"
    );
    for (name, secret) in [
        ("Authorization", "Bearer hidden"),
        ("X-API-Key", "secret-two"),
    ] {
        assert_eq!(copy["extraHeaders"][name], "[redacted]");
        let key = storage::templates::header_ref(copy_id, "https://one.example", name);
        assert_eq!(vault.get(&key).unwrap(), secret);
    }
    assert_eq!(
        f.request("command", duplicate).await["error"]["code"],
        "record.missing"
    );
    vault.contents.lock().unwrap().clear();
    let missing = f
        .cmd(json!({"type":"duplicate_llm_profile","profileId":copy_id,"name":"备用"}))
        .await;
    assert_eq!(missing["name"], "备用");
    assert!(missing["secretRef"].is_null());
    assert_eq!(missing["extraHeaders"], json!({"X-Title":"public"}));
    f.cmd(delete(&copy["id"])).await;
    assert!(vault.contents.lock().unwrap().is_empty());
}

#[tokio::test]
async fn undo_profile_copy_removes_only_the_copy_and_its_credentials() {
    let (f, vault) = fixture().await;
    let source = f.cmd(json!({"type":"put_llm_profile","apiKey":"main-secret","value":{
        "name":"原方案","baseUrl":"https://one.example","extraHeaders":{"Authorization":"Bearer hidden"}
    }})).await;
    let original = vault.contents.lock().unwrap().clone();
    assert_eq!(original.len(), 2);
    let copy = f
        .cmd(json!({"type":"duplicate_llm_profile","profileId":source["id"]}))
        .await;
    assert_eq!(vault.contents.lock().unwrap().len(), 4);
    let log = f.q(json!({"type":"list_change_logs"})).await[0].clone();
    assert_eq!(log["resourceId"], copy["id"]);
    f.cmd(json!({"type":"undo_change_log","id":log["id"]}))
        .await;
    let get = |id: &Value| json!({"type":"get_resource","kind":"llm_profile","id":id});
    assert_eq!(
        f.request("query", get(&copy["id"])).await["error"]["code"],
        "record.missing"
    );
    assert_eq!(f.q(get(&source["id"])).await, source);
    assert_eq!(*vault.contents.lock().unwrap(), original);
}

#[tokio::test]
async fn model_lists_use_the_provider_protocol_and_normalize_ids() {
    let f = Fixture::new().await;
    for (provider, path, auth, body) in [
        (
            "open_ai_compat",
            "/v1/models",
            "authorization: Bearer fresh",
            json!({"data":[{"id":" z "},{"id":"a"},{"id":"a","display_name":" Alpha "},{"id":" "}]}),
        ),
        (
            "anthropic",
            "/v1/models",
            "x-api-key: fresh",
            json!([{"id":"z"},{"id":"a","display_name":"Alpha"},{"id":"a"}]),
        ),
        (
            "gemini",
            "/v1beta/models",
            "x-goog-api-key: fresh",
            json!({"models":[{"name":"models/z"},{"name":" models/a ","displayName":"Alpha"},{"name":"models/"},{"name":"a"}]}),
        ),
        (
            "ollama",
            "/api/tags",
            "",
            json!({"models":[{"model":"z"},{"name":"a"},{"model":"a"}]}),
        ),
    ] {
        let http = Http::new().await;
        let cmd = json!({"type":"list_provider_models","providerKind":provider,"baseUrl":http.url,
            "apiKey":(provider!="ollama").then_some("fresh"),"extraHeaders":{"X-Route":"test"}});
        let server = http.serve(vec![response(body)]);
        let result = f.cmd(cmd).await;
        assert_eq!(
            result["models"],
            json!([{"id":"a","label":(provider!="ollama").then_some("Alpha")},{"id":"z","label":null}])
        );
        let req = &server.await.unwrap()[0];
        assert!(req.starts_with(&format!("GET {path} HTTP/1.1")));
        assert!(req.contains("x-route: test"));
        assert!(req.contains(auth));
        if provider == "anthropic" {
            assert!(req.contains("anthropic-version: 2023-06-01"));
        }
        if provider == "ollama" {
            assert!(!req.contains("authorization:"));
        }
    }
}

#[tokio::test]
async fn openai_model_list_allows_unauthenticated_loopback() {
    let f = Fixture::new().await;
    let http = Http::new().await;
    let cmd =
        json!({"type":"list_provider_models","providerKind":"open_ai_compat","baseUrl":http.url});
    let server = http.serve(vec![response(json!({"data":[{"id":"local"}]}))]);
    assert_eq!(f.cmd(cmd).await["models"][0]["id"], "local");
    let request = &server.await.unwrap()[0];
    assert!(request.starts_with("GET /v1/models HTTP/1.1"));
    assert!(!request.contains("authorization:"));
}

#[tokio::test]
async fn model_draft_reuses_secrets_only_on_same_origin() {
    let (f, vault) = fixture().await;
    let http = Http::new().await;
    let url = http.url.clone();
    let saved = f.cmd(json!({"type":"put_llm_profile","apiKey":"primary","value":{
        "name":"test","baseUrl":format!("{url}/v1"),"extraHeaders":{"Authorization":"Bearer custom"}
    }})).await;
    let other = Http::new().await;
    let mut cmd = json!({"type":"list_provider_models","providerKind":"open_ai_compat","baseUrl":other.url,"profileId":saved["id"]});
    let before = vault.contents.lock().unwrap().clone();
    for (draft, headers, key) in [
        (other.url.clone(), json!({}), None),
        (
            url.replace("127.0.0.1", "localhost"),
            json!({"authorization":"[redacted]"}),
            Some("fresh"),
        ),
        (url.replace("http:", "https:"), json!({}), None),
    ] {
        let mut bad = cmd.clone();
        bad["baseUrl"] = json!(draft);
        bad["extraHeaders"] = headers;
        bad["apiKey"] = json!(key);
        let err = f.request("command", bad).await;
        assert_eq!(err["error"]["code"], "model.credential");
        assert_eq!(
            err["error"]["message"],
            "服务地址已变更，请重新填写密钥后再拉取模型。"
        );
    }
    cmd["apiKey"] = json!("fresh");
    let server = other.serve(vec![response(json!({"data":[]}))]);
    f.cmd(cmd.clone()).await;
    let headers = &server.await.unwrap()[0];
    assert!(headers.contains("Bearer fresh") && !headers.contains("primary"));
    cmd["apiKey"] = Value::Null;
    cmd["baseUrl"] = json!(format!("{url}/route?route=x#"));
    let server = http.serve(vec![response(json!([])), response(json!([]))]);
    f.cmd(cmd.clone()).await;
    cmd["extraHeaders"] = json!({"authorization":"[redacted]"});
    f.cmd(cmd.clone()).await;
    let requests = server.await.unwrap();
    assert!(requests[0].starts_with("GET /route?route=x HTTP/1.1"));
    assert!(requests[0].contains("Bearer primary"));
    assert!(requests[1].contains("Bearer custom") && !requests[1].contains("primary"));
    assert_eq!(*vault.contents.lock().unwrap(), before);
    cmd["extraHeaders"] = json!({"x-api-key":"[redacted]"});
    assert_eq!(
        f.request("command", cmd.clone()).await["error"]["code"],
        "model.credential"
    );
    cmd["extraHeaders"] = json!({});
    cmd["baseUrl"] = json!("https://remote.example/v1");
    for id in [Value::Null, json!("missing")] {
        cmd["profileId"] = id;
        assert_eq!(
            f.request("command", cmd.clone()).await["error"]["code"],
            "model.credential"
        );
    }
}

#[tokio::test]
async fn list_failures_never_echo_queries_credentials_or_provider_details() {
    let f = Fixture::new().await;
    for (status, code) in [
        ("401 Unauthorized", "provider.auth"),
        ("429 Busy", "provider.rate_limit"),
        ("302 Found", "provider.rejected"),
        ("200 OK", "provider.protocol"),
    ] {
        let http = Http::new().await;
        let cmd = json!({"type":"list_provider_models","providerKind":"gemini","baseUrl":format!("{}?route=private-route",http.url),"apiKey":"private-key"});
        let server = async {
            let req = http.read().await;
            let body = if status == "200 OK" {
                vec![b' '; (4 << 20) + 1]
            } else {
                b"private-route private-key".to_vec()
            };
            req.reply_status(status, JSON, &body).await;
        };
        let (result, ()) = tokio::join!(f.request("command", cmd), server);
        assert_eq!(result["error"]["code"], code);
        assert!(!result.to_string().contains("private"));
    }
}

#[tokio::test]
async fn deleting_a_shared_profile_key_waits_for_the_last_reference() {
    let (f, vault) = fixture().await;
    let first = f
        .cmd(json!({"type":"put_llm_profile","apiKey":"shared","value":{"name":"first"}}))
        .await;
    let second = f.cmd(json!({"type":"put_llm_profile","value":{"name":"second","secretRef":first["secretRef"]}})).await;
    let delete =
        |profile: &Value| json!({"type":"delete_resource","kind":"llm_profile","id":profile["id"]});
    f.cmd(delete(&first)).await;
    assert_eq!(
        vault.get(second["secretRef"].as_str().unwrap()).unwrap(),
        "shared"
    );
    f.cmd(delete(&second)).await;
    assert!(vault.contents.lock().unwrap().is_empty());
}

#[tokio::test]
async fn xray_warns_and_returns_lexical_hits_when_query_embedding_and_rerank_fail() {
    let f = Fixture::new().await;
    let http = Http::new().await;
    for role in ["embedding", "rerank"] {
        f.cmd(json!({"type":"put_llm_profile","value":{"name":role,"model":role,"baseUrl":http.url,"id":role,"isDefault":role=="chat"}})).await;
    }
    f.cmd(json!({"type":"put_app_settings","value":{"modelBindings":{"embedding":"embedding","rerank":"rerank"}}})).await;
    f.cmd(json!({"type":"put_recall_settings","value":{"enableEmbedding":true}}))
        .await;
    let s = f
        .cmd(json!({"type":"create_session","inlineScenario":{}}))
        .await;
    f.cmd(json!({"type":"commit_cognition","sessionId":s["id"],"patch":{"claims":[{"subjectEntityId":"我","predicate":"custom","value":"老码头"}]}})).await;
    let q = json!({"type":"recall_x_ray","sessionId":s["id"],"text":"老码头"});
    f.q(q.clone()).await;
    http.read()
        .await
        .reply(JSON, br#"{"data":[{"embedding":[1,0]}]}"#)
        .await;
    logged(&f, "向量回填完成").await;
    f.cmd(
        json!({"type":"put_recall_settings","value":{"enableEmbedding":true,"enableRerank":true}}),
    )
    .await;
    let fail = async {
        for path in ["/embeddings", "/rerank"] {
            let request = http.read().await;
            assert!(request.headers.contains(path));
            request
                .reply_status("400 Bad Request", JSON, b"invalid")
                .await;
        }
    };
    let (ray, ()) = tokio::time::timeout(std::time::Duration::from_secs(3), async {
        tokio::join!(f.q(q), fail)
    })
    .await
    .unwrap();
    assert!(
        ray.to_string().contains("老码头") && ray.to_string().contains("fts"),
        "{ray}"
    );
    let warnings = f
        .q(json!({"type":"list_dev_logs","category":"cognition","level":"warn"}))
        .await;
    assert!(
        warnings.to_string().contains("向量召回不可用")
            && warnings.to_string().contains("精排不可用")
    );
    assert_eq!(warnings[0]["traceId"], warnings[1]["traceId"]);
}

#[tokio::test]
async fn safe_mode_logs_full_request_and_http_error_without_credentials() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let http = Http::new().await;
    f.cmd(json!({"type":"put_app_settings","value":{"safeMode":true}}))
        .await;
    f.cmd(json!({"type":"put_llm_profile","value":{"name":"测试","model":"demo","baseUrl":format!("{}?route=east",http.url),
        "extraHeaders":{"Authorization":"Bearer opaque-value", "X-Project":"public-id"},
        "extraBodyJson":r#"{"api_key":"hidden-body-key","max_tokens":2048}"#}})).await;
    let content = "港口灯塔".repeat(1400);
    let g = f
        .cmd(json!({"type":"send_message","sessionId":s["id"],"content":content}))
        .await;
    let req = http.read().await;
    let body = format!(
        "Request contains an invalid argument. {} END_OF_BODY opaque-value https://user:pass@relay/path?key=hidden-query&alt=sse",
        "测试".repeat(7000)
    );
    req.reply_status("400 Bad Request\r\nx-request-id: req-123\r\ncf-ray: edge\r\nx-debug: proxy\r\nset-cookie: hidden-cookie\r\nauthorization: hidden-auth",JSON,body.as_bytes()).await;
    logged(&f, "生成失败").await;
    let logs = f
        .q(json!({"type":"list_dev_logs","traceId":g["generationId"]}))
        .await
        .to_string();
    for expected in [
        "HTTP 400",
        "content-type: application/json",
        "x-request-id: req-123",
        "cf-ray: edge",
        "x-debug: proxy",
        "invalid argument",
        "END_OF_BODY",
        "alt=sse",
        "route=east",
        "safeMode=true",
        "skipped(safeMode)",
        "public-id",
        &content,
    ] {
        assert!(logs.contains(expected), "missing {expected}");
    }
    for secret in ["opaque-value", "hidden-", "user:pass"] {
        assert!(!logs.contains(secret), "{secret}");
    }
}

#[tokio::test]
async fn connect_failure_logs_target_and_source_chain_but_keeps_public_error_generic() {
    let f = Fixture::new().await;
    let s = f.session().await;
    let http = Http::new().await;
    let base = http.url.clone();
    drop(http);
    f.cmd(json!({"type":"put_llm_profile","apiKey":"private-credential","value":{"name":"测试","model":"demo","baseUrl":format!("{base}?route=east")}})).await;
    let g = f.cmd(json!({"type":"next_turn","sessionId":s["id"]})).await;
    logged(&f, "生成失败").await;
    let logs = f.q(json!({"type":"list_dev_logs","traceId":g["generationId"],"level":"error","search":"connect"})).await.to_string();
    assert!(
        logs.contains(&format!("{base}/v1/chat/completions?route=east"))
            && logs.contains("tcp connect"),
        "{logs}"
    );
    assert!(!logs.contains("private-credential"));
    let events = f
        .q(json!({"type":"events","after":g["cursor"]}))
        .await
        .to_string();
    assert!(events.contains("provider.uncertain") && !events.contains(&base));
}
