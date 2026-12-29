use super::*;

fn current(c: &Connection, kind: ResourceKind, key: &str) -> Result<Option<(String, Option<i64>)>> {
    let (table, family) = templates::source(kind)?;
    let sql = match family {
        Some(f) => format!("SELECT data,NULL FROM providers WHERE kind='{f}' AND id=?"),
        None => format!("SELECT data,deleted_at FROM {table} WHERE id=?"),
    };
    Ok(c.query_row(&sql, [key], |r| Ok((r.get(0)?, r.get(1)?)))
        .optional()?)
}

pub(super) fn record_change(
    c: &Connection,
    kind: ResourceKind,
    item: &Value,
    data: &str,
    source: &str,
    time: i64,
    deleted: Option<i64>,
) -> Result<String> {
    let key = item["id"].as_str().ok_or_else(|| invalid("缺少标识。"))?;
    let title = item
        .get("title")
        .unwrap_or(&item["name"])
        .as_str()
        .unwrap_or_default();
    let (before, old_deleted) = current(c, kind, key)?.unzip();
    let log = id();
    c.execute(
        "INSERT INTO change_logs VALUES(?,?,?,?,?,?,?,?,?,?,NULL)",
        params![
            log,
            serde_json::to_value(kind)?.as_str(),
            key,
            title,
            before,
            data,
            source,
            time,
            old_deleted.flatten(),
            deleted
        ],
    )?;
    trim(c)?;
    Ok(log)
}

pub(super) fn finish_defaults(
    c: &Connection,
    kind: ResourceKind,
    key: &str,
    log: &str,
    previous: &[Value],
) -> Result<()> {
    let Some((body, _)) = current(c, kind, key)? else {
        return Ok(());
    };
    let item: Value = serde_json::from_str(&body)?;
    let mut related = Vec::new();
    if item["isDefault"] == true {
        for old in previous {
            let Some(other) = old["id"].as_str().filter(|id| *id != key) else {
                continue;
            };
            let Some((after, deleted)) = current(c, kind, other)? else {
                continue;
            };
            let after: Value = decode(after)?;
            if &after != old {
                related.push((old.clone(), after, deleted));
            }
        }
    }
    c.execute(
        "UPDATE change_logs SET after_json=?,related_json=? WHERE id=?",
        params![body, encode(&related)?, log],
    )?;
    Ok(())
}

pub(super) fn forget(c: &Connection, kind: &str, key: &str) -> Result<()> {
    c.execute(
        "DELETE FROM change_logs WHERE kind=?1 AND (resource_id=?2 OR EXISTS (
        SELECT 1 FROM json_each(related_json) WHERE value->>'$[0].id'=?2))",
        [kind, key],
    )?;
    Ok(())
}

pub(super) fn trim(c: &Connection) -> Result<()> {
    c.execute(
        "DELETE FROM change_logs WHERE rowid IN
        (SELECT rowid FROM change_logs ORDER BY rowid DESC LIMIT -1 OFFSET 100)",
        [],
    )?;
    Ok(())
}

fn settings(c: &Connection, key: &str) -> Result<Value> {
    Ok(match key {
        "app" => serde_json::to_value(providers::settings::<AppSettings>(c, key)?)?,
        "recall" => serde_json::to_value(providers::settings::<RecallSettings>(c, key)?)?,
        "media" => serde_json::to_value(providers::settings::<MediaSettings>(c, key)?)?,
        _ => return Err(invalid("设置项无效。")),
    })
}

pub(super) fn record_settings(c: &Connection, key: &str, after: &str) -> Result<()> {
    let title = match key {
        "app" => "应用设置",
        "media" => "媒体设置",
        "recall" => "记忆设置",
        _ => return Err(invalid("设置项无效。")),
    };
    c.execute("INSERT INTO change_logs(id,kind,resource_id,summary,before_json,after_json,source,created_at)
        VALUES(?,'settings',?,?,?,?,'sync',?)",params![id(),key,title,encode(&settings(c,key)?)?,after,now()])?;
    trim(c)
}

pub fn list(c: &Connection, limit: Option<u32>) -> Result<Vec<ChangeLog>> {
    docs(
        c,
        "SELECT json_object('id',id,'kind',kind,'resourceId',resource_id,'summary',summary,
        'source',source,'createdAt',created_at) FROM change_logs ORDER BY rowid DESC LIMIT ?",
        [limit.unwrap_or(100).min(100)],
    )
}

/// Returns the deleted profile for credential cleanup in the same transaction.
pub fn undo(
    c: &Connection,
    log_id: &str,
    force: bool,
    has_secret: impl Fn(&str) -> Result<bool>,
) -> Result<Option<LlmProfile>> {
    let (kind,key,before,after,old_deleted,deleted,related) = c.query_row(
        "SELECT kind,resource_id,before_json,after_json,before_deleted,after_deleted,related_json FROM change_logs WHERE id=?",
        [log_id], |r| Ok((r.get(0)?,r.get::<_,String>(1)?,r.get::<_,Option<String>>(2)?,r.get(3)?,r.get::<_,Option<i64>>(4)?,r.get::<_,Option<i64>>(5)?,r.get::<_,Option<String>>(6)?)))?;
    let kind = serde_json::from_value(Value::String(kind))?;
    if matches!(kind, ResourceKind::Plugin) {
        plugins::undo(c, &key, before, after, force)?;
        c.execute("DELETE FROM change_logs WHERE id=?", [log_id])?;
        return Ok(None);
    }
    if matches!(kind, ResourceKind::Settings) {
        let current = settings(c, &key)?;
        let mut expected: Value = decode(after)?;
        let mut value: Value = decode(before.ok_or_else(|| invalid("撤销记录不完整。"))?)?;
        if key == "app" {
            // Safety is local even if it changed between synchronization and undo.
            expected["safeMode"] = current["safeMode"].clone();
            value["safeMode"] = current["safeMode"].clone();
        }
        if !force && current != expected {
            return Err(Error::new("undo.conflict", "设置已被修改，无法自动撤销。").into());
        }
        providers::configure(c, &key, value)?;
        c.execute("DELETE FROM change_logs WHERE id=?", [log_id])?;
        return Ok(None);
    }
    let (table, family) = templates::source(kind)?;
    let actual = current(c, kind, &key)?
        .map(|(data, d)| Ok::<_, Failure>((decode::<Value>(data)?, d)))
        .transpose()?;
    if !force && actual != Some((decode(after)?, deleted)) {
        return Err(Error::new("undo.conflict", "目标在此后已被修改，无法自动撤销。").into());
    }
    let related: Vec<(Value, Value, Option<i64>)> =
        related.map(decode).transpose()?.unwrap_or_default();
    for (old, expected, was_deleted) in related {
        let other = old["id"]
            .as_str()
            .ok_or_else(|| invalid("缺少关联标识。"))?;
        let Some((body, d)) = current(c, kind, other)? else {
            return Err(Error::new("undo.conflict", "关联默认项已删除。").into());
        };
        if !force && (decode::<Value>(body)? != expected || d != was_deleted) {
            return Err(Error::new("undo.conflict", "关联默认项已被修改。").into());
        }
        let restored = encode(&old)?;
        let filter = family.map_or_else(|| "1".into(), |f| format!("kind='{f}'"));
        c.execute(
            &format!(
                "UPDATE {table} SET data=?,updated_at=max(updated_at+1,?) WHERE {filter} AND id=?"
            ),
            params![restored, now(), other],
        )?;
    }
    let mut removed_profile = None;
    if let Some(mut data) = before {
        let mut value: Value = serde_json::from_str(&data)?;
        if matches!(kind, ResourceKind::LlmProfile)
            && let Some(headers) = value["extraHeaders"].as_object_mut()
        {
            for name in headers
                .keys()
                .filter(|name| LlmProfile::auth_header(name))
                .cloned()
                .collect::<Vec<_>>()
            {
                let reference = headers[&name]
                    .as_str()
                    .ok_or_else(|| invalid("鉴权请求头引用无效。"))?;
                if !has_secret(reference)? {
                    headers.remove(&name);
                }
            }
            data = encode(&value)?;
        }
        if value["id"] != key {
            return Err(invalid("撤销记录与目标不匹配。"));
        }
        let time = sync::revive(c, family.unwrap_or(table), &key, now())?;
        // Preserve the exact document (including updatedAt) so successive undo works.
        if let Some(f) = family {
            c.execute("INSERT INTO providers VALUES(?,?,?,?) ON CONFLICT(kind,id) DO UPDATE SET data=excluded.data,updated_at=max(updated_at+1,excluded.updated_at)",params![f,key,data,time])?;
        } else {
            c.execute(&format!("UPDATE {table} SET data=?,deleted_at=?,updated_at=max(updated_at+1,?) WHERE id=?"),params![data,old_deleted,time,key])?;
        }
    } else if let Some((value, None)) = actual {
        if matches!(kind, ResourceKind::LlmProfile) {
            removed_profile = Some(serde_json::from_value(value)?);
        }
        templates::delete(c, kind, &key)?;
    }
    templates::normalize_defaults(c, kind)?;
    c.execute("DELETE FROM change_logs WHERE id=?", [log_id])?;
    Ok(removed_profile)
}
