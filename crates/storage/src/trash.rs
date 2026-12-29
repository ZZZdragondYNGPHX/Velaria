use super::*;
use TrashKind::*;

const RETENTION: i64 = 30 * 86_400;
const KINDS: [TrashKind; 7] = [
    Scenario,
    Session,
    Character,
    World,
    NarrativeStyle,
    Skill,
    PlayerProfile,
];

fn table(kind: TrashKind) -> &'static str {
    match kind {
        Scenario => "scenarios",
        Session => "sessions",
        Character => "characters",
        World => "worlds",
        NarrativeStyle => "narrative_styles",
        Skill => "skills",
        PlayerProfile => "player_profiles",
    }
}

pub fn list(c: &Connection) -> Result<Vec<TrashItem>> {
    let mut items = vec![];
    for kind in KINDS {
        let sql = format!(
            "SELECT id,coalesce(data->>'title',data->>'name'),deleted_at FROM {} WHERE deleted_at IS NOT NULL",
            table(kind)
        );
        for item in c.prepare(&sql)?.query_map([], |row| {
            let deleted_at = row.get(2)?;
            Ok(TrashItem {
                kind,
                id: row.get(0)?,
                title: row.get(1)?,
                deleted_at,
                expires_at: deleted_at + RETENTION,
            })
        })? {
            items.push(item?);
        }
    }
    items.sort_by_key(|i| std::cmp::Reverse(i.deleted_at));
    Ok(items)
}

pub fn restore(c: &Connection, kind: TrashKind, key: &str) -> Result<()> {
    let sql = format!(
        "UPDATE {} SET deleted_at=NULL,updated_at=max(updated_at+1,?) WHERE deleted_at IS NOT NULL AND id=?",
        table(kind)
    );
    if c.execute(&sql, params![now(), key])? == 0 {
        return Err(invalid("回收站中找不到该记录。"));
    }
    Ok(())
}

pub fn purge(c: &Connection, kind: Option<TrashKind>, key: Option<&str>) -> Result<usize> {
    if key.is_some() && kind.is_none() {
        return Err(invalid("彻底删除单条记录时请指定类型。"));
    }
    remove(c, kind, key, i64::MAX)
}

pub(super) fn expire(c: &Connection) -> Result<usize> {
    remove(c, None, None, now() / 1000 - RETENTION)
}

fn remove(
    c: &Connection,
    kind: Option<TrashKind>,
    key: Option<&str>,
    before: i64,
) -> Result<usize> {
    let mut count = 0;
    for k in KINDS.into_iter().filter(|k| kind.is_none_or(|v| *k == v)) {
        let sql = format!(
            "DELETE FROM {} WHERE deleted_at < ?1 AND (?2 IS NULL OR id=?2) RETURNING id,updated_at",
            table(k)
        );
        let mut stmt = c.prepare(&sql)?;
        let mut rows = stmt.query(params![before, key])?;
        while let Some(row) = rows.next()? {
            let id: String = row.get(0)?;
            if k != Session
                && let Some(kind) = serde_json::to_value(k)?.as_str()
            {
                change_logs::forget(c, kind, &id)?;
            }
            sync::deleted(c, table(k), &id, row.get(1)?)?;
            count += 1;
        }
    }
    Ok(count)
}
