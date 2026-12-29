//! ZIP and directory manifests share the same paths. Only editable projects rehash assets.
use super::*;
use std::{
    fs,
    io::{Read, Seek},
    path::Path,
};
use storage::{
    Connection, Result,
    package::{self, Asset, Project, Reader},
};

fn script(h: &LifecycleHook) -> String {
    format!("hooks/{}_{}.js", h.order, h.id)
}
fn text(data: Vec<u8>) -> Result<String> {
    Ok(String::from_utf8(data).map_err(|_| Error::invalid("请使用 UTF-8 编码。"))?)
}

fn manifest(bytes: &[u8], project: bool) -> Result<PluginPack> {
    let mut doc: Value = serde_json::from_slice(bytes)?;
    let mut paths = vec![];
    if let Some(hooks) = doc.get_mut("hooks").and_then(Value::as_array_mut) {
        for h in hooks {
            let obj = h
                .as_object_mut()
                .ok_or_else(|| Error::invalid("Hook 无效。"))?;
            paths.push(obj.remove("path"));
        }
    }
    let p: PluginPack = serde_json::from_value(doc)?;
    identifier(&p.plugin_id)?;
    if p.format != PLUGIN_FORMAT
        || p.name.trim().is_empty()
        || p.version.trim().is_empty()
        || p.extension
            .as_ref()
            .is_some_and(|e| !e.entry_html.is_empty())
    {
        return Err(Error::invalid("插件清单无效。").into());
    }
    if let Some(url) = &p.update_url {
        store::update_url(url)?;
    }
    for (h, path) in p.hooks.iter().zip(paths) {
        identifier(&h.id)?;
        let expected = (h.transport == HookTransport::Script).then(|| json!(script(h)));
        if !h.script.is_empty() || ((!project || path.is_some()) && path != expected) {
            return Err(Error::invalid("Hook 路径无效。").into());
        }
    }
    package::validate_assets(&p.assets, false)?;
    Ok(p)
}
pub(crate) fn inspect(c: &Connection, path: &str) -> Result<PluginPackagePreview> {
    let p = manifest(&Reader::open(path)?.read("manifest.json")?, false)?;
    Ok(PluginPackagePreview {
        existing_version: store::installed_version(c, &p.plugin_id)?,
        plugin_id: p.plugin_id,
        name: p.name,
        version: p.version,
        description: p.description,
        update_url: p.update_url,
        hook_count: p.hooks.len(),
        has_ui: p.extension.is_some(),
        quick_action_count: p.quick_actions.len(),
        model_slot_count: p.model_slots.len(),
        asset_count: p.assets.len(),
        total_asset_bytes: p.assets.iter().map(|a| a.byte_size as u64).sum(),
    })
}
pub(crate) fn archive<R: Read + Seek>(
    mut reader: Reader<R>,
    db: Option<&Connection>,
) -> Result<PluginPack> {
    let mut p = manifest(&reader.read("manifest.json")?, false)?;
    if let Some(e) = &mut p.extension {
        e.entry_html = text(reader.read("ui.html")?)?;
    }
    for h in &mut p.hooks {
        if h.transport == HookTransport::Script {
            h.script = text(reader.read(&script(h))?)?;
        }
    }
    validate(&mut p)?;
    for a in &p.assets {
        let data = reader.read(&a.path)?;
        a.accept(&data, db)?;
    }
    reader.finish()?;
    Ok(p)
}

fn files(dir: &Path, name: &str) -> Result<Vec<String>> {
    let root = dir.join(name);
    if !root.try_exists()? {
        return Ok(vec![]);
    }
    if !root.symlink_metadata()?.is_dir() {
        return Err(Error::invalid("请使用真实目录。").into());
    }
    let mut files = vec![];
    for item in fs::read_dir(root)? {
        let file = item?
            .file_name()
            .into_string()
            .map_err(|_| Error::invalid("文件名无效。"))?;
        files.push(format!("{name}/{file}"));
        if files.len() > package::COUNT {
            return Err(Error::invalid("工程文件过多。").into());
        }
    }
    files.sort();
    Ok(files)
}
// Match complete hex tokens in the original text so swaps and chains cannot cascade.
fn remap_assets(text: &mut String, ids: &HashMap<String, String>) {
    let mut bytes = std::mem::take(text).into_bytes();
    for token in bytes.split_mut(|b| !b.is_ascii_hexdigit()) {
        if token.len() == 64
            && let Some(id) = ids.get(std::str::from_utf8(token).unwrap())
        {
            token.copy_from_slice(id.as_bytes());
        }
    }
    *text = String::from_utf8(bytes).unwrap();
}

pub(super) fn project(dir: &Path, c: Option<&Connection>) -> Result<PluginPack> {
    let mut input = Project::new(dir);
    let mut p = manifest(&input.read("manifest.json")?, true)?;
    if dir.join("ui.html").try_exists()? {
        p.extension.get_or_insert_default().entry_html = text(input.read("ui.html")?)?;
    }
    let mut scripts = files(dir, "hooks")?;
    for h in &mut p.hooks {
        if h.transport == HookTransport::Script {
            let path = script(h);
            h.script = text(input.read(&path)?)?;
            scripts.retain(|name| name != &path);
        }
    }
    if !scripts.is_empty() {
        return Err(Error::invalid("存在未声明的脚本。").into());
    }
    let mut old = std::mem::take(&mut p.assets)
        .into_iter()
        .enumerate()
        .map(|(index, a)| (a.path.clone(), (index, a)))
        .collect::<HashMap<_, _>>();
    // api.assets.list() and the UI expose this order. Only new files sort by name.
    let mut paths = files(dir, "assets")?;
    paths.sort_by_key(|path| old.get(path).map_or(usize::MAX, |(index, _)| *index));
    let mut remap = HashMap::new();
    for path in paths {
        let data = input.read(&path)?;
        let id = package::digest(&data);
        let mime = if let Some((_, a)) = old.remove(&path) {
            if id != a.id {
                remap.insert(a.id, id.clone());
            }
            a.mime_type
        } else {
            package::mime(&path)?.to_owned()
        };
        if !p.assets.iter().any(|a| a.id == id) {
            let a = Asset::new(id, mime, data.len())?;
            a.accept(&data, c)?;
            p.assets.push(a);
        }
    }
    if !old.is_empty() {
        return Err(Error::invalid("工程目录缺少插件资产。").into());
    }
    if !remap.is_empty() {
        if let Some(e) = &mut p.extension {
            remap_assets(&mut e.entry_html, &remap);
        }
        for h in &mut p.hooks {
            remap_assets(&mut h.script, &remap);
        }
    }
    if let Some(e) = &mut p.extension {
        e.asset_ids = p.assets.iter().map(|a| a.id.clone()).collect();
    }
    validate(&mut p)?;
    Ok(p)
}

pub fn load(input: &Path) -> api::Result<PluginPack> {
    Ok(if input.is_dir() {
        project(input, None)?
    } else {
        archive(
            Reader::new(fs::File::open(input).map_err(storage::Failure::from)?)?,
            None,
        )?
    })
}
pub fn unpack(input: &Path, dir: &Path) -> api::Result<()> {
    Ok(package::unpack(input, dir, |reader| archive(reader, None))?)
}

pub(crate) fn export(c: &Connection, mut p: PluginPack, path: &str) -> Result<PackageExportResult> {
    validate(&mut p)?;
    package::validate_assets(&p.assets, false)?;
    package::check_output(c, path)?;
    package::write(path, p.assets.len(), |out| {
        if let Some(e) = &mut p.extension {
            out.add("ui.html", e.entry_html.as_bytes())?;
            e.entry_html.clear();
        }
        for h in &mut p.hooks {
            if h.transport == HookTransport::Script {
                out.add(&script(h), h.script.as_bytes())?;
            }
            h.script.clear();
        }
        let mut m = serde_json::to_value(&p)?;
        if let Some(e) = m["extension"].as_object_mut() {
            e.remove("entryHtml");
        }
        for (i, h) in p.hooks.iter().enumerate() {
            let obj = m["hooks"][i].as_object_mut().unwrap();
            obj.remove("script");
            if h.transport == HookTransport::Script {
                obj.insert("path".into(), json!(script(h)));
            }
        }
        out.add("manifest.json", &serde_json::to_vec_pretty(&m)?)?;
        for a in &p.assets {
            out.asset(a, &storage::assets::bytes(c, &a.id)?.1)?;
        }
        Ok(())
    })
}
pub fn pack(dir: &Path, path: &str) -> api::Result<()> {
    let c = backup::workspace()?;
    let p = project(dir, Some(&c))?;
    export(&c, p, path)?;
    Ok(())
}
