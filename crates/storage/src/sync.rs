//! The wire format contains only explicitly projected rows, never SQLite pages or SQL.
use super::*;
use serde_json::json;
use std::collections::{HashMap, HashSet};

#[derive(Default, Serialize, Deserialize)]
pub struct Inventory {
    commits: HashMap<String, bool>, // Whether each commit is already frozen for CoW.
    annotations: HashMap<String, i64>,
    media: HashMap<String, i64>,
    selections: HashMap<String, (i64, Option<String>)>,
    tombstones: HashMap<String, i64>,
    resources: HashMap<String, i64>,
    plugins: HashMap<String, (i64, String)>,
    sessions: HashMap<String, i64>,
    refs: HashMap<String, (String, i64, i64, Option<String>)>,
    pub assets: HashSet<String>,
}

#[derive(Serialize, Deserialize)]
struct Document {
    kind: ResourceKind,
    data: Value,
    updated: i64,
    deleted: Option<i64>,
}
#[derive(Serialize, Deserialize)]
struct Story {
    data: Session,
    updated: i64,
    deleted: Option<i64>,
    player: Option<String>,
    actor: Option<String>,
}
#[derive(Serialize, Deserialize, PartialEq)]
struct Reference {
    id: String,
    session: String,
    kind: String,
    name: String,
    note: String,
    head: String,
    updated: i64,
    player: String,
    player_updated: i64,
    revisions: Vec<String>,
    rewound_from: Option<String>,
}
#[derive(Serialize, Deserialize)]
pub struct Delta {
    schema_version: u32,
    shared_commits: Vec<String>,
    documents: Vec<Document>,
    plugins: std::collections::BTreeMap<String, (i64, plugins::Group)>,
    tombstones: HashMap<String, i64>,
    selections: HashMap<String, (i64, Option<String>)>,
    settings: Vec<(String, i64, Value)>,
    stories: Vec<Story>,
    refs: Vec<Reference>,
    rows: Vec<Vec<Vec<Value>>>,
    pub assets: Vec<String>,
}

#[derive(Default, Serialize, Deserialize)]
pub struct Applied {
    pub sessions: u32,
    pub conflicts: Vec<String>,
    pub resources: u32,
}

const KINDS: &[ResourceKind] = {
    use ResourceKind::*;
    &[
        Character,
        World,
        NarrativeStyle,
        Skill,
        Scenario,
        PlayerProfile,
        LlmProfile,
        SearchProfile,
        WebDav,
        McpServer,
        ImageConnection,
        ImagePromptPreset,
        ImageStylePreset,
        ImageProfile,
        TtsProfile,
        SttProfile,
    ]
};

fn source(kind: ResourceKind) -> Result<(&'static str, &'static str, String)> {
    let (table, family) = templates::source(kind)?;
    Ok((
        table,
        family.unwrap_or(table),
        family.map_or_else(|| "1".into(), |f| format!("kind='{f}'")),
    ))
}

pub(super) fn deleted(c: &Connection, kind: &str, key: &str, version: i64) -> Result<()> {
    c.execute(
        "INSERT OR REPLACE INTO sync_tombstones VALUES(?,?,?)",
        params![kind, key, now().max(version + 1)],
    )?;
    Ok(())
}

pub(super) fn revive(c: &Connection, kind: &str, key: &str, time: i64) -> Result<i64> {
    let deleted: Option<i64> = c
        .query_row(
            "DELETE FROM sync_tombstones WHERE kind=? AND id=? RETURNING deleted_at",
            [kind, key],
            |r| r.get(0),
        )
        .optional()?;
    Ok(deleted.map_or(time, |t| time.max(t + 1)))
}

pub(super) fn accepts(c: &Connection, kind: &str, key: &str, version: i64) -> Result<bool> {
    if c.prepare_cached("SELECT 1 FROM sync_tombstones WHERE kind=? AND id=? AND deleted_at>=?")?
        .exists(params![kind, key, version])?
    {
        return Ok(false);
    }
    revive(c, kind, key, version)?;
    Ok(true)
}

fn merge_tombstone(c: &Connection, kind: &str, key: &str, time: i64) -> Result<bool> {
    Ok(c.execute(
        "INSERT INTO sync_tombstones VALUES(?,?,?) ON CONFLICT(kind,id) DO UPDATE
         SET deleted_at=excluded.deleted_at WHERE deleted_at<excluded.deleted_at",
        params![kind, key, time],
    )? != 0)
}

fn reply_dismissal(scoped: &str) -> Option<(&str, &str)> {
    scoped.strip_prefix("reply_variant/")?.split_once('/')
}

fn merge_deletion(c: &Connection, scoped: &str, time: i64) -> Result<bool> {
    let (kind, key) = scoped.split_once('/').ok_or_else(bad)?;
    if kind == "plugin" {
        return plugins::merge(c, key, None, time);
    }
    let (table, filter, resource) = match kind {
        "sessions" => ("sessions", "sandbox=0".to_owned(), None),
        "bookmark" => ("refs", "kind='bookmark'".to_owned(), None),
        _ => {
            let resource = KINDS
                .iter()
                .copied()
                .find(|k| source(*k).is_ok_and(|(_, scope, _)| scope == kind))
                .ok_or_else(bad)?;
            let (table, _, filter) = source(resource)?;
            (table, filter, Some(resource))
        }
    };
    if c.prepare(&format!(
        "SELECT 1 FROM {table} WHERE {filter} AND id=? AND updated_at>?"
    ))?
    .exists(params![key, time])?
    {
        return Ok(false);
    }
    if !merge_tombstone(c, kind, key, time)? {
        return Ok(false);
    }
    if let Some(resource) = resource {
        if matches!(resource, ResourceKind::LlmProfile) {
            providers::unbind_profile(c, key)?;
        }
        change_logs::forget(c, json!(resource).as_str().ok_or_else(bad)?, key)?;
    }
    Ok(c.execute(
        &format!("DELETE FROM {table} WHERE {filter} AND id=?"),
        [key],
    )? != 0)
}

fn versions(
    c: &Connection,
    sql: &str,
    params: impl rusqlite::Params,
) -> Result<HashMap<String, i64>> {
    Ok(c.prepare(sql)?
        .query_map(params, |r| Ok((r.get(0)?, r.get(1)?)))?
        .collect::<rusqlite::Result<_>>()?)
}

pub fn inventory(c: &Connection) -> Result<Inventory> {
    visible(c, &HashMap::new())
}

fn visible(c: &Connection, deleted: &HashMap<String, i64>) -> Result<Inventory> {
    // Never offer a purged story's children back to its deleting peer.
    let mut sessions = versions(c, "SELECT id,updated_at FROM sessions WHERE sandbox=0", [])?;
    sessions.retain(|id, t| deleted.get(&format!("sessions/{id}")).is_none_or(|d| d < t));
    let keys = encode(&sessions.keys().collect::<Vec<_>>())?;
    let commits = c
        .prepare("SELECT id,id IN synced_commits FROM commits WHERE session_id IN (SELECT value FROM json_each(?))")?
        .query_map([&keys], |r| Ok((r.get(0)?,r.get(1)?)))?
        .collect::<rusqlite::Result<_>>()?;
    let annotations = versions(
        c,
        "SELECT id,updated_at FROM annotations WHERE session_id IN (SELECT value FROM json_each(?))",
        [&keys],
    )?;
    let media = versions(
        c,
        "SELECT m.id,m.updated_at FROM media m JOIN annotations a ON a.id=m.annotation_id
        WHERE a.session_id IN (SELECT value FROM json_each(?))",
        [&keys],
    )?;
    let selections=c.prepare(
        "SELECT a.id,a.selection_updated_at,m.id FROM annotations a
         LEFT JOIN media m ON m.annotation_id=a.id AND m.is_selected=1
         WHERE a.session_id IN (SELECT value FROM json_each(?)) AND (a.selection_updated_at>0 OR m.id IS NOT NULL)")?
        .query_map([&keys], |r|Ok((r.get(0)?, (r.get(1)?, r.get(2)?))))?
        .collect::<rusqlite::Result<_>>()?;
    let refs=c.prepare(
        "SELECT id,head_commit_id,updated_at,player_updated_at,player_revisions->>'$[#-1]' FROM refs
         WHERE session_id IN (SELECT value FROM json_each(?))")?
        .query_map([&keys], |r|Ok((r.get(0)?, (r.get(1)?,r.get(2)?,r.get(3)?,r.get(4)?))))?
        .collect::<rusqlite::Result<_>>()?;
    // Unbound uploads belong to the library. Exclude assets used only by rehearsals.
    let assets=c.prepare(
        "SELECT id FROM assets EXCEPT SELECT asset_id FROM (
         SELECT asset_id FROM asset_usage WHERE session_id IN (SELECT id FROM sessions WHERE sandbox=1)
         EXCEPT SELECT asset_id FROM asset_usage WHERE session_id IS NULL OR session_id IN (SELECT id FROM sessions WHERE sandbox=0))",
    )?.query_map([], |r|r.get(0))?.collect::<rusqlite::Result<_>>()?;
    let mut result = Inventory {
        commits,
        annotations,
        media,
        selections,
        sessions,
        refs,
        assets,
        tombstones: versions(
            c,
            "SELECT kind||'/'||id,deleted_at FROM sync_tombstones
             WHERE kind<>'reply_variant' OR substr(id,1,instr(id,'/')-1) IN
               (SELECT id FROM refs WHERE session_id IN (SELECT value FROM json_each(?)))",
            [&keys],
        )?,
        resources: HashMap::new(),
        plugins: HashMap::new(),
    };
    let times = versions(
        c,
        "SELECT coalesce(nullif(data->>'pluginId',''),id),max(updated_at)
        FROM providers WHERE kind IN ('extension','hook') GROUP BY 1",
        [],
    )?;
    for (key, group) in plugins::groups(c, None)? {
        let version = (times[&key], group.portable().fingerprint()?);
        result.plugins.insert(key, version);
    }
    for &kind in KINDS {
        let (table, scope, filter) = source(kind)?;
        let mut stmt = c.prepare(&format!("SELECT id,updated_at FROM {table} WHERE {filter}"))?;
        for row in stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?)))? {
            let (key, time) = row?;
            result.resources.insert(format!("{scope}/{key}"), time);
        }
    }
    for row in c
        .prepare("SELECT key,updated_at FROM app_settings WHERE key IN ('app','media','recall') AND updated_at>0")?
        .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?)))?
    {
        let (key, time) = row?;
        result.resources.insert(format!("settings/{key}"), time);
    }
    Ok(result)
}

// Column order is part of protocol v1. SQLite-local FTS rowids are regenerated on import.
pub(crate) const TABLES: &[(&str, &str, &str)] = &[
    (
        "commits",
        "id,session_id,parent_commit_id,depth,world_time_json,kind,created_at,chronicle_json,director_json",
        "id",
    ),
    ("world_origins", "commit_id,origin_id", "commit_id"),
    (
        "entities",
        "id,session_id,commit_id,character_id,base_entity_id,kind,name,description,visibility",
        "commit_id",
    ),
    (
        "story_nodes",
        "id,commit_id,session_id,role,speaker_entity_id,speaker_name,content,thinking,model_name,created_at,meta_json",
        "commit_id",
    ),
    (
        "claims",
        "id,session_id,subject_entity_id,predicate,object_value,kind,valid_from_commit_id,visibility,object_entity_id,modality,sequence,salience,scene_tag,event_time_offset",
        "valid_from_commit_id",
    ),
    ("entity_aliases", "entity_id,commit_id,alias", "commit_id"),
    ("claim_participants", "claim_id,entity_id,role", "claim_id"),
    (
        "claim_edges",
        "id,session_id,commit_id,from_claim_id,to_claim_id,kind,weight",
        "commit_id",
    ),
    (
        "claim_edge_changes",
        "commit_id,edge_id,action",
        "commit_id",
    ),
    ("claim_changes", "commit_id,claim_id,action", "commit_id"),
    (
        "observations",
        "id,commit_id,entity_id,claim_id,via,source_entity_id,sequence,evidence_node_id,evidence_start,evidence_end,evidence_quote",
        "commit_id",
    ),
    (
        "belief_revisions",
        "id,commit_id,holder_entity_id,claim_id,about_entity_id,action,attitude,believed_value,sequence",
        "commit_id",
    ),
    (
        "threads",
        "id,session_id,commit_id,kind,title,summary,owner_entity_id,involved_entity_ids,status,due_world_time,evidence_claim_ids,visibility,trigger_condition,clock_kind,pressure,pressure_max",
        "commit_id",
    ),
    (
        "evidence",
        "id,target_kind,target_id,node_id,start_char,end_char,quote",
        "target_id",
    ),
    (
        "commit_plugin_kv",
        "commit_id,plugin_id,key,value_json",
        "commit_id",
    ),
    (
        "annotations",
        "id,session_id,node_id,kind,start_char,end_char,quote,status,meta_json,updated_at",
        "id",
    ),
    (
        "media",
        "id,annotation_id,asset_id,parent_media_id,kind,prompt_json,provider_name,seed,is_favorite,nsfw_hint,created_at,updated_at",
        "id",
    ),
];

fn strip_credentials(data: &mut Value) {
    if let Some(obj) = data.as_object_mut() {
        obj.remove("secretRef");
        obj.remove("devDir");
        // Custom headers and unstructured request bodies can carry raw credentials.
        obj.remove("extraHeaders");
        obj.remove("extraBodyJson");
    }
}

fn mark_synced(c: &Connection, ids: &[impl Serialize]) -> Result<()> {
    if !ids.is_empty() {
        c.execute(
            "INSERT OR IGNORE INTO synced_commits SELECT id FROM commits WHERE id IN (SELECT value FROM json_each(?))",
            [encode(&ids)?],
        )?;
    }
    Ok(())
}

/// Build both sides' deltas before applying either one, so a push cannot echo a pull.
pub fn export(c: &Connection, peer: Inventory) -> Result<Delta> {
    let local = visible(c, &peer.tombstones)?;
    let newer = |local: &HashMap<String, i64>, known: &HashMap<String, i64>| {
        encode(
            &local
                .iter()
                .filter(|(key, time)| known.get(*key).is_none_or(|v| v < *time))
                .map(|(k, _)| k)
                .collect::<Vec<_>>(),
        )
    };
    // A backup clone may share commits without either side having exported them.
    // A pull-only receiver needs confirmation for those IDs even on an empty delta.
    let mut missing = Vec::new();
    let mut shared_commits = Vec::new();
    let mut freeze = Vec::new();
    for (id, synced) in &local.commits {
        if !synced {
            freeze.push(id);
        }
        match peer.commits.get(id) {
            None => missing.push(id),
            Some(false) => shared_commits.push(id.clone()),
            Some(true) => {}
        }
    }
    mark_synced(c, &freeze)?;
    let commits = encode(&missing)?;
    let annotations = newer(&local.annotations, &peer.annotations)?;
    let media = newer(&local.media, &peer.media)?;
    let selections = local
        .selections
        .into_iter()
        .filter(|(key, value)| peer.selections.get(key) < Some(value))
        .collect();
    let tombstones = local
        .tombstones
        .into_iter()
        .filter(|(key, time)| {
            // A changed ref may become a new branch. Include even dismissals
            // already known under the original ID, without copying local-only ones.
            peer.tombstones.get(key) < Some(time)
                || reply_dismissal(key)
                    .is_some_and(|(branch, _)| local.refs.get(branch) != peer.refs.get(branch))
        })
        .collect();
    let mut rows = Vec::new();
    for (table, columns, key) in TABLES {
        let (keys, values) = match *table {
            "annotations" => ("SELECT value FROM json_each(?)", &annotations),
            "media" => ("SELECT value FROM json_each(?)", &media),
            "evidence" | "claim_participants" => (
                "SELECT id FROM claims WHERE valid_from_commit_id IN (SELECT value FROM json_each(?))",
                &commits,
            ),
            _ => ("SELECT value FROM json_each(?)", &commits),
        };
        rows.push(docs(
            c,
            &format!(
                "SELECT json_array({columns}) FROM {table} WHERE {key} IN ({keys}) ORDER BY rowid"
            ),
            [values],
        )?);
    }
    let mut plugins = std::collections::BTreeMap::new();
    for (key, version) in local.plugins {
        if peer.plugins.get(&key) >= Some(&version)
            || peer
                .tombstones
                .get(&format!("plugin/{key}"))
                .is_some_and(|&t| t >= version.0)
        {
            continue;
        }
        let group = plugins::groups(c, Some(&key))?
            .remove(&key)
            .ok_or_else(bad)?;
        plugins.insert(key, (version.0, group.portable()));
    }
    let mut documents = vec![];
    for &kind in KINDS {
        let (table, scope, filter) = source(kind)?;
        let deleted = if table == "providers" {
            "NULL"
        } else {
            "deleted_at"
        };
        let mut stmt = c.prepare(&format!(
            "SELECT id,updated_at,{deleted},data FROM {table} WHERE {filter}"
        ))?;
        let mut cursor = stmt.query([])?;
        while let Some(r) = cursor.next()? {
            let key: String = r.get(0)?;
            let updated = r.get(1)?;
            let scoped = format!("{scope}/{key}");
            if peer
                .resources
                .get(&scoped)
                .or_else(|| peer.tombstones.get(&scoped))
                .is_some_and(|&v| v >= updated)
            {
                continue;
            }
            let mut data: Value = decode(r.get(3)?)?;
            if table == "providers" {
                strip_credentials(&mut data);
            }
            documents.push(Document {
                kind,
                data,
                updated,
                deleted: r.get(2)?,
            });
        }
    }
    let mut settings = vec![];
    for key in ["app", "media", "recall"] {
        let name = format!("settings/{key}");
        if let Some(&time) = local.resources.get(&name)
            && peer.resources.get(&name).is_none_or(|&v| v < time)
        {
            let mut data: Value = providers::settings(c, key)?;
            if let Some(obj) = data.as_object_mut() {
                obj.remove("safeMode");
            }
            settings.push((key.into(), time, data));
        }
    }
    let mut stories = vec![];
    let mut stmt = c.prepare(
        "SELECT id,updated_at,deleted_at,player_entity_id,actor_entity_id,data
         FROM sessions WHERE sandbox=0",
    )?;
    let mut cursor = stmt.query([])?;
    while let Some(r) = cursor.next()? {
        let key: String = r.get(0)?;
        let updated = r.get(1)?;
        if local.sessions.contains_key(&key) && peer.sessions.get(&key).is_none_or(|&t| t < updated)
        {
            stories.push(Story {
                updated,
                deleted: r.get(2)?,
                player: r.get(3)?,
                actor: r.get(4)?,
                data: decode(r.get(5)?)?,
            });
        }
    }
    let changed_refs = local
        .refs
        .iter()
        .filter(|(key, value)| {
            peer.refs.get(*key) != Some(*value)
                && peer
                    .tombstones
                    .get(&format!("bookmark/{key}"))
                    .is_none_or(|t| *t < value.1)
        })
        .map(|(key, _)| key)
        .collect::<Vec<_>>();
    let refs = docs(
        c,
        &format!("{REFS} WHERE id IN (SELECT value FROM json_each(?))"),
        [encode(&changed_refs)?],
    )?;
    Ok(Delta {
        schema_version: CURRENT_SCHEMA_VERSION,
        shared_commits,
        tombstones,
        selections,
        documents,
        plugins,
        settings,
        stories,
        refs,
        rows,
        assets: local.assets.difference(&peer.assets).cloned().collect(),
    })
}

fn checked(kind: ResourceKind, data: Value) -> Result<Value> {
    macro_rules! validate {
        ($($kind:ident => $ty:ident),*)=>{match kind { ResourceKind::Plugin | ResourceKind::Settings => return Err(bad()), $(ResourceKind::$kind => serde_json::to_value(serde_json::from_value::<$ty>(data)?)?),* }}
    }
    Ok(
        validate!(Character=>Character,World=>World,NarrativeStyle=>NarrativeStyle,Skill=>Skill,
        Scenario=>Scenario,PlayerProfile=>PlayerProfile,WebDav=>WebDavProfile,LlmProfile=>LlmProfile,
        McpServer=>McpServer,ExtensionPack=>ExtensionPack,LifecycleHook=>LifecycleHook,
        SearchProfile=>SearchProfile,ImageConnection=>ImageConnection,ImagePromptPreset=>ImagePromptPreset,
        ImageStylePreset=>ImageStylePreset,ImageProfile=>ImageProfile,TtsProfile=>TtsProfile,SttProfile=>SttProfile),
    )
}

struct DefaultBatch {
    kind: ResourceKind,
    previous: Vec<Value>,
    logs: Vec<(String, String)>,
}

fn merge_document(
    c: &Connection,
    mut doc: Document,
    defaults: &mut HashMap<&'static str, DefaultBatch>,
) -> Result<bool> {
    if matches!(
        doc.kind,
        ResourceKind::ExtensionPack | ResourceKind::LifecycleHook
    ) {
        return Err(bad());
    }
    let (table, scope, filter) = source(doc.kind)?;
    let key = doc.data["id"]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or_else(bad)?
        .to_owned();
    if matches!(doc.kind, ResourceKind::NarrativeStyle)
        && doc.updated == 0
        && doc.deleted.is_none()
        && presets::RETIRED_BUILTIN_STYLE_IDS.contains(&key.as_str())
    {
        return Ok(false);
    }
    let old = c
        .query_row(
            &format!("SELECT updated_at,data FROM {table} WHERE {filter} AND id=?"),
            [&key],
            |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)),
        )
        .optional()?;
    if old.as_ref().is_some_and(|(t, _)| *t >= doc.updated)
        || !accepts(c, scope, &key, doc.updated)?
    {
        return Ok(false);
    }
    if table == "providers" {
        if doc.deleted.is_some() {
            return Err(bad());
        }
        strip_credentials(&mut doc.data);
        if let Some((_, data)) = old {
            let prev: Value = decode(data)?;
            if [
                "url",
                "baseUrl",
                "endpoint",
                "command",
                "transport",
                "username",
            ]
            .iter()
            .all(|k| prev[*k] == doc.data[*k])
            {
                for k in ["secretRef", "extraHeaders", "extraBodyJson"] {
                    if let Some(v) = prev.get(k) {
                        doc.data[k] = v.clone();
                    }
                }
            }
        }
    }
    let mut data = checked(doc.kind, doc.data)?;
    if matches!(doc.kind, ResourceKind::McpServer) && data["transport"] == "stdio" {
        data["enabled"] = false.into();
    }
    let body = encode(&data)?;
    let log = change_logs::record_change(c, doc.kind, &data, &body, "sync", now(), doc.deleted)?;
    if data["isDefault"] == true {
        let batch = match defaults.entry(scope) {
            std::collections::hash_map::Entry::Occupied(entry) => entry.into_mut(),
            std::collections::hash_map::Entry::Vacant(entry) => entry.insert(DefaultBatch {
                kind: doc.kind,
                previous: templates::defaults(c, doc.kind)?,
                logs: vec![],
            }),
        };
        batch.logs.push((key.clone(), log));
    }
    if table == "providers" {
        c.execute("INSERT INTO providers VALUES(?,?,?,?) ON CONFLICT(kind,id) DO UPDATE SET data=excluded.data,updated_at=excluded.updated_at",
            params![scope,key,body,doc.updated])?;
    } else {
        c.execute(&format!("INSERT INTO {table}(id,data,deleted_at,updated_at) VALUES(?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET data=excluded.data,deleted_at=excluded.deleted_at,updated_at=excluded.updated_at"),
            params![key,body,doc.deleted,doc.updated])?;
    }
    Ok(true)
}

fn bad() -> Failure {
    invalid("同步数据无效。")
}

fn merge_settings(c: &Connection, key: &str, time: i64, mut data: Value) -> Result<bool> {
    let current: Option<i64> = c
        .query_row(
            "SELECT updated_at FROM app_settings WHERE key=?",
            [key],
            |r| r.get(0),
        )
        .optional()?;
    if current.is_some_and(|v| v >= time) {
        return Ok(false);
    }
    let value = match key {
        "app" => {
            let local: AppSettings = providers::settings(c, key)?;
            data.as_object_mut()
                .ok_or_else(bad)?
                .insert("safeMode".into(), json!(local.safe_mode));
            encode(&providers::app_settings(data)?)?
        }
        "media" => encode(&serde_json::from_value::<MediaSettings>(data)?)?,
        "recall" => encode(&serde_json::from_value::<RecallSettings>(data)?)?,
        _ => return Err(bad()),
    };
    change_logs::record_settings(c, key, &value)?;
    Ok(c.execute("INSERT INTO app_settings VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET data=excluded.data,updated_at=excluded.updated_at WHERE updated_at<excluded.updated_at",
        params![key,value,time])?==1)
}

fn ancestor(c: &Connection, base: &str, head: &str) -> Result<bool> {
    Ok(c.query_row(
        &format!(
            "{} SELECT EXISTS(SELECT 1 FROM path WHERE id=?2)",
            story::PATH
        ),
        params![head, base],
        |r| r.get(0),
    )?)
}

const REFS: &str = "SELECT json_object('id',id,'session',session_id,'kind',kind,'name',name,'note',note,
    'head',head_commit_id,'updated',updated_at,'player',player_json,'player_updated',player_updated_at,
    'revisions',json(player_revisions),'rewound_from',rewound_from) FROM refs";

fn merge_ref(
    c: &Connection,
    mut r: Reference,
    peer: &str,
    conflicts: &mut Vec<String>,
    remapped: &mut HashMap<String, String>,
) -> Result<bool> {
    if r.kind == "bookmark" && !accepts(c, "bookmark", &r.id, r.updated)? {
        return Ok(false);
    }
    if !c.prepare_cached(
            "SELECT 1 FROM commits x JOIN sessions s ON s.id=x.session_id WHERE x.id=? AND s.id=? AND s.sandbox=0",
        )?.exists(params![r.head, r.session])? {
        return Err(bad());
    }
    let existing = docs::<Reference>(c, &format!("{REFS} WHERE id=?"), [&r.id])?.pop();
    let duplicate = |r: &Reference| -> Result<Option<String>> {
        Ok(c.prepare_cached("SELECT id FROM refs WHERE session_id=? AND kind='branch' AND head_commit_id=? AND player_json=?")?
            .query_row(params![r.session,r.head,r.player], |row| row.get(0)).optional()?)
    };
    if let Some(old) = existing {
        if old.session != r.session || old.kind != r.kind {
            return Err(bad());
        }
        // Only identity edits add a revision. A shared prefix distinguishes
        // sequential renames from independent edits even in the same millisecond.
        let player_conflict = r.player != old.player
            && !r.revisions.starts_with(&old.revisions)
            && !old.revisions.starts_with(&r.revisions);
        let ahead = r.head != old.head && ancestor(c, &old.head, &r.head)?;
        // A rewind can replace only the discarded prefix. A peer that wrote
        // past it still looks like a fast-forward from the rewound head.
        let behind = r.head != old.head && !ahead && ancestor(c, &r.head, &old.head)?;
        let discarded = |branch: &Reference, other: &Reference| -> Result<bool> {
            match &branch.rewound_from {
                Some(from) => ancestor(c, &other.head, from),
                None => Ok(false),
            }
        };
        let diverged = if r.head == old.head {
            false
        } else if r.rewound_from == old.rewound_from {
            !ahead && !behind
        } else if ahead {
            old.rewound_from.is_some() && !discarded(&old, &r)?
        } else if behind {
            r.rewound_from.is_some() && !discarded(&r, &old)?
        } else {
            !discarded(&r, &old)? && !discarded(&old, &r)?
        };
        if player_conflict || diverged {
            if let Some(existing) = duplicate(&r)? {
                remapped.insert(r.id, existing);
                return Ok(false);
            }
            r.id = id();
            remapped.insert(old.id, r.id.clone());
            r.kind = "branch".into();
            let prefix = format!("sync-{peer}-{}", now());
            r.name = prefix.clone();
            let mut i = 1;
            while c
                .prepare_cached("SELECT 1 FROM refs WHERE session_id=? AND name=?")?
                .exists(params![r.session, r.name])?
            {
                i += 1;
                r.name = format!("{prefix}-{i}");
            }
            conflicts.push(r.name.clone());
        } else {
            // A newer head version can intentionally point at an ancestor.
            if old.updated > r.updated || (old.updated == r.updated && !ahead) {
                r.head.clone_from(&old.head);
                r.updated = old.updated;
                r.rewound_from.clone_from(&old.rewound_from);
            }
            if (old.player_updated, &old.revisions) > (r.player_updated, &r.revisions) {
                r.player.clone_from(&old.player);
                r.player_updated = old.player_updated;
                r.revisions.clone_from(&old.revisions);
            }
            if r == old {
                return Ok(false);
            }
        }
    } else if r.name.starts_with("sync-")
        && let Some(existing) = duplicate(&r)?
    {
        remapped.insert(r.id, existing);
        return Ok(false);
    }
    c.execute(
        "INSERT INTO refs VALUES(?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
        name=excluded.name,note=excluded.note,head_commit_id=excluded.head_commit_id,
        updated_at=excluded.updated_at,player_json=excluded.player_json,
        player_updated_at=excluded.player_updated_at,player_revisions=excluded.player_revisions,rewound_from=excluded.rewound_from",
        params![
            r.id,
            r.session,
            r.kind,
            r.name,
            r.note,
            r.head,
            r.updated,
            r.player,
            r.player_updated,
            encode(&r.revisions)?,r.rewound_from
        ],
    )?;
    Ok(true)
}

fn insert_rows(
    c: &Connection,
    batches: Vec<Vec<Vec<Value>>>,
    changed: &mut HashSet<String>,
) -> Result<()> {
    if batches.len() != TABLES.len() {
        return Err(bad());
    }
    for ((table, columns, _), batch) in TABLES.iter().zip(batches) {
        if batch.is_empty() {
            continue;
        }
        let n = columns.split(',').count();
        let slots = vec!["?"; n].join(",");
        let update = match *table {
            "annotations" => " ON CONFLICT(id) DO UPDATE SET start_char=excluded.start_char,end_char=excluded.end_char,
                quote=excluded.quote,status=excluded.status,meta_json=excluded.meta_json,updated_at=excluded.updated_at
                WHERE updated_at<excluded.updated_at AND node_id=excluded.node_id AND session_id=excluded.session_id",
            "media" => " ON CONFLICT(id) DO UPDATE SET is_favorite=excluded.is_favorite,nsfw_hint=excluded.nsfw_hint,
                updated_at=excluded.updated_at WHERE updated_at<excluded.updated_at AND annotation_id=excluded.annotation_id",
            _ => "",
        };
        let mut insert = c.prepare(&format!(
            "INSERT INTO {table}({columns}) VALUES({slots}){update}"
        ))?;
        let mut added = Vec::new();
        for row in batch {
            if row.len() != n
                || row.iter().zip(columns.split(',')).any(|(v, col)| {
                    !(v.is_null()
                        || v.is_string()
                        || v.is_i64()
                        || (matches!(col, "weight" | "salience") && v.is_f64()))
                })
            {
                return Err(bad());
            }
            let params = row.iter().map(|v| match v {
                Value::String(s) => rusqlite::types::Value::Text(s.clone()),
                Value::Number(n) if n.is_f64() => rusqlite::types::Value::Real(n.as_f64().unwrap()),
                Value::Number(n) => rusqlite::types::Value::Integer(n.as_i64().unwrap()),
                _ => rusqlite::types::Value::Null,
            });
            if insert.execute(rusqlite::params_from_iter(params))? == 0 {
                continue;
            }
            let text = |i: usize| row[i].as_str().ok_or_else(bad);
            match *table {
                "commits" => {
                    changed.insert(text(1)?.into());
                    added.push(text(0)?.to_owned());
                }
                "story_nodes" => {
                    c.execute(
                        "INSERT INTO story_fts(rowid,id,terms) VALUES(last_insert_rowid(),?,?)",
                        params![text(0)?, search::terms(text(6)?)],
                    )?;
                }
                "claims" => {
                    let name: String =
                        c.query_row("SELECT name FROM entities WHERE id=?", [text(2)?], |r| {
                            r.get(0)
                        })?;
                    let terms = search::terms(&format!("{name} {} {}", text(3)?, text(4)?));
                    c.execute(
                        "INSERT INTO cog_fts(rowid,id,terms) VALUES(last_insert_rowid(),?,?)",
                        params![text(0)?, terms],
                    )?;
                }
                "annotations" => {
                    changed.insert(text(1)?.into());
                }
                "media" => {
                    changed.insert(c.query_row(
                        "SELECT session_id FROM annotations WHERE id=?",
                        [text(1)?],
                        |r| r.get(0),
                    )?);
                }
                _ => {}
            }
        }
        if !added.is_empty() {
            let added = encode(&added)?;
            // Reject cyclic/foreign histories before walking parent links.
            let invalid_edge = "SELECT 1 FROM commits x
                LEFT JOIN commits p ON p.id=x.parent_commit_id
                JOIN sessions s ON s.id=x.session_id
                WHERE x.id IN (SELECT value FROM json_each(?)) AND (
                    s.sandbox OR (x.parent_commit_id IS NULL AND x.depth<>0) OR
                    (x.parent_commit_id IS NOT NULL AND
                        (p.id IS NULL OR x.depth<>p.depth+1 OR x.session_id<>p.session_id)))";
            if c.prepare_cached(invalid_edge)?.exists([&added])? {
                return Err(bad());
            }
            c.execute(
                "INSERT INTO synced_commits SELECT value FROM json_each(?)",
                [added],
            )?;
        }
    }
    Ok(())
}

// The selected candidate belongs to the annotation. Favorites or NSFW edits
// on individual candidates must never reinstate an earlier selection.
fn selection(c: &Connection, id: &str, next: (i64, Option<String>)) -> Result<Option<String>> {
    let (session, time, selected): (String, i64, Option<String>) = c.query_row(
        "SELECT a.session_id,a.selection_updated_at,m.id FROM annotations a
         LEFT JOIN media m ON m.annotation_id=a.id AND m.is_selected=1 WHERE a.id=?",
        [id],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
    )?;
    if next <= (time, selected) {
        return Ok(None);
    }
    c.execute(
        "UPDATE annotations SET selection_updated_at=? WHERE id=?",
        params![next.0, id],
    )?;
    c.execute(
        "UPDATE media SET is_selected=0 WHERE annotation_id=? AND is_selected=1",
        [id],
    )?;
    if let Some(key) = next.1
        && c.execute(
            "UPDATE media SET is_selected=1 WHERE annotation_id=? AND id=?",
            [id, &key],
        )? != 1
    {
        return Err(bad());
    }
    Ok(Some(session))
}

fn view(c: &Connection, key: &str) -> Result<Option<(Session, String)>> {
    c.query_row(
        "SELECT s.data,r.head_commit_id FROM sessions s JOIN refs r ON r.id=s.active_branch_ref_id
        WHERE s.id=? AND s.deleted_at IS NULL",
        [key],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )
    .optional()?
    .map(|(data, head)| Ok((decode(data)?, head)))
    .transpose()
}

/// Must run in a Database::write transaction. No network waits while holding the writer.
pub fn apply(c: &Connection, delta: Delta, peer: &str) -> Result<Applied> {
    if delta.schema_version != CURRENT_SCHEMA_VERSION {
        return Err(bad());
    }
    let mut result = Applied::default();
    let mut changed = HashSet::new();
    c.pragma_update(None, "defer_foreign_keys", true)?;
    // Apply the peer settings before model/plugin cleanup can advance their clock.
    for (key, time, value) in delta.settings {
        result.resources += u32::from(merge_settings(c, &key, time, value)?);
    }
    let mut dismissals = Vec::new();
    for (key, &time) in &delta.tombstones {
        if let Some((branch, commit)) = reply_dismissal(key) {
            dismissals.push((branch, commit, time));
        } else if merge_deletion(c, key, time)? {
            if key.starts_with("sessions/") {
                result.sessions += 1;
            } else {
                result.resources += 1;
            }
        }
    }
    let mut previous = HashMap::new();
    for sid in delta
        .stories
        .iter()
        .map(|s| &s.data.id)
        .chain(delta.refs.iter().map(|r| &r.session))
    {
        if !previous.contains_key(sid) {
            previous.insert(sid.clone(), view(c, sid)?);
        }
    }
    let mut defaults = HashMap::new();
    for (key, (time, group)) in delta.plugins {
        result.resources += u32::from(plugins::merge(c, &key, Some(group), time)?);
    }
    let mut documents = delta.documents;
    // Capture displaced defaults before importing their demotions.
    documents.sort_by_key(|d| d.data["isDefault"] != true);
    for doc in documents {
        result.resources += u32::from(merge_document(c, doc, &mut defaults)?);
    }
    for batch in defaults.into_values() {
        templates::normalize_defaults(c, batch.kind)?;
        for (key, log) in batch.logs {
            change_logs::finish_defaults(c, batch.kind, &key, &log, &batch.previous)?;
        }
    }
    for mut s in delta.stories {
        if s.data.sandbox || s.data.id.is_empty() {
            return Err(bad());
        }
        if !accepts(c, "sessions", &s.data.id, s.updated)? {
            continue;
        }
        if let Some((active, time, sandbox)) = c
            .query_row(
                "SELECT active_branch_ref_id,updated_at,sandbox FROM sessions WHERE id=?",
                [&s.data.id],
                |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, i64>(1)?,
                        r.get::<_, bool>(2)?,
                    ))
                },
            )
            .optional()?
        {
            if sandbox {
                return Err(bad());
            }
            if time >= s.updated {
                continue;
            }
            s.data.active_branch_ref_id = active;
        }
        c.execute("INSERT INTO sessions(id,data,deleted_at,updated_at,player_entity_id,actor_entity_id) VALUES(?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET data=excluded.data,updated_at=excluded.updated_at,deleted_at=excluded.deleted_at",
            params![s.data.id,encode(&s.data)?,s.deleted,s.updated,s.player,s.actor])?;
        changed.insert(s.data.id);
    }
    mark_synced(c, &delta.shared_commits)?;
    insert_rows(c, delta.rows, &mut changed)?;
    for (id, next) in delta.selections {
        if let Some(session) = selection(c, &id, next)? {
            changed.insert(session);
        }
    }
    let mut remapped = HashMap::new();
    for r in delta.refs {
        let session = r.session.clone();
        if merge_ref(c, r, peer, &mut result.conflicts, &mut remapped)? {
            changed.insert(session);
        }
    }
    for (branch, commit, time) in dismissals {
        let branch = remapped.get(branch).map_or(branch, String::as_str);
        let key = format!("{branch}/{commit}");
        result.resources += u32::from(merge_tombstone(c, "reply_variant", &key, time)?);
    }
    for key in &changed {
        let Some(before) = previous.get(key) else {
            continue;
        };
        let (data, player, head): (String, String, String) = c.query_row(
            "SELECT s.data,r.player_json,r.head_commit_id FROM sessions s JOIN refs r ON r.id=s.active_branch_ref_id
             AND s.id=r.session_id WHERE s.id=? AND r.kind='branch' AND s.sandbox=0",
            [key],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )?;
        let mut session: Session = decode(data)?;
        story::load_player(&mut session, player)?;
        let stale = before.as_ref().is_some_and(|(old, previous_head)| {
            previous_head != &head
                || !story::same_view(old, &session)
                || !story::same_generation_style(old, &session)
        });
        c.execute(
            "UPDATE sessions SET data=?,edit_version=edit_version+? WHERE id=?",
            params![encode(&session)?, stale, key],
        )?;
    }
    result.sessions += changed.len() as u32;
    Ok(result)
}
