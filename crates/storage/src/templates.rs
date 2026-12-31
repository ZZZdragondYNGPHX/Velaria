use super::*;
use ResourceKind::*;
// Only the closed ResourceKind set supplies SQL identifiers or predicates.
pub(super) fn source(kind: ResourceKind) -> Result<(&'static str, Option<&'static str>)> {
    Ok(match kind {
        Plugin => return Err(invalid("请使用插件管理接口。")),
        Settings => return Err(invalid("请使用设置接口。")),
        ExtensionPack => ("providers", Some("extension")),
        LifecycleHook => ("providers", Some("hook")),
        WebDav => ("providers", Some("webdav")),
        Character => ("characters", None),
        PlayerProfile => ("player_profiles", None),
        Scenario => ("scenarios", None),
        Skill => ("skills", None),
        SearchProfile => ("providers", Some("search")),
        McpServer => ("providers", Some("mcp")),
        World => ("worlds", None),
        NarrativeStyle => ("narrative_styles", None),
        LlmProfile => ("providers", Some("llm")),
        ImageConnection => ("providers", Some("image_connection")),
        ImagePromptPreset => ("providers", Some("image_prompt")),
        ImageProfile => ("providers", Some("image")),
        ImageStylePreset => ("providers", Some("image_style")),
        TtsProfile => ("providers", Some("tts")),
        SttProfile => ("providers", Some("stt")),
    })
}
fn predicate(family: Option<&str>) -> String {
    family.map_or_else(|| "deleted_at IS NULL".into(), |k| format!("kind='{k}'"))
}
pub fn get<T: DeserializeOwned>(c: &Connection, kind: ResourceKind, key: &str) -> Result<T> {
    let (table, family) = source(kind)?;
    let filter = predicate(family);
    decode(c.query_row(
        &format!("SELECT data FROM {table} WHERE {filter} AND id=?"),
        [key],
        |r| r.get(0),
    )?)
}
pub fn list(c: &Connection, kind: ResourceKind, page: Page) -> Result<Vec<Value>> {
    let (table, family) = source(kind)?;
    let mut filter = predicate(family);
    if matches!(kind, ExtensionPack) {
        filter.push_str(" AND data->>'entryHtml'<>''");
    }
    docs(
        c,
        &format!(
            "SELECT data FROM {table} WHERE {filter} ORDER BY updated_at DESC,id LIMIT ? OFFSET ?"
        ),
        params![page.size(), page.offset],
    )
}
pub fn put(c: &Connection, kind: ResourceKind, item: impl Serialize) -> Result<Value> {
    put_from(c, kind, item, "put")
}
pub(super) fn defaults(c: &Connection, kind: ResourceKind) -> Result<Vec<Value>> {
    let (table, family) = source(kind)?;
    let filter = family.map_or_else(|| "1".into(), |f| format!("kind='{f}'"));
    let live_first = if family.is_none() {
        "deleted_at IS NOT NULL,"
    } else {
        ""
    };
    docs(
        c,
        &format!(
            "SELECT data FROM {table} WHERE {filter} AND data->>'isDefault'=1 ORDER BY {live_first} updated_at DESC,id"
        ),
        [],
    )
}

// Run once after a batch. The first claimant in version/id order wins.
pub(super) fn normalize_defaults(c: &Connection, kind: ResourceKind) -> Result<()> {
    let (table, family) = source(kind)?;
    let filter = family.map_or_else(|| "1".into(), |f| format!("kind='{f}'"));
    for mut item in defaults(c, kind)?.into_iter().skip(1) {
        item["isDefault"] = false.into();
        let key = item["id"].as_str().ok_or_else(|| invalid("缺少标识。"))?;
        let body = if item.get("updatedAt").is_some() {
            "json_set(?,'$.updatedAt',updated_at+1)"
        } else {
            "?"
        };
        c.execute(
            &format!(
                "UPDATE {table} SET data={body},updated_at=updated_at+1 WHERE {filter} AND id=?"
            ),
            params![encode(&item)?, key],
        )?;
    }
    Ok(())
}

pub fn normalize_style(style: &mut api::NarrativeStyle) -> Result<()> {
    use std::collections::HashSet;

    fn unique(key: &mut String, ids: &mut HashSet<String>) {
        while key.trim().is_empty() || !ids.insert(key.clone()) {
            *key = id();
        }
    }

    let mut axes = HashSet::new();
    for axis in &mut style.axes {
        if axis.label.trim().is_empty() {
            return Err(invalid("请填写控制轴名称。"));
        }
        if axis.options.is_empty() {
            return Err(invalid("控制轴至少需要一个选项。"));
        }
        unique(&mut axis.id, &mut axes);
        let mut options = HashSet::new();
        for option in &mut axis.options {
            if option.label.trim().is_empty() {
                return Err(invalid("请填写控制轴选项名称。"));
            }
            unique(&mut option.id, &mut options);
        }
        if !options.contains(&axis.selected) {
            axis.selected.clone_from(&axis.options[0].id);
        }
    }
    let mut ids = HashSet::new();
    for block in &mut style.blocks {
        if block.title.trim().is_empty() {
            return Err(invalid("请填写叙事风格块标题。"));
        }
        unique(&mut block.id, &mut ids);
    }
    Ok(())
}

pub(super) fn put_from(
    c: &Connection,
    kind: ResourceKind,
    item: impl Serialize,
    origin: &str,
) -> Result<Value> {
    let (table, family) = source(kind)?;
    let filter = predicate(family);
    let mut v = serde_json::to_value(item)?;
    if family.is_none() {
        v["deletedAt"] = Value::Null;
    }
    if matches!(kind, Scenario) {
        let mut scenario: api::Scenario = serde_json::from_value(v)?;
        scenario::prepare(&mut scenario)?;
        // Package imports have already parsed each asset before inserting it.
        if origin == "put" {
            scenario::validate_runtime_assets(c, &scenario)?;
        }
        v = serde_json::to_value(scenario)?;
    } else if v["name"].as_str().is_none_or(|s| s.trim().is_empty()) {
        return Err(invalid("请填写名称。"));
    }
    if v["id"] == "" {
        v["id"] = id().into();
    }
    let key = v["id"]
        .as_str()
        .ok_or_else(|| invalid("缺少标识。"))?
        .to_owned();
    if matches!(kind, ExtensionPack) {
        if v["pluginId"] == "" {
            v["pluginId"] = key.clone().into();
        }
        plugin_kv::check_plugin_id(v["pluginId"].as_str().unwrap_or_default())?;
        if c.prepare_cached("SELECT 1 FROM providers WHERE kind='extension' AND id<>? AND coalesce(nullif(data->>'pluginId',''),id)=?")?
            .exists(params![key,v["pluginId"].as_str()])? {
            return Err(invalid("该插件已有界面入口。"));
        }
        if let Some(raw) = v["updateUrl"].as_str() {
            plugins::update_url(raw)?;
        }
        let html = v["entryHtml"].as_str().unwrap_or_default();
        plugins::validate_actions(
            &serde_json::from_value::<Vec<PluginQuickAction>>(v["quickActions"].clone())?,
            !html.trim().is_empty(),
        )?;
        if (html.trim().is_empty() && origin != "plugin") || html.len() > 4 * 1024 * 1024 {
            return Err(invalid("扩展入口 HTML 不能为空且不能超过 4 MiB。"));
        }
    } else if matches!(kind, LifecycleHook) {
        let hook: api::LifecycleHook = serde_json::from_value(v.clone())?;
        validate_hook(&hook)?;
        if hook.transport == HookTransport::Http {
            v["url"] = hook.url.trim().into();
        }
        v["timeoutMs"] = hook.effective_timeout_ms().into();
    } else if matches!(kind, ImageConnection | ImageProfile | TtsProfile) {
        let raw = v["endpoint"]
            .as_str()
            .or(v["baseUrl"].as_str())
            .unwrap_or_default();
        if !raw.is_empty() || matches!(kind, ImageConnection) {
            let url = url::Url::parse(raw).map_err(|_| invalid("请填写有效的服务地址。"))?;
            if !matches!(url.scheme(), "http" | "https")
                || !url.username().is_empty()
                || url.password().is_some()
                || url.query().is_some()
                || url.fragment().is_some()
                || url.path().split('/').any(|s| {
                    s.starts_with("sk-")
                        || s.starts_with("pst-")
                        || s.to_ascii_lowercase().starts_with("bearer%20")
                })
            {
                return Err(invalid("地址不能包含凭据、查询或片段，请使用密钥库。"));
            }
        }
        if v["timeoutMs"] == 0 {
            return Err(invalid("超时时间必须大于零。"));
        }
        if let Some(raw) = v["openaiParams"]["extraBodyJson"].as_str() {
            parse_extra_body(raw).map_err(invalid)?;
        }
    } else if family.is_some() {
        for url in ["baseUrl", "url"].iter().filter_map(|key| v[*key].as_str()) {
            if matches!(kind, LlmProfile)
                && let Ok(parsed) = url::Url::parse(url.trim())
            {
                if !matches!(parsed.scheme(), "https" | "http")
                    || !parsed.username().is_empty()
                    || parsed.password().is_some()
                    || parsed.fragment().is_some_and(|part| !part.is_empty())
                    || parsed
                        .query_pairs()
                        .any(|(key, _)| api::is_credential_query_key(&key))
                {
                    return Err(invalid(
                        "请使用 HTTP(S) 地址，凭据请存入密钥库，仅允许空片段 #。",
                    ));
                }
                continue;
            }
            let authority = url
                .trim()
                .split_once("://")
                .map_or(url, |(_, host)| host)
                .trim_start_matches('/')
                .split('/')
                .next()
                .unwrap_or_default();
            if authority.contains('@') || url.contains(['?', '#']) {
                return Err(invalid("地址不能包含凭据、查询或片段，请使用密钥库。"));
            }
        }
    }
    if matches!(kind, ImageProfile) {
        if let Some(cover) = v["coverAssetId"].as_str()
            && !assets::info(c, cover)?.mime_type.starts_with("image/")
        {
            return Err(invalid("封面需要图片资产。"));
        }
        for (field, resource) in [
            ("connectionId", ImageConnection),
            ("llmPresetId", ImagePromptPreset),
            ("defaultStylePresetId", ImageStylePreset),
        ] {
            if let Some(key) = v[field].as_str() {
                let target: Value = get(c, resource, key)?;
                if target["backendType"] != v["backendType"] {
                    return Err(invalid("连接、写词预设与画风需匹配生图后端。"));
                }
            }
        }
    }
    if matches!(kind, World)
        && (WorldClockState {
            calendar: serde_json::from_value(v["calendar"].clone())?,
            elapsed_minutes: 0,
        })
        .display()
        .is_none()
    {
        return Err(invalid("日期无效。"));
    }
    if matches!(kind, NarrativeStyle) {
        let mut style: api::NarrativeStyle = serde_json::from_value(v)?;
        normalize_style(&mut style)?;
        v = serde_json::to_value(style)?;
    }
    let mut declared_slots = None;
    let mut time = if matches!(kind, ExtensionPack | LifecycleHook) {
        let plugin = v["pluginId"]
            .as_str()
            .filter(|s| !s.is_empty())
            .unwrap_or(&key)
            .to_owned();
        plugins::identifier(&plugin)?;
        if let Some((old,t,data)) = c.query_row(
            "SELECT coalesce(nullif(data->>'pluginId',''),id),updated_at,data FROM providers WHERE kind=? AND id=?",
            params![family,key], |r| Ok((r.get::<_,String>(0)?,r.get::<_,i64>(1)?,r.get::<_,String>(2)?))).optional()? {
            // Local switches must preserve both the LAN clock and the portable document.
            let mut existing: Value = decode(data)?;
            existing["enabled"] = v["enabled"].clone();
            for field in ["createdAt", "updatedAt"] {
                v[field] = existing[field].clone();
            }
            if existing == v {
                c.execute("UPDATE providers SET data=? WHERE kind=? AND id=?",params![encode(&v)?,family,key])?;
                return Ok(v);
            }
            if old != plugin {
                if origin=="plugin" {
                    return Err(invalid("插件组件标识已被其他插件占用。"));
                }
                c.execute("DELETE FROM providers WHERE kind=? AND id=?",params![family,key])?;
                plugins::removed(c,&old,t)?;
            }
        }
        if matches!(kind, ExtensionPack) {
            let slots = serde_json::from_value::<Vec<PluginModelSlot>>(v["modelSlots"].clone())?;
            plugins::validate_model_slots(&slots)?;
            declared_slots = Some((plugin.clone(), slots));
        }
        let latest = plugins::version(c, &plugin)?.unwrap_or_default();
        sync::revive(c, "plugin", &plugin, now().max(latest + 1))?
    } else {
        sync::revive(c, family.unwrap_or(table), &key, now())?
    };
    let default = v["isDefault"] == true;
    let previous = if default {
        let max: i64 = c.query_row(
            &format!("SELECT coalesce(max(updated_at),0) FROM {table} WHERE {filter}"),
            [],
            |r| r.get(0),
        )?;
        time = time.max(max + 1);
        defaults(c, kind)?
    } else {
        vec![]
    };
    if !matches!(kind, NarrativeStyle | Skill) {
        let old: Option<i64> = c
            .query_row(
                &format!("SELECT data->>'createdAt' FROM {table} WHERE {filter} AND id=?"),
                [&key],
                |r| r.get(0),
            )
            .optional()?;
        v["createdAt"] = old.unwrap_or(time).into();
        v["updatedAt"] = time.into();
    }
    if matches!(kind, LlmProfile) {
        let profile = serde_json::from_value::<api::LlmProfile>(v.clone())?;
        profile.validate_sampling().map_err(invalid)?;
        if profile.extra_headers.iter().any(|(name, value)| {
            api::LlmProfile::auth_header(name)
                && *value != header_ref(&key, &profile.base_url, name)
        }) {
            return Err(invalid("鉴权请求头必须通过密钥库保存。"));
        }
    }
    let data = encode(&v)?;
    let log = if family.is_none() || matches!(kind, LlmProfile) {
        Some(change_logs::record_change(
            c, kind, &v, &data, origin, time, None,
        )?)
    } else {
        None
    };
    if let Some(family) = family {
        c.execute(
            "INSERT INTO providers VALUES(?,?,?,?)
             ON CONFLICT(kind,id) DO UPDATE SET data=excluded.data,updated_at=max(updated_at+1,excluded.updated_at)",
            params![family, key, data, time],
        )?;
        if let Some((plugin, slots)) = declared_slots {
            plugins::retain_slots(c, &plugin, &slots)?;
        }
    } else if c.execute(
            &format!("INSERT INTO {table}(id,data,updated_at) VALUES(?,?,?)
                      ON CONFLICT(id) DO UPDATE SET data=excluded.data,updated_at=max(updated_at+1,excluded.updated_at) WHERE deleted_at IS NULL"),
            params![key,data,time],
        )? == 0 {
        return Err(invalid("此记录已删除，请先从回收站恢复。"));
    }
    if default {
        normalize_defaults(c, kind)?;
        if let Some(log) = log {
            change_logs::finish_defaults(c, kind, &key, &log, &previous)?;
        }
    }
    Ok(v)
}
pub fn delete(c: &Connection, kind: ResourceKind, key: &str) -> Result<()> {
    let (table, family) = source(kind)?;
    let filter = predicate(family);
    let count = if let Some(scope) = family {
        let version = c
            .query_row(
                &format!("DELETE FROM {table} WHERE {filter} AND id=? RETURNING updated_at,coalesce(nullif(data->>'pluginId',''),id)"),
                [key],
                |row| Ok((row.get(0)?,row.get::<_,String>(1)?)),
            )
            .optional()?;
        if let Some((t, ref plugin)) = version {
            if matches!(kind, ExtensionPack | LifecycleHook) {
                plugins::removed(c, plugin, t)?;
            } else {
                if matches!(kind, LlmProfile) {
                    providers::unbind_profile(c, key)?;
                }
                sync::deleted(c, scope, key, t)?;
            }
            if let Some(kind) = serde_json::to_value(kind)?.as_str() {
                change_logs::forget(c, kind, key)?;
            }
        }
        usize::from(version.is_some())
    } else {
        c.execute(
            &format!("UPDATE {table} SET deleted_at=?1/1000,updated_at=max(?1,updated_at+1) WHERE {filter} AND id=?2"),
            params![now(), key],
        )?
    };
    if count == 0 {
        return Err(invalid("找不到这项资源。"));
    }
    Ok(())
}

pub fn seed(c: &Connection) -> Result<()> {
    if c.execute(
        "INSERT OR IGNORE INTO app_settings(key,data) VALUES('seeded','true')",
        [],
    )? == 0
    {
        return presets::sync_builtin_styles(c);
    }
    presets::seed(c)?;
    let sample = backup::import_pack(
        c,
        package::Reader::new(std::io::Cursor::new(include_bytes!(
            "../../../samples/重生高中之我的大脑有AI.vela"
        )))?,
        ScenarioImportMode::Copy,
        None,
    )?;
    // Factory defaults must never displace a user's edits on a newly paired device.
    c.execute("UPDATE scenarios SET id='builtin-sample',data=json_set(data,'$.id','builtin-sample'),updated_at=0 WHERE id=?", [sample.id])?;
    c.execute_batch(
        "UPDATE providers SET updated_at=0;
                     UPDATE app_settings SET updated_at=0 WHERE key='media';
                     DELETE FROM change_logs;",
    )?;
    Ok(())
}

pub fn enabled<T: DeserializeOwned>(c: &Connection, kind: ResourceKind) -> Result<Vec<T>> {
    let (table, family) = source(kind)?;
    let mut filter = predicate(family);
    if matches!(kind, ExtensionPack) {
        filter.push_str(" AND data->>'entryHtml'<>''");
    }
    docs(
        c,
        &format!(
            "SELECT data FROM {table} WHERE {filter} AND data->>'enabled'=1 ORDER BY data->>'isDefault' DESC,updated_at DESC,id"
        ),
        [],
    )
}
pub fn bulk(
    c: &Connection,
    kind: ResourceKind,
    ids: Vec<String>,
    group: Option<Option<String>>,
) -> Result<usize> {
    let (table, family) = source(kind)?;
    if family.is_some() || (matches!(kind, PlayerProfile) && group.is_some()) {
        return Err(invalid("该资源不支持此批量操作。"));
    }
    let ids = ids.into_iter().collect::<std::collections::HashSet<_>>();
    for key in &ids {
        if let Some(name) = &group {
            let mut item: Value = get(c, kind, key)?;
            item["group"] =
                serde_json::json!(name.as_deref().map(str::trim).filter(|n| !n.is_empty()));
            let time = now();
            if item.get("updatedAt").is_some() {
                item["updatedAt"] = time.into();
            }
            c.execute(
                &format!("UPDATE {table} SET data=?,updated_at=max(updated_at+1,?) WHERE id=?"),
                params![encode(&item)?, time, key],
            )?;
        } else {
            delete(c, kind, key)?
        }
    }
    Ok(ids.len())
}

pub fn import_style(c: &Connection, data: &str) -> Result<Value> {
    let mut raw: Value = serde_json::from_str(data)?;
    if !raw.is_object() || raw["backendType"].as_str().is_none() {
        return Err(invalid("请选择单份带名称和后端类型的画风 JSON。"));
    }
    match raw["backendType"].as_str() {
        Some("openai") => raw["backendType"] = "open_ai".into(),
        Some("comfyui") => raw["backendType"] = "comfy_ui".into(),
        _ => {}
    }
    let mut style: api::ImageStylePreset = serde_json::from_value(raw)?;
    style.id = id();
    style.builtin = false;
    style.is_default = false;
    put(c, ImageStylePreset, style)
}

pub fn hooks(c: &Connection, event: Option<HookEvent>) -> Result<Vec<api::LifecycleHook>> {
    docs(
        c,
        "SELECT data FROM providers WHERE kind='hook' AND data->>'enabled'=1 AND (?1 IS NULL OR data->>'event'=?1) ORDER BY coalesce(data->>'order',0),id",
        [serde_json::to_value(event)?.as_str()],
    )
}

pub fn validate_hook(hook: &api::LifecycleHook) -> Result<()> {
    plugin_kv::check_plugin_id(hook.namespace())?;
    if matches!(
        hook.event,
        HookEvent::OnStreamDelta | HookEvent::OnToolCall | HookEvent::OnQuickAction
    ) && hook.transport != HookTransport::Script
    {
        return Err(invalid("流式增量、自定义工具和快捷动作仅支持 JS 脚本。"));
    }
    match hook.transport {
        HookTransport::Command if hook.command.trim().is_empty() => {
            return Err(invalid("请填写 Hook 命令。"));
        }
        HookTransport::Command => {}
        HookTransport::Script => {
            if hook.script.trim().is_empty() || hook.script.len() > HOOK_LIMIT {
                return Err(invalid("脚本不能为空且不能超过 2 MiB。"));
            }
        }
        HookTransport::Http => {
            let raw = hook.url.trim();
            let valid = raw.split_once("://").is_some_and(|(_, rest)| {
                !rest.starts_with('/')
                    && !rest
                        .split(['/', '?', '#'])
                        .next()
                        .unwrap_or_default()
                        .contains('@')
            }) && url::Url::parse(raw).is_ok_and(|url| {
                matches!(url.scheme(), "http" | "https")
                    && url.has_host()
                    && url.username().is_empty()
                    && url.password().is_none()
                    && url.fragment().is_none()
            });
            if !valid {
                return Err(invalid("请填写不含凭据或片段的 HTTP 或 HTTPS 地址。"));
            }
        }
    }
    Ok(())
}

// Bind references to the endpoint too, so an undo or an older snapshot
// cannot reuse a replacement credential for a different address.
pub fn header_ref(id: &str, url: &str, name: &str) -> String {
    use sha2::{Digest, Sha256};
    let scope = Sha256::digest(format!("{}:{id}{url}", id.len()));
    format!("header:{scope:x}:{}", name.to_ascii_lowercase())
}
