//! One plugin is a group of existing provider documents. A hook-only package
//! stores its metadata in an extension with no entry point, hidden from UI slots.
use super::*;
use package::Asset;
use std::collections::BTreeMap;

pub const PLUGIN_FORMAT: &str = "velaria-plugin-v2";

#[derive(Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PluginPack {
    #[serde(default)]
    pub model_slots: Vec<PluginModelSlot>,
    #[serde(default)]
    pub quick_actions: Vec<PluginQuickAction>,
    pub format: String,
    pub plugin_id: String,
    pub name: String,
    #[serde(default = "default_version")]
    pub version: String,
    #[serde(default)]
    pub author: String,
    #[serde(default)]
    pub description: String,
    pub update_url: Option<String>,
    pub extension: Option<ExtensionPack>,
    #[serde(default)]
    pub hooks: Vec<LifecycleHook>,
    #[serde(default)]
    pub assets: Vec<Asset>,
}
fn default_version() -> String {
    "1.0.0".into()
}
pub fn validate_model_slots(slots: &[PluginModelSlot]) -> Result<()> {
    if slots.len() > 8 {
        return Err(invalid("每个插件最多声明 8 个模型槽位。"));
    }
    let mut ids = std::collections::HashSet::new();
    for slot in slots {
        identifier(&slot.id)?;
        if !ids.insert(&slot.id)
            || !(1..=24).contains(&slot.name.trim().chars().count())
            || slot.description.trim().chars().count() > 80
        {
            return Err(invalid(
                "模型槽位标识不能重复，名称需为 1–24 字，说明最多 80 字。",
            ));
        }
    }
    Ok(())
}

pub(super) fn retain_slots(c: &Connection, key: &str, slots: &[PluginModelSlot]) -> Result<()> {
    let prefix = format!("plugin:{key}:");
    providers::retain_bindings(c, |k, _| {
        k.strip_prefix(&prefix)
            .is_none_or(|id| slots.iter().any(|s| s.id == id))
    })
}

pub fn validate_actions(actions: &[PluginQuickAction], has_ui: bool) -> Result<()> {
    if actions.len() > 3 {
        return Err(invalid("每个插件最多 3 个快捷动作。"));
    }
    let mut ids = std::collections::HashSet::new();
    for a in actions {
        if a.id.trim().is_empty()
            || !ids.insert(&a.id)
            || a.label.trim().is_empty()
            || a.label.chars().count() > 20
        {
            return Err(invalid("快捷动作标识不能为空或重复，标签需为 1–20 字。"));
        }
        match a.kind {
            QuickActionKind::OpenPanel if !has_ui => return Err(invalid("打开面板需要插件界面。")),
            QuickActionKind::FillDraft | QuickActionKind::SendAction
                if a.payload.trim().is_empty() =>
            {
                return Err(invalid("填入或发送的内容不能为空。"));
            }
            _ => {}
        }
    }
    Ok(())
}
pub fn identifier(id: &str) -> Result<()> {
    plugin_kv::check_plugin_id(id)?;
    if id.is_empty()
        || id.len() > 128
        || id.starts_with('.')
        || id.ends_with('.')
        || !id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
    {
        return Err(invalid(
            "插件或组件标识仅支持 1–128 位字母、数字、点、下划线和连字符，首尾不能为点。",
        ));
    }
    Ok(())
}
pub fn update_url(raw: &str) -> Result<url::Url> {
    let bad = || invalid("更新地址必须是无凭据的 HTTPS 地址。");
    let url = url::Url::parse(raw).map_err(|_| bad())?;
    if !raw.starts_with("https://")
        || !url.has_host()
        || !url.username().is_empty()
        || url.password().is_some()
        || url.fragment().is_some()
        || url
            .query_pairs()
            .any(|(k, _)| api::is_credential_query_key(&k))
    {
        return Err(bad());
    }
    Ok(url)
}

#[derive(Default, Serialize, Deserialize)]
pub(super) struct Group {
    extension: Option<ExtensionPack>,
    hooks: Vec<LifecycleHook>,
}

pub(super) fn groups(c: &Connection, key: Option<&str>) -> Result<BTreeMap<String, Group>> {
    let mut groups = BTreeMap::<String, Group>::new();
    let rows = c
        .prepare(
            "SELECT kind,data FROM providers WHERE kind IN ('extension','hook')
        AND (?1 IS NULL OR coalesce(nullif(data->>'pluginId',''),id)=?1)
        ORDER BY coalesce(data->>'order',0),id",
        )?
        .query_map([key], |r| {
            Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    for (kind, data) in rows {
        if kind == "extension" {
            let mut ext: ExtensionPack = decode(data)?;
            if ext.plugin_id.is_empty() {
                ext.plugin_id.clone_from(&ext.id);
            }
            let group = groups.entry(ext.plugin_id.clone()).or_default();
            if group.extension.replace(ext).is_some() {
                return Err(invalid("插件包含多个界面入口。"));
            }
        } else {
            let hook: LifecycleHook = decode(data)?;
            groups
                .entry(hook.namespace().into())
                .or_default()
                .hooks
                .push(hook);
        }
    }
    Ok(groups)
}
fn get(c: &Connection, key: &str) -> Result<Group> {
    groups(c, Some(key))?
        .remove(key)
        .ok_or_else(|| invalid("插件不存在。"))
}

pub fn asset_ids(c: &Connection, plugin: &str) -> Result<Vec<String>> {
    Ok(c.prepare_cached(
        "SELECT j.value FROM providers p, json_each(p.data,'$.assetIds') j
         WHERE p.kind='extension' AND p.data->>'pluginId'=? ORDER BY j.key",
    )?
    .query_map([plugin], |row| row.get(0))?
    .collect::<rusqlite::Result<_>>()?)
}

impl Group {
    fn summary(&self, key: &str) -> PluginGroup {
        let ext = self.extension.as_ref();
        let ui = ext.filter(|e| !e.entry_html.is_empty());
        let mut hook_events = vec![];
        for h in &self.hooks {
            if !hook_events.contains(&h.event) {
                hook_events.push(h.event);
            }
        }
        PluginGroup {
            model_slots: ext.map(|e| e.model_slots.clone()).unwrap_or_default(),
            quick_actions: ext.map(|e| e.quick_actions.clone()).unwrap_or_default(),
            plugin_id: key.into(),
            name: ext
                .map(|e| e.name.clone())
                .unwrap_or_else(|| self.hooks[0].name.clone()),
            version: ext.map_or_else(|| "1.0.0".into(), |e| e.version.clone()),
            author: ext.map(|e| e.author.clone()).unwrap_or_default(),
            description: ext.map(|e| e.description.clone()).unwrap_or_default(),
            enabled: ui.is_some_and(|e| e.enabled) || self.hooks.iter().any(|h| h.enabled),
            has_ui: ui.is_some(),
            slot: ui.map(|e| e.slot),
            hook_count: self.hooks.len(),
            hook_events,
            asset_count: ext.map_or(0, |e| e.asset_ids.len()),
            update_url: ext.and_then(|e| e.update_url.clone()),
            dev_dir: ext.and_then(|e| e.dev_dir.clone()),
            extension_id: ui.map(|e| e.id.clone()),
            hook_ids: self.hooks.iter().map(|h| h.id.clone()).collect(),
        }
    }
    fn set_enabled(&mut self, enabled: bool) {
        if let Some(e) = &mut self.extension {
            e.enabled = enabled;
        }
        for h in &mut self.hooks {
            h.enabled = enabled;
        }
    }
    fn insert(&self, c: &Connection, time: i64) -> Result<()> {
        for (kind, id, data) in self
            .extension
            .iter()
            .map(|e| ("extension", &e.id, encode(e)))
            .chain(self.hooks.iter().map(|h| ("hook", &h.id, encode(h))))
        {
            c.execute(
                "INSERT INTO providers VALUES(?,?,?,?)",
                params![kind, id, data?, time],
            )?;
        }
        Ok(())
    }
    fn save(self, c: &Connection) -> Result<()> {
        if let Some(e) = self.extension {
            templates::put_from(c, ResourceKind::ExtensionPack, e, "plugin")?;
        }
        for h in self.hooks {
            templates::put_from(c, ResourceKind::LifecycleHook, h, "plugin")?;
        }
        Ok(())
    }
}

pub fn list(c: &Connection) -> Result<Vec<PluginGroup>> {
    Ok(groups(c, None)?
        .into_iter()
        .map(|(key, g)| g.summary(&key))
        .collect())
}
pub fn details(
    c: &Connection,
    key: &str,
) -> Result<(PluginGroup, Option<ExtensionPack>, Vec<LifecycleHook>)> {
    let group = get(c, key)?;
    Ok((group.summary(key), group.extension, group.hooks))
}
pub fn installed_version(c: &Connection, key: &str) -> Result<Option<String>> {
    Ok(c.query_row(
        "SELECT coalesce(data->>'version','1.0.0') FROM providers
         WHERE kind IN ('extension','hook') AND coalesce(nullif(data->>'pluginId',''),id)=?
         ORDER BY kind LIMIT 1",
        [key],
        |r| r.get(0),
    )
    .optional()?)
}
pub fn export(c: &Connection, key: &str) -> Result<PluginPack> {
    let group = get(c, key)?;
    let info = group.summary(key);
    let mut extension = group.extension;
    let mut assets = vec![];
    if let Some(e) = &mut extension {
        e.dev_dir = None;
        e.quick_actions.clear();
        e.model_slots.clear();
        for id in &e.asset_ids {
            assets.push(Asset::from_db(c, id)?);
        }
    }
    Ok(PluginPack {
        model_slots: info.model_slots,
        quick_actions: info.quick_actions,
        format: PLUGIN_FORMAT.into(),
        plugin_id: key.into(),
        name: info.name,
        version: info.version,
        author: info.author,
        description: info.description,
        update_url: info.update_url,
        extension: extension.filter(|_| info.has_ui),
        hooks: group.hooks,
        assets,
    })
}

fn record(
    c: &Connection,
    key: &str,
    name: &str,
    before: Option<&Group>,
    source: &str,
) -> Result<()> {
    let after = groups(c, Some(key))?.remove(key);
    c.execute("INSERT INTO change_logs(id,kind,resource_id,summary,before_json,after_json,source,created_at)
        VALUES(?,'plugin',?,?,?,?,?,?)",params![id(),key,name,before.map(encode).transpose()?,encode(&after)?,source,now()])?;
    change_logs::trim(c)
}

pub fn import(
    c: &Connection,
    pack: PluginPack,
    replace: bool,
    dir: Option<String>,
) -> Result<PluginGroup> {
    let PluginPack {
        plugin_id: key,
        name,
        version,
        author,
        description,
        extension,
        mut hooks,
        mut model_slots,
        mut quick_actions,
        assets,
        update_url,
        ..
    } = pack;
    plugin_kv::check_plugin_id(&key)?;
    let old = groups(c, Some(&key))?.remove(&key);
    if !replace && old.is_some() {
        return Err(Error::new("plugin.exists", "插件已存在，请确认替换。").into());
    }
    let previous = old.as_ref().map(|g| g.summary(&key));
    let safe = providers::settings::<AppSettings>(c, "app")?.safe_mode;
    if dir.is_some() && safe {
        plugin_kv::authorize(c)?;
    }
    let active = old.as_ref().filter(|_| !safe);
    let has_ui = extension.is_some();
    let mut ext = extension.unwrap_or_default();
    model_slots.append(&mut ext.model_slots);
    ext.model_slots = model_slots;
    quick_actions.append(&mut ext.quick_actions);
    ext.quick_actions = quick_actions;
    if ext.id.is_empty() {
        ext.id = key.clone();
    }
    ext.plugin_id = key.clone();
    ext.author = author;
    ext.description = description;
    ext.name = name.clone();
    ext.version = version.clone();
    ext.enabled = has_ui
        && active
            .and_then(|g| g.extension.as_ref())
            .is_some_and(|e| e.id == ext.id && !e.entry_html.is_empty() && e.enabled);
    ext.update_url = update_url;
    ext.dev_dir = dir.or_else(|| previous.as_ref().and_then(|s| s.dev_dir.clone()));
    ext.asset_ids = assets.into_iter().map(|a| a.id).collect();
    for hook in &mut hooks {
        hook.plugin_id = Some(key.clone());
        hook.enabled = active.is_some_and(|g| g.hooks.iter().any(|h| h.id == hook.id && h.enabled));
    }
    if old.is_some() {
        remove(c, &key, &ext.model_slots)?;
    }
    Group {
        extension: Some(ext),
        hooks,
    }
    .save(c)?;
    record(c, &key, &name, old.as_ref(), "import")?;
    Ok(get(c, &key)?.summary(&key))
}
pub fn toggle(c: &Connection, key: &str, enabled: bool) -> Result<()> {
    if enabled {
        plugin_kv::authorize(c)?;
    }
    let mut group = get(c, key)?;
    group.set_enabled(enabled);
    group.save(c)
}
pub fn uninstall(c: &Connection, key: &str, clear_kv: bool) -> Result<bool> {
    let old = get(c, key)?;
    remove(c, key, &[])?;
    let cleared = clear_kv && c.execute("DELETE FROM plugin_kv WHERE plugin_id=?", [key])? > 0;
    record(c, key, &old.summary(key).name, Some(&old), "uninstall")?;
    Ok(cleared)
}

pub(super) fn undo(
    c: &Connection,
    key: &str,
    before: Option<String>,
    after: String,
    force: bool,
) -> Result<()> {
    let current = groups(c, Some(key))?.remove(key);
    if !force && encode(&current)? != after {
        return Err(Error::new("undo.conflict", "插件已被修改。").into());
    }
    let previous: Option<Group> = before.map(decode).transpose()?;
    if current.is_some() {
        remove(
            c,
            key,
            previous
                .as_ref()
                .and_then(|g| g.extension.as_ref())
                .map_or(&[], |e| e.model_slots.as_slice()),
        )?;
    }
    if let Some(mut group) = previous {
        if providers::settings::<AppSettings>(c, "app")?.safe_mode {
            group.set_enabled(false);
        }
        // Preserve original document timestamps for successive undo.
        group.insert(c, sync::revive(c, "plugin", key, now())?)?;
    }
    Ok(())
}

pub(super) fn version(c: &Connection, key: &str) -> Result<Option<i64>> {
    Ok(c.query_row(
        "SELECT max(updated_at) FROM providers WHERE kind IN ('extension','hook')
        AND coalesce(nullif(data->>'pluginId',''),id)=?",
        [key],
        |row| row.get(0),
    )?)
}

fn delete_rows(c: &Connection, key: &str) -> Result<()> {
    c.execute("DELETE FROM providers WHERE kind IN ('extension','hook') AND coalesce(nullif(data->>'pluginId',''),id)=?",[key])?;
    Ok(())
}

fn remove(c: &Connection, key: &str, keep: &[PluginModelSlot]) -> Result<()> {
    retain_slots(c, key, keep)?;
    if let Some(t) = version(c, key)? {
        delete_rows(c, key)?;
        sync::deleted(c, "plugin", key, t)?;
    }
    Ok(())
}

// Component deletion changes the version of the whole package, including
// when the only remaining row is the hidden hook-package metadata.
pub(super) fn removed(c: &Connection, key: &str, version: i64) -> Result<()> {
    c.execute("DELETE FROM providers WHERE kind='extension' AND data->>'pluginId'=?1 AND data->>'entryHtml'=''
        AND NOT EXISTS(SELECT 1 FROM providers WHERE kind='hook' AND coalesce(nullif(data->>'pluginId',''),id)=?1)", [key])?;
    if c.execute(
        "UPDATE providers SET updated_at=max(updated_at+1,?2)
        WHERE kind IN ('extension','hook') AND coalesce(nullif(data->>'pluginId',''),id)=?1",
        params![key, now().max(version + 1)],
    )? == 0
    {
        retain_slots(c, key, &[])?;
        sync::deleted(c, "plugin", key, version)?;
    } else {
        let group = get(c, key)?;
        retain_slots(
            c,
            key,
            group
                .extension
                .as_ref()
                .map_or(&[], |e| e.model_slots.as_slice()),
        )?;
    }
    Ok(())
}

impl Group {
    // Only portable, disabled packages cross the LAN boundary.
    pub(super) fn portable(mut self) -> Self {
        self.set_enabled(false);
        if let Some(e) = &mut self.extension {
            e.dev_dir = None;
        }
        self
    }

    pub(super) fn fingerprint(&self) -> Result<String> {
        use sha2::{Digest, Sha256};
        Ok(format!("{:x}", Sha256::digest(encode(self)?)))
    }
}

pub(super) fn merge(c: &Connection, key: &str, mut next: Option<Group>, time: i64) -> Result<bool> {
    let old = groups(c, Some(key))?.remove(key);
    let current = version(c, key)?;
    if current.is_some_and(|t| t > time) {
        return Ok(false);
    }
    let name;
    if let Some(group) = &mut next {
        identifier(key)?;
        group.set_enabled(false);
        if group.hooks.is_empty()
            && group
                .extension
                .as_ref()
                .is_none_or(|e| e.entry_html.trim().is_empty())
        {
            return Err(invalid("插件缺少入口。"));
        }
        if let Some(e) = &mut group.extension {
            if e.plugin_id != key || e.id.is_empty() || e.entry_html.len() > 4 << 20 {
                return Err(invalid("插件界面或归属无效。"));
            }
            validate_model_slots(&e.model_slots)?;
            validate_actions(&e.quick_actions, !e.entry_html.trim().is_empty())?;
            if let Some(url) = &e.update_url {
                update_url(url)?;
            }
            e.dev_dir = None;
        }
        for h in &group.hooks {
            if h.namespace() != key || h.id.is_empty() {
                return Err(invalid("脚本归属无效。"));
            }
            templates::validate_hook(h)?;
        }
        if current == Some(time) && get(c, key)?.portable().fingerprint()? >= group.fingerprint()? {
            return Ok(false);
        }
        if !sync::accepts(c, "plugin", key, time)? {
            return Ok(false);
        }
        if let Some(e) = &mut group.extension {
            e.dev_dir = old
                .as_ref()
                .and_then(|g| g.extension.as_ref()?.dev_dir.clone());
        }
        name = group.summary(key).name;
    } else {
        if c.execute("INSERT INTO sync_tombstones VALUES('plugin',?,?) ON CONFLICT(kind,id) DO UPDATE SET deleted_at=excluded.deleted_at WHERE deleted_at<excluded.deleted_at",params![key,time])?==0 {
            return Ok(false);
        }
        let Some(old) = &old else {
            return Ok(false);
        };
        name = old.summary(key).name;
    }
    if old.is_some() {
        retain_slots(
            c,
            key,
            next.as_ref()
                .and_then(|g| g.extension.as_ref())
                .map_or(&[], |e| e.model_slots.as_slice()),
        )?;
    }
    delete_rows(c, key)?;
    if let Some(group) = next {
        // Plain INSERT prevents component ID collisions from stealing another
        // plugin's rows. The surrounding transaction rolls back the replacement.
        group.insert(c, time)?;
    }
    record(c, key, &name, old.as_ref(), "sync")?;
    Ok(true)
}
