use super::*;
use std::collections::{HashSet, VecDeque};

#[derive(Default)]
pub(super) struct Cache {
    last: Mutex<VecDeque<Generation>>,
    ranked: Mutex<VecDeque<(String, RecallXRay)>>,
    backfill: Arc<Mutex<()>>,
}

#[derive(Clone)]
struct Generation {
    sid: String,
    key: String,
    ray: RecallXRay,
    window: projection::Window,
}

fn generation_key(s: &Session, head: &str, version: i64, view: Perspective) -> String {
    json!([
        s.active_branch_ref_id,
        head,
        version,
        view,
        s.epistemic_mode,
        s.player_name,
        s.player_note,
        s.player_appearance
    ])
    .to_string()
}

impl Cache {
    pub async fn remember(
        &self,
        s: &Session,
        head: &str,
        version: i64,
        mut ray: RecallXRay,
        window: projection::Window,
    ) {
        let mut last = self.last.lock().await;
        last.retain(|v| v.sid != s.id);
        ray.mode = "last_generation".into();
        last.push_front(Generation {
            sid: s.id.clone(),
            key: generation_key(s, head, version, ray.perspective),
            ray,
            window,
        });
        last.truncate(32);
    }
    async fn generation(&self, sid: &str) -> Option<Generation> {
        self.last
            .lock()
            .await
            .iter()
            .find(|v| v.sid == sid)
            .cloned()
    }

    pub async fn invalidate_generation(&self, sid: &str) {
        self.last.lock().await.retain(|g| g.sid != sid);
    }

    pub async fn clear(&self) {
        self.ranked.lock().await.clear();
        self.last.lock().await.clear();
    }
}

pub(super) struct Plan {
    pub state: Arc<WorldState>,
    turns: Vec<story::HistoryTurn>,
    input_node_id: Option<String>,
    pub viewer: Option<String>,
    pub player: String,
    pub messages: Vec<Message>,
    pub hidden: Arc<search::Hidden>,
    history_len: usize,
    pub style_tail: String,
    assistant_query: Option<String>,
    pub agent_tools: bool,
    pub director: Option<director::Config>,
    pub skills: Vec<Skill>,
    pub servers: Vec<McpServer>,
    pub search: Option<SearchProfile>,
    ray: RecallXRay,
    embedding: Option<LlmProfile>,
    rerank: Option<LlmProfile>,
}

fn fuse(items: &mut [RecallItem], ranking: impl IntoIterator<Item = usize>, source: &str) {
    for (rank, index) in ranking.into_iter().enumerate() {
        items[index].score += 1. / (60. + (rank + 1) as f64);
        items[index].sources.push(source.into());
    }
}

fn bigrams(text: &str) -> HashSet<(char, char)> {
    let cjk = |ch: char| matches!(ch,'\u{3400}'..='\u{9fff}'|'\u{f900}'..='\u{faff}');
    text.chars()
        .zip(text.chars().skip(1))
        .filter(|&(a, b)| cjk(a) && cjk(b))
        .collect()
}

fn bigram_rank(items: &mut [RecallItem], query: &str) {
    let terms = bigrams(query);
    if terms.is_empty() {
        return;
    }
    let mut df = HashMap::new();
    let mut matches = Vec::new();
    for (i, item) in items
        .iter()
        .enumerate()
        .filter(|(_, v)| v.score < 1. && v.kind != "thread")
    {
        let common: Vec<_> = bigrams(&item.text).intersection(&terms).copied().collect();
        if common.is_empty() {
            continue;
        }
        for &pair in &common {
            *df.entry(pair).or_insert(0) += 1;
        }
        matches.push((i, common));
    }
    let mut scores: Vec<_> = matches
        .into_iter()
        .map(|(i, pairs)| {
            let idf = pairs
                .iter()
                .map(|p| ((items.len() + 1) as f64 / df[p] as f64).ln())
                .sum::<f64>();
            (i, idf)
        })
        .collect();
    scores.sort_by(|a, b| b.1.total_cmp(&a.1));
    fuse(items, scores.into_iter().map(|(i, _)| i), "bigram");
}

fn candidates(state: &WorldState, query: &str, hits: Vec<String>) -> Vec<RecallItem> {
    let mut items = vec![];
    let mut add = |id: &str, text: String, score: f64, source: &str, depth: i64| {
        items.push(RecallItem {
            id: id.into(),
            text,
            score,
            sources: if score > 0. {
                vec![source.into()]
            } else {
                vec![]
            },
            kind: source.into(),
            depth,
            ..Default::default()
        });
    };
    add(
        "clock",
        format!("当前时间：{}", state.time),
        10.,
        "clock",
        state.depth,
    );
    for t in state
        .trackers
        .iter()
        .filter(|t| t.definition.inject_in_prompt)
    {
        add(
            &format!("tracker:{}", t.definition.key),
            format!(
                "{}={}{} (key={}{}{})",
                t.definition.label,
                t.value,
                t.definition.unit,
                t.definition.key,
                if t.definition.options.is_empty() {
                    String::new()
                } else {
                    format!("，可选 {}", t.definition.options.join("/"))
                },
                t.definition
                    .max_step
                    .map_or(String::new(), |v| format!("，单轮限幅 {v}"))
            ),
            7.,
            "tracker",
            state.depth,
        );
    }
    let mut entities = HashMap::new();
    let mut mentions = vec![];
    for e in &state.entities {
        entities.insert(&e.id, &e.name);
        let names: Vec<_> = std::iter::once(&e.name)
            .chain(&e.aliases)
            .filter(|n| !n.trim().is_empty() && !search::is_pronoun(n.trim()))
            .collect();
        if names.iter().any(|name| query.contains(name.as_str())) {
            mentions.push((&e.id, names));
        }
        if !e.description.is_empty() {
            add(
                &e.id,
                format!("{}：{}", e.name, e.description),
                0.,
                "entity",
                e.depth,
            );
        }
    }
    let mentioned: HashSet<_> = mentions.iter().map(|(id, _)| *id).collect();
    let scenes: HashSet<_> = state
        .prompt_claims()
        .filter(|f| {
            f.predicate == "location" && f.is_slot() && mentioned.contains(&f.subject_entity_id)
        })
        .map(|f| f.value.as_str())
        .collect();
    let terms = bigrams(query);
    for t in state
        .threads
        .iter()
        .filter(|t| t.status == ThreadStatus::Open)
    {
        let mut score = 0.;
        if t.clock_kind == ClockKind::EventPressure && t.ready(state.clock.elapsed_minutes) {
            score += 3.;
        } else if let Some(due) = t.due_world_time {
            score += match due.saturating_sub(state.clock.elapsed_minutes) {
                ..=0 => 3.,
                1..=60 => 2.5,
                61..=1440 => 1.,
                _ => 0.,
            };
        }
        for text in [&t.title, &t.trigger_condition] {
            if !text.is_empty()
                && (query.contains(text)
                    || !bigrams(text).is_disjoint(&terms)
                    || text
                        .split_whitespace()
                        .any(|w| w.len() >= 3 && query.to_lowercase().contains(&w.to_lowercase())))
            {
                score += 2.;
            }
        }
        if t.owner_entity_id
            .iter()
            .chain(&t.involved_entity_ids)
            .any(|id| mentioned.contains(id))
        {
            score += 2.;
        }
        if scenes
            .iter()
            .any(|scene| t.trigger_condition.contains(scene) || t.summary.contains(scene))
        {
            score += 2.;
        }
        add(
            &t.id,
            format!(
                "未决：{} {} {} {}",
                t.title,
                t.summary,
                t.trigger_condition,
                match t.clock_kind {
                    ClockKind::ObjectiveDeadline => t.deadline.clone().unwrap_or_default(),
                    ClockKind::EventPressure => format!("压力 {}/{}", t.pressure, t.pressure_max),
                }
            ),
            if score >= 2. { score } else { 0. },
            "thread",
            t.depth,
        );
    }
    let mut links = HashMap::new();
    let mut rifts = HashMap::new();
    for r in &state.rifts {
        if matches!(r.kind.as_str(), "stale_state" | "misbelief" | "concealment") {
            rifts.entry(&r.claim_id).or_insert(&r.summary);
        }
    }
    let mut observations: HashMap<&str, Vec<&Knowledge>> = HashMap::new();
    for k in &state.knowledge {
        observations.entry(&k.claim_id).or_default().push(k);
    }
    for c in &state.claims {
        if c.predicate.starts_with("tracker:") {
            continue;
        }
        let name = entities[&c.subject_entity_id];
        links.insert(&c.id, c.entity_ids().collect::<HashSet<_>>());
        let mut text = format!(
            "{} · {}：{}（{}）",
            name, c.predicate, c.value, c.relative_time
        );
        if let Some(object) = &c.object_entity_id {
            text.push_str(&format!(" · 对象 {}", entities[object]));
        }
        for p in &c.participants {
            let role = match p.role {
                ParticipantRole::Actor => "行动者",
                ParticipantRole::Target => "对象",
                ParticipantRole::Witness => "目击者",
                ParticipantRole::Mentioned => "提及",
            };
            text.push_str(&format!(" · {role} {}", entities[&p.entity_id]));
        }
        match c.modality {
            Modality::Fact => {}
            Modality::Claim => text.insert_str(0, "[主张]"),
            Modality::Belief => text.insert_str(0, "[信念]"),
            Modality::Plan => text.insert_str(0, "[计划]"),
        }
        if let Some(scene) = &c.scene_tag {
            text.push_str(&format!(" · {scene}"));
        }
        for k in observations.get(c.id.as_str()).into_iter().flatten() {
            if k.relay_broken {
                text.push_str("（来源未经证实，不能视为已知）");
                continue;
            }
            let about = k
                .about_entity_id
                .as_ref()
                .map_or(String::new(), |id| format!("关于{}", entities[id]));
            let via = match k.via {
                Via::Witnessed => "亲历",
                Via::Heard => "听闻",
                Via::Told => "被告知",
                Via::Inferred => "推断",
            };
            let attitude = match k.attitude {
                Attitude::Accepts => "相信",
                Attitude::Doubts => "存疑",
                Attitude::Rejects => "否认",
                Attitude::Unknown => "未知",
            };
            text.push_str(&format!(
                "（{}{about}：{via}，态度：{attitude}）",
                entities[&k.entity_id]
            ));
            if let Some(source) = k.source_entity_id.as_ref().and_then(|id| entities.get(id))
                && matches!(k.via, Via::Told | Via::Heard)
            {
                text.push_str(&format!("仅听{source}转述"));
            }
            if let Some(belief) = &k.belief {
                text.push_str(&format!("主观认为：{belief}"));
            }
        }
        if let Some(summary) = rifts.get(&c.id) {
            text.push_str(&format!("（{summary}）"));
        }
        items.push(RecallItem {
            id: c.id.clone(),
            text,
            score: 0.,
            kind: json!(c.kind).as_str().unwrap().into(),
            depth: c.depth,
            ..Default::default()
        });
    }
    let indices: HashMap<_, _> = items.iter().enumerate().map(|(i, v)| (&v.id, i)).collect();
    let fts: Vec<_> = hits
        .iter()
        .filter_map(|id| indices.get(id).copied())
        .collect();
    let mut related: Vec<_> = items
        .iter()
        .enumerate()
        .filter_map(|(i, v)| {
            let count = mentions
                .iter()
                .filter(|(id, names)| {
                    **id == v.id
                        || links.get(&v.id).is_some_and(|ids| ids.contains(*id))
                        || names.iter().any(|n| v.text.contains(n.as_str()))
                })
                .count();
            (count > 0 && v.score < 1. && v.kind != "thread").then_some((i, count))
        })
        .collect();
    related.sort_by_key(|&(i, count)| std::cmp::Reverse((count, i)));
    fuse(&mut items, fts, "fts");
    fuse(&mut items, related.into_iter().map(|(i, _)| i), "entity");
    items
}

fn spread(state: &WorldState, ray: &mut RecallXRay) {
    let items = &mut ray.items;
    let index: HashMap<_, _> = items
        .iter()
        .enumerate()
        .map(|(i, v)| (v.id.clone(), i))
        .collect();
    let mut entities = HashMap::<_, Vec<usize>>::new();
    let mut by_claim = HashMap::new();
    let mut frontier = vec![];
    for c in &state.claims {
        let Some(&i) = index.get(&c.id) else { continue };
        by_claim.insert(i, c);
        if items[i].score > 0. && !items[i].sources.iter().any(|s| s == ASSISTANT_TAIL) {
            frontier.push(i);
        }
        for id in c.entity_ids() {
            entities.entry(id).or_default().push(i);
        }
    }
    if frontier.is_empty() {
        return;
    }
    let why = ["为什么", "为何", "原因", "怎么会"]
        .iter()
        .any(|w| ray.query.contains(w));
    let result = ["后来", "结果", "后果", "导致"]
        .iter()
        .any(|w| ray.query.contains(w));
    let mut neighbors = HashMap::<usize, Vec<(usize, f64)>>::new();
    for e in &state.edges {
        let (Some(&a), Some(&b)) = (index.get(&e.from_claim_id), index.get(&e.to_claim_id)) else {
            continue;
        };
        let weight = e.weight.min(1.);
        neighbors
            .entry(a)
            .or_default()
            .push((b, weight * if why { 0.32 } else { 0.72 }));
        neighbors
            .entry(b)
            .or_default()
            .push((a, weight * if result { 0.32 } else { 0.72 }));
    }
    for hop in 1..=2 {
        frontier.sort_by(|&a, &b| {
            items[b]
                .score
                .total_cmp(&items[a].score)
                .then_with(|| a.cmp(&b))
        });
        let mut next = HashMap::<usize, f64>::new();
        for i in frontier.into_iter().take(24) {
            let mut visit = |j: usize, factor: f64| {
                if items[j].score == 0. {
                    let score = items[i].score * factor;
                    let old = next.entry(j).or_default();
                    *old = old.max(score);
                }
            };
            for &(j, w) in neighbors.get(&i).into_iter().flatten().take(32) {
                visit(j, w);
            }
            for key in by_claim[&i].entity_ids() {
                let adjacent = &entities[key];
                let hub = (adjacent.len() as f64 / 12.).max(1.).sqrt();
                for &j in adjacent.iter().rev().take(12) {
                    visit(j, 0.24 / hub);
                }
            }
        }
        frontier = next.keys().copied().collect();
        for (i, score) in next {
            items[i].score = score;
            items[i].sources.push(format!("graph_{hop}"));
        }
    }
}

pub(super) const CURATED_LIMIT: usize = 10;

fn ordinary_memory(item: &RecallItem) -> bool {
    !matches!(
        item.kind.as_str(),
        "clock" | "tracker" | "thread" | "bridge"
    )
}

fn finalize(state: &WorldState, ray: &mut RecallXRay) {
    let claims: HashMap<_, _> = state.claims.iter().map(|f| (&f.id, f)).collect();
    for item in &mut ray.items {
        if let Some(c) = claims.get(&item.id)
            && !c.confirmed
        {
            if c.kind == ClaimKind::Event && c.salience < 0.35 && state.depth - c.depth > 16 {
                item.score *= 0.7;
                item.sources.push("decay".into());
            }
            if c.evidence_stale {
                item.score *= 0.5;
                item.sources.push("evidence_stale".into());
            }
        }
    }
    ray.items.sort_by(|a, b| b.score.total_cmp(&a.score));
    limit_supplement(&mut ray.items);
    let mut threads = 0;
    ray.items.retain(|v| {
        if v.score <= 0. {
            return false;
        }
        if v.kind == "thread" {
            threads += 1;
            return threads <= 3;
        }
        true
    });
}

/// Prefer explicit prerequisites, then the event's current participant states.
/// Each group fits whole or is deferred; dependencies count towards the same shortlist.
fn bundles(state: &WorldState, items: Vec<RecallItem>) -> Vec<Vec<RecallItem>> {
    let index: HashMap<_, _> = items.iter().map(|v| (&v.id, v)).collect();
    let mut parents = HashMap::<_, Vec<_>>::new();
    for e in &state.edges {
        if matches!(e.kind, EdgeKind::Causes | EdgeKind::Enables)
            && let Some(item) = index.get(&e.from_claim_id)
        {
            parents
                .entry(&e.to_claim_id)
                .or_default()
                .push((e.weight, *item));
        }
    }
    let mut states = HashMap::<_, Vec<_>>::new();
    let mut events = HashMap::new();
    for c in &state.claims {
        if c.is_slot()
            && let Some(v) = index.get(&c.id)
        {
            states.entry(&c.subject_entity_id).or_default().push(*v);
        }
        if c.kind == ClaimKind::Event {
            events.insert(&c.id, c);
        }
    }
    let mut groups = vec![];
    for v in &items {
        let mut group = vec![v.clone()];
        if let Some(c) = events.get(&v.id) {
            if let Some((_, parent)) = parents
                .get(&c.id)
                .and_then(|ps| ps.iter().max_by(|a, b| a.0.total_cmp(&b.0)))
            {
                group.push((*parent).clone());
            }
            for state in c
                .entity_ids()
                .flat_map(|id| states.get(id).into_iter().flatten())
                .take(2)
            {
                if !group.iter().any(|i| i.id == state.id) {
                    group.push((*state).clone());
                }
            }
        }
        groups.push(group);
    }
    groups
}

#[derive(Default)]
struct Selection {
    items: Vec<RecallItem>,
    ids: HashSet<String>,
    ordinary: usize,
    used: usize,
}
impl Selection {
    fn take(&mut self, group: &[RecallItem], remaining: &mut usize, reserve: usize) -> bool {
        if self.ids.contains(&group[0].id) {
            return true;
        }
        let fresh = group.iter().filter(|v| !self.ids.contains(&v.id));
        let n = fresh
            .clone()
            .map(|v| v.text.chars().count() + 1)
            .sum::<usize>();
        let ordinary = fresh.clone().filter(|v| v.score < 1.).count();
        if self.ordinary + ordinary > 12
            || n > remaining.saturating_sub(if ordinary == 0 { 0 } else { reserve })
        {
            return false;
        }
        *remaining -= n;
        self.used += n;
        self.ordinary += ordinary;
        for (i, item) in group.iter().enumerate() {
            if self.ids.insert(item.id.clone()) {
                let mut item = item.clone();
                item.included = true;
                if i > 0 {
                    item.sources.push("dependency".into());
                }
                item.reason = item.sources.join(" · ");
                self.items.push(item);
            }
        }
        true
    }
}

fn bridge(
    turns: &[story::HistoryTurn],
    state: &WorldState,
    remaining: &mut usize,
    ray: &mut RecallXRay,
    selected: &mut Selection,
) -> String {
    let mut out = String::new();
    let label = "【刚出窗的对话与状态】\n";
    let n = turns.len().min(4);
    if n == 0 || *remaining < label.chars().count() + n * 5 {
        return out;
    }
    out.push_str(label);
    *remaining -= label.chars().count();
    let slice = &turns[turns.len() - n..];
    let states: Vec<_> = state
        .prompt_claims()
        .rev()
        .filter(|f| {
            f.is_slot()
                && !f.predicate.starts_with("tracker:")
                && !selected.ids.contains(&f.id)
                && slice.iter().any(|t| t.depth == f.depth)
        })
        .take(3)
        .collect();
    let reserve = if states.is_empty() {
        0
    } else {
        (*remaining / 3).min(120)
    };
    let per = ((*remaining - reserve) / n).saturating_sub(1).min(120);
    for turn in slice {
        let text = &turn.tail[turn
            .tail
            .char_indices()
            .rev()
            .nth(per - 1)
            .map_or(0, |(i, _)| i)..];
        out.push_str(text);
        out.push('\n');
        *remaining -= text.chars().count() + 1;
        ray.bridge_node_ids.push(turn.id.clone());
        ray.items.push(RecallItem {
            id: turn.id.clone(),
            text: text.into(),
            score: 1.,
            kind: "bridge".into(),
            depth: turn.depth,
            included: true,
            reason: "紧邻原文窗口".into(),
            sources: vec!["bridge".into()],
        });
    }
    for f in states {
        let Some(entity) = state.entities.iter().find(|e| e.id == f.subject_entity_id) else {
            continue;
        };
        let text = format!("{} · {}：{}", entity.name, f.predicate, f.value);
        let n = text.chars().count() + 1;
        if n > *remaining {
            continue;
        }
        *remaining -= n;
        selected.ids.insert(f.id.clone());
        out.push_str(&text);
        out.push('\n');
        ray.items.push(RecallItem {
            id: f.id.clone(),
            text,
            score: 1.,
            kind: "state".into(),
            depth: f.depth,
            included: true,
            reason: "刚出窗的状态".into(),
            sources: vec!["bridge".into()],
        });
    }
    out
}
fn recall_queries(messages: &[Message], explicit: String) -> (String, Option<String>) {
    if !explicit.is_empty() {
        return (explicit, None);
    }
    let Some(last) = messages.last().filter(|m| m.role != "system") else {
        return (String::new(), None);
    };
    if last.role != "user" {
        return (last.content.clone(), None);
    }
    // ContextBudget prefixes dialogue with the speaker's name.
    fn body(message: &Message) -> &str {
        message
            .content
            .split_once('：')
            .map_or(&message.content, |(_, text)| text)
    }
    let query = body(last);
    let supplement = match messages {
        [.., prev, _]
            if prev.role == "assistant"
                && query.chars().filter(|c| !c.is_whitespace()).count() < 12 =>
        {
            let text = body(prev);
            let offset = text.char_indices().rev().nth(159).map_or(0, |(i, _)| i);
            Some(text[offset..].to_owned())
        }
        _ => None,
    };
    (query.to_owned(), supplement)
}

const ASSISTANT_TAIL: &str = "assistant_tail";

fn supplement(items: &mut [RecallItem], secondary: Vec<RecallItem>) {
    // Both rankings use the same projected state in the same order.
    for (item, other) in items.iter_mut().zip(secondary) {
        if item.score == 0. && other.score > 0. {
            item.score = other.score * 0.1;
            item.sources.push(ASSISTANT_TAIL.into());
        }
    }
}

fn limit_supplement(items: &mut Vec<RecallItem>) {
    let mut selected = false;
    items.retain(|item| {
        if !item.sources.iter().any(|s| s == ASSISTANT_TAIL) {
            return true;
        }
        !std::mem::replace(&mut selected, true)
    });
}

pub(super) fn prepare(
    c: &storage::Connection,
    s: &Session,
    p: &LlmProfile,
    view: Perspective,
    text: String,
    head: &str,
    current_input: story::PromptInput<'_>,
) -> storage::Result<Plan> {
    let (state, hidden) = projection::with_hidden(c, s, view, head)?;
    prepare_projected(
        c,
        s,
        p,
        view,
        text,
        (Arc::new(state), hidden),
        current_input,
    )
}
fn prepare_projected(
    c: &storage::Connection,
    s: &Session,
    p: &LlmProfile,
    view: Perspective,
    text: String,
    (state, hidden): (Arc<WorldState>, search::Hidden),
    current_input: story::PromptInput<'_>,
) -> storage::Result<Plan> {
    let head = &state.head_commit_id;
    if state
        .entities
        .iter()
        .filter_map(|e| e.character_id.as_deref())
        .any(|id| s.scenario_snapshot.character(id).is_none())
    {
        return Err(Error::new("record.missing", "剧本快照缺少出场角色。").into());
    }
    let hidden = Arc::new(hidden);
    let app: AppSettings = providers::settings(c, "app")?;
    let agent_tools = app.agent_tools_enabled(s);
    let director = director::Config::load(c, &app, s, head, &hidden)?;
    let story::History {
        input_node_id,
        messages,
        total: history_len,
        turns,
    } = story::prompt(
        c,
        s,
        p,
        head,
        &hidden,
        agent_tools && director.is_none(),
        current_input,
    )?;
    let (query, assistant_query) = recall_queries(&messages, text);
    let settings: RecallSettings = providers::settings(c, "recall")?;
    let mut skills = vec![];
    let mut servers = vec![];
    let mut search = None;
    if agent_tools || director.is_some() {
        let mut ids = HashSet::new();
        let mut names = HashSet::new();
        for skill in s
            .scenario_snapshot
            .skills
            .iter()
            .cloned()
            .chain(templates::enabled::<Skill>(c, ResourceKind::Skill)?)
        {
            if (director.is_none()
                || (skill.enabled
                    && !hidden.matches(&skill.name)
                    && !hidden.matches(&skill.trigger_hint)
                    && !hidden.matches(&skill.instructions)))
                && ids.insert(skill.id.clone())
                && names.insert(skill.name.trim().to_ascii_lowercase())
            {
                skills.push(skill);
            }
        }
    }
    if agent_tools {
        servers = templates::enabled::<McpServer>(c, ResourceKind::McpServer)?;
        if app.safe_mode {
            servers.retain(|s| s.transport != Transport::Stdio);
        }
        search = templates::enabled(c, ResourceKind::SearchProfile)?
            .into_iter()
            .next();
    }
    let embedding = if settings.enable_embedding {
        providers::bound(c, &app, model_slot::EMBEDDING)?
    } else {
        None
    };
    Ok(Plan {
        agent_tools,
        director,
        hidden,
        history_len,
        style_tail: story::active_style(s)
            .map(|style| style.render_tail_anchor(|text| story::names(s, text)))
            .unwrap_or_default(),
        assistant_query,
        viewer: projection::viewer(c, s, view)?,
        player: cognition::speaker(c, s, StoryRole::User)?.0.unwrap(),
        state,
        input_node_id,
        turns,
        messages,
        skills,
        servers,
        search,
        ray: RecallXRay {
            query,
            perspective: view,
            items: vec![],
            budget: p.context_window.saturating_sub(p.output_limit()),
            mode: "preview".into(),
            ..Default::default()
        },
        embedding,
        rerank: if settings.enable_rerank {
            providers::bound(c, &app, model_slot::RERANK)?
        } else {
            None
        },
    })
}

fn local_candidates(
    c: &storage::Connection,
    state: &WorldState,
    query: &str,
    secondary: Option<&str>,
    lexical: bool,
) -> storage::Result<Vec<RecallItem>> {
    let mut items = candidates(state, query, cognition::hits(c, state, query)?);
    if lexical {
        bigram_rank(&mut items, query);
    }
    if let Some(tail) = secondary {
        let mut other = candidates(state, tail, cognition::hits(c, state, tail)?);
        bigram_rank(&mut other, tail);
        supplement(&mut items, other);
    }
    Ok(items)
}
fn cosine(a: &[f32], b: &[f32]) -> f64 {
    if a.len() != b.len() {
        return 0.;
    }
    let dot = |x: &[f32], y: &[f32]| {
        x.iter()
            .zip(y)
            .map(|(&x, &y)| f64::from(x) * f64::from(y))
            .sum::<f64>()
    };
    dot(a, b) / (dot(a, a) * dot(b, b)).sqrt().max(f64::EPSILON)
}
impl Plan {
    pub fn visible_input(&self) -> bool {
        self.turns
            .last()
            .is_some_and(|turn| Some(&turn.id) == self.input_node_id.as_ref())
    }

    // Keep speculative player input in memory only, including the short-input
    // supplement used by normal recall.
    pub fn preview_input(&mut self, name: &str, text: &str) {
        self.messages
            .push(Message::text("user", format!("{name}：{text}")));
        (self.ray.query, self.assistant_query) = recall_queries(&self.messages, String::new());
    }

    pub fn window(&self, ray: &RecallXRay) -> projection::Window {
        let depth = |ids: &[String]| {
            ids.first()
                .and_then(|id| self.turns.iter().find(|v| v.id == *id))
                .map(|v| v.depth)
        };
        projection::Window {
            active: depth(&ray.sent_node_ids),
            bridge: depth(&ray.bridge_node_ids),
        }
    }
    pub async fn recall(&mut self, db: &Database) -> Result<()> {
        let state = self.state.clone();
        let query = self.ray.query.clone();
        let secondary = self.assistant_query.clone();
        let lexical = self.embedding.is_none() || secondary.is_some();
        self.ray.items = db
            .read(move |c| local_candidates(c, &state, &query, secondary.as_deref(), lexical))
            .await?;
        Ok(())
    }
    pub fn recall_summary(&self, selected: &RecallXRay, cache: bool) -> String {
        format!(
            "召回候选 {} 条，入选 {} 条，缓存{}",
            self.ray.items.len(),
            selected
                .items
                .iter()
                .filter(|i| i.included && i.kind != "bridge")
                .count(),
            if cache { "命中" } else { "未命中" }
        )
    }
    pub fn director_evidence(&self, ranked: &RecallXRay) -> Vec<String> {
        // Include recent beliefs and state even when the player only says "继续".
        let mut seen = HashSet::new();
        ranked
            .items
            .iter()
            .chain(self.ray.items.iter().rev())
            .filter(|i| {
                !matches!(i.kind.as_str(), "tracker" | "clock" | "thread") && seen.insert(&i.id)
            })
            .take(16)
            .map(|i| i.text.chars().take(280).collect())
            .collect()
    }
    pub fn director_memory_candidates(&self, ranked: &RecallXRay) -> Vec<(String, String, String)> {
        // Ranking is already descending. Reserve the last four slots for visible evidence.
        let evidence = ranked
            .items
            .iter()
            .filter(|item| item.kind == "thread")
            .filter_map(|item| {
                self.state
                    .threads
                    .iter()
                    .find(|t| t.id == item.id && t.status == ThreadStatus::Open)
            })
            .take(2)
            .flat_map(|t| &t.evidence_claim_ids)
            .filter_map(|id| {
                self.ray
                    .items
                    .iter()
                    .find(|item| item.id == *id && ordinary_memory(item))
            });
        let mut ordinary = ranked
            .items
            .iter()
            .chain(self.ray.items.iter().rev())
            .filter(|item| ordinary_memory(item));
        let mut seen = HashSet::new();
        let mut candidates: Vec<_> = ordinary
            .by_ref()
            .filter(|item| seen.insert(&item.id))
            .take(24)
            .collect();
        candidates.extend(
            evidence
                .chain(ordinary)
                .filter(|item| seen.insert(&item.id))
                .take(4),
        );
        candidates
            .into_iter()
            .enumerate()
            .map(|(i, item)| {
                (
                    format!("m{}", i + 1),
                    item.id.clone(),
                    item.text.chars().take(180).collect(),
                )
            })
            .collect()
    }

    pub fn curate_recall(&self, mut ray: RecallXRay, keep_claim_ids: &[String]) -> RecallXRay {
        let (fixed, mut ordinary): (Vec<_>, Vec<_>) = ray
            .items
            .into_iter()
            .partition(|item| !ordinary_memory(item));
        ray.items = fixed;
        let mut kept = HashSet::new();
        for id in keep_claim_ids {
            if kept.contains(id) {
                continue;
            }
            let mut item = if let Some(i) = ordinary.iter().position(|v| v.id == *id) {
                ordinary.remove(i)
            } else if let Some(v) = self
                .ray
                .items
                .iter()
                .find(|v| v.id == *id && ordinary_memory(v))
            {
                v.clone()
            } else {
                continue;
            };
            item.included = true;
            if !item.sources.iter().any(|source| source == "director") {
                item.sources.push("director".into());
            }
            ray.items.push(item);
            kept.insert(id);
            if kept.len() == CURATED_LIMIT {
                break;
            }
        }
        for item in &mut ordinary {
            item.included = false;
        }
        ray.items.extend(ordinary);
        ray
    }

    pub fn lookup(&self, query: &str) -> Vec<&RecallItem> {
        let words = storage::search::terms(query);
        let mut matches: Vec<_> = self
            .ray
            .items
            .iter()
            .filter(|v| words.split_whitespace().any(|w| v.text.contains(w)))
            .collect();
        matches.sort_by(|a, b| b.score.total_cmp(&a.score));
        matches.truncate(12);
        matches
    }
    pub fn assemble(
        &self,
        ray: RecallXRay,
        instructions: &str,
        brief: &str,
    ) -> (Vec<Message>, RecallXRay) {
        self.assemble_with(
            ray,
            instructions,
            brief,
            &hooks::Contributions::default(),
            "",
            false,
        )
    }
    pub fn assemble_with(
        &self,
        mut ray: RecallXRay,
        instructions: &str,
        brief: &str,
        contributions: &hooks::Contributions,
        director_tail: &str,
        curated: bool,
    ) -> (Vec<Message>, RecallXRay) {
        let mut messages = self.messages.clone();
        let mut system = messages.remove(0);
        system.cache_control = true;
        if !contributions.prefix.is_empty() {
            if !system.content.ends_with('\n') {
                system.content.push('\n');
            }
            system.content.push_str(&contributions.prefix);
        }
        let mut last = messages.pop();
        let cost = |m: &Message| m.content.chars().count() + 4;
        let mut remaining =
            (ray.budget as usize).saturating_sub(cost(&system) + last.as_ref().map_or(0, cost));
        let mut scene = String::from("<scene_context>\n");
        if !instructions.is_empty() {
            scene.push_str(instructions);
            scene.push('\n');
        }
        if !brief.trim().is_empty() {
            scene.push_str(brief);
            scene.push('\n');
        }
        let end = "</scene_context>\n";
        let inline = last.as_ref().is_some_and(|m| m.role == "user");
        let overhead = scene.chars().count()
            + director_tail.chars().count()
            + end.len()
            + if inline { 0 } else { 4 };
        // The caller has already checked the fixed direction and tool instructions.
        let fits = !director_tail.is_empty()
            || !brief.is_empty()
            || !instructions.is_empty()
            || overhead <= remaining;
        if fits {
            remaining = remaining.saturating_sub(overhead);
            if !contributions.tail.is_empty() && remaining >= 2 {
                let take = contributions.tail.chars().take(remaining - 1).count();
                scene.extend(contributions.tail.chars().take(take));
                remaining -= take;
                if !scene.ends_with('\n') {
                    scene.push('\n');
                    remaining -= 1;
                }
            }
        }
        // Reserve recent dialogue before optional memories. Reclaim spare room
        // for complete entries after the fixed-stride cut.
        let reserve: usize = messages.iter().rev().take(3).map(cost).sum();
        let mut selected = Selection::default();
        let mut deferred = vec![];
        let mut items = std::mem::take(&mut ray.items);
        let mut rejected = vec![];
        let groups = if curated {
            // Only the director's ordered picks compete for space. Rebundling
            // events here would restore unselected prerequisites and states.
            let end = items.partition_point(|v| !ordinary_memory(v) || v.included);
            rejected = items.split_off(end);
            items.into_iter().map(|item| vec![item]).collect()
        } else {
            bundles(&self.state, items)
        };
        if fits {
            for group in groups {
                if !selected.take(&group, &mut remaining, reserve) {
                    deferred.push(group);
                }
            }
        }
        let truncates = self.turns.len() > messages.len() + usize::from(last.is_some())
            || messages.iter().map(cost).sum::<usize>() > remaining;
        let bridge_reserve = if fits && truncates && !self.turns.is_empty() {
            (remaining / 5).min(520)
        } else {
            0
        };
        remaining -= bridge_reserve;
        let mut kept = 0;
        for m in messages.iter().rev() {
            if cost(m) > remaining {
                break;
            }
            remaining -= cost(m);
            kept += 1;
        }
        let omitted = self
            .history_len
            .saturating_sub(kept + usize::from(last.is_some()));
        let align = omitted.next_multiple_of(8) - omitted;
        if kept >= align + 3 {
            for m in &messages[messages.len() - kept..][..align] {
                remaining += cost(m);
            }
            kept -= align;
        }
        messages.drain(..messages.len() - kept);
        // Reuse the same absolute checkpoint for a full stride, including
        // when a provider serializes the marker as part of its wire message.
        if !messages.is_empty() {
            let historic = self.history_len.saturating_sub(usize::from(last.is_some()));
            let anchor = messages.len().saturating_sub(historic % 8 + 1);
            messages[anchor].cache_control = true;
        }
        remaining += bridge_reserve;
        let cut = self
            .turns
            .len()
            .saturating_sub(kept + usize::from(last.is_some()));
        ray.sent_node_ids = self.turns[cut..].iter().map(|v| v.id.clone()).collect();
        ray.memory_budget = (remaining + selected.used) as u32;
        if fits {
            let hot = bridge(
                &self.turns[..cut],
                &self.state,
                &mut remaining,
                &mut ray,
                &mut selected,
            );
            let mut omitted = vec![];
            for group in deferred {
                if !ray.items.iter().any(|v| v.id == group[0].id)
                    && !selected.take(&group, &mut remaining, 0)
                    && omitted.len() < 12
                {
                    let mut v = group[0].clone();
                    v.included = false;
                    v.reason = "超出记忆预算或候选上限".into();
                    omitted.push(v);
                }
            }
            ray.selected_edge_ids = self
                .state
                .edges
                .iter()
                .filter(|e| {
                    selected.ids.contains(&e.from_claim_id) && selected.ids.contains(&e.to_claim_id)
                })
                .map(|e| e.id.clone())
                .collect();
            for item in &selected.items {
                scene.push_str(&item.text);
                scene.push('\n');
            }
            scene.push_str(&hot);
            ray.items.extend(selected.items);
            ray.items.extend(
                omitted
                    .into_iter()
                    .chain(rejected.into_iter().map(|mut item| {
                        item.reason = "导演未选中".into();
                        item
                    }))
                    .filter(|v| !selected.ids.contains(&v.id))
                    .take(12),
            );
            scene.push_str(director_tail);
            scene.push_str(end);
            if let Some(m) = last.as_mut().filter(|m| m.role == "user") {
                m.content.insert_str(0, &scene);
            } else {
                messages.extend(last.take());
                last = Some(Message::text("user", scene));
            }
        }
        ray.memory_used = ray.memory_budget - remaining as u32;
        ray.used = ray.budget - remaining as u32;
        messages.insert(0, system);
        messages.extend(last);
        (messages, ray)
    }
}
fn rank_vectors(items: &mut [RecallItem], saved: &HashMap<String, Vec<f32>>, query: &[f32]) {
    let mut scores: Vec<_> = items
        .iter()
        .enumerate()
        .filter_map(|(i, item)| {
            let v = saved.get(&item.id)?;
            let score = cosine(query, v);
            (score > 0.).then_some((i, score))
        })
        .collect();
    scores.sort_by(|a, b| b.1.total_cmp(&a.1));
    fuse(items, scores.into_iter().map(|(i, _)| i), "embedding");
}
impl Engine {
    pub(super) async fn secret(&self, key: &Option<String>) -> Result<Option<String>> {
        let Some(key) = key.clone() else {
            return Ok(None);
        };
        let store = self.secrets.clone();
        tokio::task::spawn_blocking(move || store.get(&key))
            .await
            .map_err(|_| secret_error())?
            .map(Some)
    }
    async fn backfill(
        &self,
        p: &LlmProfile,
        model: &str,
        missing: &[(String, String)],
        task: &Task,
    ) -> Result<()> {
        let secret = self.secret(&p.secret_ref).await?;
        for chunk in missing.chunks(32) {
            if !self
                .db
                .read({
                    let id = p.id.clone();
                    move |c| {
                        let recall: RecallSettings = providers::settings(c, "recall")?;
                        let app: AppSettings = providers::settings(c, "app")?;
                        Ok(recall.enable_embedding
                            && app.model_bindings.get(model_slot::EMBEDDING) == Some(&id))
                    }
                })
                .await?
            {
                break;
            }
            let docs: Vec<_> = chunk.iter().map(|(_, v)| v.clone()).collect();
            let vectors = ai::embedding::embed(p, secret.clone(), &docs).await?;
            let updates: Vec<_> = chunk
                .iter()
                .map(|(id, _)| id.clone())
                .zip(vectors)
                .collect();
            let model = model.to_string();
            task.write(move |c| {
                for (id, v) in updates {
                    cognition::put_vector(c, &id, &model, &v)?;
                }
                Ok(())
            })
            .await?;
        }
        Ok(())
    }
    async fn vectors(
        &self,
        p: &LlmProfile,
        plan: &Plan,
        items: &mut [RecallItem],
        task: &Task,
        read_only: bool,
    ) -> Result<bool> {
        let model = serde_json::to_string(&(&p.base_url, &p.model))?;
        let lookup = model.clone();
        let claims = &plan.state.claims;
        let keys = claims
            .iter()
            .filter(|c| !c.predicate.starts_with("tracker:"))
            .map(|c| c.id.clone())
            .collect::<Vec<_>>();
        let saved = self
            .db
            .read(move |c| cognition::cached_vectors(c, &keys, &lookup))
            .await?;
        let subjects: HashMap<_, _> = plan
            .state
            .entities
            .iter()
            .map(|e| (&e.id, &e.name))
            .collect();
        let missing: Vec<_> = claims
            .iter()
            .filter(|c| !c.predicate.starts_with("tracker:") && !saved.contains_key(&c.id))
            .map(|c| {
                (
                    c.id.clone(),
                    format!(
                        "{} · {}：{}",
                        subjects[&c.subject_entity_id], c.predicate, c.value
                    ),
                )
            })
            .collect();
        let complete = missing.is_empty();
        if !missing.is_empty()
            && !read_only
            && let Ok(guard) = self.recall.backfill.clone().try_lock_owned()
        {
            let engine = self.clone();
            let profile = p.clone();
            let background = task.clone();
            let model = model.clone();
            tokio::spawn(async move {
                let _guard = guard;
                let trace = engine.trace(Category::Cognition, id());
                tokio::select! {
                    _=background.cancel.cancelled()=>{},
                    _=trace.run("向量回填",engine.backfill(&profile,&model,&missing,&background))=>{}
                }
            });
        }
        if !saved.is_empty() {
            let query = ai::embedding::embed(
                p,
                self.secret(&p.secret_ref).await?,
                std::slice::from_ref(&plan.ray.query),
            )
            .await?;
            rank_vectors(items, &saved, &query[0]);
        }
        Ok(complete)
    }
    pub(super) async fn ranked(
        &self,
        plan: &Plan,
        task: &Task,
        read_only: bool,
        trace: &Trace,
    ) -> Result<(RecallXRay, bool)> {
        if plan.ray.items.is_empty() {
            return Ok((plan.ray.clone(), false));
        }
        let key = serde_json::to_string(&(
            &plan.ray,
            &plan.embedding,
            &plan.rerank,
            &plan.state.head_commit_id,
            &plan.state.edges,
            plan.state
                .claims
                .iter()
                .map(|c| (&c.id, c.confirmed, c.evidence_stale, c.salience))
                .collect::<Vec<_>>(),
        ))?;
        if let Some((_, ray)) = self
            .recall
            .ranked
            .lock()
            .await
            .iter()
            .find(|(k, _)| k == &key)
        {
            return Ok((ray.clone(), true));
        }
        let mut ray = plan.ray.clone();
        ray.items.reverse();
        let mut complete = true;
        if !ray.query.is_empty() {
            if let Some(p) = &plan.embedding {
                complete = match self.vectors(p, plan, &mut ray.items, task, read_only).await {
                    Ok(complete) => complete,
                    Err(e) if e.code.starts_with("storage.") => {
                        trace.record(
                            DevLogLevel::Warn,
                            "向量读取失败，跳过召回",
                            Some(&e.to_string()),
                        );
                        ray.items.clear();
                        return Ok((ray, false));
                    }
                    Err(e) => {
                        trace.record(
                            DevLogLevel::Warn,
                            &format!("向量召回不可用，已回退词法检索 · {e}"),
                            e.details.as_deref(),
                        );
                        false
                    }
                };
                if !complete && plan.assistant_query.is_none() {
                    bigram_rank(&mut ray.items, &ray.query);
                }
            }
            spread(&plan.state, &mut ray);
            ray.items.retain(|v| v.score > 0.);
            ray.items.sort_by(|a, b| b.score.total_cmp(&a.score));
            if let Some(p) = &plan.rerank {
                let n = ray.items.len().min(64);
                let shortlist = &mut ray.items[..n];
                let docs: Vec<_> = shortlist.iter().map(|v| v.text.clone()).collect();
                let ranking = async {
                    let key = self.secret(&p.secret_ref).await?;
                    ai::rerank::rerank(p, key, &ray.query, &docs).await
                }
                .await;
                match ranking {
                    Ok(scores) => {
                        for (item, score) in shortlist.iter_mut().zip(scores) {
                            item.score += 0.05 * score.clamp(-1., 1.);
                            item.sources.push("rerank".into());
                        }
                    }
                    Err(e) => {
                        trace.record(
                            DevLogLevel::Warn,
                            &format!("精排不可用，已保留原排序 · {e}"),
                            e.details.as_deref(),
                        );
                        complete = false;
                    }
                }
            }
        }
        finalize(&plan.state, &mut ray);
        if complete {
            let mut cache = self.recall.ranked.lock().await;
            task.current()?;
            cache.push_front((key, ray.clone()));
            cache.truncate(8);
        }
        Ok((ray, false))
    }
    pub(super) async fn star_map(
        &self,
        sid: String,
        view: Perspective,
        max_depth: Option<u32>,
        viewer_entity_id: Option<String>,
    ) -> Result<StarMap> {
        let lens = viewer_entity_id.filter(|_| view == Perspective::Director);
        let last = self.recall.generation(&sid).await;
        self.db
            .read(move |c| {
                let s = story::get(c, &sid)?;
                let head = projection::head_at_depth(c, &s, max_depth)?;
                let (state, hidden) = projection::with_hidden(c, &s, view, &head)?;
                if let Some(g) = last
                    && g.key
                        == generation_key(
                            &s,
                            &state.head_commit_id,
                            story::edit_version(c, &s)?,
                            view,
                        )
                {
                    return projection::graph(c, state, g.window, lens.as_deref());
                }
                // A map must remain a local read, even when remote ranking is enabled.
                let p = providers::pick_optional(c, "llm", None)?.unwrap_or_default();
                let state = Arc::new(state);
                let window = match prepare_projected(
                    c,
                    &s,
                    &p,
                    view,
                    String::new(),
                    (state.clone(), hidden),
                    story::PromptInput::None,
                ) {
                    Ok(plan) => {
                        let mut ray = plan.ray.clone();
                        ray.items = local_candidates(
                            c,
                            &state,
                            &ray.query,
                            plan.assistant_query.as_deref(),
                            true,
                        )?;
                        spread(&state, &mut ray);
                        finalize(&state, &mut ray);
                        plan.window(&plan.assemble(ray, "", &plan.style_tail).1)
                    }
                    Err(e) if e.0.code == "model.context" => projection::Window::default(),
                    Err(e) => return Err(e),
                };
                projection::graph(c, Arc::unwrap_or_clone(state), window, lens.as_deref())
            })
            .await
    }
    pub(super) async fn xray(
        &self,
        sid: String,
        text: String,
        view: Perspective,
        profile_id: Option<String>,
    ) -> Result<RecallXRay> {
        let task = self.task().await;
        let trace = self.trace(Category::Cognition, id());
        let last = if text.trim().is_empty() {
            self.recall.generation(&sid).await
        } else {
            None
        };
        let plan = self
            .db
            .read(move |c| {
                let s = story::get(c, &sid)?;
                let head = story::head(c, &s)?;
                if let Some(g) = last
                    && g.key == generation_key(&s, &head, story::edit_version(c, &s)?, view)
                {
                    return Ok(Err(g.ray));
                }
                let p =
                    providers::pick_optional(c, "llm", profile_id.as_deref())?.unwrap_or_default();
                Ok(Ok(prepare(
                    c,
                    &s,
                    &p,
                    view,
                    text,
                    &head,
                    story::PromptInput::None,
                )?))
            })
            .await?;
        let mut plan = match plan {
            Ok(p) => p,
            Err(ray) => return Ok(ray),
        };
        plan.recall(&self.db).await?;
        let (ranked, cache) = tokio::select! {
            biased;
            _ = task.cancel.cancelled() => return Err(ai::cancelled()),
            result = trace.scope(self.ranked(&plan, &task, false, &trace)) => result?,
        };
        let selected = plan.assemble(ranked, "", &plan.style_tail).1;
        trace.info(&plan.recall_summary(&selected, cache));
        Ok(selected)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_short_player_input_can_add_one_assistant_only_hit() {
        let mut messages = [
            Message::text("assistant", format!("旁白：{}木箱和钥匙", "旧".repeat(200))),
            Message::text("user", "小舟：  看 木箱  "),
        ];
        let (primary, tail) = recall_queries(&messages, String::new());
        let tail = tail.unwrap();
        assert_eq!(tail.chars().count(), 160);
        let mut items: Vec<_> = ["木箱", "钥匙位置", "钥匙归属", "无关"]
            .into_iter()
            .map(|text| RecallItem {
                text: text.into(),
                ..Default::default()
            })
            .collect();
        let mut secondary = items.clone();
        bigram_rank(&mut items, &primary);
        bigram_rank(&mut secondary, &tail);
        supplement(&mut items, secondary);
        items.sort_by(|a, b| b.score.total_cmp(&a.score));
        limit_supplement(&mut items);
        assert_eq!(items[0].text, "木箱");
        assert_eq!(items.len(), 3);
        assert_eq!(items[1].sources, [ASSISTANT_TAIL]);
        assert_eq!(items[2].text, "无关");
        assert_eq!(
            recall_queries(&messages, "继续".into()),
            ("继续".into(), None)
        );
        messages[1].content = "小舟：一二三四五六七八九十甲乙".into();
        assert_eq!(
            recall_queries(&messages, String::new()),
            ("一二三四五六七八九十甲乙".into(), None)
        );
    }

    #[test]
    fn rrf_combines_alias_and_bm25_and_prefers_cooccurrence() {
        let mut state = WorldState::default();
        for name in ["林青", "小舟"] {
            state.entities.push(Entity {
                id: name.into(),
                name: name.into(),
                aliases: if name == "林青" {
                    vec!["青姐".into()]
                } else {
                    vec![]
                },
                ..Default::default()
            });
        }
        for value in ["小舟接过木箱", "站在桥上"] {
            state.claims.push(Claim {
                id: value.into(),
                value: value.into(),
                subject_entity_id: "林青".into(),
                ..Default::default()
            });
        }
        let items = candidates(
            &state,
            "青姐与小舟",
            vec!["站在桥上".into(), "小舟接过木箱".into()],
        );
        assert_eq!(items[1].score, 1. / 61. + 1. / 62.);
        let items = candidates(&state, "青姐与小舟", vec![]);
        assert_eq!(items[1].score, 1. / 61.);
        assert_eq!(items[2].score, 1. / 62.);
    }

    #[test]
    fn rare_bigrams_and_exact_cosine_reach_past_96() {
        let mut rows: Vec<_> = (0..180)
            .map(|i| RecallItem {
                id: i.to_string(),
                text: "江南".into(),
                ..Default::default()
            })
            .collect();
        rows[179].text = "螭吻".into();
        bigram_rank(&mut rows, "江南螭吻");
        assert!(rows[179].score > rows[0].score);
        let vectors = HashMap::from([
            ("0".into(), vec![0., 2.]),
            ("179".into(), vec![1., 0.]),
            ("hidden".into(), vec![1., 0.]),
        ]);
        rank_vectors(&mut rows, &vectors, &[1., 0.]);
        assert_eq!(rows[179].score, 2. / 61.);
        assert!(rows[179].sources.contains(&"embedding".to_string()));
    }

    #[test]
    fn window_anchors_and_wire_prefix_are_stable_with_a_moving_clock() {
        let assemble = |n: usize| {
            let mut messages = vec![Message::text("system", "静态")];
            messages.extend((0..n).map(|i| {
                Message::text(
                    if i % 2 == 0 { "user" } else { "assistant" },
                    format!("{i:04}"),
                )
            }));
            let plan = Plan {
                agent_tools: false,
                director: None,
                messages,
                history_len: n,
                style_tail: String::new(),
                assistant_query: None,
                hidden: Default::default(),
                state: Default::default(),
                turns: vec![],
                input_node_id: None,
                viewer: None,
                player: String::new(),
                skills: vec![],
                servers: vec![],
                search: None,
                embedding: None,
                rerank: None,
                ray: RecallXRay {
                    budget: 212,
                    items: vec![RecallItem {
                        text: format!("时钟{n}"),
                        score: 10.,
                        ..Default::default()
                    }],
                    ..Default::default()
                },
            };
            let contributions = hooks::Contributions {
                prefix: "固定贡献\n".into(),
                tail: format!("动态贡献{n}\n"),
            };
            let (contributed, _) = plan.assemble_with(
                plan.ray.clone(),
                "工具规范",
                "导向",
                &contributions,
                "",
                false,
            );
            assert!(contributed[0].cache_control);
            assert_eq!(contributed[0].content, "静态\n固定贡献\n");
            assert!(
                contributed
                    .last()
                    .unwrap()
                    .content
                    .contains(&contributions.tail)
            );
            let (messages, ray) = plan.assemble(plan.ray.clone(), "工具规范", "导向");
            assert!(ray.used <= ray.budget);
            assert!(messages[0].cache_control);
            assert_eq!(messages.iter().filter(|m| m.cache_control).count(), 2);
            assert_eq!(messages[1].content.parse::<usize>().unwrap() % 8, 0);
            messages
        };
        let a = assemble(33);
        let b = assemble(35);
        let next = assemble(37);
        assert_eq!(
            next[1].content.parse::<usize>().unwrap(),
            b[1].content.parse::<usize>().unwrap() + 8
        );
        let prefix = |m: &[Message]| {
            serde_json::to_vec(&m.iter().map(|v| (v, v.cache_control)).collect::<Vec<_>>()).unwrap()
        };
        assert_eq!(prefix(&a[..a.len() - 1]), prefix(&b[..a.len() - 1]));
    }
}
