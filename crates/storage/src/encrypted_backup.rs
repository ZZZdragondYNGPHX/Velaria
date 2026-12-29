//! VELAENC1, version 1: Argon2id v1.3 (64 MiB, 3 passes, 4 lanes),
//! 16-byte salt, 24-byte XChaCha20 nonce. Authenticate the complete header.
use super::*;
use argon2::{Algorithm, Argon2, Params, Version};
use chacha20poly1305::{KeyInit, XChaCha20Poly1305, aead::AeadInPlace};
use rand::{RngCore, rngs::OsRng};
use std::collections::BTreeMap;
use zeroize::{Zeroize, Zeroizing};

const MAGIC: &[u8] = b"VELAENC1";
const VERSION: u8 = 1;
const HEADER: usize = 8 + 1 + 16 + 24;
pub type Secrets = BTreeMap<String, String>;
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Metadata {
    secrets: Secrets,
    created_at: i64,
    app_version: String,
}
fn invalid_package() -> Failure {
    invalid("备份口令错误或文件已损坏。")
}
fn cipher(pass: &str, salt: &[u8]) -> Result<XChaCha20Poly1305> {
    if pass.trim().is_empty() {
        return Err(invalid("请提供非空备份口令。"));
    }
    let mut key = Zeroizing::new([0u8; 32]);
    let params = Params::new(65536, 3, 4, Some(32)).map_err(|_| invalid_package())?;
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password_into(pass.as_bytes(), salt, key.as_mut())
        .map_err(|_| invalid_package())?;
    Ok(XChaCha20Poly1305::new((&*key).into()))
}
pub fn seal(c: &Connection, secrets: Secrets, pass: &str) -> Result<Vec<u8>> {
    let mut header = [0u8; HEADER];
    header[..8].copy_from_slice(MAGIC);
    header[8] = VERSION;
    OsRng
        .try_fill_bytes(&mut header[9..])
        .map_err(|_| invalid("系统随机源不可用。"))?;
    let cipher = cipher(pass, &header[9..25])?;
    let meta = Zeroizing::new(serde_json::to_vec(&Metadata {
        secrets,
        created_at: now(),
        app_version: env!("CARGO_PKG_VERSION").into(),
    })?);
    let size = u32::try_from(meta.len()).map_err(|_| invalid_package())?;
    let mut out = Vec::with_capacity(HEADER + 4 + meta.len());
    out.extend_from_slice(&header);
    out.extend_from_slice(&size.to_be_bytes());
    // Grow to the final allocation before copying credentials into the frame.
    let start = out.len();
    out.resize(start + meta.len(), 0);
    backup::append_snapshot(c, &mut out, 16)?;
    out[start..start + meta.len()].copy_from_slice(&meta);
    let tag = cipher
        .encrypt_in_place_detached(header[25..].into(), &header, &mut out[HEADER..])
        .map_err(|_| invalid_package())?;
    out.extend_from_slice(&tag);
    Ok(out)
}

/// Decrypt the authenticated frame in place and borrow its database suffix.
pub fn open<'a>(bytes: &'a mut [u8], pass: Option<&str>) -> Result<(&'a [u8], Secrets)> {
    if !bytes.starts_with(MAGIC) {
        if !bytes.starts_with(b"SQLite format 3\0") {
            return Err(invalid_package());
        }
        return Ok((bytes, Secrets::new()));
    }
    if bytes.len() < HEADER + 4 + 16 || bytes[8] != VERSION {
        return Err(invalid_package());
    }
    let (header, encrypted) = bytes.split_at_mut(HEADER);
    let (plain, tag) = encrypted.split_at_mut(encrypted.len() - 16);
    let cipher = cipher(pass.unwrap_or_default(), &header[9..25])?;
    cipher
        .decrypt_in_place_detached(header[25..].into(), header, plain, (&*tag).into())
        .map_err(|_| invalid_package())?;
    unpack(plain)
}

fn unpack(plain: &mut [u8]) -> Result<(&[u8], Secrets)> {
    let (len, payload) = plain.split_at_mut_checked(4).ok_or_else(invalid_package)?;
    let size = u32::from_be_bytes(len.try_into().unwrap()) as usize;
    let (json, db) = payload
        .split_at_mut_checked(size)
        .ok_or_else(invalid_package)?;
    let meta = serde_json::from_slice::<Metadata>(json);
    json.zeroize();
    if !db.starts_with(b"SQLite format 3\0") {
        return Err(invalid_package());
    }
    Ok((db, meta.map_err(|_| invalid_package())?.secrets))
}

#[test]
fn frame_rejects_truncated_length_metadata_and_database() {
    for mut bad in [
        vec![0; 3],
        u32::MAX.to_be_bytes().to_vec(),
        vec![0, 0, 0, 2, b'{', b'}'],
    ] {
        assert!(unpack(&mut bad).is_err());
    }
}
