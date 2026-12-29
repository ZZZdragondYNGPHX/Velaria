fn main() -> std::io::Result<()> {
    let path = std::env::args_os().nth(1).ok_or_else(|| {
        std::io::Error::new(std::io::ErrorKind::InvalidInput, "缺少 Schema 输出路径。")
    })?;
    let json = serde_json::to_string_pretty(&api::schema())?;
    std::fs::write(path, json + "\n")
}
