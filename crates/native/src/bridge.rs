use flutter_rust_bridge::frb;
use runtime::Engine;
use serde_json::json;
use tokio::sync::RwLock;

#[frb(opaque)]
pub struct NativeCore {
    engine: RwLock<Option<Engine>>,
}

impl NativeCore {
    pub async fn open(database_path: String) -> Result<NativeCore, String> {
        #[cfg(target_os = "android")]
        let opened = Engine::open_with_secrets(
            database_path,
            std::sync::Arc::new(crate::android::AndroidSecrets),
        )
        .await;
        #[cfg(not(target_os = "android"))]
        let opened = Engine::open(database_path).await;
        let engine = opened.map_err(|error| serde_json::to_string(&error).unwrap())?;
        Ok(Self {
            engine: RwLock::new(Some(engine)),
        })
    }

    /// DTOs come from api's schema; encoded read projections avoid expanding
    /// persisted worlds only to encode them again at the language boundary.
    pub async fn dispatch(&self, request_json: String) -> String {
        let engine = self.engine.read().await.clone();
        match engine {
            Some(engine) => engine.dispatch_json(request_json).await,
            None => json!({"result":null,"error":api::Error::new("connection.closed", "当前连接已关闭。")}).to_string(),
        }
    }

    /// Read a bounded binary chunk without serializing pixels through JSON.
    pub async fn asset_bytes(
        &self,
        asset_id: String,
        offset: u32,
        limit: u32,
    ) -> Result<Vec<u8>, String> {
        let engine = self.engine.read().await.clone().ok_or_else(|| {
            serde_json::to_string(&api::Error::new("connection.closed", "当前连接已关闭。"))
                .unwrap()
        })?;
        engine
            .asset_bytes(asset_id, offset, limit)
            .await
            .map_err(|error| serde_json::to_string(&error).unwrap())
    }

    /// Releasing a client handle preserves already accepted work.
    pub async fn close(&self) {
        let engine = self.engine.write().await.take();
        if let Some(engine) = engine {
            let _ = engine.command(api::Command::StopLanSyncHost).await;
        }
    }
}
