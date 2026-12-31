use super::*;
use std::collections::{HashMap, HashSet};
use story::PATH;

pub fn actor_view(s: &Session) -> Perspective {
    if s.epistemic_mode == EpistemicMode::Omniscient {
        Perspective::Director
    } else if s.protagonist_character_id.is_some() {
        Perspective::Actor
    } else {
        Perspective::Player
    }
}

pub fn state(
    c: &Connection,
    s: &Session,
    view: Perspective,
    depth: Option<u32>,
) -> Result<WorldState> {
    at(c, s, view, &head_at_depth(c, s, depth)?)
}

pub fn head_at_depth(c: &Connection, s: &Session, depth: Option<u32>) -> Result<String> {
    let mut head = story::head(c, s)?;
    if let Some(d) = depth {
        head = c.query_row(
            &format!("{PATH} SELECT id FROM path WHERE depth<=?2 ORDER BY depth DESC LIMIT 1"),
            params![head, d],
            |r| r.get(0),
        )?;
    }
    Ok(head)
}
// Replay in commit order. Backfilled events belong to their source turn.
const BRANCH_PATH: &str = "SELECT coalesce(o.origin_id,p.id) AS id,p.depth,p.id AS actual,
    coalesce(x.chronicle_json->>'depth',p.depth) AS story_depth
    FROM path p JOIN commits x ON x.id=p.id LEFT JOIN world_origins o ON o.commit_id=p.id";

pub(crate) fn world_path() -> String {
    format!("{PATH}, world_path AS MATERIALIZED ({BRANCH_PATH})")
}

// On the active branch, include the original cut and late repairs to strictly
// earlier turns. Never replay same-turn revisions or future grants into it.
// User confirmations and removals still apply. A replacement's retractions
// travel with that repair, so a second retry sees the same source permissions.
pub(crate) fn historical_path() -> String {
    format!(
        "{PATH}, branch_path AS ({BRANCH_PATH}), world_path AS MATERIALIZED (
        SELECT * FROM branch_path WHERE depth<=?2 OR story_depth<?2),
        change_path AS (SELECT id,depth FROM branch_path WHERE depth=story_depth OR story_depth<?2)"
    )
}

// Only the latest successful batch owns the source turn's replaceable changes.
// Base entity IDs stay stable for later facts, player edits and other branches.
pub(crate) fn updates_path(path: &str) -> String {
    format!("{path}, latest AS (
        SELECT w.story_depth,max(w.depth) AS depth FROM world_path w JOIN commits x ON x.id=w.id
        WHERE x.chronicle_json IS NOT NULL AND NOT (x.chronicle_json->>'failed') GROUP BY w.story_depth),
        active_updates AS (
            SELECT p.* FROM world_path p JOIN commits x ON x.id=p.id
            LEFT JOIN latest l ON l.story_depth=p.story_depth
            WHERE x.chronicle_json IS NULL OR p.depth=l.depth)")
}

pub fn at(c: &Connection, s: &Session, view: Perspective, head: &str) -> Result<WorldState> {
    Ok(project(c, s, view, head, None, &[], None)?.0)
}

/// Player overrides belong to the live ref. Earlier commits only have the
/// original player profile and the speaker name recorded on each user turn.
pub fn historical(
    c: &Connection,
    s: &Session,
    view: Perspective,
    head: &str,
) -> Result<WorldState> {
    Ok(project(c, s, view, head, Some(&story::head(c, s)?), &[], None)?.0)
}

pub fn with_hidden(
    c: &Connection,
    s: &Session,
    view: Perspective,
    head: &str,
) -> Result<(WorldState, search::Hidden)> {
    project(c, s, view, head, None, &[], Some(head))
}

pub fn chronicle(
    c: &Connection,
    s: &Session,
    view: Perspective,
    target: &str,
    active_head: &str,
    backfill: bool,
) -> Result<(WorldState, search::Hidden)> {
    // A later extraction can have classified private spans on the target
    // node. Use those restrictions without importing any later grants.
    project(
        c,
        s,
        view,
        target,
        backfill.then_some(active_head),
        &[],
        Some(active_head),
    )
}

pub(crate) fn for_patch(
    c: &Connection,
    s: &Session,
    head: &str,
    patch: &CognitivePatch,
) -> Result<WorldState> {
    Ok(project(
        c,
        s,
        Perspective::Director,
        head,
        None,
        &patch.knowledge,
        None,
    )?
    .0)
}

fn project(
    c: &Connection,
    s: &Session,
    view: Perspective,
    head: &str,
    branch: Option<&str>,
    referenced: &[KnowledgePatch],
    privacy_head: Option<&str>,
) -> Result<(WorldState, search::Hidden)> {
    let (depth, clock, player): (i64, String, String) = c.query_row(
        "SELECT x.depth,x.world_time_json,s.player_entity_id FROM commits x JOIN sessions s ON s.id=x.session_id WHERE x.id=? AND s.id=?",
        params![head, s.id],
        |r| Ok((r.get(0)?, r.get(1)?,r.get(2)?)),
    )?;
    let clock: WorldClockState = decode(clock)?;
    let (world_path, path_args, changes_path) = match branch {
        Some(_) => (historical_path(), params![branch, depth], "change_path"),
        None => (world_path(), params![head], "world_path"),
    };
    let updates_path = updates_path(&world_path);
    // The model can reuse identities created by an earlier repair at this depth,
    // but must supply its own descriptions and aliases for the replacement.
    let (identities, attributes) = if branch.is_some() {
        (
            "(SELECT * FROM branch_path WHERE story_depth<=?2)",
            "(SELECT * FROM active_updates WHERE story_depth<?2)",
        )
    } else {
        ("world_path", "active_updates")
    };
    // The compiler needs confirmed slots from same-turn repairs, even if a
    // later turn now occupies the slot. Keep the prompt on its original cut.
    let (claim_path, claim_filter) = if branch.is_some() && privacy_head.is_none() {
        (
            identities,
            "WHERE p.id IN (SELECT id FROM world_path) OR (f.kind='state' AND f.id IN
                (SELECT d.claim_id FROM change_path w JOIN claim_changes d ON d.commit_id=w.id WHERE d.action='confirm'))",
        )
    } else {
        ("world_path", "")
    };
    let mut state=WorldState{
        head_commit_id:head.into(),depth,time:clock.display().ok_or_else(||invalid("日期无效。"))?,clock,
        entities:docs(c,&format!("{updates_path} SELECT json_object('id',e.id,'name',name,'kind',kind,'description',CASE WHEN p.id IN (SELECT id FROM {attributes}) THEN description ELSE '' END,'visibility',visibility,'characterId',character_id,'depth',p.story_depth)
        FROM entities e JOIN {identities} p ON p.id=e.commit_id WHERE base_entity_id IS NULL ORDER BY p.depth,e.rowid"),path_args)?,
        claims:docs(c,&format!("{world_path} SELECT json_object('id',f.id,'subjectEntityId',subject_entity_id,'predicate',predicate,'value',object_value,'visibility',visibility,'depth',p.story_depth,
        'kind',f.kind,'objectEntityId',object_entity_id,'modality',modality,'sequence',sequence,'salience',salience,'sceneTag',scene_tag,'eventTimeOffset',event_time_offset,
        'elapsedMinutes',CASE WHEN x.chronicle_json->>'failed'=0 THEN x.chronicle_json->>'elapsedMinutes' ELSE x.world_time_json->>'elapsedMinutes' END,
        'participants',json((SELECT json_group_array(json_object('entityId',entity_id,'role',role) ORDER BY rowid) FROM claim_participants WHERE claim_id=f.id)))
        FROM {claim_path} p JOIN claims f ON f.valid_from_commit_id=p.id JOIN commits x ON x.id=p.actual
        {claim_filter} ORDER BY p.depth,f.sequence,f.fts_id"),path_args)?,
        edges:docs(c,&format!("{updates_path} SELECT json_object('id',e.id,'fromClaimId',from_claim_id,'toClaimId',to_claim_id,'kind',kind,'weight',weight,'depth',p.story_depth)
        FROM world_path p JOIN claim_edges e ON e.commit_id=p.id WHERE e.id NOT IN
        (SELECT d.edge_id FROM world_path w JOIN claim_edge_changes d ON d.commit_id=w.id JOIN commits x ON x.id=w.id
         WHERE w.id IN (SELECT id FROM {attributes}) OR d.edge_id NOT IN (SELECT value FROM json_each(x.chronicle_json,'$.invalidatedEdgeIds'))) ORDER BY p.depth,e.rowid"),path_args)?,
        threads:docs(c,&format!("{updates_path} SELECT json_object('id',t.id,'depth',p.story_depth,'kind',kind,'title',title,'summary',summary,'ownerEntityId',owner_entity_id,'involvedEntityIds',json(involved_entity_ids),
        'status',status,'dueWorldTime',due_world_time,'evidenceClaimIds',json(evidence_claim_ids),'visibility',visibility,'triggerCondition',trigger_condition,'clockKind',clock_kind,'pressure',pressure,'pressureMax',pressure_max)
        FROM world_path p JOIN threads t ON t.commit_id=p.id
        WHERE p.id IN (SELECT id FROM active_updates) OR (
            t.id IN (SELECT value FROM commits x,json_each(x.chronicle_json,'$.createdThreadIds') WHERE x.id=p.id)
            AND EXISTS (SELECT 1 FROM threads later JOIN active_updates a ON a.id=later.commit_id
                        WHERE later.id=t.id AND a.story_depth>p.story_depth))
        ORDER BY p.story_depth,p.depth,t.rowid"),path_args)?,
        ..Default::default()
    };
    if branch.is_none()
        && let Some(e) = state.entities.iter_mut().find(|e| e.id == player)
    {
        e.name.clone_from(&s.player_name);
        e.description = s.player_description();
    }
    let mut entities: HashMap<_, _> = state
        .entities
        .iter_mut()
        .map(|e| (e.id.clone(), e))
        .collect();
    let mut updates=c.prepare_cached(&format!("{updates_path}
        SELECT entity_id,alias,1 AS is_alias,p.depth,a.rowid FROM {attributes} p JOIN entity_aliases a ON a.commit_id=p.id
        UNION ALL SELECT base_entity_id,description,0,p.depth,e.rowid FROM {attributes} p JOIN entities e ON e.commit_id=p.id WHERE base_entity_id IS NOT NULL ORDER BY 4,5"))?;
    let mut rows = updates.query(path_args)?;
    while let Some(row) = rows.next()? {
        if let Some(e) = entities.get_mut(&row.get::<_, String>(0)?) {
            let value: String = row.get(1)?;
            if row.get::<_, bool>(2)? {
                if !e.aliases.contains(&value) {
                    e.aliases.push(value);
                }
            } else {
                for line in value.lines() {
                    if !e.description.lines().any(|old| old == line) {
                        if !e.description.is_empty() {
                            e.description.push('\n');
                        }
                        e.description.push_str(line);
                    }
                }
            }
        }
    }
    let mut claims: HashMap<_, _> = state
        .claims
        .iter_mut()
        .map(|f| {
            f.elapsed_minutes = f
                .elapsed_minutes
                .saturating_add(f.event_time_offset.unwrap_or_default());
            (f.id.clone(), f)
        })
        .collect();
    // Preserve the exact numbered occurrence. Only re-anchor after a CoW edit moves it.
    let mut anchors=c.prepare_cached(&format!("{world_path}
        SELECT v.target_id,n.id,v.quote,CASE WHEN substr(n.content,v.start_char+1,v.end_char-v.start_char)=v.quote
        THEN v.start_char ELSE instr(n.content,v.quote)-1 END
        FROM world_path p CROSS JOIN claims f ON f.valid_from_commit_id=p.id
        CROSS JOIN evidence v ON v.target_kind IN ('claim','statement') AND v.target_id=f.id
        JOIN story_nodes src ON src.id=v.node_id LEFT JOIN world_origins o ON o.commit_id=src.commit_id
        LEFT JOIN world_path ep ON ep.id=coalesce(o.origin_id,src.commit_id)
        LEFT JOIN story_nodes n ON n.commit_id=ep.actual ORDER BY v.rowid"))?;
    let mut rows = anchors.query(path_args)?;
    while let Some(row) = rows.next()? {
        let Some(f) = claims.get_mut(&row.get::<_, String>(0)?) else {
            continue;
        };
        if let Some(start) = row
            .get::<_, Option<i64>>(3)?
            .and_then(|i| u32::try_from(i).ok())
        {
            let quote: String = row.get(2)?;
            let v = Evidence {
                node_id: row.get(1)?,
                start_char: start,
                end_char: start + quote.chars().count() as u32,
                quote,
            };
            if f.evidence.is_none() {
                f.quote.clone_from(&v.quote);
                f.evidence = Some(v.clone());
            }
            f.evidences.push(v);
        } else {
            f.evidence_stale = true;
        }
    }
    // A successful re-extraction replaces earlier historian events at its
    // source depth, including transfers referring to pre-existing facts.
    let mut replay = Cognition::default();
    let mut events=c.prepare_cached(&format!("{updates_path}
        SELECT json_object('entityId',b.holder_entity_id,'claimId',b.claim_id,'via',o.via,
            'sourceEntityId',o.source_entity_id,'aboutEntityId',b.about_entity_id,
            'action',b.action,'attitude',b.attitude,'believedValue',b.believed_value,'sequence',b.sequence),
            p.story_depth,n.id,o.evidence_quote,
            CASE WHEN substr(n.content,o.evidence_start+1,o.evidence_end-o.evidence_start)=o.evidence_quote
            THEN o.evidence_start ELSE instr(n.content,o.evidence_quote)-1 END,b.sequence,b.rowid
        FROM world_path p JOIN belief_revisions b ON b.commit_id=p.id
        LEFT JOIN latest l ON l.story_depth=p.story_depth
        LEFT JOIN observations o ON o.id=b.id AND o.commit_id=p.id
        LEFT JOIN story_nodes src ON src.id=o.evidence_node_id LEFT JOIN world_origins origin ON origin.commit_id=src.commit_id
        LEFT JOIN world_path ep ON ep.id=coalesce(origin.origin_id,src.commit_id)
        LEFT JOIN story_nodes n ON n.commit_id=ep.actual
        WHERE b.id NOT GLOB 'historian:*' OR p.depth=l.depth
        UNION ALL
        SELECT NULL,p.story_depth,d.claim_id,f.id,NULL,0,0 FROM world_path p
        JOIN commits x ON x.id=p.id JOIN claim_changes d ON d.commit_id=p.id
        JOIN claims f ON f.valid_from_commit_id=p.id WHERE x.kind='edit_claim'
        ORDER BY 2,6,7"))?;
    let mut rows = events.query(path_args)?;
    while let Some(r) = rows.next()? {
        let Some(event) = r.get::<_, Option<String>>(0)? else {
            replay.edit_claim(&r.get::<_, String>(2)?, &r.get::<_, String>(3)?);
            continue;
        };
        let k: KnowledgePatch = decode(event)?;
        let evidence = if let Some(start) = r
            .get::<_, Option<i64>>(4)?
            .and_then(|i| u32::try_from(i).ok())
        {
            let quote: String = r.get(3)?;
            Some(Evidence {
                node_id: r.get(2)?,
                start_char: start,
                end_char: start + quote.chars().count() as u32,
                quote,
            })
        } else {
            None
        };
        replay.apply(&k, r.get(1)?, evidence);
    }
    let forgotten;
    (state.knowledge, forgotten) = replay.finish();

    let changes=c.prepare_cached(&format!("{world_path} SELECT claim_id,action FROM claim_changes JOIN {changes_path} p ON commit_id=p.id ORDER BY depth"))?
        .query_map(path_args,|r| Ok((r.get::<_,String>(0)?,match r.get::<_,String>(1)?.as_str(){"confirm"=>ClaimAction::Confirm,"forget"=>ClaimAction::Forget,_=>ClaimAction::Retract})))?
        .collect::<rusqlite::Result<HashMap<_,_>>>()?;
    state.ui_bundle_asset_id = s.scenario_snapshot.ui_bundle_asset_id.clone();
    for def in &s.scenario_snapshot.trackers {
        state.trackers.push(TrackerState {
            value: def
                .normalize(&def.initial_value)
                .ok_or_else(|| invalid("轨道初始值无效。"))?,
            definition: def.clone(),
        });
    }
    let viewer = if view == Perspective::Player {
        Some(player)
    } else {
        viewer(c, s, view)?
    };
    let replaced = state.project(
        view,
        viewer.as_deref(),
        &changes,
        branch.is_some().then_some(depth),
        &forgotten,
        referenced,
    );
    // A public proof may overlap a private claim, or a relay may point back
    // at the original private sentence. Check the ranges before exporting it.
    if view == Perspective::Director
        || (privacy_head.is_none()
            && !state.claims.iter().any(|c| c.evidence.is_some())
            && !state.knowledge.iter().any(|k| k.evidence.is_some()))
    {
        return Ok((state, search::Hidden::default()));
    }
    let hidden =
        search::Hidden::for_snapshot(c, &state, view, privacy_head.unwrap_or(head), &replaced)?;
    for f in &mut state.claims {
        f.evidences.retain(|v| hidden.allows_proof(v));
        f.evidence = f.evidences.first().cloned();
        f.quote = f
            .evidence
            .as_ref()
            .map(|v| v.quote.clone())
            .unwrap_or_default();
    }
    for k in &mut state.knowledge {
        k.evidence = k.evidence.take().filter(|v| hidden.allows_proof(v));
    }
    Ok((state, hidden))
}

pub fn viewer(c: &Connection, s: &Session, view: Perspective) -> Result<Option<String>> {
    Ok(match view {
        Perspective::Player => cognition::speaker(c, s, StoryRole::User)?.0,
        Perspective::Actor if s.protagonist_character_id.is_some() => {
            cognition::speaker(c, s, StoryRole::Character)?.0
        }
        _ => None,
    })
}

#[derive(Clone, Copy, Default)]
pub struct Window {
    pub active: Option<i64>,
    pub bridge: Option<i64>,
}
impl Window {
    fn zone(&self, depth: i64) -> String {
        if self.active.is_some_and(|d| depth >= d) {
            "active"
        } else if self.bridge.is_some_and(|d| depth >= d) {
            "bridge"
        } else {
            "far"
        }
        .into()
    }
}
pub fn graph(
    c: &Connection,
    state: WorldState,
    window: Window,
    lens: Option<&str>,
) -> Result<StarMap> {
    let mut points = vec![];
    let mut edges = vec![];
    let mut point = |mut p: StarPoint, i: usize, n: usize, radius: f64| {
        let angle = std::f64::consts::TAU * i as f64 / n.max(1) as f64;
        p.x = radius * angle.cos();
        p.y = radius * angle.sin();
        p.zone = Some(window.zone(p.last_depth));
        points.push(p);
    };
    let mut seen = std::collections::HashSet::new();
    let mut edge = |source: &str, target: &str, kind: &str, relation: &str, depth: i64| {
        let id = format!("{kind}:{source}:{target}:{relation}");
        if seen.insert(id.clone()) {
            edges.push(StarEdge {
                id,
                kind: kind.into(),
                valid_from_depth: depth,
                invalid_at_depth: None,
                weight: 1.,
                source: source.into(),
                target: target.into(),
                relation: relation.into(),
            })
        }
    };
    let mut last = HashMap::<String, i64>::new();
    let mut touch = |id: &str, depth: i64| {
        let prev = last.entry(id.to_owned()).or_default();
        *prev = (*prev).max(depth);
    };
    for f in &state.claims {
        for id in f.entity_ids() {
            touch(id, f.depth);
        }
    }
    for t in &state.threads {
        for id in t.owner_entity_id.iter().chain(&t.involved_entity_ids) {
            touch(id, t.depth);
        }
    }
    let path = updates_path(&world_path());
    let mut updates=c.prepare_cached(&format!("{path}
        SELECT a.entity_id,p.story_depth FROM active_updates p JOIN entity_aliases a ON p.id=a.commit_id
        UNION ALL SELECT e.base_entity_id,p.story_depth FROM active_updates p JOIN entities e ON p.id=e.commit_id WHERE e.base_entity_id IS NOT NULL"))?;
    let mut rows = updates.query([&state.head_commit_id])?;
    while let Some(row) = rows.next()? {
        touch(&row.get::<_, String>(0)?, row.get(1)?);
    }
    let viewer = lens.filter(|id| state.entities.iter().any(|e| e.id == *id));
    let rifts: HashMap<_, _> = state
        .rifts
        .iter()
        .filter(|r| Some(r.entity_id.as_str()) == viewer)
        .map(|r| (&r.claim_id, r))
        .collect();
    let known_label = |visible: bool| {
        if visible {
            "known".to_owned()
        } else {
            "unaware".to_owned()
        }
    };
    let mut visible_ids = HashSet::new();
    let mut statuses = HashMap::new();
    for k in state
        .knowledge
        .iter()
        .filter(|k| k.about_entity_id.is_none())
    {
        if Some(k.entity_id.as_str()) == viewer {
            statuses.insert(&k.claim_id, k.status);
        }
        if let Some(depth) = k.observed_at {
            touch(&k.entity_id, depth);
            if Some(k.entity_id.as_str()) != viewer || !rifts.contains_key(&k.claim_id) {
                edge(&k.entity_id, &k.claim_id, "knows", "knows", depth);
            }
        }
    }
    for (i, e) in state.entities.iter().enumerate() {
        point(
            StarPoint {
                id: e.id.clone(),
                label: e.name.clone(),
                knowledge_status: viewer.map(|id| {
                    let visible = e.visibility == Visibility::Public || id == e.id;
                    if visible {
                        visible_ids.insert(&e.id);
                    }
                    known_label(visible)
                }),
                kind: "entity".into(),
                first_depth: e.depth,
                last_depth: last.get(&e.id).copied().unwrap_or(e.depth),
                salience: 0.5,
                ..Default::default()
            },
            i,
            state.entities.len(),
            0.4,
        );
    }
    for (i, f) in state.claims.iter().enumerate() {
        let rift = rifts.get(&f.id);
        let knowledge_status = viewer.map(|id| {
            if f.entity_ids().all(|id| visible_ids.contains(id))
                && ((f.visibility == Visibility::Public
                    && !rift.is_some_and(|r| r.kind == "unaware_secret"))
                    || statuses
                        .get(&f.id)
                        .is_some_and(|s| *s != KnowledgeStatus::Unaware))
            {
                visible_ids.insert(&f.id);
            }
            let status = if let Some(r) = rift {
                let (relation, status) = match r.kind.as_str() {
                    "concealment" => ("conceals", KnowledgeStatus::Known),
                    "unaware_secret" => ("unaware_of", KnowledgeStatus::Unaware),
                    _ => ("misbelieves", KnowledgeStatus::Misbelieved),
                };
                edge(id, &f.id, relation, relation, f.depth);
                status
            } else {
                statuses
                    .get(&f.id)
                    .copied()
                    .unwrap_or(if f.visibility == Visibility::Public {
                        KnowledgeStatus::Known
                    } else {
                        KnowledgeStatus::Unaware
                    })
            };
            serde_json::json!(status).as_str().unwrap().to_owned()
        });
        point(
            StarPoint {
                id: f.id.clone(),
                label: f.value.clone(),
                knowledge_status,
                rift_summary: rift.map(|r| r.summary.clone()),
                kind: serde_json::json!(f.kind).as_str().unwrap().into(),
                first_depth: f.depth,
                last_depth: f.depth,
                salience: f.salience,
                modality: Some(f.modality),
                ..Default::default()
            },
            i,
            state.claims.len(),
            0.75,
        );
        edge(
            &f.subject_entity_id,
            &f.id,
            if f.kind == ClaimKind::State {
                "state"
            } else {
                "participant"
            },
            &f.predicate,
            f.depth,
        );
        if let Some(object) = &f.object_entity_id {
            edge(object, &f.id, "participant", "target", f.depth);
        }
        for p in &f.participants {
            edge(
                &p.entity_id,
                &f.id,
                "participant",
                serde_json::json!(p.role).as_str().unwrap(),
                f.depth,
            );
        }
    }
    for (i, t) in state.threads.iter().enumerate() {
        point(
            StarPoint {
                id: t.id.clone(),
                label: t.title.clone(),
                knowledge_status: viewer.map(|id| {
                    let mut audience = t.owner_entity_id.iter().chain(&t.involved_entity_ids);
                    known_label(
                        (t.visibility == Visibility::Public || audience.clone().any(|v| v == id))
                            && audience.all(|v| visible_ids.contains(v))
                            && t.evidence_claim_ids.iter().all(|v| visible_ids.contains(v)),
                    )
                }),
                kind: "thread".into(),
                first_depth: t.first_depth,
                last_depth: t.depth,
                salience: 0.5,
                ..Default::default()
            },
            i,
            state.threads.len(),
            1.,
        );
        for e in t.owner_entity_id.iter().chain(&t.involved_entity_ids) {
            edge(e, &t.id, "involved", "involved", t.depth);
        }
        for id in &t.evidence_claim_ids {
            edge(&t.id, id, "evidence", "evidence", t.depth);
        }
    }
    for e in &state.edges {
        let kind = serde_json::json!(e.kind).as_str().unwrap().to_string();
        edges.push(StarEdge {
            id: e.id.clone(),
            source: e.from_claim_id.clone(),
            target: e.to_claim_id.clone(),
            kind: kind.clone(),
            relation: kind,
            valid_from_depth: e.depth,
            weight: e.weight,
            invalid_at_depth: None,
        });
    }
    Ok(StarMap {
        state,
        points,
        edges,
    })
}
