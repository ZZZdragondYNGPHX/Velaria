use super::*;
use serde_json::json;

pub fn save(c: &Connection, a: &Annotation) -> Result<()> {
    let meta = if let Some(line) = &a.line {
        encode(line)?
    } else {
        encode(&a.draft)?
    };
    c.execute(
        "INSERT INTO annotations VALUES(?,?,?,?,?,?,?,?,?,?,0)
        ON CONFLICT(id) DO UPDATE SET meta_json=excluded.meta_json,
        start_char=excluded.start_char,end_char=excluded.end_char,quote=excluded.quote,status=excluded.status,
        updated_at=max(updated_at+1,excluded.updated_at)",
        params![
            a.id,
            a.session_id,
            a.node_id,
            a.kind,
            a.start_char,
            a.end_char,
            a.quote,
            a.status,
            meta, now()
        ],
    )?;
    Ok(())
}
const ANNOTATIONS: &str = "SELECT json_object('id',id,'sessionId',session_id,'nodeId',node_id,'kind',kind,'startChar',start_char,
        'endChar',end_char,'quote',quote,'status',status,'draft',CASE WHEN kind='illustration' THEN json(meta_json) END,
        'line',CASE WHEN kind='audio_script' THEN json(meta_json) END)
        FROM annotations WHERE EXISTS (SELECT 1 FROM sessions s WHERE s.id=annotations.session_id AND s.deleted_at IS NULL)";

pub fn list(c: &Connection, node: &str) -> Result<Vec<Annotation>> {
    docs(
        c,
        &format!("{ANNOTATIONS} AND node_id=? ORDER BY start_char,rowid"),
        [node],
    )
}
pub fn list_for_nodes(c: &Connection, nodes: &[String]) -> Result<Vec<Annotation>> {
    docs(
        c,
        &format!(
            "{ANNOTATIONS} AND node_id IN (SELECT value FROM json_each(?))
             ORDER BY node_id,start_char,rowid"
        ),
        [encode(&nodes)?],
    )
}
pub fn session_id(c: &Connection, key: &str) -> Result<String> {
    c.query_row(
        "SELECT session_id FROM annotations WHERE id=?",
        [key],
        |r| r.get(0),
    )
    .optional()?
    .ok_or_else(|| invalid("标注不存在。"))
}
pub fn get(c: &Connection, key: &str) -> Result<Annotation> {
    docs(c, &format!("{ANNOTATIONS} AND id=?"), [key])?
        .pop()
        .ok_or_else(|| invalid("标注不存在。"))
}
pub fn reanchor(c: &Connection, old: &str, previous: &str, new: &StoryNode) -> Result<()> {
    let chars: Vec<_> = previous.chars().collect();
    let updated: Vec<_> = new.content.chars().collect();
    let annotations = list(c, old)?;
    let has_script = annotations
        .iter()
        .any(|a| a.line.is_some() && a.status != "detached");
    for mut a in annotations {
        let left = (a.start_char as usize).min(chars.len());
        let right = (a.end_char as usize).min(chars.len());
        let before = chars[left.saturating_sub(32)..left]
            .iter()
            .collect::<String>();
        let after = chars[right..(right + 32).min(chars.len())]
            .iter()
            .collect::<String>();
        let hit = reanchor_text(
            &new.content,
            a.start_char,
            a.end_char,
            &a.quote,
            &before,
            &after,
        );
        let old_id = a.id.clone();
        if old != new.id {
            a.id = id();
        }
        a.node_id.clone_from(&new.id);
        a.status = hit.status.into();
        a.start_char = hit.start;
        a.end_char = hit.end;
        let mut changed = false;
        if hit.status != "detached" {
            let quote = updated[hit.start as usize..hit.end as usize]
                .iter()
                .collect::<String>();
            if let Some(line) = &mut a.line
                && quote != a.quote
            {
                changed = true;
                if line.spoken_text == sanitize_spoken_text(&a.quote) {
                    line.spoken_text = sanitize_spoken_text(&quote);
                    line.expressive_text = None;
                    line.expressive_dialect = None;
                }
            }
            a.quote = quote;
        }
        let deselect = changed || a.status == "detached";
        save(c, &a)?;
        if old == new.id {
            if deselect {
                self::deselect(c, &a.id)?;
            }
            continue;
        }
        // Parents precede children in insertion order. Copy metadata only, keeping bookmarked nodes intact.
        let keys = c
            .prepare_cached(
                "SELECT id,parent_media_id FROM media WHERE annotation_id=? ORDER BY rowid",
            )?
            .query_map([old_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Option<String>>(1)?))
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        let mut copies = std::collections::HashMap::new();
        for (key, parent) in keys {
            let next = id();
            let parent = parent.map(|p| copies.get(&p).cloned().unwrap_or(p));
            c.execute("INSERT INTO media SELECT ?,?,asset_id,?,kind,prompt_json,provider_name,seed,is_selected AND NOT ?,is_favorite,nsfw_hint,created_at,updated_at FROM media WHERE id=?",
                params![next,a.id,parent,deselect,key])?;
            copies.insert(key, next);
        }
    }
    if has_script {
        let s = story::get(c, &new.session_id)?;
        let state = projection::at(c, &s, projection::actor_view(&s), &new.commit_id)?;
        script(c, new, &state.entities)?;
    }
    Ok(())
}

/// A reanchored substring is not necessarily a whole spoken line. Preserve
/// user direction only for a complete sentence, keeping displaced takes detached.
pub fn script(c: &Connection, node: &StoryNode, entities: &[Entity]) -> Result<Vec<Annotation>> {
    let mut lines = split_audio(&node.content, entities, &node.speaker_name);
    let mut ranges: std::collections::HashMap<_, _> = lines
        .iter_mut()
        .map(|a| ((a.start_char, a.end_char), a))
        .collect();
    for old in list(c, &node.id)? {
        if old.line.is_none() || old.status == "detached" {
            continue;
        }
        if let Some(line) = ranges.remove(&(old.start_char, old.end_char))
            && line.quote == old.quote
        {
            *line = old;
        } else {
            c.execute(
                "UPDATE annotations SET status='detached',updated_at=max(updated_at+1,?) WHERE id=?",
                params![now(),old.id],
            )?;
            deselect(c, &old.id)?;
        }
    }
    for a in &mut lines {
        if a.id.is_empty() {
            a.id = id();
            a.node_id.clone_from(&node.id);
            a.session_id.clone_from(&node.session_id);
            save(c, a)?;
        }
    }
    Ok(lines)
}

#[derive(Default)]
pub struct Filter {
    pub kind: Option<MediaKind>,
    pub session_id: Option<String>,
    pub node_id: Option<String>,
    pub annotation_id: Option<String>,
    pub favorite_only: bool,
    pub keyword: Option<String>,
    pub page: Page,
}
pub fn library(c: &Connection, f: Filter, key: Option<&str>) -> Result<Vec<Media>> {
    let mut stmt=c.prepare_cached("SELECT m.id,m.annotation_id,m.asset_id,m.parent_media_id,m.kind,m.prompt_json,m.provider_name,m.seed,m.is_selected,m.is_favorite,m.nsfw_hint,m.created_at,a.node_id,a.session_id,a.quote,b.mime_type,length(b.bytes)
        FROM media m JOIN annotations a ON a.id=m.annotation_id JOIN assets b ON b.id=m.asset_id
        JOIN sessions s ON s.id=a.session_id
        WHERE s.deleted_at IS NULL AND (NOT s.sandbox OR ?7 IS NOT NULL OR ?2=s.id OR ?3=a.node_id OR ?4=a.id) AND (?1 IS NULL OR m.kind=?1) AND (?2 IS NULL OR a.session_id=?2) AND (?3 IS NULL OR a.node_id=?3)
        AND (?4 IS NULL OR a.id=?4) AND (NOT ?5 OR m.is_favorite) AND (?6 IS NULL OR
        instr(lower(a.quote||' '||m.provider_name||' '||m.prompt_json),lower(?6))>0)
        AND (?7 IS NULL OR m.id=?7) ORDER BY m.created_at DESC,m.rowid DESC LIMIT ?8 OFFSET ?9")?;
    let rows = stmt.query_map(
        params![
            json!(f.kind).as_str(),
            f.session_id,
            f.node_id,
            f.annotation_id,
            f.favorite_only,
            f.keyword,
            key,
            f.page.size(),
            f.page.offset
        ],
        |r| {
            Ok(Media {
                id: r.get(0)?,
                annotation_id: r.get(1)?,
                asset_id: r.get(2)?,
                parent_media_id: r.get(3)?,
                kind: if r.get::<_, String>(4)? == "image" {
                    MediaKind::Image
                } else {
                    MediaKind::Audio
                },
                prompt: r.get(5)?,
                provider_name: r.get(6)?,
                seed: r.get(7)?,
                is_selected: r.get(8)?,
                is_favorite: r.get(9)?,
                nsfw_hint: r.get(10)?,
                created_at: r.get(11)?,
                node_id: r.get(12)?,
                session_id: r.get(13)?,
                quote: r.get(14)?,
                mime_type: r.get(15)?,
                byte_length: r.get(16)?,
                used_by: vec![],
            })
        },
    )?;
    let mut records = rows.collect::<rusqlite::Result<Vec<_>>>()?;
    let ids = records.iter().map(|m| &m.asset_id).collect::<Vec<_>>();
    let mut usage = std::collections::HashMap::<String, Vec<AssetUsage>>::new();
    let mut statement=c.prepare_cached("SELECT DISTINCT asset_id,kind,id,name FROM asset_usage WHERE asset_id IN (SELECT value FROM json_each(?))")?;
    let mut rows = statement.query([encode(&ids)?])?;
    while let Some(row) = rows.next()? {
        usage.entry(row.get(0)?).or_default().push(AssetUsage {
            kind: row.get(1)?,
            id: row.get(2)?,
            name: row.get(3)?,
        });
    }
    for m in &mut records {
        m.used_by = usage.get(&m.asset_id).cloned().unwrap_or_default();
    }
    Ok(records)
}
pub fn candidate(c: &Connection, key: &str) -> Result<Media> {
    library(c, Filter::default(), Some(key))?
        .pop()
        .ok_or_else(|| invalid("候选不存在。"))
}
pub fn deselect(c: &Connection, annotation: &str) -> Result<()> {
    let time = now();
    c.execute(
        "UPDATE annotations SET selection_updated_at=max(selection_updated_at+1,?) WHERE id=?",
        params![time, annotation],
    )?;
    c.execute(
        "UPDATE media SET is_selected=0 WHERE annotation_id=? AND is_selected=1",
        [annotation],
    )?;
    Ok(())
}
pub fn add(c: &Connection, m: Media) -> Result<Media> {
    deselect(c, &m.annotation_id)?;
    let key = id();
    c.execute(
        "INSERT INTO media VALUES(?,?,?,?,?,?,?,?,1,0,?,?,?10)",
        params![
            key,
            m.annotation_id,
            m.asset_id,
            m.parent_media_id,
            json!(m.kind).as_str(),
            encode(&m.prompt)?,
            m.provider_name,
            m.seed,
            m.nsfw_hint,
            now()
        ],
    )?;
    candidate(c, &key)
}
pub fn cached(c: &Connection, key: &str, annotation_id: &str) -> Result<Option<String>> {
    Ok(c.query_row(
        "SELECT m.id FROM media m JOIN annotations a ON a.id=m.annotation_id JOIN sessions s ON s.id=a.session_id
         WHERE m.kind='audio' AND m.prompt_json->>'cacheKey'=? AND s.deleted_at IS NULL
         ORDER BY m.annotation_id=? DESC,m.rowid DESC LIMIT 1",
        params![key,annotation_id],|r|r.get(0)
    ).optional()?)
}
pub fn select(c: &Connection, key: &str) -> Result<Media> {
    let m = candidate(c, key)?;
    if m.kind == MediaKind::Audio {
        let mut a = get(c, &m.annotation_id)?;
        a.line = Some(serde_json::from_value(m.prompt["line"].clone())?);
        save(c, &a)?;
    }
    deselect(c, &m.annotation_id)?;
    c.execute("UPDATE media SET is_selected=1 WHERE id=?", [key])?;
    Ok(Media {
        is_selected: true,
        ..m
    })
}
pub fn favorite(c: &Connection, key: &str) -> Result<Media> {
    c.execute(
        "UPDATE media SET is_favorite=NOT is_favorite,updated_at=max(updated_at+1,?) WHERE id=?",
        params![now(), key],
    )?;
    candidate(c, key)
}
pub fn nsfw(c: &Connection, key: &str, flag: bool) -> Result<Media> {
    c.execute(
        "UPDATE media SET nsfw_hint=?,updated_at=max(updated_at+1,?) WHERE id=?",
        params![flag, now(), key],
    )?;
    candidate(c, key)
}
pub fn delete(c: &Connection, key: &str) -> Result<()> {
    if c.execute(
        "DELETE FROM media WHERE id=? AND EXISTS (
        SELECT 1 FROM annotations a JOIN sessions s ON s.id=a.session_id
        WHERE a.id=media.annotation_id AND s.deleted_at IS NULL)",
        [key],
    )? == 0
    {
        return Err(Error::new("record.missing", "候选不存在或所属会话已删除。").into());
    }
    Ok(())
}
