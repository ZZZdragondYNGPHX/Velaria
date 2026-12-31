use super::*;
use serde_json::Value;
use std::collections::{HashMap, HashSet};

tags!(TrackerKind {
    Bar,
    Counter,
    Text,
    Bool,
    Enum,
    List
});
tags!(SearchKind {
    Tavily,
    Searxng,
    Serper
});
tags!(Transport {
    Stdio,
    StreamableHttp
});
tags!(Via {
    Witnessed,
    Heard,
    Told,
    Inferred
});
tags!(Attitude {
    Unknown,
    Accepts,
    Doubts,
    Rejects
});
tags!(Perspective {
    Player,
    Public,
    Actor,
    Director
});
tags!(ClaimAction {
    Confirm,
    Retract,
    Forget
});
tags!(ThreadStatus {
    Open,
    Resolved,
    Dormant,
    Abandoned
});

record!(Skill {
    group: Option<String>,
    id: String,
    name: String,
    trigger_hint: String,
    instructions: String,
    enabled: bool,
    deleted_at: Option<i64>
});
record!(SearchProfile {
    id: String,
    name: String,
    provider_kind: SearchKind,
    base_url: String,
    secret_ref: Option<String>,
    enabled: bool,
    is_default: bool,
    created_at: i64,
    updated_at: i64
});
record!(McpServer {
    id: String,
    name: String,
    transport: Transport,
    command: String,
    args: Vec<String>,
    url: String,
    enabled: bool,
    secret_ref: Option<String>,
    created_at: i64,
    updated_at: i64
});
fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct TrackerDef {
    pub key: String,
    pub label: String,
    pub kind: TrackerKind,
    pub min: Option<i64>,
    pub max: Option<i64>,
    pub initial_value: Value,
    pub unit: String,
    pub show_in_hud: bool,
    #[serde(default)]
    pub options: Vec<String>,
    #[serde(default)]
    pub max_step: Option<f64>,
    #[serde(default = "default_true")]
    pub inject_in_prompt: bool,
}
impl Default for TrackerDef {
    fn default() -> Self {
        Self {
            key: String::new(),
            label: String::new(),
            kind: Default::default(),
            min: None,
            max: None,
            initial_value: Value::Null,
            unit: String::new(),
            show_in_hud: false,
            options: vec![],
            max_step: None,
            inject_in_prompt: true,
        }
    }
}
record!(TrackerState {
    definition: TrackerDef,
    value: Value
});
record!(DiceRoll {
    expression: String,
    rolls: Vec<i64>,
    alternative: Vec<i64>,
    mode: String,
    total: i64,
    dc: Option<i64>,
    outcome: Option<String>
});
record!(ToolTrace {
    name: String,
    summary: String
});
tags!(DirectorMode {
    Director,
    Stagehand,
    Gentle,
    Arc
});
tags!(ClockKind {
    ObjectiveDeadline,
    EventPressure
});
tags!(ArcStage {
    Opening,
    Core,
    Development,
    Closing
});
record!(StoryCue {
    id: String, title: String, opening: String, core: String, development: String,
    closing: String, is_crisis: bool, estimated_turns: u8, premise_hash: String, seed_id: Option<String>
});
record!(ActiveArc {
    cue: StoryCue,
    stage: ArcStage,
    turns_elapsed: u8,
    max_turns: u8,
    close_token: String
});
record!(DirectedTrack {
    title: String, steps: Vec<String>, current_step: u8, detour_turns: u8, from_omniscient: bool
});
record!(DirectorBackstage {
    cue_box: Vec<StoryCue>, active_arc: Option<ActiveArc>, directed: Option<DirectedTrack>,
    recent_seed_ids: Vec<String>, recent_arc_titles: Vec<String>, omniscient_arc_titles: Vec<String>, turns_since_plan: u8,
    high_tension_streak: u8, source_commit_id: String
});
record!(DirectorChatTurn {
    role: String,
    content: String
});
record!(DirectedProposal { title: String, steps: Vec<String> });
record!(DirectorConferResult { reply: String, proposal: Option<DirectedProposal> });
record!(DirectorStateView {
    backstage: DirectorBackstage, clock_threads: Vec<Thread>, backstage_running: bool,
    backstage_error: Option<String>
});
tags!(StageBeat {
    LiveScene,
    Turn,
    Decelerate,
    ClimaxYield,
    Adjudicate
});
record!(DirectorNote {
    id: String,
    text: String,
    enabled: bool
});
record!(AvoidanceAnchor {
    id: String,
    depth: i64,
    reason: String,
    summary: String,
    ttl_turns: u32,
    turns_elapsed: u32
});
record!(SettledTrackerKey {
    subject_entity_id: String,
    key: String
});
record!(DirectorBrief {
    from_omniscient: bool,
    beat: StageBeat,
    scene_anchor: String,
    dramatic_focus: String,
    adjudication: String,
    risk_guards: Vec<String>,
    preloaded_skills: Vec<String>,
    tracker_summary: Vec<String>,
    used_model: Option<String>,
    elapsed_ms: u64,
    degraded: bool
});
record!(DirectorBriefPatch {
    beat: Option<StageBeat>,
    dramatic_focus: Option<String>,
    adjudication: Option<String>,
    risk_guards: Option<Vec<String>>
});
record!(DirectorPreviewResult {
    preview_id: String,
    brief: DirectorBrief,
    dice: Vec<DiceRoll>,
    tools: Vec<ToolTrace>,
    pending_trackers: Vec<String>,
    matched_skills: Vec<String>
});
record!(PassageCard {
    id: String, plugin_id: Option<String>, title: String, badge: String, body: String, collapsed: bool
});
record!(NodeMeta {
    chronicle_status: Option<String>,
    chronicle_error: Option<String>,
    cards: Vec<PassageCard>,
    finish_reason: Option<FinishReason>,
    facts: u32,
    trackers: u32,
    threads: u32,
    dice: Vec<DiceRoll>,
    tools: Vec<ToolTrace>,
    director: Option<DirectorBrief>,
    settled_trackers: Vec<SettledTrackerKey>,
    suggestions: Vec<String>
});
record!(Entity {
    aliases: Vec<String>,
    depth: i64,
    id: String,
    name: String,
    kind: String,
    description: String,
    visibility: Visibility,
    character_id: Option<String>
});
tags!(ClaimKind { Fact, State, Event });
tags!(Modality {
    Fact,
    Claim,
    Belief,
    Plan
});
tags!(ParticipantRole {
    Actor,
    Target,
    Witness,
    Mentioned
});
tags!(EdgeKind {
    Causes,
    Enables,
    Fulfills,
    Contradicts,
    Follows
});
record!(ClaimParticipant {
    entity_id: String,
    role: ParticipantRole
});
#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct ClaimEdge {
    pub id: String,
    pub from_claim_id: String,
    pub to_claim_id: String,
    pub kind: EdgeKind,
    pub weight: f64,
    pub depth: i64,
}
impl Default for ClaimEdge {
    fn default() -> Self {
        Self {
            id: String::new(),
            from_claim_id: String::new(),
            to_claim_id: String::new(),
            kind: Default::default(),
            weight: 1.,
            depth: 0,
        }
    }
}
#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct Claim {
    pub kind: ClaimKind,
    pub object_entity_id: Option<String>,
    pub participants: Vec<ClaimParticipant>,
    pub modality: Modality,
    pub sequence: i64,
    pub salience: f64,
    pub scene_tag: Option<String>,
    pub event_time_offset: Option<i64>,
    pub span_ids: Vec<String>,
    pub evidence_stale: bool,
    pub evidences: Vec<Evidence>,
    pub id: String,
    pub subject_entity_id: String,
    pub predicate: String,
    pub value: String,
    pub visibility: Visibility,
    pub confirmed: bool,
    pub depth: i64,
    pub elapsed_minutes: i64,
    pub relative_time: String,
    pub quote: String,
    pub evidence: Option<Evidence>,
}
impl Default for Claim {
    fn default() -> Self {
        Self {
            kind: Default::default(),
            object_entity_id: Default::default(),
            participants: Default::default(),
            modality: Default::default(),
            sequence: Default::default(),
            salience: 0.5,
            scene_tag: Default::default(),
            event_time_offset: Default::default(),
            span_ids: Default::default(),
            evidence_stale: Default::default(),
            evidences: Default::default(),
            id: Default::default(),
            subject_entity_id: Default::default(),
            predicate: Default::default(),
            value: Default::default(),
            visibility: Default::default(),
            confirmed: Default::default(),
            depth: Default::default(),
            elapsed_minutes: Default::default(),
            relative_time: Default::default(),
            quote: Default::default(),
            evidence: Default::default(),
        }
    }
}
impl Claim {
    pub fn entity_ids(&self) -> impl Iterator<Item = &String> {
        std::iter::once(&self.subject_entity_id)
            .chain(&self.object_entity_id)
            .chain(self.participants.iter().map(|p| &p.entity_id))
    }
    pub fn is_slot(&self) -> bool {
        self.kind != ClaimKind::Event
            && self.modality == Modality::Fact
            && single_slot(&self.predicate) == Some(true)
    }
}
record!(Evidence {
    node_id: String,
    start_char: u32,
    end_char: u32,
    quote: String
});
tags!(KnowledgeStatus {
    Unknown,
    Known,
    Believed,
    Misbelieved,
    Unaware,
    Conflicted
});
tags!(BeliefAction { Revise, Forget });

// A bare legacy entry is an observation. An explicit revision without a
// channel changes only the attitude, never the holder's access.
record!(KnowledgePatch {
    entity_id: String,
    claim_id: String,
    via: Option<Via>,
    source_entity_id: Option<String>,
    about_entity_id: Option<String>,
    action: Option<BeliefAction>,
    attitude: Attitude,
    believed_value: Option<String>,
    belief: Option<String>,
    sequence: i64,
    span_ids: Vec<String>,
    deceptive_claim: Option<String>
});

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct Knowledge {
    pub entity_id: String,
    pub claim_id: String,
    pub via: Via,
    pub attitude: Attitude,
    pub about_entity_id: Option<String>,
    pub source_entity_id: Option<String>,
    pub belief: Option<String>,
    pub status: KnowledgeStatus,
    pub sequence: i64,
    pub relay_broken: bool,
    pub evidence: Option<Evidence>,
    #[serde(skip)]
    pub observed_at: Option<i64>,
}
record!(EpistemicRift {
    entity_id: String,
    claim_id: String,
    kind: String,
    world_value: String,
    believed_value: Option<String>,
    summary: String
});

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct Thread {
    pub first_depth: i64,
    pub depth: i64,
    pub id: String,
    pub kind: String,
    pub title: String,
    pub summary: String,
    pub owner_entity_id: Option<String>,
    pub involved_entity_ids: Vec<String>,
    pub status: ThreadStatus,
    pub due_world_time: Option<i64>,
    pub deadline: Option<String>,
    pub trigger_condition: String,
    pub evidence_claim_ids: Vec<String>,
    pub visibility: Visibility,
    #[serde(default)]
    pub clock_kind: ClockKind,
    #[serde(default)]
    pub pressure: u32,
    #[serde(default = "default_pressure_max")]
    pub pressure_max: u32,
}

fn default_pressure_max() -> u32 {
    4
}
impl Default for Thread {
    fn default() -> Self {
        Self {
            first_depth: Default::default(),
            depth: Default::default(),
            id: Default::default(),
            kind: Default::default(),
            title: Default::default(),
            summary: Default::default(),
            owner_entity_id: Default::default(),
            involved_entity_ids: Default::default(),
            status: Default::default(),
            due_world_time: Default::default(),
            deadline: Default::default(),
            trigger_condition: Default::default(),
            evidence_claim_ids: Default::default(),
            visibility: Default::default(),
            clock_kind: ClockKind::default(),
            pressure: 0,
            pressure_max: default_pressure_max(),
        }
    }
}

impl Thread {
    pub fn ready(&self, elapsed: i64) -> bool {
        self.status == ThreadStatus::Open
            && match self.clock_kind {
                ClockKind::ObjectiveDeadline => self
                    .due_world_time
                    .is_some_and(|due| due.saturating_sub(elapsed) <= 60),
                ClockKind::EventPressure => self.pressure >= self.pressure_max,
            }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct ThreadPatch {
    pub id: String,
    pub kind: String,
    pub title: String,
    pub summary: String,
    pub owner_entity_id: Option<String>,
    pub involved_entity_ids: Vec<String>,
    pub status: ThreadStatus,
    pub due_world_time: Option<i64>,
    pub trigger_condition: String,
    pub evidence_claim_ids: Vec<String>,
    pub visibility: Visibility,
    pub clock_kind: Option<ClockKind>,
    pub pressure_delta: Option<u32>,
    pub pressure_max: Option<u32>,
    // Absolute progress comes only from the template or the authorized snapshot.
    #[serde(skip)]
    pub pressure: u32,
}

impl From<Thread> for ThreadPatch {
    fn from(t: Thread) -> Self {
        Self {
            id: t.id,
            kind: t.kind,
            title: t.title,
            summary: t.summary,
            owner_entity_id: t.owner_entity_id,
            involved_entity_ids: t.involved_entity_ids,
            status: t.status,
            due_world_time: t.due_world_time,
            trigger_condition: t.trigger_condition,
            evidence_claim_ids: t.evidence_claim_ids,
            visibility: t.visibility,
            clock_kind: Some(t.clock_kind),
            pressure: t.pressure,
            pressure_max: Some(t.pressure_max),
            pressure_delta: None,
        }
    }
}

record!(CognitivePatch {
    edges:Vec<ClaimEdge>,
    invalidate_edge_ids:Vec<String>,
    entities: Vec<Entity>,
    claims: Vec<Claim>,
    knowledge: Vec<KnowledgePatch>,
    threads: Vec<ThreadPatch>,
    advance_minutes: i64
});
impl CognitivePatch {
    pub fn is_empty(&self) -> bool {
        self.advance_minutes == 0
            && self.entities.is_empty()
            && self.claims.is_empty()
            && self.edges.is_empty()
            && self.invalidate_edge_ids.is_empty()
            && self.knowledge.is_empty()
            && self.threads.is_empty()
    }
}
record!(WorldState {
    edges:Vec<ClaimEdge>,
    head_commit_id: String,
    depth: i64,
    clock: WorldClockState,
    time: String,
    entities: Vec<Entity>,
    claims: Vec<Claim>,
    knowledge: Vec<Knowledge>,
    rifts: Vec<EpistemicRift>,
    threads: Vec<Thread>,
    trackers: Vec<TrackerState>,
    ui_bundle_asset_id: Option<String>
});
record!(RecallItem {
    kind:String, depth:i64, included:bool, reason:String,
    id: String,
    text: String,
    score: f64,
    sources: Vec<String>
});
record!(RecallXRay {
    mode:String, sent_node_ids:Vec<String>,bridge_node_ids:Vec<String>,selected_edge_ids:Vec<String>,memory_budget:u32,memory_used:u32,
    query: String,
    perspective: Perspective,
    items: Vec<RecallItem>,
    budget: u32,
    used: u32
});
record!(StarPoint {
    knowledge_status: Option<String>, rift_summary: Option<String>,
    kind:String, first_depth:i64, last_depth:i64,salience:f64,modality:Option<Modality>,zone:Option<String>,
    id: String,
    label: String,
    x: f64,
    y: f64
});
record!(StarEdge {
    id:String,kind:String,valid_from_depth:i64,invalid_at_depth:Option<i64>,weight:f64,
    source: String,
    target: String,
    relation: String
});
record!(StarMap {
    state: WorldState,
    points: Vec<StarPoint>,
    edges: Vec<StarEdge>
});

impl TrackerDef {
    /// Limit an automatic change against this subject's value at the start of the turn.
    pub fn limit_step(&self, value: Value, previous: Option<&str>) -> Option<Value> {
        let (Some(step), Some(next)) = (self.max_step, value.as_i64()) else {
            return Some(value);
        };
        let start: i64 = match previous {
            Some(raw) => serde_json::from_str(raw).ok()?,
            None => self.normalize(&self.initial_value)?.as_i64()?,
        };
        let limit = step.floor() as i64;
        Some(
            next.clamp(start.saturating_sub(limit), start.saturating_add(limit))
                .into(),
        )
    }
    pub fn normalize(&self, v: &Value) -> Option<Value> {
        let lo = self.min.unwrap_or(i64::MIN);
        let hi = self.max.unwrap_or(i64::MAX);
        if self.max_step.is_some_and(|n| !n.is_finite() || n < 0.)
            || lo > hi
            || self.key.trim().is_empty()
        {
            return None;
        }
        match self.kind {
            TrackerKind::Counter | TrackerKind::Bar => Some(v.as_i64()?.clamp(lo, hi).into()),
            TrackerKind::Bool if v.is_boolean() => Some(v.clone()),
            TrackerKind::Enum if self.options.iter().any(|s| v == s) => Some(v.clone()),
            TrackerKind::Text if v.is_string() => Some(v.clone()),
            TrackerKind::List if v.as_array()?.iter().all(Value::is_string) => Some(v.clone()),
            _ => None,
        }
    }
}
impl TrackerState {
    pub fn apply(&mut self, op: &str, value: &Value) -> Option<()> {
        let next = match op {
            "set" => value.clone(),
            "add" | "subtract" if self.value.is_i64() => {
                let a = self.value.as_i64()?;
                let b = value.as_i64()?;
                Value::from(if op == "add" {
                    a.saturating_add(b)
                } else {
                    a.saturating_sub(b)
                })
            }
            "add" | "remove" if value.is_string() => {
                let mut items = self.value.as_array()?.clone();
                if op == "add" {
                    items.push(value.clone())
                } else if let Some(i) = items.iter().position(|v| v == value) {
                    items.remove(i);
                }
                items.into()
            }
            _ => return None,
        };
        self.value = self.definition.normalize(&next)?;
        Some(())
    }
}

pub fn single_slot(predicate: &str) -> Option<bool> {
    match predicate {
        "location" | "health" | "holder" | "life" | "faction" => Some(true),
        "possession" | "relationship" | "promise" | "secret" | "custom" => Some(false),
        p if p
            .strip_prefix("tracker:")
            .is_some_and(|k| !k.trim().is_empty()) =>
        {
            Some(true)
        }
        _ => None,
    }
}

/// Replay in source order. A revision without an observation can change a
/// belief, but cannot establish a source for a subsequent relay.
#[derive(Default)]
pub struct Cognition {
    index: HashMap<(String, String, Option<String>), usize>,
    rows: Vec<Option<Knowledge>>,
    forgotten: HashMap<String, HashSet<String>>,
}

impl Cognition {
    pub fn from_state(state: &WorldState) -> Self {
        let mut result = Self::default();
        for k in &state.knowledge {
            result.index.insert(
                (
                    k.entity_id.clone(),
                    k.claim_id.clone(),
                    k.about_entity_id.clone(),
                ),
                result.rows.len(),
            );
            result.rows.push(Some(k.clone()));
        }
        result
    }

    pub fn apply(&mut self, k: &KnowledgePatch, depth: i64, evidence: Option<Evidence>) -> bool {
        let key = (
            k.entity_id.clone(),
            k.claim_id.clone(),
            k.about_entity_id.clone(),
        );
        if k.action == Some(BeliefAction::Forget) {
            if let Some(i) = self.index.remove(&key) {
                self.rows[i] = None;
            }
            self.forgotten
                .entry(k.entity_id.clone())
                .or_default()
                .insert(k.claim_id.clone());
            return false;
        }
        let broken = matches!(k.via, Some(Via::Told | Via::Heard))
            && k.source_entity_id.as_ref().is_none_or(|source| {
                self.index
                    .get(&(source.clone(), k.claim_id.clone(), None))
                    .and_then(|&i| self.rows[i].as_ref())
                    .is_none_or(|other| other.observed_at.is_none())
            });
        let i = *self.index.entry(key).or_insert_with(|| {
            self.rows.push(Some(Knowledge {
                entity_id: k.entity_id.clone(),
                claim_id: k.claim_id.clone(),
                about_entity_id: k.about_entity_id.clone(),
                via: Via::Inferred,
                ..Default::default()
            }));
            self.rows.len() - 1
        });
        let row = self.rows[i].as_mut().unwrap();
        // A failed relay neither erases a prior witness nor changes their attitude.
        if broken && row.observed_at.is_some() {
            return true;
        }
        if let Some(via) = k.via {
            if !broken && via != Via::Inferred {
                if row.about_entity_id.is_none()
                    && let Some(forgotten) = self.forgotten.get_mut(&k.entity_id)
                {
                    forgotten.remove(&k.claim_id);
                }
                row.observed_at = Some(depth);
            }
            row.relay_broken = broken;
            if row.via != Via::Witnessed || via == Via::Witnessed {
                row.via = via;
                row.source_entity_id.clone_from(&k.source_entity_id);
                row.evidence = evidence;
            }
        }
        row.attitude = k.attitude;
        row.belief = k.believed_value.clone().or_else(|| k.belief.clone());
        row.sequence = k.sequence;
        broken
    }

    /// An edit renames the proposition at this cut. The earlier transfers
    /// have already been validated at their own depths and must not be replayed.
    pub fn edit_claim(&mut self, old: &str, new: &str) {
        for (i, k) in self.rows.iter_mut().enumerate() {
            let Some(k) = k.as_mut().filter(|k| k.claim_id == old) else {
                continue;
            };
            self.index.remove(&(
                k.entity_id.clone(),
                k.claim_id.clone(),
                k.about_entity_id.clone(),
            ));
            k.claim_id = new.into();
            self.index.insert(
                (
                    k.entity_id.clone(),
                    k.claim_id.clone(),
                    k.about_entity_id.clone(),
                ),
                i,
            );
        }
        for ids in self.forgotten.values_mut() {
            if ids.remove(old) {
                ids.insert(new.into());
            }
        }
    }

    pub fn finish(self) -> (Vec<Knowledge>, HashMap<String, HashSet<String>>) {
        (self.rows.into_iter().flatten().collect(), self.forgotten)
    }
}

fn status(k: &Knowledge, claim: &Claim) -> KnowledgeStatus {
    if k.relay_broken {
        KnowledgeStatus::Unaware
    } else if matches!(k.attitude, Attitude::Doubts | Attitude::Rejects) {
        KnowledgeStatus::Conflicted
    } else if k.belief.as_ref().is_some_and(|v| v != &claim.value)
        && claim.modality == Modality::Fact
    {
        KnowledgeStatus::Misbelieved
    } else if k.observed_at.is_some() && k.via == Via::Witnessed && claim.modality == Modality::Fact
    {
        KnowledgeStatus::Known
    } else if k.attitude == Attitude::Accepts || k.belief.is_some() {
        KnowledgeStatus::Believed
    } else {
        KnowledgeStatus::Unknown
    }
}

impl WorldState {
    // Compare each character's last accessible slot with the objective slot
    // before discarding superseded claims. Only the director needs this pass.
    fn compare_views(
        &self,
        forgotten: &HashMap<String, HashSet<String>>,
        ordered: &[&Claim],
    ) -> Vec<EpistemicRift> {
        let mut out = vec![];
        let mut minds: HashMap<&str, HashMap<&str, &Knowledge>> = HashMap::new();
        for k in &self.knowledge {
            if k.about_entity_id.is_none() {
                minds
                    .entry(&k.entity_id)
                    .or_default()
                    .insert(&k.claim_id, k);
            }
        }
        let claims: HashMap<_, _> = self.claims.iter().map(|c| (&c.id, c)).collect();
        let mut statements: HashMap<_, Vec<&Claim>> = HashMap::new();
        for edge in &self.edges {
            if edge.kind == EdgeKind::Contradicts
                && let (Some(speech), Some(fact)) = (
                    claims.get(&edge.from_claim_id),
                    claims.get(&edge.to_claim_id),
                )
                && speech.modality == Modality::Claim
                && fact.visibility == Visibility::Secret
            {
                statements.entry(&fact.id).or_default().push(speech);
            }
        }
        let mut latest = HashMap::new();
        for &f in ordered {
            if f.is_slot() {
                latest.insert((&f.subject_entity_id, &f.predicate), &f.id);
            }
        }
        for e in &self.entities {
            let mind = minds.get(e.id.as_str());
            if !matches!(e.kind.as_str(), "character" | "player" | "person" | "other")
                && mind.is_none()
            {
                continue;
            }
            let mut slots = HashMap::new();
            for &f in ordered {
                if f.modality != Modality::Fact {
                    continue;
                }
                let k = mind.and_then(|m| m.get(f.id.as_str())).copied();
                let visible = (f.visibility == Visibility::Public
                    && !forgotten.get(&e.id).is_some_and(|set| set.contains(&f.id)))
                    || k.is_some_and(|k| k.observed_at.is_some());
                let key = (&f.subject_entity_id, &f.predicate);
                let belief = k.and_then(|k| k.belief.as_ref());
                if f.is_slot() && latest[&key] != &f.id {
                    if visible {
                        slots.insert(key, belief.unwrap_or(&f.value));
                    }
                    continue;
                }
                let speech = statements.get(&f.id).into_iter().flatten();
                let (kind, value) =
                    if visible && speech.clone().any(|s| s.subject_entity_id == e.id) {
                        ("concealment", Some(&f.value))
                    } else if k.is_some_and(|k| k.status == KnowledgeStatus::Misbelieved) {
                        ("misbelief", belief)
                    } else if !visible {
                        if let Some(accepted) = speech.rev().find(|s| {
                            mind.and_then(|m| m.get(s.id.as_str())).is_some_and(|k| {
                                k.attitude == Attitude::Accepts && k.observed_at.is_some()
                            })
                        }) {
                            ("misbelief", Some(&accepted.value))
                        } else if let Some(&v) = slots.get(&key) {
                            if v == &f.value {
                                continue;
                            }
                            ("stale_state", Some(v))
                        } else {
                            ("unaware_secret", None)
                        }
                    } else {
                        continue;
                    };
                let summary = match (kind, value) {
                    ("concealment", _) => format!("{}隐瞒了{}", e.name, f.value),
                    (_, Some(v)) => format!("客观：{} ｜ {}认为：{}", f.value, e.name, v),
                    _ => format!("客观：{} ｜ {}不知情", f.value, e.name),
                };
                out.push(EpistemicRift {
                    entity_id: e.id.clone(),
                    claim_id: f.id.clone(),
                    kind: kind.into(),
                    world_value: f.value.clone(),
                    believed_value: value.cloned(),
                    summary,
                });
            }
        }
        out
    }

    pub fn prompt_claims(&self) -> impl DoubleEndedIterator<Item = &Claim> {
        self.claims.iter().filter(|f| {
            f.predicate.strip_prefix("tracker:").is_none_or(|key| {
                self.trackers
                    .iter()
                    .any(|t| t.definition.inject_in_prompt && t.definition.key == key)
            })
        })
    }
    // Replay in ancestor order. A shared ancestor can have different successors
    // on multiple branches, so a single SQL successor pointer is never authority.
    pub fn project(
        &mut self,
        view: Perspective,
        viewer: Option<&str>,
        changes: &HashMap<String, ClaimAction>,
        replacing_depth: Option<i64>,
        forgotten: &HashMap<String, HashSet<String>>,
        referenced: &[KnowledgePatch],
    ) -> HashSet<String> {
        let director = view == Perspective::Director;
        self.entities
            .retain(|e| director || e.visibility == Visibility::Public || viewer == Some(&e.id));
        let entities: HashSet<_> = self.entities.iter().map(|e| &e.id).collect();
        self.knowledge.retain(|k| {
            (director || viewer == Some(&k.entity_id))
                && entities.contains(&k.entity_id)
                && k.about_entity_id
                    .as_ref()
                    .is_none_or(|id| entities.contains(id))
        });
        for k in &mut self.knowledge {
            if k.source_entity_id
                .as_ref()
                .is_some_and(|id| !entities.contains(id))
            {
                k.source_entity_id = None;
            }
        }
        let known: HashMap<_, _> = self
            .knowledge
            .iter()
            .filter(|k| k.about_entity_id.is_none() && k.observed_at.is_some())
            .map(|k| (&k.claim_id, k.via))
            .collect();
        let removed = viewer.and_then(|id| forgotten.get(id));
        let mut replaced = HashSet::new();
        self.claims.retain_mut(|c| {
            if matches!(
                changes.get(&c.id),
                Some(ClaimAction::Retract | ClaimAction::Forget)
            ) {
                return false;
            }
            if !c.entity_ids().all(|id| entities.contains(id))
                || (!director
                    && (removed.is_some_and(|set| set.contains(&c.id))
                        || (c.visibility == Visibility::Secret && !known.contains_key(&c.id))))
            {
                return false;
            }
            if !director
                && c.visibility == Visibility::Secret
                && known.get(&c.id) != Some(&Via::Witnessed)
            {
                c.evidences.clear();
                c.evidence = None;
                c.quote.clear();
                c.scene_tag = None;
                c.evidence_stale = false;
            }
            c.confirmed = changes.get(&c.id) == Some(&ClaimAction::Confirm);
            // Only an authorized proof can be unbound for re-extraction.
            // A hidden proof must still block the whole thread version.
            if replacing_depth == Some(c.depth)
                && !c.confirmed
                && (c.evidence.is_some() || c.evidence_stale)
            {
                replaced.insert(c.id.clone());
                return false;
            }
            c.relative_time = self.clock.relative(c.elapsed_minutes);
            true
        });
        // Keep the exported list in insertion order, but reduce slots at their
        // source turn. Stable ties follow the stored order within the turn.
        let mut ordered: Vec<_> = self.claims.iter().collect();
        ordered.sort_by_key(|c| (c.depth, c.sequence));
        let slots: HashMap<_, _> = ordered
            .iter()
            .filter(|c| c.is_slot())
            .map(|c| {
                (
                    (c.subject_entity_id.clone(), c.predicate.clone()),
                    c.id.clone(),
                )
            })
            .collect();
        let by_id: HashMap<_, _> = self.claims.iter().map(|f| (&f.id, f)).collect();
        for k in &mut self.knowledge {
            if let Some(f) = by_id.get(&k.claim_id) {
                k.status = status(k, f);
            }
        }
        if director && referenced.is_empty() {
            self.rifts = self.compare_views(forgotten, &ordered);
        } else {
            self.rifts.clear();
        }
        // Manual corrections can address a character's still-visible old slot.
        // Keep only the requested ancestor IDs for the writer, never for export.
        let requested: HashSet<_> = referenced.iter().map(|k| &k.claim_id).collect();
        self.claims.retain(|c| {
            !c.is_slot()
                || requested.contains(&c.id)
                || slots
                    .get(&(c.subject_entity_id.clone(), c.predicate.clone()))
                    .is_none_or(|id| *id == c.id)
        });
        let active: HashSet<_> = self.claims.iter().map(|c| &c.id).collect();
        self.knowledge.retain(|k| active.contains(&k.claim_id));
        self.edges
            .retain(|e| active.contains(&e.from_claim_id) && active.contains(&e.to_claim_id));
        let mut latest = BTreeMap::<String, Thread>::new();
        for mut t in self.threads.drain(..) {
            t.evidence_claim_ids.retain(|id| !replaced.contains(id));
            let audience = t.owner_entity_id.iter().chain(&t.involved_entity_ids);
            if !director
                && t.visibility == Visibility::Secret
                && !audience.clone().any(|id| Some(id.as_str()) == viewer)
            {
                continue;
            }
            if !audience.clone().all(|id| entities.contains(id))
                || !t.evidence_claim_ids.iter().all(|id| active.contains(id))
            {
                continue;
            }
            // Re-extract from the preceding version. Only confirmed proofs
            // survive a same-turn update, never its prose or pressure delta.
            if replacing_depth == Some(t.depth) {
                if let Some(previous) = latest.get_mut(&t.id) {
                    for id in t.evidence_claim_ids {
                        if !previous.evidence_claim_ids.contains(&id)
                            && self.claims.iter().any(|c| c.id == id && c.confirmed)
                        {
                            previous.evidence_claim_ids.push(id);
                        }
                    }
                }
                continue;
            }
            t.deadline = t.due_world_time.map(|at| self.clock.deadline(at));
            t.first_depth = latest.get(&t.id).map_or(t.depth, |old| old.first_depth);
            latest.insert(t.id.clone(), t);
        }
        self.threads = latest.into_values().collect();
        for tracker in &mut self.trackers {
            if let Some(c) = tracker_claim(&self.claims, &tracker.definition.key, viewer)
                && let Ok(v) = serde_json::from_str(&c.value)
                && let Some(v) = tracker.definition.normalize(&v)
            {
                tracker.value = v;
            }
        }
        replaced
    }
}

/// A key alone selects the viewer's own slot or a uniquely visible slot.
/// Other subjects remain individually addressable through their claims.
pub fn tracker_claim<'a>(
    claims: &'a [Claim],
    key: &str,
    viewer: Option<&str>,
) -> Option<&'a Claim> {
    let mut matching = claims
        .iter()
        .filter(|c| c.is_slot() && c.predicate.strip_prefix("tracker:") == Some(key));
    if let Some(own) = matching
        .clone()
        .find(|c| Some(c.subject_entity_id.as_str()) == viewer)
    {
        return Some(own);
    }
    let first = matching.next()?;
    matching.next().is_none().then_some(first)
}

pub struct Compilation {
    pub patch: CognitivePatch,
    pub clock: WorldClockState,
    pub historian: bool,
    pub statements: HashSet<String>,
}
/// Resolve local names and temporary claim keys against the authorized snapshot.
/// The caller supplies a unique batch ID, so compiling the same input is deterministic.
pub fn compile(
    state: &WorldState,
    extraction: Option<(&WorldState, &[SettledTrackerKey])>,
    mut patch: CognitivePatch,
    batch: &str,
) -> Result<Compilation, String> {
    let (extraction_state, settled) =
        extraction.map_or((None, &[][..]), |(state, keys)| (Some(state), keys));
    let mut clock = state.clock.clone();
    if patch.advance_minutes < 0 {
        return Err("时钟不能倒退。".into());
    }
    clock.elapsed_minutes = clock
        .elapsed_minutes
        .checked_add(patch.advance_minutes)
        .ok_or("时间溢出。")?;
    clock.display().ok_or("日期无效。")?;
    let mut registry = state.entities.clone();
    let mut keys = HashMap::new();
    let mut updates: Vec<Entity> = Vec::new();
    for (index, mut e) in patch.entities.into_iter().enumerate() {
        let reject = |reason: &str| format!("第 {} 条实体：{reason}", index + 1);
        e.name = e.name.trim().to_owned();
        if e.character_id.is_some() {
            return Err(reject("不能绑定角色。"));
        }
        let by_id = registry.iter().position(|v| v.id == e.id);
        let same_kind = |old: &Entity| {
            e.kind.is_empty()
                || old.kind == e.kind
                || matches!(
                    (old.kind.as_str(), e.kind.as_str()),
                    ("character", "person") | ("person", "character")
                )
        };
        let found = if let Some(i) = by_id {
            if !same_kind(&registry[i]) {
                return Err(reject("实体类型不一致。"));
            }
            Some(i)
        } else {
            if e.name.is_empty() {
                return Err(reject("缺少名称。"));
            }
            let mut found = None;
            for alias in [false, true] {
                let mut matches = registry.iter().enumerate().filter(|(_, v)| {
                    same_kind(v)
                        && if alias {
                            v.aliases.contains(&e.name)
                        } else {
                            v.name == e.name
                        }
                });
                if let Some((i, _)) = matches.next() {
                    if matches.next().is_some() {
                        return Err(reject("称呼有歧义，请使用实体 ID。"));
                    }
                    found = Some(i);
                    break;
                }
            }
            found
        };
        let key = std::mem::take(&mut e.id);
        let i = match found {
            Some(i) => i,
            None => {
                if e.kind.is_empty() {
                    e.kind = "other".into();
                }
                e.id = format!("{batch}:entity:{index}");
                registry.push(Entity {
                    description: String::new(),
                    aliases: vec![],
                    ..e.clone()
                });
                registry.len() - 1
            }
        };
        let existing = &mut registry[i];
        if existing.visibility == Visibility::Public && e.visibility == Visibility::Secret {
            return Err(reject("秘密描述不能追加到公开实体。"));
        }
        if !key.is_empty() && key != existing.id && keys.insert(key, existing.id.clone()).is_some()
        {
            return Err(reject("实体键重复。"));
        }
        let update = if let Some(u) = updates.iter_mut().find(|u| u.id == existing.id) {
            u
        } else {
            updates.push(Entity {
                description: String::new(),
                aliases: vec![],
                ..existing.clone()
            });
            updates.last_mut().unwrap()
        };
        for alias in e.aliases.iter().chain([&e.name]) {
            let alias = alias.trim();
            if !alias.is_empty()
                && alias != existing.name
                && !existing.aliases.iter().any(|a| a == alias)
            {
                existing.aliases.push(alias.into());
                update.aliases.push(alias.into());
            }
        }
        for line in e
            .description
            .lines()
            .map(str::trim)
            .filter(|line| !line.is_empty())
        {
            if !existing.description.lines().any(|l| l.trim() == line) {
                for text in [&mut existing.description, &mut update.description] {
                    if !text.is_empty() {
                        text.push('\n');
                    }
                    text.push_str(line);
                }
            }
        }
    }
    patch.entities = updates;
    let mut names = HashMap::new();
    let mut aliases = HashMap::new();
    let register = |table: &mut HashMap<String, Option<String>>, name: &str, id: &String| {
        let entry = table
            .entry(name.to_owned())
            .or_insert_with(|| Some(id.clone()));
        if entry.as_ref() != Some(id) {
            *entry = None;
        }
    };
    for e in &registry {
        keys.insert(e.id.clone(), e.id.clone());
        register(&mut names, &e.name, &e.id);
        for alias in &e.aliases {
            register(&mut aliases, alias, &e.id);
        }
    }
    let resolve = |key: &mut String| -> Result<(), &'static str> {
        let name = key.trim();
        *key = match keys.get(name) {
            Some(id) => id.clone(),
            None => names
                .get(name)
                .or_else(|| aliases.get(name))
                .ok_or("找不到实体。")?
                .clone()
                .ok_or("称呼有歧义，请使用实体 ID。")?,
        };
        Ok(())
    };
    let mut claims: HashMap<_, _> = state
        .claims
        .iter()
        .map(|c| (c.id.clone(), c.id.clone()))
        .collect();
    // The speaker witnesses their own statement. The listener observes
    // that statement only. The contradiction edge requires both endpoints.
    let mut speakers = vec![];
    let mut statements = HashSet::new();
    for (i, k) in patch.knowledge.iter_mut().enumerate() {
        if let Some(value) = k.deceptive_claim.take() {
            let source = k.source_entity_id.clone().ok_or("说辞需要明确的发言者。")?;
            if k.action == Some(BeliefAction::Forget) || k.about_entity_id.is_some() {
                return Err("说辞只能用于直接传递。".into());
            }
            let key = format!("{batch}:statement:{i}");
            statements.insert(key.clone());
            patch.claims.push(Claim {
                id: key.clone(),
                subject_entity_id: source.clone(),
                predicate: "custom".into(),
                modality: Modality::Claim,
                value,
                visibility: Visibility::Secret,
                span_ids: k.span_ids.clone(),
                sequence: k.sequence,
                ..Default::default()
            });
            speakers.push(KnowledgePatch {
                entity_id: source,
                claim_id: key.clone(),
                via: Some(Via::Witnessed),
                sequence: k.sequence,
                ..Default::default()
            });
            if !k.claim_id.is_empty() {
                patch.edges.push(ClaimEdge {
                    from_claim_id: key.clone(),
                    to_claim_id: k.claim_id.clone(),
                    kind: EdgeKind::Contradicts,
                    ..Default::default()
                });
            }
            k.claim_id = key;
            k.via = Some(Via::Told);
            k.believed_value = None;
            k.belief = None;
        }
    }
    speakers.append(&mut patch.knowledge);
    patch.knowledge = speakers;
    let mut locked = HashSet::new();
    patch.claims.sort_by_key(|c| c.sequence);
    for (index, c) in patch.claims.iter_mut().enumerate() {
        let reject = |reason: &str| format!("第 {} 条事实：{reason}", index + 1);
        resolve(&mut c.subject_entity_id).map_err(reject)?;
        // Resolve aliases first. Use the same filtering as confirmed slots so
        // dependent edges and knowledge never point at a discarded claim.
        let id = format!("{batch}:claim:{index}");
        if statements.remove(&c.id) {
            statements.insert(id.clone());
        }
        if !c.id.is_empty() && claims.insert(c.id.clone(), id.clone()).is_some() {
            return Err(reject("事实键重复。"));
        }
        c.id = id;
        if let Some(key) = c.predicate.strip_prefix("tracker:")
            && settled
                .iter()
                .any(|k| k.key == key && k.subject_entity_id == c.subject_entity_id)
        {
            locked.insert(c.id.clone());
            continue;
        }
        if extraction_state.is_some() && c.span_ids.is_empty() && c.quote.trim().is_empty() {
            return Err(format!("第 {} 条抽取事实缺少原文。", index + 1));
        }
        if let Some(object) = &mut c.object_entity_id {
            resolve(object).map_err(reject)?;
        }
        for participant in &mut c.participants {
            resolve(&mut participant.entity_id).map_err(reject)?;
        }
        if !(0.0..=1.0).contains(&c.salience) {
            return Err(reject("显著度须在 0 到 1 之间。"));
        }
        if c.kind == ClaimKind::Event && c.predicate.is_empty() {
            c.predicate = "custom".into();
        }
        if c.value.trim().is_empty() {
            return Err(reject("事实不能为空。"));
        }
        if c.predicate == "secret" {
            c.visibility = Visibility::Secret;
        }
        let slot = single_slot(&c.predicate).ok_or_else(|| reject("未知谓词。"))?;
        if slot && c.kind == ClaimKind::Fact {
            c.kind = ClaimKind::State;
        }
        if !slot && c.kind == ClaimKind::State {
            return Err(reject("未声明的状态槽。"));
        }
        let single = c.is_slot();
        if !single && c.predicate.starts_with("tracker:") {
            return Err(reject("轨道仅允许已发生的状态。"));
        }
        let source = extraction_state.unwrap_or(state);
        let old = if single {
            source.claims.iter().find(|other| {
                other.is_slot()
                    && other.subject_entity_id == c.subject_entity_id
                    && other.predicate == c.predicate
            })
        } else {
            None
        };
        if let Some(key) = c.predicate.strip_prefix("tracker:") {
            let t = state
                .trackers
                .iter()
                .find(|t| t.definition.key == key)
                .ok_or_else(|| reject("未声明的轨道。"))?;
            let v = serde_json::from_str(&c.value).unwrap_or(Value::String(c.value.clone()));
            let mut value = t
                .definition
                .normalize(&v)
                .ok_or_else(|| reject("轨道类型错误。"))?;
            if extraction_state.is_some() {
                value = t
                    .definition
                    .limit_step(value, old.map(|f| f.value.as_str()))
                    .ok_or_else(|| reject("轨道类型错误。"))?;
            }
            c.value = value.to_string();
        }
        // A new state inherits confidentiality, never the previous audience.
        if extraction_state.is_some()
            && let Some(old) = old
        {
            if old.confirmed {
                locked.insert(c.id.clone());
            } else if old.visibility == Visibility::Secret {
                c.visibility = Visibility::Secret;
            }
        }
    }
    let claim = |key: &mut String| -> Result<(), &'static str> {
        *key = claims.get(key).ok_or("事实不在可见范围。")?.clone();
        Ok(())
    };
    for (index, edge) in patch.edges.iter_mut().enumerate() {
        claim(&mut edge.from_claim_id)?;
        claim(&mut edge.to_claim_id)?;
        if edge.from_claim_id == edge.to_claim_id || !edge.weight.is_finite() || edge.weight <= 0. {
            return Err(format!("第 {} 条关系端点或权重无效。", index + 1));
        }
        edge.id = format!("{batch}:edge:{index}");
    }
    for edge in &patch.invalidate_edge_ids {
        if !state.edges.iter().any(|e| &e.id == edge) {
            return Err("关系不在当前分支。".into());
        }
    }
    for (index, k) in patch.knowledge.iter_mut().enumerate() {
        let reject = |reason: &str| format!("第 {} 条认知：{reason}", index + 1);
        resolve(&mut k.entity_id).map_err(reject)?;
        claim(&mut k.claim_id).map_err(reject)?;
        if let Some(source) = &mut k.source_entity_id {
            resolve(source).map_err(reject)?;
        }
        if let Some(about) = &mut k.about_entity_id {
            resolve(about).map_err(reject)?;
        }
    }
    patch.knowledge.sort_by_key(|k| k.sequence);
    let starts: HashMap<_, _> = patch.claims.iter().map(|c| (&c.id, c.sequence)).collect();
    for k in &mut patch.knowledge {
        if k.sequence < 0 || starts.get(&k.claim_id).is_some_and(|&seq| k.sequence < seq) {
            return Err("认知不能早于命题。".into());
        }
        if k.action == Some(BeliefAction::Forget) {
            if k.about_entity_id.is_some() {
                return Err("遗忘只能作用于角色本人的认知。".into());
            }
            k.via = None;
        } else if k.action.is_none() && k.via.is_none() {
            k.via = Some(if k.source_entity_id.is_some() {
                Via::Told
            } else {
                Via::Witnessed
            });
        }
    }
    for (index, t) in patch.threads.iter_mut().enumerate() {
        let reject = |reason: &str| format!("第 {} 条线索：{reason}", index + 1);
        if t.id.is_empty() {
            t.id = format!("{batch}:thread:{index}");
        } else {
            let old = state
                .threads
                .iter()
                .find(|old| old.id == t.id)
                .ok_or_else(|| reject("线索不在当前分支。"))?;
            t.clock_kind.get_or_insert(old.clock_kind);
            t.pressure_max.get_or_insert(old.pressure_max);
            t.pressure = old.pressure;
            if t.title.trim().is_empty() {
                t.title.clone_from(&old.title);
            }
            if t.kind.is_empty() {
                t.kind.clone_from(&old.kind);
            }
            if t.summary.is_empty() {
                t.summary.clone_from(&old.summary);
            }
            if t.owner_entity_id.is_none() {
                t.owner_entity_id.clone_from(&old.owner_entity_id);
            }
            if t.involved_entity_ids.is_empty() {
                t.involved_entity_ids.clone_from(&old.involved_entity_ids);
            }
            if t.trigger_condition.is_empty() {
                t.trigger_condition.clone_from(&old.trigger_condition);
            }
            if t.due_world_time.is_none() {
                t.due_world_time = old.due_world_time;
            }
            // Every prior proof still restricts the audience of this update.
            t.evidence_claim_ids
                .splice(..0, old.evidence_claim_ids.iter().cloned());
            if old.visibility == Visibility::Secret {
                t.visibility = Visibility::Secret;
                t.owner_entity_id.clone_from(&old.owner_entity_id);
                t.involved_entity_ids.clone_from(&old.involved_entity_ids);
            }
        }
        let max = t.pressure_max.get_or_insert_with(default_pressure_max);
        *max = (*max).clamp(2, 8);
        match t.clock_kind.get_or_insert_default() {
            ClockKind::ObjectiveDeadline => t.pressure = 0,
            ClockKind::EventPressure => {
                t.due_world_time = None;
                t.pressure = t
                    .pressure
                    .saturating_add(t.pressure_delta.unwrap_or_default().min(1))
                    .min(*max);
            }
        }
        if t.title.trim().is_empty() {
            return Err(reject("请填写线索名称。"));
        }
        if let Some(owner) = &mut t.owner_entity_id {
            resolve(owner).map_err(reject)?;
        }
        for entity in &mut t.involved_entity_ids {
            resolve(entity).map_err(reject)?;
        }
        for evidence in &mut t.evidence_claim_ids {
            claim(evidence).map_err(reject)?;
        }
        let mut seen = HashSet::new();
        t.evidence_claim_ids.retain(|id| seen.insert(id.clone()));
    }
    if extraction_state.is_some() {
        patch.claims.retain(|v| !locked.contains(&v.id));
        patch.knowledge.retain(|k| !locked.contains(&k.claim_id));
        patch
            .edges
            .retain(|e| !locked.contains(&e.from_claim_id) && !locked.contains(&e.to_claim_id));
        patch
            .threads
            .retain(|t| !t.evidence_claim_ids.iter().any(|id| locked.contains(id)));
        let mut seen = HashSet::new();
        let proof: HashSet<_> = patch
            .claims
            .iter()
            .rev()
            .filter(|c| {
                c.modality == Modality::Fact
                    && (!c.is_slot() || seen.insert((&c.subject_entity_id, &c.predicate)))
                    && (!c.span_ids.is_empty() || !c.quote.trim().is_empty())
            })
            .map(|c| &c.id)
            .collect();
        for t in &patch.threads {
            if t.status == ThreadStatus::Resolved
                && !t.evidence_claim_ids.iter().any(|id| proof.contains(id))
            {
                return Err("自动结案需要本轮有效的事实证据。".into());
            }
        }
    }
    Ok(Compilation {
        patch,
        clock,
        historian: extraction_state.is_some(),
        statements,
    })
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ChronicleSpan {
    pub span_id: String,
    pub node_id: String,
    pub start_char: u32,
    pub end_char: u32,
    pub text: String,
}

pub fn chronicle_spans(node: &StoryNode) -> Vec<ChronicleSpan> {
    let prefix = if node.role == StoryRole::User {
        "u"
    } else {
        "s"
    };
    let mut spans = vec![];
    let mut start = 0;
    let mut text = String::new();
    let mut chars = node.content.chars().enumerate().peekable();
    while let Some((i, ch)) = chars.next() {
        if text.is_empty() {
            if ch.is_whitespace() {
                continue;
            }
            start = i;
        }
        text.push(ch);
        let end = matches!(
            ch,
            '。' | '！' | '？' | '!' | '?' | '；' | '\n' | '”' | '」'
        );
        if chars.peek().is_none()
            || i - start >= 239
            || (end
                && !chars
                    .peek()
                    .is_some_and(|(_, c)| matches!(c, '”' | '」' | '』')))
        {
            let content = text.trim_end();
            spans.push(ChronicleSpan {
                span_id: format!("{prefix}{}", spans.len() + 1),
                node_id: node.id.clone(),
                start_char: start as u32,
                end_char: (start + content.chars().count()) as u32,
                text: content.into(),
            });
            text.clear();
        }
    }
    spans
}

impl Claim {
    pub fn anchors(
        &self,
        node: &StoryNode,
        user: Option<&StoryNode>,
        spans: &[ChronicleSpan],
    ) -> Result<Vec<Evidence>, &'static str> {
        let mut out = vec![];
        if self.span_ids.is_empty() {
            if self.quote.trim().is_empty() {
                return Ok(out);
            }
            for source in std::iter::once(node).chain(user) {
                if let Some(index) = source.content.find(&self.quote) {
                    let start = source.content[..index].chars().count() as u32;
                    return Ok(vec![Evidence {
                        node_id: source.id.clone(),
                        start_char: start,
                        end_char: start + self.quote.chars().count() as u32,
                        quote: self.quote.clone(),
                    }]);
                }
            }
            return Err("找不到原文引文。");
        }
        for id in &self.span_ids {
            let s = spans
                .iter()
                .find(|v| &v.span_id == id)
                .ok_or("片段编号无效。")?;
            if !out
                .iter()
                .any(|e: &Evidence| e.node_id == s.node_id && e.start_char == s.start_char)
            {
                out.push(Evidence {
                    node_id: s.node_id.clone(),
                    start_char: s.start_char,
                    end_char: s.end_char,
                    quote: s.text.clone(),
                });
            }
        }
        Ok(out)
    }
}
