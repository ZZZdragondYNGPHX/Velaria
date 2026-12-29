use super::*;
use rusqlite::OpenFlags;
use std::{
    path::Path,
    sync::{
        Arc, Mutex,
        atomic::{AtomicU64, Ordering},
    },
    time::Duration,
};
use tokio::sync::Semaphore;

pub const CURRENT_SCHEMA_VERSION: u32 = 9;

pub(crate) fn verify(c: &Connection) -> Result<()> {
    let version = c.query_row(
        "SELECT CAST(data AS INTEGER) FROM app_settings WHERE key='schema_version'",
        [],
        |r| r.get::<_, u32>(0),
    );
    if version.ok() != Some(CURRENT_SCHEMA_VERSION)
        || sync::TABLES.iter().any(|(table,columns,_)| c.prepare(&format!("SELECT {columns} FROM {table} LIMIT 0")).is_err())
        || c.prepare("SELECT scenario_snapshot, deleted_at, edit_version FROM sessions LIMIT 0")
            .is_err()
        || c.prepare("SELECT fts_id FROM claims LIMIT 0").is_err()
        || c.prepare("SELECT fts_id FROM story_nodes LIMIT 0")
            .is_err()
        || c.prepare("SELECT value_json FROM plugin_kv LIMIT 0")
            .is_err()
        || c.prepare(
            "SELECT before_json,after_json,before_deleted,after_deleted,related_json FROM change_logs LIMIT 0",
        )
        .is_err()
        || c.prepare("SELECT kind,id,deleted_at FROM sync_tombstones LIMIT 0").is_err()
        || c.prepare("SELECT updated_at,selection_updated_at FROM annotations LIMIT 0").is_err()
        || c.prepare("SELECT id FROM synced_commits LIMIT 0").is_err()
        || c.prepare("SELECT updated_at FROM app_settings LIMIT 0")
            .is_err()
        || c.prepare("SELECT player_json,player_updated_at,player_revisions,rewound_from FROM refs LIMIT 0").is_err()
        || c.prepare("SELECT asset_id,session_id FROM asset_usage LIMIT 0")
            .is_err()
    {
        return Err(Error::new(
            "storage.version",
            "此文件的数据库版本不受支持。请另选新库。",
        )
        .into());
    }
    Ok(())
}

// Call in a transaction with foreign keys enabled. Unbound library uploads
// are not garbage just because a rehearsal ended.
pub(crate) fn remove_sandboxes(
    c: &Connection,
    session_id: Option<&str>,
    preserve_asset_ids: &[String],
) -> Result<bool> {
    if session_id.is_none()
        && !c
            .prepare("SELECT 1 FROM sessions WHERE sandbox=1")?
            .exists([])?
    {
        return Ok(false);
    }
    let candidates: String = c.query_row(
        "SELECT json_group_array(DISTINCT asset_id) FROM asset_usage
         WHERE session_id IN (SELECT id FROM sessions WHERE sandbox=1 AND (?1 IS NULL OR id=?1)) AND asset_id IS NOT NULL",
        [session_id],
        |r| r.get(0),
    )?;
    if c.execute(
        "DELETE FROM sessions WHERE sandbox=1 AND (?1 IS NULL OR id=?1)",
        [session_id],
    )? == 0
    {
        return Ok(false);
    }
    c.execute(
        "DELETE FROM assets WHERE id IN (SELECT value FROM json_each(?)
        EXCEPT SELECT asset_id FROM asset_usage
        EXCEPT SELECT value FROM json_each(?))",
        [candidates, serde_json::to_string(preserve_asset_ids)?],
    )?;
    Ok(true)
}

#[derive(Clone)]
pub struct Database {
    write_revision: Arc<AtomicU64>,
    writer: Arc<Mutex<Connection>>,
    queue: Arc<Semaphore>,
    serial: Arc<Semaphore>,
    readers: Arc<Mutex<Vec<Connection>>>,
    slots: Arc<Semaphore>,
    lock: Option<Arc<std::fs::File>>,
}

async fn blocking<T: Send + 'static>(
    work: impl FnOnce() -> Result<T> + Send + 'static,
) -> api::Result<T> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|_| Error::new("storage.worker", "数据库任务中断。"))?
        .map_err(Into::into)
}
impl Database {
    pub async fn open(path: String) -> api::Result<Self> {
        blocking(move || {
            if path.trim().is_empty() {
                return Err(invalid("请指定数据库文件。"));
            }
            let lock = if path == ":memory:" {
                None
            } else {
                if let Some(dir) = Path::new(&path).parent() {
                    std::fs::create_dir_all(dir)?;
                }
                let file = std::fs::OpenOptions::new()
                    .create(true)
                    .truncate(false)
                    .read(true)
                    .write(true)
                    .open(format!("{path}.lock"))?;
                match file.try_lock() {
                    Ok(()) => Some(Arc::new(file)),
                    Err(std::fs::TryLockError::WouldBlock) => {
                        return Err(
                            Error::new("db.locked", "数据库正被另一个 Velaria 实例使用。").into(),
                        );
                    }
                    Err(std::fs::TryLockError::Error(e)) => return Err(e.into()),
                }
            };
            let mut writer = Connection::open(&path)?;
            writer.busy_timeout(Duration::from_secs(5))?;
            writer.pragma_update(None, "foreign_keys", true)?;
            let tx = writer.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
            if !tx.query_row("SELECT EXISTS(SELECT 1 FROM sqlite_schema)", [], |r| {
                r.get::<_, bool>(0)
            })? {
                tx.execute_batch(include_str!("schema.sql"))?;
            }
            verify(&tx)?;
            remove_sandboxes(&tx, None, &[])?;
            trash::expire(&tx)?;
            tx.commit()?;
            writer.pragma_update(None, "journal_mode", "WAL")?;
            let mut readers = vec![];
            for _ in 0..if lock.is_some() { 3 } else { 0 } {
                let reader = Connection::open_with_flags(&path, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
                reader.busy_timeout(Duration::from_secs(5))?;
                readers.push(reader);
            }
            Ok(Self {
                lock,
                write_revision: Default::default(),
                writer: Arc::new(Mutex::new(writer)),
                queue: Arc::new(Semaphore::new(64)),
                serial: Arc::new(Semaphore::new(1)),
                slots: Arc::new(Semaphore::new(readers.len())),
                readers: Arc::new(Mutex::new(readers)),
            })
        })
        .await
    }
    /// Invalidates short-lived snapshots, including on restore and LAN writes.
    pub fn write_revision(&self) -> u64 {
        self.write_revision.load(Ordering::Acquire)
    }
    pub async fn read<T: Send + 'static>(
        &self,
        work: impl FnOnce(&Connection) -> Result<T> + Send + 'static,
    ) -> api::Result<T> {
        if self.lock.is_none() {
            return self.exclusive(move |c| work(c)).await;
        }
        let lock = self.lock.clone();
        let slot = self.slots.clone().acquire_owned().await.unwrap();
        let readers = self.readers.clone();
        blocking(move || {
            let _slot = (slot, lock);
            let mut reader = readers.lock().unwrap().pop().unwrap();
            let result = (|| {
                let tx = reader.transaction()?;
                work(&tx)
            })();
            readers.lock().unwrap().push(reader);
            result
        })
        .await
    }
    pub async fn write<T: Send + 'static>(
        &self,
        work: impl FnOnce(&Connection) -> Result<T> + Send + 'static,
    ) -> api::Result<T> {
        self.exclusive(move |c| {
            let tx = c.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
            let result = work(&tx)?;
            tx.commit()?;
            Ok(result)
        })
        .await
    }
    pub async fn exclusive<T: Send + 'static>(
        &self,
        work: impl FnOnce(&mut Connection) -> Result<T> + Send + 'static,
    ) -> api::Result<T> {
        let ticket = self
            .queue
            .clone()
            .try_acquire_owned()
            .map_err(|_| Error::new("storage.busy", "写入繁忙，请稍后重试。"))?;
        let turn = self.serial.clone().acquire_owned().await.unwrap();
        let lock = self.lock.clone();
        let writer = self.writer.clone();
        let revision = self.write_revision.clone();
        blocking(move || {
            let _guard = (ticket, turn, lock);
            let result = work(&mut writer.lock().unwrap());
            revision.fetch_add(1, Ordering::Release);
            result
        })
        .await
    }
}
