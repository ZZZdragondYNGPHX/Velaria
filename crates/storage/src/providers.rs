use super::*;
// SDK clients may explicitly assign one secretRef to several provider profiles.
pub fn uses_secret(c: &Connection, reference: &str) -> Result<bool> {
    Ok(
        c.prepare_cached("SELECT 1 FROM providers WHERE data->>'secretRef'=?")?
            .exists([reference])?,
    )
}

pub fn chat(c: &Connection, profile: Option<&str>) -> Result<LlmProfile> {
    pick_optional(c, "llm", profile)?
        .ok_or_else(|| Error::new("model.missing", "找不到正文模型，请检查模型设置。").into())
}

pub fn bound(c: &Connection, app: &AppSettings, slot: &str) -> Result<Option<LlmProfile>> {
    let Some(id) = app.model_bindings.get(slot) else {
        return Ok(None);
    };
    pick_optional(c, "llm", Some(id))
}

pub fn auxiliary(c: &Connection, slot: &str, explicit: Option<&str>) -> Result<LlmProfile> {
    let profile = if explicit.is_none()
        && let Some(p) = bound(c, &settings(c, "app")?, slot)?
    {
        p
    } else {
        chat(c, explicit)?
    };
    Ok(profile.for_auxiliary())
}

pub(super) fn retain_bindings(c: &Connection, keep: impl Fn(&str, &str) -> bool) -> Result<()> {
    let mut app: AppSettings = settings(c, "app")?;
    let count = app.model_bindings.len();
    app.model_bindings.retain(|k, v| keep(k, v));
    if count != app.model_bindings.len() {
        configure(c, "app", app)?;
    }
    Ok(())
}
pub(super) fn unbind_profile(c: &Connection, id: &str) -> Result<()> {
    retain_bindings(c, |_, v| v != id)
}

pub fn settings<T: Default + DeserializeOwned>(c: &Connection, key: &str) -> Result<T> {
    c.query_row("SELECT data FROM app_settings WHERE key=?", [key], |r| {
        r.get(0)
    })
    .optional()?
    .map(decode)
    .transpose()
    .map(Option::unwrap_or_default)
}
pub(super) fn normalize_notes(notes: &mut [DirectorNote]) -> Result<()> {
    if notes.len() > 32 {
        return Err(invalid("导演便签最多 32 条。"));
    }
    let mut ids = std::collections::HashSet::new();
    for note in notes {
        note.text = note.text.trim().to_owned();
        if note.text.chars().count() > 200 {
            return Err(invalid("单条导演便签最多 200 字。"));
        }
        if note.id.trim().is_empty() || !ids.insert(note.id.clone()) {
            note.id = id();
            ids.insert(note.id.clone());
        }
    }
    Ok(())
}
pub(super) fn app_settings(data: Value) -> Result<AppSettings> {
    let mut settings: AppSettings = serde_json::from_value(data)?;
    normalize_notes(&mut settings.director_notes)?;
    if settings.model_bindings.len() > 128 {
        return Err(invalid("模型绑定最多 128 项。"));
    }
    for (key, value) in &mut settings.model_bindings {
        if !model_slot::OFFICIAL.contains(&key.as_str()) {
            let Some((plugin, slot)) = key.strip_prefix("plugin:").and_then(|s| s.split_once(':'))
            else {
                return Err(invalid("模型槽位无效。"));
            };
            plugins::identifier(plugin)?;
            plugins::identifier(slot)?;
        }
        *value = value.trim().to_owned();
    }
    settings.model_bindings.retain(|_, v| !v.is_empty());
    if settings.quick_phrases.len() > 16 {
        return Err(invalid("常用短语最多 16 条。"));
    }
    let mut ids = std::collections::HashSet::new();
    for phrase in &mut settings.quick_phrases {
        if phrase.label.trim().is_empty() || phrase.text.trim().is_empty() {
            return Err(invalid("常用短语的标签和内容不能为空。"));
        }
        if phrase.id.trim().is_empty() || !ids.insert(phrase.id.clone()) {
            phrase.id = id();
            ids.insert(phrase.id.clone());
        }
    }
    Ok(settings)
}
pub fn configure(c: &Connection, key: &str, value: impl Serialize) -> Result<Value> {
    let mut value = serde_json::to_value(value)?;
    if key == "app" {
        value = serde_json::to_value(app_settings(value)?)?;
        let mut previous = serde_json::to_value(settings::<AppSettings>(c, key)?)?;
        previous["safeMode"] = value["safeMode"].clone();
        if previous == value {
            c.execute("INSERT INTO app_settings VALUES('app',?,0) ON CONFLICT(key) DO UPDATE SET data=excluded.data", [encode(&value)?])?;
            return Ok(value);
        }
    } else if key == "recall" && serde_json::to_value(settings::<RecallSettings>(c, key)?)? == value
    {
        return Ok(value);
    }
    c.execute(
        "INSERT INTO app_settings VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET data=excluded.data,updated_at=max(updated_at+1,excluded.updated_at)",
        params![key, encode(&value)?,now()],
    )?;
    Ok(value)
}
pub fn pick<T: DeserializeOwned>(c: &Connection, kind: &str, key: Option<&str>) -> Result<T> {
    pick_optional(c, kind, key)?
        .ok_or_else(|| Error::new("record.missing", "找不到服务方案。").into())
}
pub fn pick_optional<T: DeserializeOwned>(
    c: &Connection,
    kind: &str,
    key: Option<&str>,
) -> Result<Option<T>> {
    c.query_row(
        "SELECT data FROM providers WHERE kind=?1 AND (?2 IS NULL OR id=?2)
        ORDER BY data->>'isDefault' DESC,updated_at DESC,id LIMIT 1",
        params![kind, key],
        |r| r.get(0),
    )
    .optional()?
    .map(decode)
    .transpose()
}

pub fn summary(c: &Connection) -> Result<Vec<ProviderSummary>> {
    let mut stmt = c.prepare(
        "SELECT data->>'name',kind,coalesce(data->>'enabled',1) FROM providers
        WHERE kind NOT IN ('image_style','image_prompt') ORDER BY kind,id",
    )?;
    Ok(stmt
        .query_map([], |r| {
            Ok(ProviderSummary {
                name: r.get(0)?,
                kind: r.get(1)?,
                enabled: r.get(2)?,
            })
        })?
        .collect::<rusqlite::Result<_>>()?)
}
