mod author;
mod plugin;
use runtime::Engine;
use std::io::{self, BufRead};
use std::process::ExitCode;

fn usage() -> String {
    format!(
        "用法：\nstory-cli <database.sqlite> < requests.jsonl  逐行处理请求\n\
         story-cli schema [output.json]  导出 API 模式\n\
         story-cli -h, --help  显示帮助\nstory-cli -V, --version  显示版本\n\n\
         剧本与插件的检查、解包和打包：\n{}\n{}",
        author::USAGE,
        plugin::USAGE
    )
}

#[tokio::main]
async fn main() -> Result<ExitCode, Box<dyn std::error::Error>> {
    let mut args = std::env::args().skip(1);
    match args.next().as_deref() {
        Some("-h" | "--help") => println!("{}", usage()),
        Some("-V" | "--version") => println!("story-cli {}", env!("CARGO_PKG_VERSION")),
        Some(flag) if flag.starts_with('-') => {
            eprintln!("未知选项：{flag}。请运行 story-cli --help 查看用法。");
            return Ok(ExitCode::from(2));
        }
        Some("plugin") => return plugin::run(args.collect()),
        Some(command @ ("check" | "pack" | "unpack")) => {
            let mut args: Vec<_> = args.collect();
            if args.first().is_some_and(|p| {
                let dir = std::path::Path::new(p);
                p.ends_with(".velaplugin")
                    || (dir.join("manifest.json").is_file() && !dir.join("scenario.json").is_file())
            }) || (command == "pack" && args.last().is_some_and(|p| p.ends_with(".velaplugin")))
            {
                args.insert(0, command.into());
                return plugin::run(args);
            }
            return author::run(command, args);
        }
        Some("schema") => {
            let schema = serde_json::to_string_pretty(&api::schema())? + "\n";
            if let Some(path) = args.next() {
                std::fs::write(path, schema)?;
            } else {
                print!("{schema}");
            }
        }
        Some(path) => {
            let engine = Engine::open(path.to_owned()).await?;
            for line in io::stdin().lock().lines() {
                println!("{}", engine.dispatch_json(line?).await);
            }
        }
        None => eprintln!("{}", usage()),
    }
    Ok(ExitCode::SUCCESS)
}
