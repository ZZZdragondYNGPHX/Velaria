use api::*;
pub use rusqlite::Connection;
use rusqlite::{OptionalExtension, params};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serde_json::Value;

mod db;
pub use db::*;
pub mod assets;
pub mod backup;
pub mod change_logs;
pub mod cognition;
pub mod encrypted_backup;
pub mod media;
pub mod package;
pub mod plugin_kv;
pub mod plugins;
mod presets;
pub use presets::style_catalog;
pub mod projection;
pub mod providers;
pub mod scenario;
pub mod script;
pub mod search;
pub mod story;
pub mod sync;
pub mod templates;
pub mod trash;

#[derive(Debug)]
pub struct Failure(pub Error);
pub type Result<T> = std::result::Result<T, Failure>;
impl From<Error> for Failure {
    fn from(e: Error) -> Self {
        Self(e)
    }
}
impl From<Failure> for Error {
    fn from(e: Failure) -> Error {
        e.0
    }
}
impl From<rusqlite::Error> for Failure {
    fn from(e: rusqlite::Error) -> Self {
        if matches!(e, rusqlite::Error::QueryReturnedNoRows) {
            return Self(Error::new("record.missing", "记录不存在。"));
        }
        Self(Error::new("storage.sql", "数据库操作未完成。").detail(e.to_string()))
    }
}
impl From<serde_json::Error> for Failure {
    fn from(e: serde_json::Error) -> Self {
        Self(e.into())
    }
}
impl From<std::io::Error> for Failure {
    fn from(e: std::io::Error) -> Self {
        Self(Error::new("storage.io", "文件操作失败。").detail(e.to_string()))
    }
}
fn invalid(message: &str) -> Failure {
    Failure(Error::invalid(message))
}
pub fn now() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as i64
}
fn encode<T: Serialize>(value: &T) -> Result<String> {
    Ok(serde_json::to_string(value)?)
}
fn decode<T: DeserializeOwned>(data: String) -> Result<T> {
    Ok(serde_json::from_str(&data)?)
}
fn docs<T: DeserializeOwned>(
    c: &Connection,
    sql: &str,
    params: impl rusqlite::Params,
) -> Result<Vec<T>> {
    c.prepare_cached(sql)?
        .query_map(params, |r| r.get(0))?
        .map(|s| decode(s?))
        .collect()
}
