use super::*;
use rusqlite::backup::{Backup, StepResult};
use std::{fs::File, path::Path};

fn copy(source: &Connection, to: &mut Connection) -> Result<()> {
    if !matches!(Backup::new(source, to)?.step(-1)?, StepResult::Done) {
        return Err(invalid("数据库正在使用，请稍后再试。"));
    }
    Ok(())
}
fn snapshot_copy(c: &Connection, dest: &mut Connection) -> Result<()> {
    copy(c, dest)?;
    dest.pragma_update(None, "journal_mode", "DELETE")?;
    dest.pragma_update(None, "foreign_keys", true)?;
    let tx = dest.transaction()?;
    let cleaned = remove_sandboxes(&tx, None, &[])?;
    tx.commit()?;
    if cleaned {
        // Exclude the deleted pages themselves from the exported image.
        dest.execute_batch("VACUUM")?;
    }
    Ok(())
}
pub fn backup(c: &Connection, path: &str) -> Result<()> {
    File::create_new(path)?;
    let result = (|| {
        let mut dest = Connection::open(path)?;
        snapshot_copy(c, &mut dest)
    })();
    if result.is_err() {
        let _ = std::fs::remove_file(path);
    }
    result
}
fn layout(c: &Connection) -> Result<Vec<String>> {
    Ok(
        c.prepare("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY type,name")?
            .query_map([], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?,
    )
}
pub fn read_local(c: &Connection, path: &str) -> Result<Vec<u8>> {
    if let Some(current) = c.path()
        && Path::new(path).canonicalize()? == Path::new(current).canonicalize()?
    {
        return Err(invalid("请选择其他备份文件。"));
    }
    Ok(std::fs::read(path)?)
}
/// Append the SQLite image directly into the destination frame, reserving
/// room for the authentication tag so sealing never reallocates the database.
pub fn append_snapshot(c: &Connection, bytes: &mut Vec<u8>, tail: usize) -> Result<()> {
    let mut mem = Connection::open_in_memory()?;
    snapshot_copy(c, &mut mem)?;
    let image = mem.serialize("main")?;
    let offset = bytes.len();
    bytes.reserve_exact(image.len() + tail);
    bytes.extend_from_slice(&image);
    // A standalone SQLite image has no WAL sidecars.
    bytes[offset + 18..offset + 20].copy_from_slice(&[1, 1]);
    Ok(())
}
pub fn write_local(path: &str, bytes: &[u8]) -> Result<()> {
    use std::io::Write;
    let mut out = File::create_new(path)?;
    if let Err(e) = out.write_all(bytes).and_then(|_| out.sync_all()) {
        drop(out);
        let _ = std::fs::remove_file(path);
        return Err(e.into());
    }
    Ok(())
}
pub fn references(c: &Connection) -> Result<Vec<String>> {
    Ok(c.prepare(
        "SELECT reference FROM secret_refs UNION SELECT data->>'secretRef' FROM providers
        WHERE length(trim(data->>'secretRef'))>0
        UNION SELECT h.value FROM providers p, json_each(p.data,'$.extraHeaders') h
        WHERE p.kind='llm' AND lower(h.key) IN ('authorization','x-api-key','x-goog-api-key')",
    )?
    .query_map([], |r| r.get(0))?
    .collect::<rusqlite::Result<_>>()?)
}
pub fn remember(c: &Connection, key: &str) -> Result<()> {
    c.execute("INSERT OR IGNORE INTO secret_refs VALUES(?)", [key])?;
    Ok(())
}
pub fn restore(
    c: &mut Connection,
    bytes: &[u8],
    write_secrets: impl FnOnce() -> Result<()>,
) -> Result<()> {
    let mut source = Connection::open_in_memory()?;
    source.deserialize_read_exact("main", bytes, bytes.len(), false)?;
    verify(&source)?;
    if layout(&source)? != layout(c)?
        || source.query_row("PRAGMA integrity_check", [], |r| r.get::<_, String>(0))? != "ok"
        || source.prepare("PRAGMA foreign_key_check")?.exists([])?
    {
        return Err(invalid("备份结构或内容不完整。"));
    }
    let path = Path::new(c.path().ok_or_else(|| invalid("找不到当前数据库。"))?)
        .with_extension(format!("before-restore-{}-{}.velaria.db", now(), id()));
    backup(c, path.to_str().ok_or_else(|| invalid("快照路径无效。"))?)?;
    source.execute("UPDATE providers SET data=json_set(data,'$.enabled',json('false')) WHERE kind IN ('extension','hook') OR (kind='mcp' AND coalesce(data->>'transport','stdio')='stdio')",[])?;
    write_secrets()?;
    copy(&source, c)
}

#[derive(Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
enum Resource {
    NarrativeStyle { resource: Box<NarrativeStyle> },
    McpServer { resource: Box<McpServer> },
    ExtensionPack { resource: Box<ExtensionPack> },
    LifecycleHook { resource: Box<LifecycleHook> },
    World { resource: Box<World> },
    Character { resource: Box<Character> },
}
#[derive(Serialize, Deserialize)]
struct Document {
    format: String,
    #[serde(flatten)]
    resource: Resource,
}
const FORMAT: &str = "velaria-v1";
pub fn export(c: &Connection, kind: ResourceKind, key: &str) -> Result<String> {
    let resource = match kind {
        ResourceKind::NarrativeStyle => {
            let mut resource: Box<NarrativeStyle> = templates::get(c, kind, key)?;
            resource.deleted_at = None;
            resource.is_default = false;
            Resource::NarrativeStyle { resource }
        }
        ResourceKind::McpServer => Resource::McpServer {
            resource: templates::get(c, kind, key)?,
        },
        ResourceKind::World => Resource::World {
            resource: templates::get(c, kind, key)?,
        },
        ResourceKind::Character => Resource::Character {
            resource: templates::get(c, kind, key)?,
        },
        ResourceKind::LifecycleHook => Resource::LifecycleHook {
            resource: templates::get(c, kind, key)?,
        },
        ResourceKind::ExtensionPack => {
            let mut resource: Box<ExtensionPack> = templates::get(c, kind, key)?;
            resource.dev_dir = None;
            Resource::ExtensionPack { resource }
        }
        _ => {
            return Err(invalid(
                "仅支持导出角色、世界、叙事风格、MCP、扩展包与 Hook。",
            ));
        }
    };
    Ok(serde_json::to_string_pretty(&Document {
        format: FORMAT.into(),
        resource,
    })?)
}
pub fn import(c: &Connection, data: &str) -> Result<Value> {
    let doc: Document = serde_json::from_str(data)?;
    if doc.format != FORMAT {
        return Err(invalid(
            "仅接受 Velaria v1 角色、世界、叙事风格、MCP、扩展包与 Hook文件。",
        ));
    }
    match doc.resource {
        Resource::NarrativeStyle { mut resource } => {
            resource.id = id();
            resource.is_default = false;
            resource.deleted_at = None;
            templates::put_from(c, ResourceKind::NarrativeStyle, resource, "import")
        }
        Resource::McpServer { mut resource } => {
            resource.id = id();
            if resource.transport == Transport::Stdio {
                resource.enabled = false;
            }
            templates::put(c, ResourceKind::McpServer, resource)
        }
        Resource::LifecycleHook { mut resource } => {
            plugin_kv::check_plugin_id(resource.namespace())?;
            resource.plugin_id = None;
            resource.id = id();
            resource.enabled = false;
            templates::put(c, ResourceKind::LifecycleHook, resource)
        }
        Resource::ExtensionPack { mut resource } => {
            plugin_kv::check_plugin_id(&resource.plugin_id)?;
            resource.dev_dir = None;
            resource.plugin_id.clear();
            resource.enabled = false;
            resource.id = id();
            templates::put(c, ResourceKind::ExtensionPack, resource)
        }
        Resource::World { mut resource } => {
            resource.id = id();
            templates::put_from(c, ResourceKind::World, resource, "import")
        }
        Resource::Character { mut resource } => {
            resource.id = id();
            templates::put_from(c, ResourceKind::Character, resource, "import")
        }
    }
}

use package::{Asset, Reader};
use std::{
    collections::{BTreeMap, HashSet},
    io::{Read, Seek},
};
const FORMAT_SCENARIO: &str = "velaria-scenario-v2";
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Manifest {
    format: String,
    work_id: String,
    version: String,
    title: String,
    summary: String,
    has_ui: bool,
    has_scripts: bool,
    asset_count: usize,
    total_asset_bytes: usize,
    assets: Vec<Asset>,
}
fn manifest<R: Read + Seek>(reader: &mut Reader<R>) -> Result<Manifest> {
    let m: Manifest = serde_json::from_slice(&reader.read("manifest.json")?)?;
    if m.format != FORMAT_SCENARIO
        || m.work_id.trim().is_empty()
        || m.version.trim().is_empty()
        || m.asset_count != m.assets.len()
        || package::validate_assets(&m.assets, true)? != m.total_asset_bytes
        || m.assets.iter().filter(|a| a.path == "ui.html").count() != usize::from(m.has_ui)
    {
        return Err(invalid("剧本清单格式或资产统计无效。"));
    }
    Ok(m)
}
fn existing(c: &Connection, work: &str) -> Result<Vec<ScenarioPackageMatch>> {
    Ok(c.prepare(
        "SELECT id,title,data->>'version',updated_at FROM scenarios
         WHERE work_id=? AND deleted_at IS NULL ORDER BY updated_at DESC,id",
    )?
    .query_map([work], |r| {
        Ok(ScenarioPackageMatch {
            scenario_id: r.get(0)?,
            title: r.get(1)?,
            version: r.get(2)?,
            updated_at: r.get(3)?,
        })
    })?
    .collect::<rusqlite::Result<_>>()?)
}
pub fn inspect(c: &Connection, path: &str) -> Result<ScenarioPackagePreview> {
    let mut reader = Reader::open(path)?;
    let m = manifest(&mut reader)?;
    let s = read_scenario(&mut reader, &m)?;
    let mut p = ScenarioPackagePreview {
        existing_matches: existing(c, &m.work_id)?,
        work_id: m.work_id,
        version: m.version,
        title: m.title,
        summary: m.summary,
        has_ui: m.has_ui,
        media_origins: s.media_origins,
        has_scripts: !s.scripts.is_empty(),
        script_count: s.scripts.len(),
        data_asset_count: s.data_assets.len(),
        asset_count: m.asset_count,
        total_asset_bytes: m.total_asset_bytes as u64,
        ..Default::default()
    };
    if let Some(first) = p.existing_matches.first() {
        p.existing_scenario_id = Some(first.scenario_id.clone());
        p.existing_title = Some(first.title.clone());
        p.existing_version = Some(first.version.clone());
    }
    Ok(p)
}
fn portable(s: &mut Scenario) -> Result<()> {
    scenario::prepare(s)?;
    s.deleted_at = None;
    for a in &mut s.cast {
        a.voice.tts_profile_id = None;
    }
    Ok(())
}
pub fn export_pack(
    c: &Connection,
    key: Option<&str>,
    draft: Option<Box<Scenario>>,
    path: &str,
) -> Result<PackageExportResult> {
    let mut s = match (key, draft) {
        (Some(id), None) => templates::get(c, ResourceKind::Scenario, id)?,
        (None, Some(s)) => *s,
        _ => return Err(invalid("请选择库内剧本或草稿，二者只能提供一个。")),
    };
    portable(&mut s)?;
    let mut items = vec![];
    let paths = scenario::file_paths(&s);
    let mut seen = HashSet::new();
    for (field, key) in scenario::asset_links(&s) {
        let a = if let Some(path) = paths.get(key) {
            let info = assets::info(c, key)?;
            Asset {
                id: info.id,
                path: path.clone(),
                mime_type: info.mime_type,
                byte_size: info.byte_length as usize,
            }
        } else {
            Asset::from_db(c, key)?
        };
        if let Some(msg) = scenario::asset_error(&field, &a.mime_type, a.byte_size) {
            return Err(invalid(msg));
        }
        if seen.insert(key) {
            items.push(a)
        }
    }
    let total_asset_bytes = package::validate_assets(&items, true)?;
    package::check_output(c, path)?;
    package::write(path, items.len(), |out| {
        out.add("scenario.json", &serde_json::to_vec_pretty(&s)?)?;
        for a in &items {
            let (_, data) = assets::bytes(c, &a.id)?;
            out.asset(a, &data)?;
        }
        let m = Manifest {
            format: FORMAT_SCENARIO.into(),
            work_id: s.work_id,
            version: s.version,
            title: s.title,
            summary: s.summary,
            has_ui: s.ui_bundle_asset_id.is_some(),
            has_scripts: !s.scripts.is_empty(),
            asset_count: items.len(),
            total_asset_bytes,
            assets: items,
        };
        out.add("manifest.json", &serde_json::to_vec_pretty(&m)?)
    })
}
/// A scratch asset store for offline authoring.
pub fn workspace() -> Result<Connection> {
    let c = Connection::open_in_memory()?;
    c.execute_batch(include_str!("schema.sql"))?;
    Ok(c)
}
fn read_scenario<R: Read + Seek>(reader: &mut Reader<R>, m: &Manifest) -> Result<Scenario> {
    let mut s: Scenario = serde_json::from_slice(&reader.read("scenario.json")?)?;
    if s.work_id != m.work_id
        || s.title != m.title
        || s.summary != m.summary
        || s.version != m.version
        || s.ui_bundle_asset_id.is_some() != m.has_ui
    {
        return Err(invalid("剧本与清单不符。"));
    }
    scenario::prepare_definitions(&mut s)?;
    Ok(s)
}

pub fn load_pack<R: Read + Seek>(
    c: Option<&Connection>,
    mut reader: Reader<R>,
) -> Result<Scenario> {
    let m = manifest(&mut reader)?;
    let s = read_scenario(&mut reader, &m)?;
    let paths = scenario::file_paths(&s);
    let supplied: BTreeMap<_, _> = m.assets.iter().map(|a| (a.id.as_str(), a)).collect();
    let mut seen = HashSet::new();
    for (field, key) in scenario::asset_links(&s) {
        let a = supplied
            .get(key)
            .ok_or_else(|| invalid("剧本包缺少关联资产。"))?;
        if let Some(msg) = scenario::asset_error(&field, &a.mime_type, a.byte_size) {
            return Err(invalid(msg));
        }
        if !seen.insert(key) {
            continue;
        }
        if paths.get(key).is_some_and(|path| path != &a.path) {
            return Err(invalid("剧本脚本或数据路径与清单不符。"));
        }
        a.accept(&reader.read(&a.path)?, c)?;
    }
    if seen.len() != supplied.len() {
        return Err(invalid("剧本包存在未引用资产。"));
    }
    reader.finish()?;
    Ok(s)
}
/// Called in the same writer transaction as the asset inserts.
pub fn import_pack<R: Read + Seek>(
    c: &Connection,
    reader: Reader<R>,
    mode: ScenarioImportMode,
    target_scenario_id: Option<&str>,
) -> Result<Scenario> {
    let mut s = load_pack(Some(c), reader)?;
    portable(&mut s)?;
    if let Some(issue) = scenario::opening_issues(&s).first() {
        return Err(invalid(&format!("{}：{}", issue.path, issue.message)));
    }
    let (key, origin) = match mode {
        ScenarioImportMode::Copy => (id(), "import"),
        ScenarioImportMode::Upgrade => {
            let matches = existing(c, &s.work_id)?;
            let target = match (target_scenario_id, matches.as_slice()) {
                (Some(key), _) => matches
                    .iter()
                    .find(|m| m.scenario_id == key)
                    .ok_or_else(|| invalid("升级目标不存在、已删除或与包内作品不符。"))?,
                (None, [only]) => only,
                (None, []) => return Err(invalid("没有可升级的同作品剧本。")),
                (None, _) => return Err(invalid("同一作品有多个副本，请指定 targetScenarioId。")),
            };
            (target.scenario_id.clone(), "upgrade")
        }
    };
    s.id = key;
    Ok(serde_json::from_value(templates::put_from(
        c,
        ResourceKind::Scenario,
        s,
        origin,
    )?)?)
}
