//! One listener, one pairing, one encrypted exchange. Discovery never sees a code.
use super::*;
use rand::{Rng, rngs::OsRng};
use std::{net::Ipv4Addr, time::Duration};
use storage::sync::{self, Applied, Delta, Inventory};
use tokio::{
    net::{TcpListener, TcpStream, UdpSocket},
    time::timeout,
};
use zeroize::{Zeroize, Zeroizing};
mod wire;
use wire::Wire;

const DISCOVERY: u16 = 47836;
const PROBE: &[u8] = b"velaria-discover-v1";
const PAIRING: Duration = Duration::from_secs(120);
const HANDSHAKE: Duration = Duration::from_secs(15);
const TRANSFER: Duration = Duration::from_secs(600);
fn io(e: std::io::Error) -> Error {
    Error::new("sync.io", "局域网连接失败，请检查地址与网络。").detail(e.to_string())
}
fn protocol() -> Error {
    Error::new("sync.protocol", "同步数据无效或过大。")
}
fn expired(_: tokio::time::error::Elapsed) -> Error {
    Error::new("sync.timeout", "同步超时，请重新配对。")
}

fn name(raw: Option<String>) -> String {
    let value = raw
        .unwrap_or_default()
        .trim()
        .chars()
        .filter(|c| !c.is_control())
        .take(48)
        .collect::<String>();
    if value.is_empty() {
        format!("Velaria · {}", std::env::consts::OS)
    } else {
        value
    }
}

fn virtual_interface(name: &str) -> bool {
    let name = name.to_ascii_lowercase();
    [
        "docker",
        "veth",
        "virbr",
        "tun",
        "tap",
        "wg",
        "utun",
        "tailscale",
        "meta",
        "clash",
        "vmnet",
        "vbox",
        "br-",
        "hyper-v",
        "vethernet",
        "virtual",
        "wireguard",
        "vpn",
    ]
    .iter()
    .any(|prefix| name.contains(prefix))
}
fn address_rank(name: &str, ip: Ipv4Addr, tunnel: bool) -> Option<bool> {
    // Include VPN addresses in shared address space (100.64.0.0/10).
    let shared = matches!(ip.octets(), [100, 64..=127, _, _]);
    (ip.is_private() || shared).then(|| shared || tunnel || virtual_interface(name))
}

fn addresses() -> Vec<String> {
    let mut list = if_addrs::get_if_addrs()
        .unwrap_or_default()
        .into_iter()
        .filter_map(|i| {
            if !i.is_oper_up() {
                return None;
            }
            let std::net::IpAddr::V4(ip) = i.ip() else {
                return None;
            };
            address_rank(&i.name, ip, i.is_p2p()).map(|rank| (rank, ip))
        })
        .collect::<Vec<_>>();
    list.sort();
    let mut seen = std::collections::HashSet::new();
    list.into_iter()
        .filter(|&(_, ip)| seen.insert(ip))
        .map(|(_, ip)| ip.to_string())
        .collect()
}

#[derive(serde::Serialize, serde::Deserialize)]
#[serde(deny_unknown_fields)]
struct Announcement {
    device_name: String,
    port: u16,
}
async fn advertise(socket: Option<UdpSocket>, device_name: String, port: u16) {
    let Some(socket) = socket else {
        return std::future::pending().await;
    };
    let reply = serde_json::to_vec(&Announcement { device_name, port }).unwrap();
    let mut buf = [0; 64];
    while let Ok((n, source)) = socket.recv_from(&mut buf).await {
        if &buf[..n] == PROBE {
            let _ = socket.send_to(&reply, source).await;
        }
    }
    std::future::pending().await
}

pub(super) async fn discover(timeout_ms: Option<u32>) -> Result<Vec<LanSyncPeer>> {
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0))
        .await
        .map_err(io)?;
    socket.set_broadcast(true).map_err(io)?;
    socket
        .send_to(PROBE, (Ipv4Addr::BROADCAST, DISCOVERY))
        .await
        .map_err(io)?;
    let mut peers = Vec::new();
    let mut buf = [0; 512];
    let scan = async {
        while let Ok((n, addr)) = socket.recv_from(&mut buf).await {
            let Ok(reply) = serde_json::from_slice::<Announcement>(&buf[..n]) else {
                continue;
            };
            let address = addr.ip().to_string();
            if reply.port == 0
                || peers
                    .iter()
                    .any(|p: &LanSyncPeer| p.address == address && p.port == reply.port)
            {
                continue;
            }
            peers.push(LanSyncPeer {
                device_name: name(Some(reply.device_name)),
                address,
                port: reply.port,
            });
            if peers.len() == 64 {
                break;
            }
        }
    };
    let _ = timeout(
        Duration::from_millis(timeout_ms.unwrap_or(1200).clamp(50, 5000).into()),
        scan,
    )
    .await;
    Ok(peers)
}

type Status = Arc<std::sync::Mutex<LanSyncHostStatus>>;
pub(super) struct Host {
    status: Status,
    cancel: CancellationToken,
    worker: tokio::task::JoinHandle<()>,
}
impl Drop for Host {
    fn drop(&mut self) {
        self.cancel.cancel();
    }
}
fn clear(status: &Status) {
    let mut s = status.lock().unwrap();
    s.pairing_code.zeroize();
    *s = Default::default();
}

impl Engine {
    pub(super) async fn lan_status(&self) -> LanSyncHostStatus {
        self.lan
            .lock()
            .await
            .as_ref()
            .map(|h| h.status.lock().unwrap().clone())
            .unwrap_or_default()
    }
    pub(super) async fn stop_lan(&self) {
        let mut slot = self.lan.lock().await;
        if let Some(mut host) = slot.take() {
            host.cancel.cancel();
            let _ = (&mut host.worker).await;
        }
    }
    pub(super) async fn start_lan(
        &self,
        device_name: Option<String>,
        port: Option<u16>,
    ) -> Result<LanSyncHostStatus> {
        let mut slot = self.lan.lock().await;
        if let Some(h) = slot.as_ref() {
            let s = h.status.lock().unwrap();
            if s.active {
                return Ok(s.clone());
            }
        }
        let listener = TcpListener::bind((Ipv4Addr::UNSPECIFIED, port.unwrap_or(0)))
            .await
            .map_err(io)?;
        let port = listener.local_addr().map_err(io)?.port();
        let udp = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, DISCOVERY))
            .await
            .ok();
        let device = name(device_name);
        let code = Zeroizing::new(format!("{:06}", OsRng.gen_range(0..1_000_000)));
        let info = LanSyncHostStatus {
            active: true,
            device_name: device.clone(),
            addresses: addresses(),
            port,
            pairing_code: Some(code.to_string()),
            expires_at: Some(storage::now() + 120_000),
            attempts_remaining: 3,
        };
        let status = Arc::new(std::sync::Mutex::new(info.clone()));
        let state = status.clone();
        let task = self.task().await;
        let cancel = task.cancel.clone();
        let pins = self.in_flight_assets.clone();
        let bus = self.bus.clone();
        let worker = tokio::spawn(async move {
            let serve = async {
                let pairing = async {
                    tokio::select! {
                        _=advertise(udp,device.clone(),port)=>None,
                        result=accept(listener,code,&state)=>result,
                    }
                };
                let Ok(Some(mut wire)) = timeout(PAIRING, pairing).await else {
                    return;
                };
                {
                    let mut s = state.lock().unwrap();
                    s.pairing_code.zeroize();
                    s.expires_at = None;
                    s.attempts_remaining = 0;
                }
                let result = timeout(TRANSFER, exchange(&task, &mut wire, device, None, pins))
                    .await
                    .map_err(expired)
                    .and_then(std::convert::identity);
                let (summary, error) = match result {
                    Ok(summary) => (Some(summary), None),
                    Err(error) => (None, Some(error)),
                };
                bus.publish(Event::LanSyncFinished { summary, error });
            };
            tokio::select! {_=task.cancel.cancelled()=>(),_=serve=>()}
            clear(&state);
        });
        *slot = Some(Host {
            status,
            cancel,
            worker,
        });
        Ok(info)
    }

    pub(super) async fn run_lan(
        &self,
        address: String,
        code: String,
        direction: LanSyncDirection,
    ) -> Result<LanSyncSummary> {
        let code = Zeroizing::new(code);
        if code.len() != 6 || !code.bytes().all(|b| b.is_ascii_digit()) {
            return Err(Error::invalid("请输入 6 位配对码。"));
        }
        let address = address.trim();
        if !address.rsplit_once(':').is_some_and(|(host, port)| {
            !host.is_empty() && port.parse::<u16>().is_ok_and(|p| p != 0)
        }) {
            return Err(Error::invalid("请填写地址和端口。"));
        }
        let task = self.task().await;
        let _guard = self.register(
            &task,
            "lan_sync".into(),
            ActiveTask {
                task_id: id(),
                kind: TaskKind::LanSync,
                session_id: None,
                subject_id: None,
                label: "局域网同步".into(),
            },
        )?;
        let run = async {
            let stream = timeout(HANDSHAKE, TcpStream::connect(address))
                .await
                .map_err(expired)?
                .map_err(io)?;
            let mut wire = timeout(HANDSHAKE, Wire::open(stream, code, false))
                .await
                .map_err(expired)??;
            timeout(
                TRANSFER,
                exchange(
                    &task,
                    &mut wire,
                    name(None),
                    Some(direction),
                    self.in_flight_assets.clone(),
                ),
            )
            .await
            .map_err(expired)?
        };
        tokio::select! {_=task.cancel.cancelled()=>Err(ai::cancelled()),result=run=>result}
    }
}

async fn accept(listener: TcpListener, code: Zeroizing<String>, state: &Status) -> Option<Wire> {
    loop {
        let (stream, _) = listener.accept().await.ok()?;
        match timeout(HANDSHAKE, Wire::open(stream, code.clone(), true)).await {
            Ok(Ok(wire)) => return Some(wire),
            Ok(Err(error)) if error.code == "sync.pairing" => {
                let mut status = state.lock().unwrap();
                status.attempts_remaining -= 1;
                if status.attempts_remaining == 0 {
                    return None;
                }
            }
            _ => {}
        }
    }
}

async fn exchange(
    task: &Task,
    wire: &mut Wire,
    device: String,
    client: Option<LanSyncDirection>,
    pins: media::AssetCounts,
) -> Result<LanSyncSummary> {
    let (peer, direction) = if let Some(d) = client {
        wire.send(&(device, d)).await?;
        (wire.receive::<String>().await?, d)
    } else {
        let request = wire.receive::<(String, LanSyncDirection)>().await?;
        wire.send(&device).await?;
        request
    };
    let peer = name(Some(peer));
    let (send, receive) = match (client.is_some(), direction) {
        (_, LanSyncDirection::Bidirectional) => (true, true),
        (true, LanSyncDirection::Pull) | (false, LanSyncDirection::Push) => (false, true),
        _ => (true, false),
    };
    let mut summary = LanSyncSummary {
        peer_name: peer,
        direction: match (client.is_some(), direction) {
            (false, LanSyncDirection::Push) => LanSyncDirection::Pull,
            (false, LanSyncDirection::Pull) => LanSyncDirection::Push,
            _ => direction,
        },
        ..Default::default()
    };
    // In a one-way exchange only the receiver advertises its inventory.
    let local = if receive {
        Some(task.db.read(sync::inventory).await?)
    } else {
        None
    };
    if client.is_some()
        && let Some(inv) = &local
    {
        wire.send(inv).await?;
    }
    let remote = if send {
        Some(wire.receive::<Inventory>().await?)
    } else {
        None
    };
    if client.is_none()
        && let Some(inv) = &local
    {
        wire.send(inv).await?;
    }
    let outgoing = if let Some(inv) = remote {
        Some(task.write(move |c| sync::export(c, inv)).await?)
    } else {
        None
    };
    let protected = match local {
        Some(inventory) => inventory.assets.into_iter().collect(),
        None => outgoing
            .as_ref()
            .map(|delta| delta.assets.clone())
            .unwrap_or_default(),
    };
    let _pins = media::RenderAssets::pin(pins.clone(), protected);
    if client.is_some() && receive {
        receive_delta(task, wire, &mut summary, pins.clone()).await?;
    }
    if let Some(delta) = outgoing {
        send_delta(task, wire, delta, &mut summary).await?;
    }
    if client.is_none() && receive {
        receive_delta(task, wire, &mut summary, pins).await?;
    }
    // The caller reports success only after the host has received the last receipt.
    if client.is_some() {
        wire.receive::<()>().await?;
    } else {
        wire.send(&()).await?;
    }
    Ok(summary)
}

async fn send_delta(
    task: &Task,
    wire: &mut Wire,
    delta: Delta,
    summary: &mut LanSyncSummary,
) -> Result<()> {
    wire.send(&delta).await?;
    for key in delta.assets {
        let (mime, bytes) = task.db.read(move |c| assets::bytes(c, &key)).await?;
        wire.send(&mime).await?;
        wire.send_bytes(&bytes).await?;
        summary.transferred_assets += 1;
        summary.transferred_bytes += bytes.len() as u64;
    }
    let applied: Applied = wire.receive().await?;
    summary.pushed_sessions = applied.sessions;
    summary.updated_resources = summary
        .updated_resources
        .checked_add(applied.resources)
        .ok_or_else(protocol)?;
    summary.conflict_branches.extend(applied.conflicts);
    Ok(())
}

async fn receive_delta(
    task: &Task,
    wire: &mut Wire,
    summary: &mut LanSyncSummary,
    pins: media::AssetCounts,
) -> Result<()> {
    let delta: Delta = wire.receive().await?;
    let _pins = media::RenderAssets::pin(pins, delta.assets.clone());
    for key in &delta.assets {
        let mime: String = wire.receive().await?;
        let bytes = wire.receive_bytes(64 * 1024 * 1024).await?;
        let key = key.clone();
        let size = bytes.len();
        task.write(move |c| {
            if assets::put(c, &mime, &bytes, false)?.id != key {
                return Err(Error::new("sync.integrity", "资产校验失败。").into());
            }
            Ok(())
        })
        .await?;
        summary.transferred_assets += 1;
        summary.transferred_bytes += size as u64;
    }
    let peer = summary.peer_name.clone();
    let owner = task.clone();
    // The writer can outlive a cancelled socket future. Publish in the same
    // blocking job immediately after commit, before acknowledging the peer.
    let applied = task
        .db
        .exclusive(move |c| {
            owner.current()?;
            let tx = c.transaction()?;
            let result = sync::apply(&tx, delta, &peer)?;
            if owner.cancel.is_cancelled() {
                return Err(ai::cancelled().into());
            }
            tx.commit()?;
            if result.resources > 0 {
                owner.workers.clear();
            }
            owner.bus.publish(Event::Synced);
            Ok(result)
        })
        .await?;
    wire.send(&applied).await?;
    summary.pulled_sessions = applied.sessions;
    summary.updated_resources = summary
        .updated_resources
        .checked_add(applied.resources)
        .ok_or_else(protocol)?;
    summary.conflict_branches.extend(applied.conflicts);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn private_interfaces_are_ranked_without_excluding_tunnels() {
        for dev in [
            "docker0",
            "veth1",
            "virbr0",
            "tun0",
            "tap0",
            "wg0",
            "utun3",
            "tailscale0",
            "Meta",
            "vEthernet (WSL)",
        ] {
            assert!(virtual_interface(dev));
        }
        for ip in ["172.17.0.1", "192.168.122.1", "192.168.56.2"] {
            assert_eq!(
                address_rank("wlan0", ip.parse().unwrap(), false),
                Some(false)
            );
            assert_eq!(
                address_rank("docker0", ip.parse().unwrap(), false),
                Some(true)
            );
        }
        assert_eq!(
            address_rank("vpn", "100.64.1.2".parse().unwrap(), true),
            Some(true)
        );
        assert_eq!(address_rank("lo", Ipv4Addr::LOCALHOST, false), None);
    }

    #[tokio::test]
    async fn synced_is_published_even_if_peer_drops_before_final_receipt() {
        let from = Engine::open(":memory:".into()).await.unwrap();
        let to = Engine::open(":memory:".into()).await.unwrap();
        from.command(Command::PutAppSettings {
            value: AppSettings {
                theme: "dark".into(),
                ..Default::default()
            },
        })
        .await
        .unwrap();
        let socket = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = socket.local_addr().unwrap().to_string();
        let sender = async {
            let (stream, _) = socket.accept().await.unwrap();
            let mut wire = Wire::open(stream, Zeroizing::new("123456".into()), true)
                .await
                .unwrap();
            wire.receive::<(String, LanSyncDirection)>().await.unwrap();
            wire.send(&"peer").await.unwrap();
            let inventory = wire.receive::<Inventory>().await.unwrap();
            let task = from.task().await;
            let delta = task
                .write(move |c| sync::export(c, inventory))
                .await
                .unwrap();
            send_delta(&task, &mut wire, delta, &mut LanSyncSummary::default())
                .await
                .unwrap();
            // Drop the connection instead of sending the final receipt.
        };
        let (result, ()) = tokio::join!(
            to.run_lan(address, "123456".into(), LanSyncDirection::Pull),
            sender
        );
        assert!(result.is_err());
        assert_eq!(
            to.db
                .read(|c| providers::settings::<AppSettings>(c, "app"))
                .await
                .unwrap()
                .theme,
            "dark"
        );
        let events = to.bus.read(0, 0, 100).await.unwrap();
        assert_eq!(
            events
                .iter()
                .filter(|e| matches!(e.event, Event::Synced))
                .count(),
            1
        );
    }

    #[tokio::test]
    async fn discovery_returns_only_name_and_port() {
        let listener = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let client = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let worker = tokio::spawn(advertise(Some(listener), "书桌".into(), 12345));
        client.send_to(PROBE, addr).await.unwrap();
        let mut buf = [0; 512];
        let (n, _) = timeout(Duration::from_secs(2), client.recv_from(&mut buf))
            .await
            .unwrap()
            .unwrap();
        assert_eq!(
            serde_json::from_slice::<Value>(&buf[..n]).unwrap(),
            json!({"device_name":"书桌","port":12345})
        );
        worker.abort();
    }
}
