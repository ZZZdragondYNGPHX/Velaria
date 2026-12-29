use api::{Scenario, ScenarioHealthIssue};
use serde_json::{Value, json};
use std::{collections::BTreeMap, fs, path::Path, process::ExitCode};
use storage::{Connection, assets, backup, package, scenario};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
pub const USAGE: &str = "story-cli check <file.vela|dir> [--json]\nstory-cli unpack <file.vela> <dir>\nstory-cli pack <dir> -o <file.vela>";

fn load(c: &Connection, path: &Path) -> Result<Scenario> {
    let reader = package::Reader::new(fs::File::open(path)?).map_err(api::Error::from)?;
    Ok(backup::load_pack(Some(c), reader).map_err(api::Error::from)?)
}

fn remap(value: &mut Value, ids: &BTreeMap<String, String>) {
    match value {
        Value::Array(items) => items.iter_mut().for_each(|v| remap(v, ids)),
        Value::Object(fields) => {
            for (name, item) in fields {
                if name == "assetId" || name.ends_with("AssetId") {
                    if let Some(id) = item.as_str().and_then(|id| ids.get(id)) {
                        *item = Value::String(id.clone());
                    }
                } else {
                    remap(item, ids);
                }
            }
        }
        _ => (),
    }
}

fn project(c: &Connection, dir: &Path) -> Result<Scenario> {
    let mut input = package::Project::new(dir);
    let mut raw: Value =
        serde_json::from_slice(&input.read("scenario.json").map_err(api::Error::from)?)?;
    let mut ids = BTreeMap::new();
    if dir.join("manifest.json").try_exists()? {
        let doc: Value =
            serde_json::from_slice(&input.read("manifest.json").map_err(api::Error::from)?)?;
        let items: Vec<package::Asset> = serde_json::from_value(doc["assets"].clone())?;
        package::validate_assets(&items, true).map_err(api::Error::from)?;
        for a in items {
            let data = input.read(&a.path).map_err(api::Error::from)?;
            let info = assets::put(c, &a.mime_type, &data, false).map_err(api::Error::from)?;
            if info.mime_type != a.mime_type {
                return Err("相同内容不能声明不同类型。".into());
            }
            ids.insert(a.id, info.id);
        }
    }
    // An unpacked project follows manifest paths even after a logical rename.
    // New projects can start with named files and empty content IDs.
    remap(&mut raw, &ids);
    let mut s: Scenario = serde_json::from_value(raw)?;
    scenario::prepare_definitions(&mut s).map_err(api::Error::from)?;
    let known = ids.values().collect::<std::collections::BTreeSet<_>>();
    let mut resolve = |key: &mut String, path: String, mime: &str| -> Result<()> {
        if !known.contains(key) {
            let data = input.read(&path).map_err(api::Error::from)?;
            *key = assets::put(c, mime, &data, false)
                .map_err(api::Error::from)?
                .id;
        }
        Ok(())
    };
    for a in &mut s.data_assets {
        let path = scenario::data_path(a);
        resolve(&mut a.data_asset_id, path, "application/json")?;
    }
    for h in &mut s.scripts {
        let path = scenario::script_path(h);
        resolve(&mut h.script_asset_id, path, "text/javascript")?;
    }
    if s.ui_bundle_asset_id.is_none() && dir.join("ui.html").try_exists()? {
        let data = input.read("ui.html").map_err(api::Error::from)?;
        s.ui_bundle_asset_id = Some(
            assets::put(c, "text/html", &data, false)
                .map_err(api::Error::from)?
                .id,
        );
    }
    Ok(s)
}

fn validate(c: &Connection, input: &Path) -> Result<(Scenario, Vec<ScenarioHealthIssue>)> {
    let scenario = if input.is_dir() {
        project(c, input)?
    } else {
        load(c, input)?
    };
    let issues = scenario::health(c, &scenario).map_err(api::Error::from)?;
    Ok((scenario, issues))
}

fn report(issues: &[ScenarioHealthIssue], machine: bool) -> ExitCode {
    let errors = issues.iter().filter(|i| i.severity == "error").count();
    let warnings = issues.len() - errors;
    if machine {
        println!(
            "{}",
            json!({"valid": errors==0, "errors":errors,"warnings":warnings,"issues":issues})
        );
    } else {
        for issue in issues {
            eprintln!("{}  {}  {}", issue.severity, issue.path, issue.message);
        }
        eprintln!("{errors} 项错误，{warnings} 项警告");
    }
    if errors == 0 {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}

pub fn run(command: &str, args: Vec<String>) -> Result<ExitCode> {
    match (command, args.as_slice()) {
        ("check", [path]) | ("check", [path, _]) if args.len() == 1 || args[1] == "--json" => {
            let c = backup::workspace().map_err(api::Error::from)?;
            let issues = match validate(&c, Path::new(path)) {
                Ok((_, issues)) => issues,
                Err(error) => vec![ScenarioHealthIssue {
                    severity: "error".into(),
                    path: path.clone(),
                    message: error.to_string(),
                }],
            };
            Ok(report(&issues, args.len() == 2))
        }
        ("unpack", [input, dir]) => {
            package::unpack(Path::new(input), Path::new(dir), |reader| {
                backup::load_pack(None, reader)
            })
            .map_err(api::Error::from)?;
            Ok(ExitCode::SUCCESS)
        }
        ("pack", [dir, flag, output]) if flag == "-o" && Path::new(dir).is_dir() => {
            let c = backup::workspace().map_err(api::Error::from)?;
            let (scenario, issues) = validate(&c, Path::new(dir))?;
            if report(&issues, false) == ExitCode::FAILURE {
                return Ok(ExitCode::FAILURE);
            }
            backup::export_pack(&c, None, Some(Box::new(scenario)), output)
                .map_err(api::Error::from)?;
            Ok(ExitCode::SUCCESS)
        }
        _ => Err(USAGE.into()),
    }
}
