use super::*;
use std::collections::HashSet;

pub mod media_origins;

fn definition_issues(s: &Scenario) -> Vec<ScenarioHealthIssue> {
    let mut issues = vec![];
    let mut error = |path: String, message: &str| {
        issues.push(ScenarioHealthIssue {
            severity: "error".into(),
            path,
            message: message.into(),
        })
    };
    let valid_name = |name: &str| !name.trim().is_empty() && name.chars().count() <= 64;
    let invalid_name = "名称不能为空或超过 64 个字符。";
    let mut ui_names = HashSet::new();
    for (i, asset) in s.ui_assets.iter().enumerate() {
        if !valid_name(&asset.name) {
            error(format!("uiAssets[{i}].name"), invalid_name);
        } else if !ui_names.insert(asset.name.trim()) {
            error(format!("uiAssets[{i}].name"), "资产名称重复。");
        }
    }
    let mut names = HashSet::new();
    let mut paths = HashSet::new();
    for (i, asset) in s.data_assets.iter().enumerate() {
        if !valid_name(&asset.name) {
            error(format!("dataAssets[{i}].name"), invalid_name);
        } else if !names.insert(package::path_key(asset.name.trim()))
            || !paths.insert(package::path_key(&data_path(asset)))
        {
            error(format!("dataAssets[{i}].name"), "资产名称或导出路径重复。");
        }
    }
    let mut ids = HashSet::new();
    for (i, hook) in s.scripts.iter().enumerate() {
        if !valid_name(&hook.name) {
            error(format!("scripts[{i}].name"), invalid_name);
        }
        if hook.id.len() > 64 || plugins::identifier(&hook.id).is_err() || !ids.insert(&hook.id) {
            error(
                format!("scripts[{i}].id"),
                "脚本标识须为 1–64 位合法标识且剧本内唯一。",
            );
        } else if !paths.insert(package::path_key(&script_path(hook))) {
            error(format!("scripts[{i}].id"), "脚本导出路径重复。");
        }
        if hook.event == HookEvent::OnQuickAction {
            error(format!("scripts[{i}].event"), "剧本脚本不支持快捷动作。");
        }
    }
    issues
}

pub fn prepare_definitions(s: &mut Scenario) -> Result<()> {
    s.media_origins = media_origins::normalize(&s.media_origins)?;
    if let Some(issue) = definition_issues(s).first() {
        return Err(invalid(&format!("{}：{}", issue.path, issue.message)));
    }
    Ok(())
}

pub(crate) fn prepare(s: &mut Scenario) -> Result<()> {
    providers::normalize_notes(&mut s.director_notes)?;
    if let Some(style) = &mut s.style {
        templates::normalize_style(style)?;
    }
    prepare_definitions(s)?;
    if s.id.trim().is_empty() {
        s.id = id();
    }
    if s.work_id.trim().is_empty() {
        s.work_id = s.id.clone();
    }
    if s.version.trim().is_empty() {
        s.version = "1.0.0".into();
    }
    let mut ids = HashSet::new();
    for actor in &mut s.cast {
        if actor.id.trim().is_empty() {
            actor.id = id();
        }
        if !ids.insert(&actor.id) {
            return Err(invalid("出场角色标识重复。"));
        }
    }
    if s.lead_character_id.is_none() {
        s.lead_character_id = s.cast.first().map(|a| a.id.clone());
    } else if s.lead().is_none() {
        return Err(invalid("领衔角色不在剧本中。"));
    }
    for skill in &mut s.skills {
        if skill.id.trim().is_empty() {
            skill.id = id();
        }
    }
    let mut keys = HashSet::new();
    for t in &s.trackers {
        if !keys.insert(t.key.trim()) || t.normalize(&t.initial_value).is_none() {
            return Err(invalid("轨道初始值无效或键重复。"));
        }
    }
    Ok(())
}

fn runtime_assets(s: &Scenario) -> Vec<(String, &str)> {
    let mut links = vec![];
    for (i, asset) in s.ui_assets.iter().enumerate() {
        links.push((
            format!("uiAssets[{i}].imageAssetId"),
            asset.image_asset_id.as_str(),
        ));
    }
    for (i, a) in s.data_assets.iter().enumerate() {
        links.push((
            format!("dataAssets[{i}].dataAssetId"),
            a.data_asset_id.as_str(),
        ));
    }
    for (i, h) in s.scripts.iter().enumerate() {
        links.push((
            format!("scripts[{i}].scriptAssetId"),
            h.script_asset_id.as_str(),
        ));
    }
    links
}

pub fn asset_links<'a>(s: &'a Scenario) -> Vec<(String, &'a str)> {
    let mut links = vec![];
    if let Some(k) = &s.cover_asset_id {
        links.push(("coverAssetId".into(), k.as_str()));
    }
    if let Some(k) = &s.ui_bundle_asset_id {
        links.push(("uiBundleAssetId".into(), k.as_str()));
    }
    links.extend(runtime_assets(s));
    let mut images = |path: &str, avatar: Option<&'a str>, reference: Option<&'a str>| {
        if let Some(k) = avatar {
            links.push((format!("{path}.avatarAssetId"), k));
        }
        if let Some(k) = reference {
            links.push((format!("{path}.referenceAssetId"), k));
        }
    };
    for (i, actor) in s.cast.iter().enumerate() {
        let a = &actor.appearance;
        images(
            &format!("cast[{i}].appearance"),
            a.avatar_asset_id.as_deref(),
            a.reference_asset_id.as_deref(),
        );
    }
    if let Some(p) = &s.default_player_preset {
        images(
            "defaultPlayerPreset",
            p.avatar_asset_id.as_deref(),
            p.reference_asset_id.as_deref(),
        );
    }
    links
}

pub fn script_path(h: &ScenarioScript) -> String {
    format!("hooks/{}_{}.js", h.order, h.id)
}

pub fn data_path(a: &ScenarioDataAsset) -> String {
    let name = &a.name;
    let base = name
        .split('.')
        .next()
        .unwrap_or_default()
        .to_ascii_uppercase();
    if plugins::identifier(name).is_ok()
        && !matches!(base.as_str(), "CON" | "PRN" | "AUX" | "NUL")
        && !(base.len() == 4
            && (base.starts_with("COM") || base.starts_with("LPT"))
            && base.as_bytes()[3].is_ascii_digit())
    {
        format!("data/{name}.json")
    } else {
        format!("data/{}.json", &package::digest(name.as_bytes())[..16])
    }
}

/// Identical bytes share one manifest entry, even when several hooks use them.
pub(crate) fn file_paths(s: &Scenario) -> std::collections::HashMap<&str, String> {
    let mut paths = std::collections::HashMap::new();
    for a in &s.data_assets {
        paths
            .entry(a.data_asset_id.as_str())
            .or_insert_with(|| data_path(a));
    }
    for h in &s.scripts {
        paths
            .entry(h.script_asset_id.as_str())
            .or_insert_with(|| script_path(h));
    }
    paths
}

pub(crate) fn asset_error(path: &str, mime: &str, bytes: usize) -> Option<&'static str> {
    if path == "uiBundleAssetId" {
        if mime != "text/html" {
            return Some("微前端必须使用 HTML。");
        }
        if bytes > package::UI {
            return Some("微前端超过 4 MiB。");
        }
    } else if path.starts_with("dataAssets[") {
        if mime != "application/json" || bytes > package::JSON {
            return Some("静态数据必须为 JSON 且不能超过 16 MiB。");
        }
    } else if path.starts_with("scripts[") {
        if mime != "text/javascript" || bytes > HOOK_LIMIT {
            return Some("脚本必须为 text/javascript 且不能超过 2 MiB。");
        }
    } else if package::extension(mime).is_err()
        || !(mime.starts_with("image/")
            || path.starts_with("uiAssets[") && mime.starts_with("audio/"))
    {
        return Some("资产类型无效。");
    }
    if bytes == 0 || bytes > package::ASSET {
        return Some("资产为空或超过 64 MiB。");
    }
    None
}

fn check_asset(c: &Connection, path: &str, key: &str) -> Result<()> {
    let info = assets::info(c, key)?;
    if let Some(msg) = asset_error(path, &info.mime_type, info.byte_length as usize) {
        return Err(invalid(msg));
    }
    if matches!(
        info.mime_type.as_str(),
        "application/json" | "text/javascript" | "text/html" | "image/svg+xml"
    ) {
        package::check_text(&info.mime_type, &assets::bytes(c, key)?.1)?;
    }
    Ok(())
}

pub(crate) fn validate_runtime_assets(c: &Connection, s: &Scenario) -> Result<()> {
    for (path, key) in runtime_assets(s) {
        check_asset(c, &path, key)?;
    }
    Ok(())
}

/// Resolve by logical name in this session only. No caller-supplied asset ID.
pub fn read_data(c: &Connection, sid: &str, name: &str) -> Result<String> {
    let bytes: Vec<u8> = c
        .prepare_cached(
            "SELECT a.bytes FROM sessions s, json_each(s.scenario_snapshot,'$.dataAssets') d
         JOIN assets a ON a.id=d.value->>'dataAssetId'
         WHERE s.id=? AND s.deleted_at IS NULL AND d.value->>'name'=?
           AND a.mime_type='application/json' AND length(a.bytes)<=?",
        )?
        .query_row(params![sid, name, package::JSON as i64], |r| r.get(0))?;
    String::from_utf8(bytes).map_err(|_| invalid("数据必须为 UTF-8。"))
}

fn placeholders(text: &str) -> bool {
    let rest = text.replace("{{user}}", "").replace("{{char}}", "");
    !rest.contains("{{") && !rest.contains("}}")
}

pub(crate) fn opening_issues(s: &Scenario) -> Vec<ScenarioHealthIssue> {
    let mut issues = vec![];
    let Some(world) = &s.world else { return issues };
    let mut error = |path: String, message: String| {
        issues.push(ScenarioHealthIssue {
            severity: "error".into(),
            path,
            message,
        })
    };
    let player = s
        .default_player_preset
        .as_ref()
        .map(|p| p.name.as_str())
        .filter(|name| !name.trim().is_empty())
        .unwrap_or("我");
    let (mut state, patch, _) = cognition::seed_data(s, player, "");
    if state.clock.display().is_none() {
        let path = if world.calendar.hour >= 24 {
            "world.calendar.hour"
        } else if world.calendar.minute >= 60 {
            "world.calendar.minute"
        } else {
            "world.calendar"
        };
        error(path.into(), "开局日期或时间无效。".into());
        // Continue validating the seed independently of a broken calendar.
        state.clock = WorldClockState::default();
    }
    if let Err(reason) = compile(&state, None, patch, &id()) {
        let names: HashSet<_> = state
            .entities
            .iter()
            .map(|e| e.name.as_str())
            .chain(cognition::player_aliases(s))
            .collect();
        let mut missing = false;
        for (i, t) in world.seed_threads.iter().enumerate() {
            let path = format!("world.seedThreads[{i}]");
            if let Some(owner) = &t.owner_entity_id
                && !names.contains(owner.as_str())
            {
                error(
                    format!("{path}.ownerEntityId"),
                    format!("找不到实体「{owner}」。"),
                );
                missing = true;
            }
            for (j, name) in t.involved_entity_ids.iter().enumerate() {
                if !names.contains(name.as_str()) {
                    error(
                        format!("{path}.involvedEntityIds[{j}]"),
                        format!("找不到实体「{name}」。"),
                    );
                    missing = true;
                }
            }
        }
        if !missing {
            error("world".into(), reason);
        }
    }
    issues
}

pub fn health(c: &Connection, s: &Scenario) -> Result<Vec<ScenarioHealthIssue>> {
    let mut issues = opening_issues(s);
    issues.extend(definition_issues(s));
    let mut report = |severity: &str, path: &str, message: &str| {
        issues.push(ScenarioHealthIssue {
            severity: severity.into(),
            path: path.into(),
            message: message.into(),
        })
    };
    if let Err(Failure(e)) = media_origins::normalize(&s.media_origins) {
        report("error", "mediaOrigins", &e.message);
    }
    if s.title.trim().is_empty() {
        report("error", "title", "请填写剧本标题。");
    }
    if !s.openings.iter().any(|v| !v.trim().is_empty()) {
        report("error", "openings", "至少需要一条非空开幕白。");
    }
    if s.stage_mode == StageMode::Immersive && s.ui_bundle_asset_id.is_none() {
        report(
            "warning",
            "stageMode",
            "沉浸模式缺少舞台界面，将回落到经典阅读。可添加 ui.html。",
        );
    }
    let mut names = HashSet::new();
    let mut ids = HashSet::new();
    for (i, a) in s.cast.iter().enumerate() {
        if a.name.trim().is_empty() {
            report("error", &format!("cast[{i}].name"), "角色名为空。");
        } else if !names.insert(a.name.trim()) {
            report("warning", &format!("cast[{i}].name"), "存在同名角色。");
        }
        if !a.id.is_empty() && !ids.insert(&a.id) {
            report("error", &format!("cast[{i}].id"), "角色标识重复。");
        }
    }
    if s.lead_character_id.is_some() && s.lead().is_none() {
        report("error", "leadCharacterId", "领衔角色不在剧本中。");
    }
    let mut keys = HashSet::new();
    for (i, t) in s.trackers.iter().enumerate() {
        let path = format!("trackers[{i}]");
        if t.key.trim().is_empty() || !keys.insert(t.key.trim()) {
            report("error", &format!("{path}.key"), "轨道键为空或重复。");
        }
        if t.min.zip(t.max).is_some_and(|(l, h)| l > h) {
            report("error", &format!("{path}.min"), "下限大于上限。");
        } else if t.kind == TrackerKind::Enum && t.options.iter().all(|o| o.trim().is_empty()) {
            report("error", &format!("{path}.options"), "枚举需要候选项。");
        } else if t.normalize(&t.initial_value).is_none() {
            report(
                "error",
                &format!("{path}.initialValue"),
                "轨道初始值或步长无效。",
            );
        }
    }
    for (i, skill) in s.skills.iter().enumerate() {
        if skill.name.trim().is_empty() {
            report("error", &format!("skills[{i}].name"), "技艺名为空。");
        }
        if skill.instructions.trim().is_empty() {
            report(
                "error",
                &format!("skills[{i}].instructions"),
                "技艺正文为空。",
            );
        }
    }
    let mut check = |path: &str, text: &str| {
        if !placeholders(text) {
            report(
                "error",
                path,
                "占位符未闭合或不受支持，仅支持 {{user}} 与 {{char}}。",
            );
        }
    };
    for (i, text) in s.openings.iter().enumerate() {
        check(&format!("openings[{i}]"), text);
    }
    for (i, a) in s.cast.iter().enumerate() {
        check(&format!("cast[{i}].profile"), &a.profile);
    }
    if let Some(w) = &s.world {
        check("world.premise", &w.premise);
    }
    if let Some(style) = &s.style {
        check("style.instructions", &style.instructions);
        for (i, axis) in style.axes.iter().enumerate() {
            for (j, option) in axis.options.iter().enumerate() {
                let path = format!("style.axes[{i}].options[{j}]");
                check(&format!("{path}.content"), &option.content);
                check(&format!("{path}.anchor"), &option.anchor);
            }
        }
        for (i, b) in style.blocks.iter().enumerate() {
            check(&format!("style.blocks[{i}].content"), &b.content);
        }
    }
    for (path, key) in asset_links(s) {
        if let Err(Failure(e)) = check_asset(c, &path, key) {
            match e.code.as_str() {
                "record.missing" => report("error", &path, "找不到引用的资产。"),
                "input.invalid" | "json.invalid" => report("error", &path, &e.message),
                _ => return Err(e.into()),
            }
        }
    }
    Ok(issues)
}
