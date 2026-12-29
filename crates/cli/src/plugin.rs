use runtime::plugins;
use serde_json::json;
use std::{path::Path, process::ExitCode};

pub const USAGE: &str = "story-cli plugin check <file.velaplugin|dir> [--json]\nstory-cli plugin unpack <file.velaplugin> <dir>\nstory-cli plugin pack <dir> -o <file.velaplugin>";

pub fn run(args: Vec<String>) -> Result<ExitCode, Box<dyn std::error::Error>> {
    match args.as_slice() {
        [op, input, rest @ ..] if op == "check" && (rest.is_empty() || rest == ["--json"]) => {
            let result = plugins::load(Path::new(input));
            if !rest.is_empty() {
                let report = match &result {
                    Ok(pack) => {
                        json!({"valid":true,"errors":0,"pluginId":pack.plugin_id,"quickActions":pack.quick_actions,"modelSlots":pack.model_slots,"issues":[]})
                    }
                    Err(error) => {
                        json!({"valid":false,"errors":1,"issues":[{"severity":"error","code":error.code,"message":error.message}]})
                    }
                };
                println!("{report}");
            } else {
                match &result {
                    Ok(pack) => println!("{} {} 校验通过", pack.plugin_id, pack.version),
                    Err(error) => eprintln!("{error}"),
                }
            }
            if result.is_err() {
                return Ok(ExitCode::FAILURE);
            }
        }
        [op, input, dir] if op == "unpack" => plugins::unpack(Path::new(input), Path::new(dir))?,
        [op, dir, flag, out] if op == "pack" && flag == "-o" && Path::new(dir).is_dir() => {
            plugins::pack(Path::new(dir), out)?;
        }
        _ => return Err(USAGE.into()),
    }
    Ok(ExitCode::SUCCESS)
}
