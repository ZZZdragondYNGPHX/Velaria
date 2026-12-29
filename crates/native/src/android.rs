use ai::SecretStore;
use api::{Error, Result};
use jni::{
    JNIEnv, JavaVM,
    objects::{GlobalRef, JClass, JString, JValue},
    sys::{JNI_FALSE, JNI_TRUE, jboolean},
};
use std::sync::OnceLock;

struct Vault {
    vm: JavaVM,
    class: GlobalRef,
}

static VAULT: OnceLock<Vault> = OnceLock::new();

// Called from the application's class loader before Flutter opens the core.
// Holding the class globally lets background workers call it after attaching;
// FindClass on an arbitrary native worker would use the bootstrap loader.
#[unsafe(no_mangle)]
pub extern "system" fn Java_app_velaria_velaria_NativeVault_initializeNative(
    env: JNIEnv,
    class: JClass,
) -> jboolean {
    let result = env
        .get_java_vm()
        .and_then(|vm| env.new_global_ref(class).map(|class| Vault { vm, class }));
    match result {
        Ok(vault) => {
            let _ = VAULT.set(vault);
            JNI_TRUE
        }
        Err(_) => {
            let _ = env.exception_clear();
            JNI_FALSE
        }
    }
}

fn unavailable() -> Error {
    Error::new("model.secret_store", "系统密钥服务暂时不可用，请重试。")
}

fn with_vault<T>(
    call: impl FnOnce(&mut JNIEnv, &GlobalRef) -> jni::errors::Result<T>,
) -> Result<T> {
    let vault = VAULT.get().ok_or_else(unavailable)?;
    let mut env = vault
        .vm
        .attach_current_thread()
        .map_err(|_| unavailable())?;
    let result = env.with_local_frame(16, |env| call(env, &vault.class));
    if result.is_err() {
        // A failed Keystore call must not leave the pooled worker with a
        // pending Java exception. Error details never include key material.
        let _ = env.exception_clear();
    }
    result.map_err(|_| unavailable())
}

pub struct AndroidSecrets;

impl SecretStore for AndroidSecrets {
    fn put(&self, reference: &str, secret: &str) -> Result<()> {
        with_vault(|env, class| {
            let reference = env.new_string(reference)?;
            let secret = env.new_string(secret)?;
            env.call_static_method(
                class,
                "putSecret",
                "(Ljava/lang/String;Ljava/lang/String;)V",
                &[
                    JValue::Object(reference.as_ref()),
                    JValue::Object(secret.as_ref()),
                ],
            )?;
            Ok(())
        })
    }

    fn previous(&self, reference: &str) -> Result<Option<String>> {
        with_vault(|env, class| {
            let reference = env.new_string(reference)?;
            let value = env
                .call_static_method(
                    class,
                    "previousSecret",
                    "(Ljava/lang/String;)Ljava/lang/String;",
                    &[JValue::Object(reference.as_ref())],
                )?
                .l()?;
            if value.is_null() {
                return Ok(None);
            }
            let value = JString::from(value);
            let secret: String = env.get_string(&value)?.into();
            Ok(Some(secret))
        })
    }

    fn remove(&self, reference: &str) -> Result<()> {
        let committed = with_vault(|env, class| {
            let key = env.new_string(reference)?;
            env.call_static_method(
                class,
                "removeSecret",
                "(Ljava/lang/String;)Z",
                &[JValue::Object(key.as_ref())],
            )?
            .z()
        })?;
        committed.then_some(()).ok_or_else(unavailable)
    }
}
