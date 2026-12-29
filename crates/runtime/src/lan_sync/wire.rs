use super::*;
use argon2::Argon2;
use chacha20poly1305::{KeyInit, XChaCha20Poly1305, aead::AeadInPlace};
use rand::RngCore;
use ring::{agreement, hmac, rand::SystemRandom};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use zeroize::Zeroizing;

const MAX_FRAME: usize = 8 * 1024 * 1024;
const MAX_DOCUMENT: usize = 128 * 1024 * 1024;
type Key = Zeroizing<[u8; 32]>;

fn authentication() -> Error {
    Error::new("sync.pairing", "配对失败，请核对配对码。")
}
fn commit(role: &[u8], nonce: &[u8]) -> [u8; 32] {
    Sha256::new()
        .chain_update(b"velaria-sync-commit-v1")
        .chain_update(role)
        .chain_update(nonce)
        .finalize()
        .into()
}

struct Channel {
    key: Key,
    direction: u8,
    counter: u64,
}
impl Channel {
    fn next(&mut self) -> Result<([u8; 24], [u8; 9])> {
        let mut nonce = [0; 24];
        let mut aad = [0; 9];
        aad[0] = self.direction;
        aad[1..].copy_from_slice(&self.counter.to_be_bytes());
        nonce[15..].copy_from_slice(&aad);
        self.counter = self.counter.checked_add(1).ok_or_else(protocol)?;
        Ok((nonce, aad))
    }
}

pub(super) struct Wire {
    stream: TcpStream,
    tx: Channel,
    rx: Channel,
}

impl Wire {
    pub(super) async fn open(
        mut stream: TcpStream,
        code: Zeroizing<String>,
        host: bool,
    ) -> Result<Self> {
        stream.set_nodelay(true).map_err(io)?;
        let (me, peer): (&[u8], &[u8]) = if host {
            (b"host", b"client")
        } else {
            (b"client", b"host")
        };
        let mut nonce = [0; 32];
        OsRng
            .try_fill_bytes(&mut nonce)
            .map_err(|_| authentication())?;
        let mut commitment = [0; 32];
        stream.write_all(&commit(me, &nonce)).await.map_err(io)?;
        stream.read_exact(&mut commitment).await.map_err(io)?;
        stream.write_all(&nonce).await.map_err(io)?;
        let mut other = [0; 32];
        stream.read_exact(&mut other).await.map_err(io)?;
        if commit(peer, &other) != commitment {
            return Err(authentication());
        }
        let (h, c) = if host { (nonce, other) } else { (other, nonce) };
        let salt = Sha256::new().chain_update(h).chain_update(c).finalize();
        // Mix an ephemeral shared secret into all four derivations. A recording
        // of the public nonces alone must not serve as a password verifier.
        let private =
            agreement::EphemeralPrivateKey::generate(&agreement::X25519, &SystemRandom::new())
                .map_err(|_| authentication())?;
        let public = private.compute_public_key().map_err(|_| authentication())?;
        stream.write_all(public.as_ref()).await.map_err(io)?;
        let mut their_key = [0; 32];
        stream.read_exact(&mut their_key).await.map_err(io)?;
        let shared = agreement::agree_ephemeral(
            private,
            &agreement::UnparsedPublicKey::new(&agreement::X25519, their_key),
            |secret| Zeroizing::new(secret.to_vec()),
        )
        .map_err(|_| authentication())?;
        let master = tokio::task::spawn_blocking(move || {
            let mut key = Key::default();
            Argon2::default()
                .hash_password_into(code.as_bytes(), &salt, key.as_mut())
                .map_err(|_| authentication())?;
            Ok::<_, Error>(key)
        })
        .await
        .map_err(|_| authentication())??;
        let derive = |label: &[u8]| {
            let mut ctx =
                hmac::Context::with_key(&hmac::Key::new(hmac::HMAC_SHA256, master.as_ref()));
            ctx.update(b"velaria-sync-v1");
            ctx.update(label);
            ctx.update(&shared);
            ctx.update(&h);
            ctx.update(&c);
            let mut out = Key::default();
            out.copy_from_slice(ctx.sign().as_ref());
            out
        };
        let mut proof = Key::default();
        if !host {
            stream
                .write_all(derive(b"mac_c").as_ref())
                .await
                .map_err(io)?;
        }
        stream
            .read_exact(proof.as_mut())
            .await
            .map_err(|_| authentication())?;
        let expected = derive(if host { b"mac_c" } else { b"mac_h" });
        if !bool::from(proof.as_ref().ct_eq(expected.as_ref())) {
            return Err(authentication());
        }
        if host {
            stream
                .write_all(derive(b"mac_h").as_ref())
                .await
                .map_err(io)?;
        }
        let h2c = Channel {
            key: derive(b"k_h2c"),
            direction: 1,
            counter: 0,
        };
        let c2h = Channel {
            key: derive(b"k_c2h"),
            direction: 2,
            counter: 0,
        };
        let (tx, rx) = if host { (h2c, c2h) } else { (c2h, h2c) };
        Ok(Self { stream, tx, rx })
    }

    async fn send_frame(&mut self, data: &[u8]) -> Result<()> {
        if data.len() > MAX_FRAME - 16 {
            return Err(protocol());
        }
        let (nonce, aad) = self.tx.next()?;
        let mut body = data.to_vec();
        XChaCha20Poly1305::new((&*self.tx.key).into())
            .encrypt_in_place((&nonce).into(), &aad, &mut body)
            .map_err(|_| protocol())?;
        self.stream.write_u32(body.len() as u32).await.map_err(io)?;
        self.stream.write_all(&body).await.map_err(io)
    }
    async fn receive_frame(&mut self) -> Result<Vec<u8>> {
        let size = self.stream.read_u32().await.map_err(io)? as usize;
        if !(16..=MAX_FRAME).contains(&size) {
            return Err(protocol());
        }
        let mut body = vec![0; size];
        self.stream.read_exact(&mut body).await.map_err(io)?;
        let (nonce, aad) = self.rx.next()?;
        XChaCha20Poly1305::new((&*self.rx.key).into())
            .decrypt_in_place((&nonce).into(), &aad, &mut body)
            .map_err(|_| protocol())?;
        Ok(body)
    }
    pub(super) async fn send_bytes(&mut self, data: &[u8]) -> Result<()> {
        if data.len() > MAX_DOCUMENT {
            return Err(protocol());
        }
        self.send_frame(&(data.len() as u32).to_be_bytes()).await?;
        for chunk in data.chunks(1024 * 1024) {
            self.send_frame(chunk).await?;
        }
        Ok(())
    }
    pub(super) async fn receive_bytes(&mut self, limit: usize) -> Result<Vec<u8>> {
        let len = u32::from_be_bytes(
            self.receive_frame()
                .await?
                .try_into()
                .map_err(|_| protocol())?,
        ) as usize;
        if len > limit {
            return Err(protocol());
        }
        let mut data = Vec::new();
        while data.len() < len {
            let frame = self.receive_frame().await?;
            if frame.is_empty() || frame.len() > len - data.len() {
                return Err(protocol());
            }
            data.extend_from_slice(&frame);
        }
        Ok(data)
    }
    pub(super) async fn send<T: serde::Serialize>(&mut self, value: &T) -> Result<()> {
        self.send_bytes(&serde_json::to_vec(value)?).await
    }
    pub(super) async fn receive<T: serde::de::DeserializeOwned>(&mut self) -> Result<T> {
        Ok(serde_json::from_slice(
            &self.receive_bytes(MAX_DOCUMENT).await?,
        )?)
    }
}
