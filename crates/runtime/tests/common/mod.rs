use runtime::Engine;
use serde_json::{Value, json};
use std::path::PathBuf;
pub struct Fixture {
    pub engine: Engine,
    pub dir: PathBuf,
}
impl Fixture {
    pub async fn new() -> Self {
        fixture().await.0
    }
    pub async fn request(&self, kind: &str, v: Value) -> Value {
        let encoded = self
            .engine
            .dispatch_json(json!({"type":kind,(kind):v}).to_string())
            .await;
        serde_json::from_str(&encoded).unwrap()
    }
    pub async fn cmd(&self, v: Value) -> Value {
        let response = self.request("command", v).await;
        assert!(response["error"].is_null(), "{response}");
        response["result"].clone()
    }
    pub async fn q(&self, v: Value) -> Value {
        let response = self.request("query", v).await;
        assert!(response["error"].is_null(), "{response}");
        response["result"].clone()
    }
    pub async fn session(&self) -> Value {
        let actor=self.cmd(json!({"type":"put_character","value":{"id":"test-actor","name":"小岚","profile":"负责值班。"}})).await;
        let world=self.cmd(json!({"type":"put_world","value":{"id":"test-world","name":"学校","seedFacts":[{"subject":"值班室","predicate":"负责人","value":"小岚"}]}})).await;
        self.cmd(json!({"type":"create_session","inlineScenario":{"title":"值班","cast":[actor],"world":world,
            "openings":["门铃响过，小岚抬起头。你来得正好。","小岚把钥匙交给你。"]}})).await
    }
    pub async fn story(&self, s: &Value) -> Value {
        self.q(json!({"type":"story","sessionId":s["id"]})).await
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.dir);
    }
}

use ai::SecretStore;
use std::{
    collections::BTreeMap,
    sync::{Arc, Mutex},
};
#[derive(Default)]
pub struct Vault {
    pub contents: Mutex<BTreeMap<String, String>>,
    pub fail: Mutex<bool>,
    pub fail_read: Mutex<bool>,
}
impl SecretStore for Vault {
    fn put(&self, key: &str, value: &str) -> api::Result<()> {
        self.contents
            .lock()
            .unwrap()
            .insert(key.into(), value.into());
        // A failed SharedPreferences commit can already affect memory.
        if key == "second" && *self.fail.lock().unwrap() {
            return Err(api::Error::invalid("locked"));
        }
        Ok(())
    }
    fn previous(&self, key: &str) -> api::Result<Option<String>> {
        if key == "second" && *self.fail_read.lock().unwrap() {
            return Err(api::Error::invalid("locked"));
        }
        Ok(self.contents.lock().unwrap().get(key).cloned())
    }
    fn remove(&self, key: &str) -> api::Result<()> {
        self.contents.lock().unwrap().remove(key);
        Ok(())
    }
}
pub async fn fixture() -> (Fixture, Arc<Vault>) {
    let dir = std::env::temp_dir().join(api::id());
    let store = Arc::new(Vault::default());
    let engine = runtime::Engine::open_with_secrets(
        dir.join("stage.sqlite").to_string_lossy().into(),
        store.clone(),
    )
    .await
    .unwrap();
    (Fixture { dir, engine }, store)
}

impl Fixture {
    #[allow(dead_code)]
    pub fn plugin_import(&self, input: &Value) -> Value {
        let path = self.dir.join(format!("{}.velaplugin", api::id()));
        let mut doc = input.clone();
        storage::package::write(path.to_str().unwrap(), 0, |out| {
            if let Some(extension) = doc["extension"].as_object_mut()
                && let Some(Value::String(ui)) = extension.remove("entryHtml")
            {
                out.add("ui.html", ui.as_bytes())?;
            }
            if let Some(hooks) = doc["hooks"].as_array_mut() {
                for hook in hooks {
                    if let Some(Value::String(script)) =
                        hook.as_object_mut().unwrap().remove("script")
                    {
                        let path = format!(
                            "hooks/{}_{}.js",
                            hook["order"].as_i64().unwrap_or_default(),
                            hook["id"].as_str().unwrap()
                        );
                        out.add(&path, script.as_bytes())?;
                        hook["path"] = json!(path);
                    }
                }
            }
            out.add("manifest.json", &serde_json::to_vec(&doc)?)
        })
        .unwrap();
        json!({"type":"import_plugin_package","path":path})
    }
}
