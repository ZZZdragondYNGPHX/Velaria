use super::*;
use std::collections::BTreeMap;

pub type Entries = BTreeMap<String, Value>;
pub const VALUE_LIMIT: usize = 256 * 1024;

pub fn check_plugin_id(plugin: &str) -> Result<()> {
    if plugin.trim_start().starts_with("scenario:") {
        return Err(invalid("scenario: 是剧本局内存储的保留前缀。"));
    }
    Ok(())
}

pub fn list_scenario(c: &Connection, s: &Session) -> Result<Vec<PluginKvEntry>> {
    let entries = read(
        c,
        Some(&story::head(c, s)?),
        &s.scenario_snapshot.namespace(),
        None,
    )?;
    Ok(entries
        .into_iter()
        .map(|(key, value)| PluginKvEntry { key, value })
        .collect())
}

pub(super) fn apply_scenario(
    c: &Connection,
    s: &Session,
    commit: &str,
    patch: &[KvPatchItem],
) -> Result<()> {
    if !patch.is_empty() {
        let namespace = s.scenario_snapshot.namespace();
        for item in patch {
            write(c, Some(commit), &namespace, &item.key, item.value.as_ref())?;
        }
    }
    Ok(())
}

pub fn authorize(c: &Connection) -> Result<()> {
    if providers::settings::<AppSettings>(c, "app")?.safe_mode {
        return Err(Error::new("safe_mode.blocked", "安全模式已禁用插件存储。").into());
    }
    Ok(())
}

pub fn scope(c: &Connection, session: Option<&str>) -> Result<Option<String>> {
    authorize(c)?;
    session
        .map(|sid| story::head(c, &story::get(c, sid)?))
        .transpose()
}

pub fn writable_scope(c: &Connection, session: Option<&str>) -> Result<Option<String>> {
    authorize(c)?;
    session
        .map(|sid| writable_head(c, &story::get(c, sid)?))
        .transpose()
}

pub fn writable_head(c: &Connection, session: &Session) -> Result<String> {
    let head = story::head(c, session)?;
    if story::shared_commit(c, session, &head)? {
        cognition::revision(c, session)
    } else {
        Ok(head)
    }
}

fn validate_key(plugin: &str, key: Option<&str>) -> Result<()> {
    if plugin.trim().is_empty() || key.is_some_and(|k| k.trim().is_empty()) {
        return Err(invalid("插件标识和键不能为空。"));
    }
    Ok(())
}

pub fn validate(plugin: &str, key: &str, value: Option<&Value>) -> Result<Option<String>> {
    validate_key(plugin, Some(key))?;
    let data = value.map(encode).transpose()?;
    if data.as_ref().is_some_and(|s| s.len() > VALUE_LIMIT) {
        return Err(invalid("插件存储单条值不能超过 256 KiB。"));
    }
    Ok(data)
}

/// Empty text is a tombstone. JSON null remains an ordinary, listable value.
pub fn write(
    c: &Connection,
    head: Option<&str>,
    plugin: &str,
    key: &str,
    value: Option<&Value>,
) -> Result<bool> {
    let data = validate(plugin, key, value)?;
    let rows = if let Some(head) = head {
        c.execute(
            "INSERT OR REPLACE INTO commit_plugin_kv VALUES(?,?,?,?)",
            params![head, plugin, key, data.unwrap_or_default()],
        )?
    } else if let Some(data) = data {
        c.execute(
            "INSERT OR REPLACE INTO plugin_kv VALUES(?,?,?,?)",
            params![plugin, key, data, now()],
        )?
    } else {
        c.execute(
            "DELETE FROM plugin_kv WHERE plugin_id=? AND key=?",
            [plugin, key],
        )?
    };
    Ok(rows > 0)
}

pub fn read(
    c: &Connection,
    head: Option<&str>,
    plugin: &str,
    key: Option<&str>,
) -> Result<Entries> {
    validate_key(plugin, key)?;
    // SQLite selects the bare value_json column from the unique deepest matching row.
    let sql = match head {
        Some(_) => format!("{} SELECT key,value_json,max(depth) FROM path JOIN commit_plugin_kv kv ON kv.commit_id=path.id
            WHERE plugin_id=?2 AND (?3 IS NULL OR key=?3) GROUP BY key",story::PATH),
        None => "SELECT key,value_json FROM plugin_kv WHERE plugin_id=?2 AND (?3 IS NULL OR key=?3)".into(),
    };
    let mut result = Entries::new();
    let mut stmt = c.prepare_cached(&sql)?;
    let mut rows = stmt.query(params![head, plugin, key])?;
    while let Some(row) = rows.next()? {
        let value: String = row.get(1)?;
        if !value.is_empty() {
            result.insert(row.get(0)?, decode(value)?);
        }
    }
    Ok(result)
}
