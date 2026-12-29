use api::*;
use std::{
    collections::VecDeque,
    sync::Mutex,
    time::{Duration, Instant},
};
use tokio::sync::broadcast;

const CAPACITY: usize = 4096;
const MAX_BYTES: usize = 8 * 1024 * 1024;
const TTL: Duration = Duration::from_secs(180);

#[derive(Default)]
struct Ring {
    cursor: i64,
    expired: i64,
    bytes: usize,
    items: VecDeque<(Instant, EventRecord)>,
}
fn size(event: &Event) -> usize {
    match event {
        Event::LanSyncFinished { .. } => serde_json::to_vec(event).map_or(0, |v| v.len()),
        Event::ActiveTasksChanged { tasks } => serde_json::to_vec(tasks).map_or(0, |v| v.len()),
        Event::Delta { text, .. } | Event::ThinkingDelta { text, .. } => text.len(),
        Event::NodeEvolved { meta, .. } => serde_json::to_vec(meta).map_or(0, |v| v.len()),
        Event::ToolStatus { summary, .. } => summary.len(),
        _ => 0,
    }
}
impl Ring {
    fn trim(&mut self) {
        while self.items.len() > CAPACITY
            || self.bytes > MAX_BYTES
            || self
                .items
                .front()
                .is_some_and(|(time, _)| time.elapsed() > TTL)
        {
            let Some((_, record)) = self.items.pop_front() else {
                break;
            };
            self.expired = record.cursor;
            self.bytes -= size(&record.event);
        }
    }
}
pub struct StreamBus {
    ring: Mutex<Ring>,
    signal: broadcast::Sender<i64>,
}
impl Default for StreamBus {
    fn default() -> Self {
        Self {
            ring: Default::default(),
            signal: broadcast::channel(16).0,
        }
    }
}
impl StreamBus {
    pub fn cursor(&self) -> i64 {
        self.ring.lock().unwrap().cursor
    }
    pub fn publish(&self, event: Event) -> i64 {
        let mut ring = self.ring.lock().unwrap();
        if matches!(event, Event::Restored) {
            ring.items.clear();
            ring.bytes = 0;
        }
        ring.cursor += 1;
        let cursor = ring.cursor;
        ring.bytes += size(&event);
        ring.items.push_back((
            Instant::now(),
            EventRecord {
                event,
                cursor,
                created_at: storage::now(),
            },
        ));
        ring.trim();
        let _ = self.signal.send(cursor);
        cursor
    }
    pub fn commit_kv_changed(&self, sid: &str, plugins: Vec<String>) {
        for plugin_id in plugins {
            self.publish(Event::PluginKvChanged {
                plugin_id,
                session_id: Some(sid.to_owned()),
            });
        }
    }
    pub fn forget(&self, sid: &str) {
        let mut ring = self.ring.lock().unwrap();
        ring.items.retain(|(_, r)| match &r.event {
            Event::PluginKvChanged { session_id, .. } => session_id.as_deref() != Some(sid),
            Event::Started { session_id, .. }
            | Event::ToolStatus { session_id, .. }
            | Event::DirectorBackstageUpdated { session_id }
            | Event::NodeEvolving { session_id, .. }
            | Event::NodeEvolved { session_id, .. }
            | Event::EvolutionFailed { session_id, .. }
            | Event::ResetDraft { session_id, .. }
            | Event::Delta { session_id, .. }
            | Event::ThinkingDelta { session_id, .. }
            | Event::Finished { session_id, .. }
            | Event::Failed { session_id, .. } => session_id != sid,
            Event::ActiveTasksChanged { tasks } => {
                !tasks.iter().any(|t| t.session_id.as_deref() == Some(sid))
            }
            Event::Synced
            | Event::LanSyncFinished { .. }
            | Event::SessionDeleted { .. }
            | Event::Restored => true,
        });
        ring.bytes = ring.items.iter().map(|(_, r)| size(&r.event)).sum();
        drop(ring);
        self.publish(Event::SessionDeleted {
            session_id: sid.into(),
        });
    }
    fn page(&self, after: i64, limit: u32) -> Result<Vec<EventRecord>> {
        let mut ring = self.ring.lock().unwrap();
        ring.trim();
        if after < ring.expired || after > ring.cursor {
            return Err(Error::new(
                "stream.expired",
                "流式缓冲已过期，请重新读取正文。",
            ));
        }
        Ok(ring
            .items
            .iter()
            .filter(|(_, r)| r.cursor > after)
            .take(if limit == 0 {
                100
            } else {
                limit.min(500) as usize
            })
            .map(|(_, r)| r.clone())
            .collect())
    }
    pub async fn read(&self, after: i64, wait: u32, limit: u32) -> Result<Vec<EventRecord>> {
        let mut signal = self.signal.subscribe();
        let page = self.page(after, limit)?;
        if !page.is_empty() || wait == 0 {
            return Ok(page);
        }
        let _ = tokio::time::timeout(Duration::from_millis(wait.min(30000) as u64), signal.recv())
            .await;
        self.page(after, limit)
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[tokio::test]
    async fn bounded_and_forgettable() {
        let bus = StreamBus::default();
        for _ in 0..=CAPACITY {
            bus.publish(Event::Delta {
                session_id: "s".into(),
                generation_id: "g".into(),
                text: "片段".into(),
            });
        }
        assert_eq!(bus.read(0, 0, 1).await.unwrap_err().code, "stream.expired");
        assert_eq!(bus.read(1, 0, 3).await.unwrap().len(), 3);
        let cursor = bus.cursor();
        let (page, ()) = tokio::join!(bus.read(cursor, 30000, 3), async { bus.forget("s") });
        assert!(matches!(
            page.unwrap()[0].event,
            Event::SessionDeleted { .. }
        ));
        assert_eq!(bus.read(1, 0, 3).await.unwrap().len(), 1);
    }
}
