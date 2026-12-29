use super::*;
use storage::encrypted_backup::{self, Secrets};

pub(super) enum Source {
    Local(String),
    WebDav { profile_id: String, name: String },
}
impl Engine {
    pub(super) async fn webdav(&self, key: String) -> Result<ai::webdav::WebDav> {
        let p: WebDavProfile = self
            .db
            .read(move |c| templates::get(c, ResourceKind::WebDav, &key))
            .await?;
        let secret = self
            .secret(&Some(p.secret_ref.clone()))
            .await?
            .ok_or_else(secret_error)?;
        ai::webdav::WebDav::new(p, secret)
    }
    pub(super) async fn snapshot(
        &self,
        path: Option<String>,
        pass: Option<String>,
        include: bool,
        trace: Trace,
    ) -> Result<Vec<u8>> {
        if (include || pass.is_some()) && pass.as_ref().is_none_or(|s| s.trim().is_empty()) {
            return Err(Error::invalid("含密钥备份必须提供非空口令。"));
        }
        let store = self.secrets.clone();
        self.db
            .exclusive(move |c| {
                if let Some(path) = &path
                    && pass.is_none()
                {
                    backup::backup(c, path)?;
                    return Ok(vec![]);
                }
                let mut secrets = Secrets::new();
                if include {
                    for key in backup::references(c)? {
                        if let Some(secret) = store.previous(&key)? {
                            secrets.insert(key, secret);
                        } else {
                            trace.info("备份已跳过缺失的凭据，请重新填写。");
                        }
                    }
                }
                let data = if let Some(pass) = pass {
                    let timer = trace.child(Category::Backup);
                    let result = encrypted_backup::seal(c, secrets, &pass).map_err(Error::from);
                    timer.finish("快照加密", &result);
                    result?
                } else {
                    let mut bytes = Vec::new();
                    backup::append_snapshot(c, &mut bytes, 0)?;
                    bytes
                };
                if let Some(path) = path {
                    backup::write_local(&path, &data)?;
                    Ok(vec![])
                } else {
                    Ok(data)
                }
            })
            .await
    }
    pub(super) async fn restore_snapshot(
        &self,
        input: Source,
        pass: Option<String>,
        trace: Trace,
    ) -> Result<Value> {
        // Hold admission closed from the start of a WebDAV download until
        // the restored database and its caches agree, even on a failed restore.
        let mut background = self.background.lock().await;
        self.remote_media.cancel().await;
        {
            let mut jobs = self.jobs.lock().unwrap();
            self.restore_epoch.fetch_add(1, Ordering::AcqRel);
            std::mem::take(&mut *background).cancel();
            self.workers.clear();
            for (key, job) in jobs.drain() {
                if job.info.kind == TaskKind::Chat {
                    self.bus.publish(Event::Failed {
                        session_id: key,
                        generation_id: job.info.task_id,
                        user_reverted: false,
                        error: ai::cancelled(),
                    });
                }
            }
            self.tasks_changed(&jobs);
        }
        let mut bytes = match input {
            Source::Local(path) => self.db.read(move |c| backup::read_local(c, &path)).await?,
            Source::WebDav { profile_id, name } => {
                self.webdav(profile_id).await?.download(&name).await?
            }
        };
        let store = self.secrets.clone();
        self.db
            .exclusive(move |c| {
                let timer = trace.child(Category::Backup);
                let result =
                    encrypted_backup::open(&mut bytes, pass.as_deref()).map_err(Error::from);
                timer.finish("快照格式与加密校验", &result);
                let (db, secrets) = result?;
                // SQLite commits the entire image in one backup step. Compensate keyring
                // updates if any later entry or the SQLite commit itself fails.
                let mut previous = vec![];
                let result = backup::restore(c, db, || {
                    for (key, secret) in secrets {
                        let old = store.previous(&key)?;
                        // A failed platform commit can still change its in-memory view.
                        previous.push((key.clone(), old));
                        store.put(&key, &secret)?;
                    }
                    Ok(())
                });
                if result.is_err() {
                    let mut failed = false;
                    for (key, old) in previous.into_iter().rev() {
                        failed |= match old {
                            Some(v) => store.put(&key, &v),
                            None => store.remove(&key),
                        }
                        .is_err()
                    }
                    if failed {
                        return Err(Error::new(
                            "restore.keyring",
                            "恢复失败，部分密钥未能回滚，请检查系统密钥库。",
                        )
                        .into());
                    }
                }
                result
            })
            .await?;
        self.director.clear();
        self.recall.clear().await;
        Ok(json!(self.bus.publish(Event::Restored)))
    }
}

#[tokio::test]
async fn old_task_cannot_commit_even_if_it_ignores_cancellation() {
    let dir = std::env::temp_dir().join(id());
    let path = dir.join("snapshot.db").to_string_lossy().into_owned();
    let engine = Engine::open(dir.join("live.db").to_string_lossy().into())
        .await
        .unwrap();
    let trace = engine.trace(Category::Backup, id());
    engine
        .snapshot(Some(path.clone()), None, false, trace.clone())
        .await
        .unwrap();
    let old = engine.task().await;
    engine
        .restore_snapshot(Source::Local(path), None, trace)
        .await
        .unwrap();
    let stale = old.write(|c| backup::remember(c, "obsolete")).await;
    let references = engine.db.read(backup::references).await.unwrap();
    drop(old);
    drop(engine);
    std::fs::remove_dir_all(dir).unwrap();
    assert_eq!(stale.unwrap_err().code, "job.cancelled");
    assert!(!references.iter().any(|key| key == "obsolete"));
}
