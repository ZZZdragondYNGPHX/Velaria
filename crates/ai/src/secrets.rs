use api::{Error, Result};

pub trait SecretStore: Send + Sync {
    fn put(&self, reference: &str, secret: &str) -> Result<()>;
    fn get(&self, reference: &str) -> Result<String> {
        self.previous(reference)?.ok_or_else(unavailable)
    }
    fn previous(&self, reference: &str) -> Result<Option<String>>;
    fn remove(&self, reference: &str) -> Result<()>;
}

pub struct PlatformSecrets;

#[cfg(any(windows, target_os = "linux"))]
impl SecretStore for PlatformSecrets {
    fn previous(&self, reference: &str) -> Result<Option<String>> {
        match keyring::Entry::new("interactive-core", reference)
            .and_then(|entry| entry.get_password())
        {
            Ok(v) => Ok(Some(v)),
            Err(keyring::Error::NoEntry) => Ok(None),
            Err(_) => Err(unavailable()),
        }
    }
    fn remove(&self, reference: &str) -> Result<()> {
        match keyring::Entry::new("interactive-core", reference)
            .and_then(|entry| entry.delete_credential())
        {
            Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
            Err(_) => Err(unavailable()),
        }
    }
    fn put(&self, reference: &str, secret: &str) -> Result<()> {
        keyring::Entry::new("interactive-core", reference)
            .and_then(|entry| entry.set_password(secret))
            .map_err(|_| unavailable())
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
impl SecretStore for PlatformSecrets {
    fn put(&self, _: &str, _: &str) -> Result<()> {
        Err(unavailable())
    }
    fn remove(&self, _: &str) -> Result<()> {
        Err(unavailable())
    }
    fn previous(&self, _: &str) -> Result<Option<String>> {
        Err(unavailable())
    }
}

fn unavailable() -> Error {
    Error::new(
        "model.secret_store",
        "系统密钥服务暂时不可用，请解锁密钥库后重试。",
    )
}
