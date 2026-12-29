use serde_json::{Value, json};
use std::{
    fs,
    path::{Path, PathBuf},
    process::{Command, Output},
};

struct Temp(PathBuf);
impl Temp {
    fn new() -> Self {
        let path = std::env::temp_dir().join(api::id());
        fs::create_dir(&path).unwrap();
        Self(path)
    }
    fn run(&self, args: &[&str], valid: bool) -> Output {
        let output = Command::new(env!("CARGO_BIN_EXE_story-cli"))
            .current_dir(&self.0)
            .args(args)
            .output()
            .unwrap();
        assert_eq!(output.status.success(), valid, "{args:?}: {output:?}");
        output
    }
    fn check(&self, path: &str, valid: bool) -> Value {
        let output = self.run(&["check", path, "--json"], valid);
        let v: Value = serde_json::from_slice(&output.stdout).unwrap();
        assert_eq!(v["valid"], valid);
        assert_eq!(v["errors"] == 0, valid);
        v
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn flags_never_create_database_files() {
    let t = Temp::new();
    for flag in ["-h", "--help"] {
        let output = t.run(&[flag], true);
        let help = String::from_utf8(output.stdout).unwrap();
        assert!(help.contains("用法") && help.contains("story-cli check"));
    }
    for flag in ["-V", "--version"] {
        let output = t.run(&[flag], true);
        assert_eq!(
            String::from_utf8(output.stdout).unwrap().trim(),
            concat!("story-cli ", env!("CARGO_PKG_VERSION"))
        );
    }
    let output = t.run(&["--bad-flag"], false);
    let error = String::from_utf8(output.stderr).unwrap();
    assert!(error.contains("--bad-flag") && error.contains("--help"));
    assert!(fs::read_dir(&t.0).unwrap().next().is_none());
}

fn sample() -> &'static str {
    concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../samples/重生高中之我的大脑有AI.vela"
    )
}

#[test]
fn author_round_trip_rehashes_ui_deduplicates_images_and_imports() {
    let t = Temp::new();
    t.check(sample(), true);
    t.run(&["unpack", sample(), "work"], true);
    let root = t.0.join("work");
    let scenario_path = root.join("scenario.json");
    let mut scenario: Value = serde_json::from_slice(&fs::read(&scenario_path).unwrap()).unwrap();
    let original = scenario["uiBundleAssetId"].clone();
    scenario["title"] = json!("下一幕");
    scenario["cast"][0]["appearance"]["avatarAssetId"] = scenario["coverAssetId"].clone();
    fs::write(&scenario_path, scenario.to_string()).unwrap();
    fs::write(root.join("ui.html"), "<h1>第二幕</h1>").unwrap();
    t.check("work", true);
    t.run(&["pack", "work", "-o", "updated.vela"], true);
    t.check("updated.vela", true);
    let c = storage::backup::workspace().unwrap();
    let reader =
        storage::package::Reader::new(fs::File::open(t.0.join("updated.vela")).unwrap()).unwrap();
    let summary =
        storage::backup::import_pack(&c, reader, api::ScenarioImportMode::Copy, None).unwrap();
    assert_eq!(summary.title, "下一幕");
    assert_ne!(json!(summary.ui_bundle_asset_id), original);
    assert_eq!(
        c.query_row("SELECT count(*) FROM assets", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        2
    );
    let (_, bytes) =
        storage::assets::bytes(&c, summary.ui_bundle_asset_id.as_ref().unwrap()).unwrap();
    assert_eq!(String::from_utf8(bytes).unwrap(), "<h1>第二幕</h1>");
}

#[test]
fn stage_mode_defaults_to_inline_and_warns_only_for_immersive_without_ui() {
    let t = Temp::new();
    let src = t.0.join("src");
    fs::create_dir(&src).unwrap();
    let pack = |name: &str, expected: &str, warnings: u64| {
        t.run(&["pack", "src", "-o", name], true);
        let report = t.check(name, true);
        assert_eq!(report["warnings"], warnings);
        if warnings > 0 {
            assert_eq!(report["issues"][0]["path"], "stageMode");
            assert_eq!(report["issues"][0]["severity"], "warning");
        }
        let mut reader =
            storage::package::Reader::new(fs::File::open(t.0.join(name)).unwrap()).unwrap();
        let mut read = |path| serde_json::from_slice::<Value>(&reader.read(path).unwrap()).unwrap();
        assert!(read("manifest.json").get("stageMode").is_none());
        let scenario = read("scenario.json");
        assert_eq!(scenario["stageMode"], expected);
        scenario
    };

    let mut draft = json!({"title":"探索","openings":["入口"]});
    fs::write(src.join("scenario.json"), draft.to_string()).unwrap();
    pack("default.vela", "inline", 0);

    draft["stageMode"] = json!("immersive");
    fs::write(src.join("scenario.json"), draft.to_string()).unwrap();
    pack("missing-ui.vela", "immersive", 1);

    fs::write(src.join("ui.html"), "<main>入口</main>").unwrap();
    let game = pack("game.vela", "immersive", 0);
    assert!(game["uiBundleAssetId"].is_string());
}

#[test]
fn check_reports_parse_schema_seed_and_asset_failures_without_writing_bad_output() {
    let t = Temp::new();
    let path = t.0.join("bad.vela");
    fs::write(&path, "{").unwrap();
    t.check("bad.vela", false);
    t.run(&["unpack", sample(), "broken"], true);
    let scenario = t.0.join("broken/scenario.json");
    let mut draft: Value = serde_json::from_slice(&fs::read(&scenario).unwrap()).unwrap();
    draft["world"]["calendar"]["hour"] = json!(27);
    draft["title"] = json!("");
    fs::write(scenario, draft.to_string()).unwrap();
    let issues = t.check("broken", false)["issues"].to_string();
    assert!(issues.contains("world.calendar.hour") && issues.contains("title"));
    t.run(&["unpack", "bad.vela", "fail"], false);
    assert!(!t.0.join("fail").exists());
    t.run(&["unpack", sample(), "work"], true);
    let root = t.0.join("work");
    fs::write(root.join("ui.html"), vec![b'a'; 4 * 1024 * 1024 + 1]).unwrap();
    t.run(&["pack", "work", "-o", "fail"], false);
    assert!(!t.0.join("fail").exists());
}

#[test]
fn unpack_ignores_untrusted_ids_and_pack_rejects_outside_paths() {
    let t = Temp::new();
    t.run(&["unpack", sample(), "src"], true);
    let scenario = t.0.join("src/scenario.json");
    let mut draft: Value = serde_json::from_slice(&fs::read(&scenario).unwrap()).unwrap();
    draft["id"] = json!("../leak");
    fs::write(scenario, draft.to_string()).unwrap();
    t.run(&["pack", "src", "-o", "input"], true);
    t.run(&["unpack", "input", "work"], true);
    t.run(&["unpack", "input", "work"], false);
    assert!(!t.0.join("leak").exists());
    let path = t.0.join(Path::new("work/manifest.json"));
    let mut manifest: Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
    manifest["assets"][0]["path"] = json!("../input");
    fs::write(path, manifest.to_string()).unwrap();
    t.run(&["pack", "work", "-o", "fail"], false);
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink(t.0.join("work"), t.0.join("other")).unwrap();
        t.run(&["unpack", "input", "other"], false);
    }
}

#[test]
fn plugin_check_pack_unpack_round_trip_rehashes_and_rejects_bad_scripts_and_paths() {
    let t = Temp::new();
    let src = t.0.join("src");
    fs::create_dir_all(src.join("hooks")).unwrap();
    fs::create_dir(src.join("assets")).unwrap();
    fs::write(src.join("manifest.json"),json!({"format":"velaria-plugin-v2","name":"example","version":"1.0.0","pluginId":"org.example",
        "hooks":[{"id":"decorate","order":3,"transport":"script","event":"on_stream_delta"},
            {"id":"before","order":4,"transport":"script","event":"before_director"},
            {"id":"after","order":5,"transport":"script","event":"after_director"}],"extension":{"id":"page","quickActions":[{"id":"open","label":"面板","kind":"open_panel"}]}}).to_string()).unwrap();
    for name in ["4_before.js", "5_after.js"] {
        fs::write(src.join("hooks").join(name), "e=>({})").unwrap();
    }
    fs::write(src.join("ui.html"), "<main/>").unwrap();
    fs::write(
        src.join("hooks/3_decorate.js"),
        "function handle(e) {return {emit:e.delta}}",
    )
    .unwrap();
    fs::write(src.join("assets/icon.png"), [1, 2, 3]).unwrap();
    fs::write(src.join("assets/music.ogg"), b"test").unwrap();
    fs::write(src.join("assets/story.json"), b"{}").unwrap();
    let check = |path: &str, valid: bool| {
        let out = t.run(&["plugin", "check", path, "--json"], valid);
        let report: Value = serde_json::from_slice(&out.stdout).unwrap();
        assert_eq!(report["valid"], valid);
    };
    check("src", true);
    t.run(&["plugin", "pack", "src", "-o", "demo.velaplugin"], true);
    check("demo.velaplugin", true);
    t.check("demo.velaplugin", true);
    t.check("src", true);
    t.run(&["plugin", "unpack", "demo.velaplugin", "work"], true);
    let work = t.0.join("work");
    assert!(work.join("hooks/3_decorate.js").is_file());
    let read = |name: &str| {
        serde_json::from_slice::<Value>(
            &storage::package::Reader::new(fs::File::open(t.0.join(name)).unwrap())
                .unwrap()
                .read("manifest.json")
                .unwrap(),
        )
        .unwrap()
    };
    let mut pack = read("demo.velaplugin");
    let manifest: Value =
        serde_json::from_slice(&fs::read(work.join("manifest.json")).unwrap()).unwrap();
    assert_eq!(manifest["quickActions"], pack["quickActions"]);
    assert_eq!(pack["quickActions"][0]["kind"], "open_panel");
    t.run(&["pack", "work", "-o", "again.velaplugin"], true);
    let again = read("again.velaplugin");
    assert_eq!(again["assets"], manifest["assets"]);
    assert_eq!(
        again["extension"]["assetIds"],
        manifest["extension"]["assetIds"]
    );
    let mut invalid = manifest.clone();
    invalid["quickActions"] = json!([{"id":"run","label":"执行","kind":"run_action"}]);
    fs::write(work.join("manifest.json"), invalid.to_string()).unwrap();
    let out = t.run(&["plugin", "check", "work", "--json"], false);
    let report: Value = serde_json::from_slice(&out.stdout).unwrap();
    assert_eq!(
        report["issues"][0]["message"],
        "声明 run_action 快捷动作的插件必须包含 on_quick_action 脚本 Hook"
    );
    invalid["quickActions"] = json!(
        (0..4)
            .map(|i| json!({"id":i.to_string(),"label":"面板","kind":"open_panel"}))
            .collect::<Vec<_>>()
    );
    fs::write(work.join("manifest.json"), invalid.to_string()).unwrap();
    check("work", false);
    t.run(
        &["plugin", "pack", "work", "-o", "invalid.velaplugin"],
        false,
    );
    fs::write(work.join("manifest.json"), manifest.to_string()).unwrap();
    let id = pack["assets"][0]["id"].as_str().unwrap().to_owned();
    fs::write(
        work.join(pack["assets"][0]["path"].as_str().unwrap()),
        [4, 5, 6],
    )
    .unwrap();
    fs::write(work.join("ui.html"), format!("<span>{id}</span>")).unwrap();
    t.run(&["plugin", "pack", "work", "-o", "edited.velaplugin"], true);
    let edited = read("edited.velaplugin");
    assert_eq!(edited["quickActions"], manifest["quickActions"]);
    assert_ne!(edited["assets"][0]["id"], id);
    assert_eq!(
        edited["assets"][0]["id"],
        edited["extension"]["assetIds"][0]
    );
    assert!(!edited.to_string().contains(&id));
    fs::write(work.join("hooks/3_decorate.js"), "function broken( {").unwrap();
    check("work", false);
    pack["hooks"][0]["id"] = json!("../../leak");
    storage::package::write(t.0.join("malformed").to_str().unwrap(), 0, |out| {
        out.add("manifest.json", pack.to_string().as_bytes())
    })
    .unwrap();
    t.run(&["plugin", "unpack", "malformed", "bad"], false);
    assert!(!t.0.join("bad").exists());
    pack["hooks"][0]["id"] = json!("ok");
    pack["updateUrl"] = json!("http://localhost");
    storage::package::write(t.0.join("malformed").to_str().unwrap(), 0, |out| {
        out.add("manifest.json", pack.to_string().as_bytes())
    })
    .unwrap();
    check("malformed", false);
}

#[test]
fn ui_asset_unpack_edit_pack_remaps_image_id() {
    let t = Temp::new();
    let c = storage::backup::workspace().unwrap();
    let image = storage::assets::put(&c, "image/png", b"one", false).unwrap();
    let draft = serde_json::from_value(json!({"title":"界面","openings":["开始"],"uiAssets":[{"name":"bg","imageAssetId":image.id}]})).unwrap();
    storage::backup::export_pack(
        &c,
        None,
        Some(Box::new(draft)),
        t.0.join("input").to_str().unwrap(),
    )
    .unwrap();
    t.run(&["unpack", "input", "work"], true);
    let path = t.0.join(format!("work/assets/{}.png", image.id));
    assert_eq!(fs::read(&path).unwrap(), b"one");
    fs::write(path, b"two").unwrap();
    t.run(&["pack", "work", "-o", "next.vela"], true);
    t.check("next.vela", true);
    let s = storage::backup::load_pack(
        Some(&c),
        storage::package::Reader::new(fs::File::open(t.0.join("next.vela")).unwrap()).unwrap(),
    )
    .unwrap();
    let next = &s.ui_assets[0];
    assert_eq!(next.name, "bg");
    assert_ne!(next.image_asset_id, image.id);
    assert_eq!(
        storage::assets::bytes(&c, &next.image_asset_id).unwrap().1,
        b"two"
    );
}

#[test]
fn swapped_plugin_assets_remap_ui_and_hook_once() {
    let t = Temp::new();
    let src = t.0.join("src");
    fs::create_dir_all(src.join("assets")).unwrap();
    fs::create_dir(src.join("hooks")).unwrap();
    fs::write(
        src.join("manifest.json"),
        json!({
            "format":"velaria-plugin-v2","name":"test","version":"1","pluginId":"swap",
            "hooks":[{"id":"show","order":1,"transport":"script"}]
        })
        .to_string(),
    )
    .unwrap();
    let a = storage::package::digest(b"first");
    let b = storage::package::digest(b"second");
    let html = |x: &str, y: &str| format!("<main>试听 {x} {y} {x} 0{a}</main>");
    let hook = |x: &str, y: &str| format!("e=>({{emit:'{y} {x}'}})");
    fs::write(src.join("ui.html"), html(&a, &b)).unwrap();
    fs::write(src.join("hooks/1_show.js"), hook(&a, &b)).unwrap();
    fs::write(src.join("assets/a.flac"), b"first").unwrap();
    fs::write(src.join("assets/b.flac"), b"second").unwrap();
    t.run(&["plugin", "pack", "src", "-o", "demo.velaplugin"], true);
    t.run(&["plugin", "unpack", "demo.velaplugin", "work"], true);
    let work = t.0.join("work/assets");
    fs::write(work.join(format!("{a}.flac")), b"second").unwrap();
    fs::write(work.join(format!("{b}.flac")), b"first").unwrap();
    t.run(&["plugin", "pack", "work", "-o", "swap.velaplugin"], true);
    let p = runtime::plugins::load(&t.0.join("swap.velaplugin")).unwrap();
    assert_eq!(p.assets[0].mime_type, "audio/flac");
    let e = p.extension.unwrap();
    assert_eq!(e.entry_html, html(&b, &a));
    assert_eq!(e.asset_ids, [b.clone(), a.clone()]);
    assert_eq!(p.hooks[0].script, hook(&b, &a));
}

#[test]
fn unpack_publishes_only_after_final_validation() {
    let t = Temp::new();
    let output = t.0.join("out");
    fs::create_dir(&output).unwrap();
    let c = storage::backup::workspace().unwrap();
    let draft = serde_json::from_value(json!({"title":"test","openings":["start"]})).unwrap();
    let path = t.0.join("good.vela");
    storage::backup::export_pack(&c, None, Some(Box::new(draft)), path.to_str().unwrap()).unwrap();
    let mut input = storage::package::Reader::new(fs::File::open(path).unwrap()).unwrap();
    storage::package::write(t.0.join("bad.vela").to_str().unwrap(), 0, |out| {
        for name in ["manifest.json", "scenario.json"] {
            out.add(name, &input.read(name)?)?;
        }
        out.add("assets/extra.png", b"extra")
    })
    .unwrap();
    t.run(&["unpack", "bad.vela", "out"], false);
    assert_eq!(fs::read_dir(&output).unwrap().count(), 0);
    assert_eq!(fs::read_dir(&t.0).unwrap().count(), 3);
    t.run(&["unpack", "good.vela", "out"], true);
    assert!(output.join("scenario.json").is_file());
}

#[test]
fn game_card_project_rehashes_scripts_and_data_with_portable_paths() {
    use storage::{assets, backup, package};
    let t = Temp::new();
    let c = backup::workspace().unwrap();
    let put = |mime, data: &[u8]| assets::put(&c, mime, data, false).unwrap().id;
    let script = put("text/javascript", b"e => ({})");
    let data = put("application/json", br#"{"floor":1}"#);
    let audio = put("audio/flac", b"music");
    let draft = serde_json::from_value(json!({
        "title":"迷宫","openings":["入口"],
        "uiAssets":[{"name":"bgm","imageAssetId":audio}],
        "dataAssets":[{"name":"../迷宫","dataAssetId":data}],
        "scripts":[{"id":"room","name":"场景","order":-2,"event":"before_prompt_assemble","scriptAssetId":script}]
    })).unwrap();
    let path = t.0.join("game.vela");
    backup::export_pack(&c, None, Some(Box::new(draft)), path.to_str().unwrap()).unwrap();
    t.check("game.vela", true);
    t.run(&["unpack", "game.vela", "src"], true);
    let src = t.0.join("src");
    let manifest: Value =
        serde_json::from_slice(&fs::read(src.join("manifest.json")).unwrap()).unwrap();
    let path_for = |id: &str| {
        manifest["assets"]
            .as_array()
            .unwrap()
            .iter()
            .find(|a| a["id"] == id)
            .unwrap()["path"]
            .as_str()
            .unwrap()
    };
    assert_eq!(path_for(&script), "hooks/-2_room.js");
    assert_eq!(path_for(&audio), format!("assets/{audio}.flac"));
    assert_eq!(
        path_for(&data),
        format!("data/{}.json", &package::digest("../迷宫".as_bytes())[..16])
    );
    let js = src.join(path_for(&script));
    let table = src.join(path_for(&data));
    fs::write(&js, "function handle(").unwrap();
    t.check("src", false);
    t.run(&["pack", "src", "-o", "bad.vela"], false);
    fs::write(&js, "e => ({hookState: 2})").unwrap();
    fs::write(&table, "[1,]").unwrap();
    t.check("src", false);
    fs::write(&table, "[2]").unwrap();
    t.check("src", true);
    t.run(&["pack", "src", "-o", "next.vela"], true);
    t.check("next.vela", true);
    t.run(&["unpack", "next.vela", "out"], true);
    let updated: Value =
        serde_json::from_slice(&fs::read(t.0.join("out/scenario.json")).unwrap()).unwrap();
    assert_eq!(
        updated["dataAssets"][0]["dataAssetId"],
        package::digest(b"[2]")
    );
    assert_eq!(updated["dataAssets"][0]["name"], "../迷宫");
    assert_eq!(
        updated["scripts"][0]["scriptAssetId"],
        package::digest(b"e => ({hookState: 2})")
    );
    assert_eq!(updated["uiAssets"][0]["imageAssetId"], audio);
    fs::write(js, vec![b'x'; (2 << 20) + 1]).unwrap();
    t.check("src", false);
    fs::write(src.join("hooks/-2_room.js"), "({})").unwrap();
    fs::write(table, vec![b' '; (16 << 20) + 1]).unwrap();
    t.check("src", false);
}

#[test]
fn named_data_and_hooks_can_be_authored_without_manifest() {
    let t = Temp::new();
    let src = t.0.join("src");
    fs::create_dir_all(src.join("data")).unwrap();
    fs::create_dir(src.join("hooks")).unwrap();
    fs::write(src.join("data/rooms.json"), "[]").unwrap();
    fs::write(src.join("hooks/0_game.js"), "({})").unwrap();
    fs::write(
        src.join("scenario.json"),
        json!({"title":"探索","openings":["入口"],
            "dataAssets":[{"name":"rooms"}],
            "scripts":[{"id":"game","name":"关卡","event":"before_prompt_assemble","order":0}]
        })
        .to_string(),
    )
    .unwrap();
    t.run(&["pack", "src", "-o", "game.vela"], true);
    t.check("game.vela", true);
}

#[test]
fn remote_media_prefixes_survive_offline_preview_import_and_unpack() {
    let t = Temp::new();
    let src = t.0.join("src");
    fs::create_dir(&src).unwrap();
    let write = |prefix: &str| {
        fs::write(
            src.join("scenario.json"),
            json!({
                "title":"画廊", "openings":["展览开幕。"],
                "mediaOrigins":[prefix, "https://mirror.example.org/"]
            })
            .to_string(),
        )
        .unwrap();
    };
    write("http://localhost");
    t.check("src", false);
    t.run(&["pack", "src", "-o", "bad.vela"], false);
    assert!(!t.0.join("bad.vela").exists());
    write("https://CDN.example.org/story");
    t.check("src", true);
    t.run(&["pack", "src", "-o", "media.vela"], true);
    t.check("media.vela", true);
    let expected = [
        "https://cdn.example.org/story/",
        "https://mirror.example.org/",
    ];
    let c = storage::backup::workspace().unwrap();
    let path = t.0.join("media.vela");
    let path = path.to_str().unwrap();
    let preview = storage::backup::inspect(&c, path).unwrap();
    assert_eq!(preview.media_origins, expected);
    assert_eq!(preview.asset_count, 0);
    assert_eq!(preview.total_asset_bytes, 0);
    let reader = storage::package::Reader::open(path).unwrap();
    let imported =
        storage::backup::import_pack(&c, reader, api::ScenarioImportMode::Copy, None).unwrap();
    assert_eq!(imported.media_origins, expected);
    t.run(&["unpack", "media.vela", "out"], true);
    let unpacked: Value =
        serde_json::from_slice(&fs::read(t.0.join("out/scenario.json")).unwrap()).unwrap();
    assert_eq!(unpacked["mediaOrigins"], json!(expected));
}
