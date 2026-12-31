use super::*;
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
fn visibility(v: Visibility) -> &'static str {
    match v {
        Visibility::Public => "public",
        Visibility::Secret => "secret",
    }
}
pub fn seed(c: &Connection, s: &Session, root: &str) -> Result<()> {
    let (state, patch, player) = seed_data(
        &s.scenario_snapshot,
        &s.player_name,
        &s.player_description(),
    );
    let compiled = compile(&state, None, patch, &id()).map_err(|reason| invalid(&reason))?;
    let mut lead = None;
    for e in &state.entities {
        c.execute(
            "INSERT INTO entities VALUES(?,?,?,?,NULL,?,?,?,?)",
            params![
                e.id,
                s.id,
                root,
                e.character_id,
                e.kind,
                e.name,
                e.description,
                visibility(e.visibility)
            ],
        )?;
        for alias in &e.aliases {
            c.execute(
                "INSERT OR IGNORE INTO entity_aliases VALUES(?,?,?)",
                params![e.id, root, alias],
            )?;
        }
        if e.character_id.is_some() && e.character_id == s.protagonist_character_id {
            lead = Some(&e.id);
        }
    }
    c.execute(
        "UPDATE sessions SET player_entity_id=?,actor_entity_id=? WHERE id=?",
        params![player, lead, s.id],
    )?;
    persist(c, s, root, compiled, None, &state)?;
    Ok(())
}

pub(crate) fn player_aliases(s: &Scenario) -> impl Iterator<Item = &str> {
    ["player", "{{user}}", "我"].into_iter().chain(
        s.default_player_preset
            .as_ref()
            .map(|p| p.name.as_str())
            .filter(|name| !name.trim().is_empty()),
    )
}

pub(crate) fn seed_data(
    s: &Scenario,
    player_name: &str,
    description: &str,
) -> (WorldState, CognitivePatch, String) {
    let mut state = WorldState::default();
    let mut entities = BTreeMap::new();
    fn push_entity(
        list: &mut Vec<Entity>,
        character: Option<&str>,
        kind: &str,
        name: &str,
        description: &str,
        visibility: Visibility,
    ) -> String {
        let key = id();
        list.push(Entity {
            id: key.clone(),
            character_id: character.map(str::to_owned),
            kind: kind.into(),
            name: name.into(),
            description: description.into(),
            visibility,
            ..Default::default()
        });
        key
    }
    for card in &s.cast {
        let key = push_entity(
            &mut state.entities,
            Some(&card.id),
            "character",
            &card.name,
            "",
            Visibility::Public,
        );
        state
            .entities
            .last_mut()
            .unwrap()
            .aliases
            .clone_from(&card.aliases);
        entities.insert(card.name.clone(), key);
    }
    let player = push_entity(
        &mut state.entities,
        None,
        "player",
        player_name,
        description,
        Visibility::Public,
    );
    let Some(world) = &s.world else {
        return (state, CognitivePatch::default(), player);
    };
    state.clock.calendar = world.calendar.clone();
    state.trackers = s
        .trackers
        .iter()
        .map(|t| TrackerState {
            definition: t.clone(),
            value: t.initial_value.clone(),
        })
        .collect();
    for e in &world.seed_entities {
        let kind = match e.kind.trim() {
            "" => "other",
            kind => kind,
        };
        let is_actor_seed = matches!(kind, "person" | "character" | "other");
        if is_actor_seed
            && let Some(existing_id) = entities.get(&e.name)
            && let Some(actor) = state
                .entities
                .iter_mut()
                .find(|item| item.id == *existing_id && item.character_id.is_some())
        {
            if actor.description.trim().is_empty() && !e.description.trim().is_empty() {
                actor.description = e.description.clone();
            }
            actor.visibility = e.visibility;
            continue;
        }
        let key = push_entity(
            &mut state.entities,
            None,
            kind,
            &e.name,
            &e.description,
            e.visibility,
        );
        entities.entry(e.name.clone()).or_insert(key);
    }
    for name in player_aliases(s).chain([player_name]) {
        entities
            .entry(name.to_owned())
            .or_insert_with(|| player.clone());
    }
    let mut patch = CognitivePatch {
        threads: world.seed_threads.iter().cloned().map(Into::into).collect(),
        ..Default::default()
    };
    // Template IDs have no meaning in a session. WorldSeedFact exposes no
    // claim IDs, so template evidence cannot refer to a compiled claim.
    for thread in &mut patch.threads {
        thread.id.clear();
        thread.evidence_claim_ids.clear();
        for key in thread
            .owner_entity_id
            .iter_mut()
            .chain(&mut thread.involved_entity_ids)
        {
            if let Some(id) = entities.get(key) {
                key.clone_from(id);
            }
        }
    }
    for fact in &world.seed_facts {
        let subject = match entities.entry(fact.subject.clone()) {
            std::collections::btree_map::Entry::Occupied(e) => e.into_mut(),
            std::collections::btree_map::Entry::Vacant(e) => e.insert(push_entity(
                &mut state.entities,
                None,
                "other",
                &fact.subject,
                "",
                fact.visibility,
            )),
        };
        let known = single_slot(&fact.predicate).is_some();
        patch.claims.push(Claim {
            subject_entity_id: subject.clone(),
            predicate: if known {
                fact.predicate.clone()
            } else {
                "custom".into()
            },
            value: if known {
                fact.value.clone()
            } else {
                format!("{}：{}", fact.predicate, fact.value)
            },
            visibility: fact.visibility,
            ..Default::default()
        });
    }
    (state, patch, player)
}
pub fn speaker(c: &Connection, s: &Session, role: StoryRole) -> Result<(Option<String>, String)> {
    if role == StoryRole::Narrator {
        return Ok((None, "旁白".into()));
    }
    if role == StoryRole::User {
        return Ok((
            c.query_row(
                "SELECT player_entity_id FROM sessions WHERE id=?",
                [&s.id],
                |r| r.get(0),
            )?,
            s.player_name.clone(),
        ));
    }
    Ok(c.query_row(
        "SELECT e.id,e.name FROM sessions s JOIN entities e
        ON e.id=s.actor_entity_id
        WHERE s.id=?1",
        [&s.id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?)
}
pub fn put_vector(c: &Connection, claim: &str, model: &str, values: &[f32]) -> Result<()> {
    let blob: Vec<_> = values.iter().flat_map(|v| v.to_le_bytes()).collect();
    c.execute(
        "INSERT OR REPLACE INTO vectors VALUES(?,?,?,?)",
        params![claim, model, values.len() as i64, blob],
    )?;
    Ok(())
}
pub fn vector(c: &Connection, claim: &str, model: &str) -> Result<Vec<f32>> {
    let bytes: Vec<u8> = c.query_row(
        "SELECT embedding FROM vectors WHERE claim_id=? AND model=?",
        params![claim, model],
        |r| r.get(0),
    )?;
    Ok(decode_vector(&bytes))
}
fn decode_vector(bytes: &[u8]) -> Vec<f32> {
    bytes
        .as_chunks::<4>()
        .0
        .iter()
        .copied()
        .map(f32::from_le_bytes)
        .collect()
}

pub fn revision(c: &Connection, s: &Session) -> Result<String> {
    revision_of_kind(c, s, "memory")
}
pub(crate) fn revision_of_kind(c: &Connection, s: &Session, kind: &str) -> Result<String> {
    let key = id();
    c.execute("INSERT INTO commits SELECT ?1,session_id,id,depth+1,world_time_json,?4,?2,NULL,NULL FROM commits WHERE id=?3",params![key,now(),story::head(c,s)?,kind])?;
    story::move_head(c, s, &key)?;
    Ok(key)
}
pub fn change(
    c: &Connection,
    state: &WorldState,
    commit: &str,
    claim: &str,
    action: ClaimAction,
) -> Result<()> {
    if !state.claims.iter().any(|v| v.id == claim) {
        return Err(invalid("事实不在当前分支。"));
    }
    c.execute(
        "INSERT INTO claim_changes VALUES(?,?,?)",
        params![commit, claim, serde_json::json!(action).as_str()],
    )?;
    Ok(())
}
pub fn apply(
    c: &Connection,
    s: &Session,
    state: &WorldState,
    commit: &str,
    patch: CognitivePatch,
    node: Option<&StoryNode>,
) -> Result<NodeMeta> {
    let compiled = compile(state, None, patch, &id()).map_err(|reason| invalid(&reason))?;
    let hidden = search::Hidden::default();
    let source = node.map(|node| ChronicleSource {
        node,
        user: None,
        hidden: &hidden,
    });
    persist(c, s, commit, compiled, source, state)
}

/// Use the same numbered spans for the outgoing request and evidence validation.
pub struct ChronicleSource<'a> {
    pub node: &'a StoryNode,
    pub user: Option<&'a StoryNode>,
    pub hidden: &'a search::Hidden,
}

impl ChronicleSource<'_> {
    pub fn spans(&self) -> Vec<ChronicleSpan> {
        std::iter::once(self.node)
            .chain(self.user)
            .flat_map(chronicle_spans)
            .filter(|v| {
                self.hidden
                    .allows_span(&v.node_id, v.start_char, v.end_char, &v.text)
            })
            .collect()
    }
}

/// Resolve names in the prompt snapshot and protect confirmed slots at the source turn.
pub fn apply_extraction(
    c: &Connection,
    s: &Session,
    state: &WorldState,
    source: ChronicleSource<'_>,
    mut patch: CognitivePatch,
    commit: &str,
) -> Result<(NodeMeta, bool)> {
    // Count only world writes on this transaction's connection, excluding chronicle metadata.
    let before = c.total_changes();
    let node = source.node;
    let user = source.user;
    let backfill = commit != node.commit_id;
    if backfill {
        patch.advance_minutes = 0;
        retract_extraction(c, commit, node.depth, source.hidden)?;
    }
    let live = projection::at(c, s, Perspective::Director, commit)?;
    let all = if backfill {
        patch.threads.retain(|t| {
            !live
                .threads
                .iter()
                .any(|old| old.id == t.id && old.depth > node.depth)
        });
        projection::historical(c, s, Perspective::Director, &node.commit_id)?
    } else {
        live
    };
    let compiled = compile(
        state,
        Some((&all, &node.meta.settled_trackers)),
        patch,
        &id(),
    )
    .map_err(|reason| invalid(&reason))?;
    let elapsed_minutes = compiled.clock.elapsed_minutes;
    let created_thread_ids = compiled
        .patch
        .threads
        .iter()
        .filter(|t| !state.threads.iter().any(|old| old.id == t.id))
        .map(|t| t.id.clone())
        .collect();
    let invalidated_edge_ids = compiled.patch.invalidate_edge_ids.clone();
    let meta = persist(c, s, commit, compiled, Some(source), &all)?;
    let changed = c.total_changes() != before;
    let summary = ChronicleSummary {
        depth: node.depth,
        digest: fingerprint(&node.content, user.map(|n| n.content.as_str())),
        user_depth: user.map(|n| n.depth),
        elapsed_minutes,
        facts: meta.facts,
        trackers: meta.trackers,
        threads: meta.threads,
        created_thread_ids,
        invalidated_edge_ids,
        ..Default::default()
    };
    c.execute(
        "UPDATE commits SET chronicle_json=? WHERE id=?",
        params![encode(&summary)?, commit],
    )?;
    Ok((meta, changed))
}

fn previous_extraction(c: &Connection, head: &str, depth: i64) -> Result<Option<String>> {
    let path = projection::world_path();
    Ok(c.query_row(
        &format!(
            "{path}
        SELECT p.id FROM world_path p JOIN commits x ON x.id=p.id
        WHERE x.chronicle_json->>'depth'=?2 AND NOT (x.chronicle_json->>'failed')
        ORDER BY p.depth DESC LIMIT 1"
        ),
        params![head, depth],
        |r| r.get(0),
    )
    .optional()?)
}

fn retract_extraction(
    c: &Connection,
    commit: &str,
    depth: i64,
    hidden: &search::Hidden,
) -> Result<()> {
    let Some(previous) = previous_extraction(c, commit, depth)? else {
        return Ok(());
    };
    let path = projection::world_path();
    // A partial retry can replace only evidence it actually saw. A tool
    // settlement has no anchor and therefore cannot be in this set either.
    let mut protected = std::collections::HashSet::new();
    let mut stmt = c.prepare_cached(
        "SELECT f.id,v.quote FROM claims f JOIN evidence v ON v.target_id=f.id
        WHERE f.valid_from_commit_id=? AND v.target_kind IN ('claim','statement')",
    )?;
    let mut rows = stmt.query([&previous])?;
    while let Some(row) = rows.next()? {
        if hidden.matches(&row.get::<_, String>(1)?) {
            protected.insert(row.get::<_, String>(0)?);
        }
    }
    // Later turns and manual revisions may still cite the original proof.
    let updates = projection::updates_path(&path);
    let keep = encode(&protected)?;
    c.execute(&format!("{updates}, later AS (
        SELECT id FROM active_updates WHERE story_depth>?4),
        referenced AS (
            SELECT value AS id FROM later p JOIN threads t ON t.commit_id=p.id,json_each(t.evidence_claim_ids)
            UNION ALL SELECT b.claim_id FROM later p JOIN belief_revisions b ON b.commit_id=p.id
            UNION ALL SELECT e.from_claim_id FROM later p JOIN claim_edges e ON e.commit_id=p.id
            UNION ALL SELECT e.to_claim_id FROM later p JOIN claim_edges e ON e.commit_id=p.id)
        INSERT INTO claim_changes
        SELECT ?1,f.id,'retract' FROM claims f WHERE f.valid_from_commit_id=?2
        AND f.id NOT IN (SELECT value FROM json_each(?3))
        AND f.id NOT IN (SELECT id FROM referenced)
        AND EXISTS (SELECT 1 FROM evidence v WHERE v.target_kind IN ('claim','statement') AND v.target_id=f.id)
        AND NOT EXISTS (SELECT 1 FROM claim_changes d JOIN world_path p ON p.id=d.commit_id WHERE d.claim_id=f.id)"),
        params![commit, previous, keep, depth])?;
    c.execute(
        "INSERT INTO claim_edge_changes SELECT ?1,id,'retract' FROM claim_edges WHERE commit_id=?2
        AND NOT EXISTS (SELECT 1 FROM json_each(?3) WHERE value IN (from_claim_id,to_claim_id))",
        params![commit, previous, keep],
    )?;
    Ok(())
}

// Depth survives CoW. Only include the player turn actually sent to the model.
fn fingerprint(text: &str, user: Option<&str>) -> String {
    let mut hash = Sha256::new();
    hash.update((text.len() as u64).to_le_bytes());
    hash.update(text);
    if let Some(user) = user {
        hash.update(user);
    }
    format!("{:x}", hash.finalize())
}

#[derive(Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct ChronicleSummary {
    depth: i64,
    digest: String,
    user_depth: Option<i64>,
    elapsed_minutes: i64,
    facts: u32,
    trackers: u32,
    threads: u32,
    created_thread_ids: Vec<String>,
    invalidated_edge_ids: Vec<String>,
    failed: bool,
    chronicle_error: Option<String>,
}

pub fn extraction_failed(c: &Connection, commit: &str, depth: i64, reason: &str) -> Result<()> {
    let summary = ChronicleSummary {
        depth,
        failed: true,
        chronicle_error: Some(reason.to_owned()),
        ..Default::default()
    };
    c.execute(
        "UPDATE commits SET chronicle_json=? WHERE id=?",
        params![encode(&summary)?, commit],
    )?;
    Ok(())
}

pub fn project_backfills(c: &Connection, head: &str, nodes: &mut [StoryNode]) -> Result<()> {
    let (Some(first), Some(last)) = (nodes.first(), nodes.last()) else {
        return Ok(());
    };
    // A page can begin on an assistant turn. Look up its input on this path,
    // never by the original node ID or by the contents of the current page.
    let mut stmt = c.prepare_cached(&format!(
        "{} SELECT x.chronicle_json,u.content
        FROM path p JOIN commits x ON x.id=p.id
        LEFT JOIN path a ON a.depth=x.chronicle_json->>'userDepth'
        LEFT JOIN story_nodes u ON u.commit_id=a.id
        WHERE x.chronicle_json->>'depth' BETWEEN ?2 AND ?3 ORDER BY p.depth DESC",
        story::PATH
    ))?;
    let mut rows = stmt.query(params![head, first.depth, last.depth])?;
    let mut seen = std::collections::HashSet::new();
    let mut failed = std::collections::HashSet::new();
    while let Some(row) = rows.next()? {
        let summary: ChronicleSummary = decode(row.get(0)?)?;
        let Ok(i) = nodes.binary_search_by_key(&summary.depth, |n| n.depth) else {
            continue;
        };
        let n = &mut nodes[i];
        let meta = &mut n.meta;
        if seen.contains(&n.depth) {
            continue;
        }
        if summary.failed {
            if failed.insert(n.depth) {
                meta.chronicle_error = summary.chronicle_error;
                meta.chronicle_status = Some("failed".into());
            }
            continue;
        }
        seen.insert(n.depth);
        let user: Option<String> = row.get(1)?;
        let matches = summary.digest == fingerprint(&n.content, user.as_deref());
        if !failed.contains(&n.depth) {
            meta.chronicle_error = None;
        }
        if matches || !failed.contains(&n.depth) {
            meta.chronicle_status = Some(if matches { "done" } else { "stale" }.into());
        }
        meta.facts += summary.facts;
        meta.trackers += summary.trackers;
        meta.threads += summary.threads;
    }
    Ok(())
}

fn persist(
    c: &Connection,
    s: &Session,
    commit: &str,
    compiled: Compilation,
    source: Option<ChronicleSource<'_>>,
    state: &WorldState,
) -> Result<NodeMeta> {
    let patch = compiled.patch;
    if patch.advance_minutes > 0 {
        c.execute(
            "UPDATE commits SET world_time_json=? WHERE id=?",
            params![encode(&compiled.clock)?, commit],
        )?;
    }
    for e in &patch.entities {
        let exists = state.entities.iter().any(|old| old.id == e.id);
        if !exists || !e.description.is_empty() {
            let row = if exists { id() } else { e.id.clone() };
            c.execute(
                "INSERT INTO entities VALUES(?,?,?,NULL,?,?,?,?,?)",
                params![
                    row,
                    s.id,
                    commit,
                    exists.then_some(&e.id),
                    e.kind,
                    e.name,
                    e.description,
                    visibility(e.visibility)
                ],
            )?;
        }
        for alias in &e.aliases {
            c.execute(
                "INSERT OR IGNORE INTO entity_aliases VALUES(?,?,?)",
                params![e.id, commit, alias],
            )?;
        }
    }
    let spans = source
        .as_ref()
        .map(ChronicleSource::spans)
        .unwrap_or_default();
    let mut meta = NodeMeta::default();
    for (index, f) in patch.claims.iter().enumerate() {
        c.execute(
            "INSERT INTO claims(id,session_id,subject_entity_id,predicate,object_value,kind,valid_from_commit_id,visibility,object_entity_id,modality,sequence,salience,scene_tag,event_time_offset)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            params![f.id,s.id,f.subject_entity_id,f.predicate,f.value,serde_json::json!(f.kind).as_str(),commit,
                visibility(f.visibility),f.object_entity_id,serde_json::json!(f.modality).as_str(),f.sequence,f.salience,f.scene_tag,f.event_time_offset],
        )?;
        let name: String = c.query_row(
            "SELECT name FROM entities WHERE id=?",
            [&f.subject_entity_id],
            |r| r.get(0),
        )?;
        c.execute(
            "INSERT INTO cog_fts(rowid,id,terms) VALUES(last_insert_rowid(),?,?)",
            params![
                f.id,
                search::terms(&format!("{name} {} {}", f.predicate, f.value))
            ],
        )?;
        if f.predicate.starts_with("tracker:") {
            meta.trackers += 1;
        } else {
            meta.facts += 1;
        }
        for participant in &f.participants {
            c.execute(
                "INSERT OR IGNORE INTO claim_participants VALUES(?,?,?)",
                params![
                    f.id,
                    participant.entity_id,
                    serde_json::json!(participant.role).as_str()
                ],
            )?;
        }
        if !f.span_ids.is_empty() || !f.quote.is_empty() {
            let source = source
                .as_ref()
                .ok_or_else(|| invalid("引文需要关联正文。"))?;
            for v in f
                .anchors(source.node, source.user, &spans)
                .map_err(|reason| invalid(&format!("第 {} 条事实：{reason}", index + 1)))?
            {
                if !source.hidden.allows_proof(&v) {
                    return Err(invalid("引文不在当前视角可见的正文中。"));
                }
                c.execute(
                    "INSERT INTO evidence VALUES(?,?,?,?,?,?,?)",
                    params![
                        id(),
                        if compiled.statements.contains(&f.id) {
                            "statement"
                        } else {
                            "claim"
                        },
                        f.id,
                        v.node_id,
                        v.start_char,
                        v.end_char,
                        v.quote
                    ],
                )?;
            }
        }
    }
    for e in patch.edges {
        c.execute(
            "INSERT INTO claim_edges VALUES(?,?,?,?,?,?,?)",
            params![
                e.id,
                s.id,
                commit,
                e.from_claim_id,
                e.to_claim_id,
                serde_json::json!(e.kind).as_str(),
                e.weight
            ],
        )?;
    }
    for edge in patch.invalidate_edge_ids {
        c.execute(
            "INSERT OR IGNORE INTO claim_edge_changes VALUES(?,?,'retract')",
            params![commit, edge],
        )?;
    }
    if !patch.knowledge.is_empty() {
        for k in &patch.knowledge {
            let proof = if k.span_ids.is_empty() {
                None
            } else {
                let source = source
                    .as_ref()
                    .ok_or_else(|| invalid("认知引文需要关联正文。"))?;
                let anchor = Claim {
                    span_ids: k.span_ids.clone(),
                    ..Default::default()
                };
                anchor
                    .anchors(source.node, source.user, &spans)
                    .map_err(invalid)?
                    .into_iter()
                    .next()
            };
            // Grants for newly created claims follow the claim's own retraction.
            // Only historian changes to existing claims need separate replacement.
            let event = if compiled.historian && !patch.claims.iter().any(|f| f.id == k.claim_id) {
                format!("historian:{}", id())
            } else {
                id()
            };
            // A paired observation and attitude share an event ID. The revision
            // row also orders ties between observations and pure corrections.
            if let Some(via) = k.via {
                let anchor = proof.as_ref();
                c.execute(
                    "INSERT INTO observations VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                    params![
                        event,
                        commit,
                        k.entity_id,
                        k.claim_id,
                        serde_json::json!(via).as_str(),
                        k.source_entity_id,
                        k.sequence,
                        anchor.map(|v| &v.node_id),
                        anchor.map(|v| v.start_char),
                        anchor.map(|v| v.end_char),
                        anchor.map(|v| &v.quote)
                    ],
                )?;
            }
            c.execute(
                "INSERT INTO belief_revisions VALUES(?,?,?,?,?,?,?,?,?)",
                params![
                    event,
                    commit,
                    k.entity_id,
                    k.claim_id,
                    k.about_entity_id,
                    serde_json::json!(k.action.unwrap_or_default()).as_str(),
                    serde_json::json!(k.attitude).as_str(),
                    k.believed_value.as_ref().or(k.belief.as_ref()),
                    k.sequence
                ],
            )?;
        }
    }
    for t in patch.threads {
        c.execute(
            "INSERT INTO threads VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            params![
                t.id,
                s.id,
                commit,
                t.kind,
                t.title,
                t.summary,
                t.owner_entity_id,
                encode(&t.involved_entity_ids)?,
                serde_json::json!(t.status).as_str(),
                t.due_world_time,
                encode(&t.evidence_claim_ids)?,
                visibility(t.visibility),
                t.trigger_condition,
                serde_json::json!(t.clock_kind).as_str(),
                t.pressure,
                t.pressure_max
            ],
        )?;
        meta.threads += 1;
    }
    Ok(meta)
}

pub fn save_meta(c: &Connection, node: &str, meta: &NodeMeta) -> Result<()> {
    c.execute(
        "UPDATE story_nodes SET meta_json=? WHERE id=?",
        params![encode(meta)?, node],
    )?;
    Ok(())
}

pub fn revise(
    c: &Connection,
    sid: &str,
    patch: CognitivePatch,
    action: Option<(String, ClaimAction)>,
) -> Result<WorldState> {
    let s = story::get(c, sid)?;
    let state = projection::for_patch(c, &s, &story::head(c, &s)?, &patch)?;
    let commit = revision(c, &s)?;
    if let Some((claim, action)) = action {
        change(c, &state, &commit, &claim, action)?;
    }
    apply(c, &s, &state, &commit, patch, None)?;
    projection::state(c, &s, Perspective::Player, None)
}
pub fn edit(c: &Connection, sid: &str, claim_id: String, value: String) -> Result<WorldState> {
    let s = story::get(c, sid)?;
    let state = projection::state(c, &s, Perspective::Director, None)?;
    let old = state
        .claims
        .iter()
        .find(|v| v.id == claim_id)
        .ok_or_else(|| invalid("事实不在当前分支。"))?;
    let patch = CognitivePatch {
        claims: vec![Claim {
            kind: old.kind,
            modality: old.modality,
            object_entity_id: old.object_entity_id.clone(),
            scene_tag: old.scene_tag.clone(),
            salience: old.salience,
            participants: old.participants.clone(),
            subject_entity_id: old.subject_entity_id.clone(),
            predicate: old.predicate.clone(),
            visibility: old.visibility,
            value,
            ..Default::default()
        }],
        ..Default::default()
    };
    let commit = revision_of_kind(c, &s, "edit_claim")?;
    change(c, &state, &commit, &claim_id, ClaimAction::Retract)?;
    apply(c, &s, &state, &commit, patch, None)?;
    projection::state(c, &s, Perspective::Player, None)
}
pub fn hits(c: &Connection, state: &WorldState, text: &str) -> Result<Vec<String>> {
    let query = search::terms(text)
        .split_whitespace()
        .filter(|word| !search::is_pronoun(word))
        .take(32)
        .map(|w| format!("\"{}\"", w.replace('"', "\"\"")))
        .collect::<Vec<_>>()
        .join(" OR ");
    if query.is_empty() {
        return Ok(Default::default());
    }
    let permitted = state.claims.iter().map(|v| &v.id).collect::<Vec<_>>();
    Ok(c.prepare_cached("SELECT f.id FROM json_each(?1) j CROSS JOIN claims f ON f.id=j.value CROSS JOIN cog_fts ON cog_fts.rowid=f.fts_id WHERE cog_fts MATCH ?2 ORDER BY bm25(cog_fts), f.fts_id")?
        .query_map(params![encode(&permitted)?,query],|r|r.get::<_,String>(0))?.collect::<rusqlite::Result<_>>()?)
}

pub fn cached_vectors(
    c: &Connection,
    keys: &[String],
    model: &str,
) -> Result<std::collections::HashMap<String, Vec<f32>>> {
    Ok(c.prepare_cached("SELECT v.claim_id,v.embedding FROM json_each(?1) j JOIN vectors v ON v.claim_id=j.value WHERE v.model=?2")?
        .query_map(params![encode(&keys)?,model],|r|Ok((r.get(0)?,decode_vector(&r.get::<_,Vec<u8>>(1)?))))?.collect::<rusqlite::Result<_>>()?)
}
