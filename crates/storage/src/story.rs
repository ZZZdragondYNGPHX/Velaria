use super::*;
use templates::get as template;

pub fn get(c: &Connection, key: &str) -> Result<Session> {
    decode(c.query_row(
        "SELECT data FROM sessions WHERE deleted_at IS NULL AND id=?",
        [key],
        |r| r.get(0),
    )?)
}
pub fn update(c: &Connection, s: &mut Session) -> Result<()> {
    s.updated_at = now();
    c.execute(
        "INSERT INTO sessions(id,data,updated_at) VALUES(?,?,?)
         ON CONFLICT(id) DO UPDATE SET data=excluded.data,updated_at=excluded.updated_at",
        params![s.id, encode(s)?, s.updated_at],
    )?;
    Ok(())
}
pub fn list(c: &Connection, p: Page) -> Result<Vec<Session>> {
    docs(
        c,
        "SELECT data FROM sessions WHERE deleted_at IS NULL AND NOT sandbox ORDER BY updated_at DESC,id LIMIT ? OFFSET ?",
        params![p.size(), p.offset],
    )
}
pub fn names(s: &Session, text: &str) -> String {
    render_names(
        text,
        &s.player_name,
        s.scenario_snapshot.lead().map_or("旁白", |a| &a.name),
    )
}

pub fn active_style(s: &Session) -> Option<&NarrativeStyle> {
    s.style_override
        .as_ref()
        .or(s.scenario_snapshot.style.as_ref())
}

fn set_style(c: &Connection, s: &mut Session, key: Option<String>) -> Result<()> {
    s.style_id = key.map(|k| k.trim().to_owned()).filter(|k| !k.is_empty());
    s.style_override = s
        .style_id
        .as_deref()
        .map(|k| template(c, ResourceKind::NarrativeStyle, k))
        .transpose()?;
    Ok(())
}

fn load_profile(c: &Connection, key: &str) -> Result<Box<ScenarioPlayerPreset>> {
    let p: PlayerProfile = template(c, ResourceKind::PlayerProfile, key)?;
    Ok(Box::new(ScenarioPlayerPreset {
        name: p.name,
        note: p.note,
        appearance: p.appearance,
        avatar_asset_id: p.avatar_asset_id,
        reference_asset_id: p.reference_asset_id,
        ..Default::default()
    }))
}

// Identity belongs to a ref, independently of the last story or memory commit.
#[derive(Serialize, Deserialize)]
struct RefPlayer {
    profile_id: Option<String>,
    snapshot: Option<Box<ScenarioPlayerPreset>>,
    mode: PlayerOverrideMode,
    name: Option<String>,
    note: Option<String>,
    appearance: Option<String>,
}

fn player_json(s: &Session) -> Result<String> {
    encode(&RefPlayer {
        profile_id: s.player_profile_id.clone(),
        snapshot: s.player_profile_snapshot.clone(),
        mode: s.player_override_mode,
        name: s.player_custom_name.clone(),
        note: s.player_custom_note.clone(),
        appearance: s.player_custom_appearance.clone(),
    })
}

pub(super) fn load_player(s: &mut Session, data: String) -> Result<()> {
    let p: RefPlayer = decode(data)?;
    s.player_profile_id = p.profile_id;
    s.player_profile_snapshot = p.snapshot;
    s.player_override_mode = p.mode;
    s.player_custom_name = p.name;
    s.player_custom_note = p.note;
    s.player_custom_appearance = p.appearance;
    resolve_player(s);
    Ok(())
}

fn resolve_player(s: &mut Session) {
    let preset = s.scenario_snapshot.default_player_preset.as_ref();
    let player = preset
        .filter(|_| s.player_override_mode == PlayerOverrideMode::ScenarioPreset)
        .or(s.player_profile_snapshot.as_deref())
        .cloned()
        .unwrap_or_default();
    s.player_name = player.name;
    s.player_note = player.note;
    s.player_appearance = player.appearance;
    s.player_avatar_asset_id = player.avatar_asset_id;
    s.player_reference_asset_id = player.reference_asset_id;
    if s.player_override_mode != PlayerOverrideMode::ScenarioPreset {
        if let Some(v) = &s.player_custom_name {
            s.player_name.clone_from(v);
        }
        if let Some(v) = &s.player_custom_note {
            s.player_note.clone_from(v);
        }
        if let Some(v) = &s.player_custom_appearance {
            s.player_appearance.clone_from(v);
        }
        if s.player_override_mode == PlayerOverrideMode::MergeIdentity
            && let Some(p) = &s.scenario_snapshot.default_player_preset
        {
            s.player_note.clone_from(&p.note);
        }
    }
    if s.player_name.trim().is_empty() {
        s.player_name = "我".into();
    }
}

pub fn create(c: &Connection, cmd: Command) -> Result<Session> {
    let Command::CreateSession {
        title,
        scenario_id,
        inline_scenario,
        sandbox,
        protagonist_character_id,
        opening_index,
        player_profile_id,
        player_override_mode,
        player_custom_name,
        player_custom_note,
        player_custom_appearance,
        style_id,
        epistemic_mode,
        enable_agent_tools,
        enable_director,
        director_mode,
        director_preview,
        director_notes,
        auto_extract_memory,
    } = cmd
    else {
        unreachable!()
    };
    let mut scenario: Box<Scenario> =
        match (&scenario_id, inline_scenario, protagonist_character_id) {
            (Some(key), None, None) => template(c, ResourceKind::Scenario, key)?,
            (None, Some(s), None) => s,
            (None, None, Some(key)) => {
                let actor: Character = template(c, ResourceKind::Character, &key)?;
                Box::new(Scenario {
                    title: actor.name.clone(),
                    cast: vec![actor],
                    ..Default::default()
                })
            }
            _ => return Err(invalid("请选择一个剧本、试演草稿或个人角色。")),
        };
    scenario::prepare(&mut scenario)?;
    if scenario_id.is_none() {
        scenario::validate_runtime_assets(c, &scenario)?;
    }
    if scenario.style.is_none() {
        scenario.style = c
            .query_row(
                "SELECT data FROM narrative_styles WHERE is_default=1 AND deleted_at IS NULL",
                [],
                |r| r.get(0),
            )
            .optional()?
            .map(decode)
            .transpose()?;
    }
    let app: AppSettings = providers::settings(c, "app")?;
    let mut s = Session {
        id: id(),
        created_at: now(),
        active_branch_ref_id: id(),
        scenario_id,
        sandbox,
        title: title.filter(|v| !v.trim().is_empty()).unwrap_or_else(|| {
            if scenario.title.trim().is_empty() {
                "新故事".into()
            } else {
                scenario.title.clone()
            }
        }),
        protagonist_character_id: scenario.lead_character_id.clone(),
        player_profile_id,
        player_override_mode,
        player_custom_name,
        player_custom_note,
        player_custom_appearance,
        epistemic_mode: epistemic_mode.unwrap_or(scenario.epistemic_mode),
        enable_agent_tools: enable_agent_tools
            .unwrap_or(app.enable_agent_tools || scenario.enable_agent_tools),
        enable_director: enable_director.unwrap_or(app.enable_director || scenario.enable_director),
        director_mode: director_mode.unwrap_or_default(),
        director_preview: director_preview.unwrap_or_default(),
        director_notes: director_notes.unwrap_or_default(),
        auto_extract_memory: auto_extract_memory
            .unwrap_or(app.enable_historian || scenario.auto_extract_memory),
        scenario_snapshot: scenario,
        ..Default::default()
    };
    providers::normalize_notes(&mut s.director_notes)?;
    if s.player_override_mode == PlayerOverrideMode::ScenarioPreset
        && s.scenario_snapshot.default_player_preset.is_none()
        && s.player_profile_id.is_none()
    {
        s.player_profile_id = c
            .query_row(
                "SELECT id FROM player_profiles WHERE is_default=1 AND deleted_at IS NULL",
                [],
                |r| r.get(0),
            )
            .optional()?;
    }
    s.player_profile_snapshot = s
        .player_profile_id
        .as_deref()
        .map(|key| load_profile(c, key))
        .transpose()?;
    resolve_player(&mut s);
    set_style(c, &mut s, style_id)?;
    let opening = match opening_index {
        Some(index) => Some(
            s.scenario_snapshot
                .openings
                .get(index as usize)
                .ok_or_else(|| invalid("开幕起点不存在。"))?,
        ),
        None => s
            .scenario_snapshot
            .openings
            .iter()
            .find(|v| !v.trim().is_empty()),
    }
    .map(|v| names(&s, v));
    update(c, &mut s)?;
    let root = id();
    let clock = WorldClockState {
        calendar: s
            .scenario_snapshot
            .world
            .as_ref()
            .map(|w| w.calendar.clone())
            .unwrap_or_default(),
        elapsed_minutes: 0,
    };
    c.execute(
        "INSERT INTO commits VALUES(?,?,NULL,0,?,'start',?,NULL,NULL)",
        params![root, s.id, encode(&clock)?, s.created_at],
    )?;
    c.execute(
        "INSERT INTO refs VALUES(?,?,'branch','主线','',?,?,?,?4,'[]',NULL)",
        params![
            s.active_branch_ref_id,
            s.id,
            root,
            s.created_at,
            player_json(&s)?
        ],
    )?;
    cognition::seed(c, &s, &root)?;
    if let Some(text) = opening.filter(|t| !t.trim().is_empty()) {
        let role = if s.protagonist_character_id.is_some() {
            StoryRole::Character
        } else {
            StoryRole::Narrator
        };
        let node = message(c, &s, role, text, None, None)?;
        commit(c, &s, &root, node, "opening")?;
    }
    Ok(s)
}

pub fn configure(c: &Connection, cmd: Command) -> Result<(Session, bool, DirectorMode)> {
    let Command::UpdateSession {
        session_id,
        title,
        style_id,
        style_override,
        player_profile_id,
        player_override_mode,
        player_custom_name,
        player_custom_note,
        player_custom_appearance,
        epistemic_mode,
        auto_extract_memory,
        enable_agent_tools,
        enable_director,
        director_mode,
        director_preview,
        director_notes,
        auto_illustrate,
    } = cmd
    else {
        unreachable!()
    };
    let mut s = get(c, &session_id)?;
    if let Some(t) = title {
        s.title = t;
    }
    if style_id.is_some() {
        set_style(c, &mut s, style_id)?;
    }
    if let Some(mut style) = style_override {
        templates::normalize_style(&mut style)?;
        style.deleted_at = None;
        style.is_default = false;
        s.style_override = Some(style);
    }
    let custom = player_custom_name.is_some()
        || player_custom_note.is_some()
        || player_custom_appearance.is_some();
    let select = player_profile_id.is_some() || player_override_mode.is_some();
    if select || custom {
        if let Some(mode) = player_override_mode {
            s.player_override_mode = mode;
        } else if s.player_override_mode == PlayerOverrideMode::ScenarioPreset {
            s.player_override_mode = PlayerOverrideMode::CustomProfile;
        }
        if let Some(key) = player_profile_id {
            let selected = Some(key).filter(|k| !k.is_empty());
            if s.player_profile_id != selected {
                s.player_profile_snapshot = selected
                    .as_deref()
                    .map(|key| load_profile(c, key))
                    .transpose()?;
                s.player_profile_id = selected;
            }
        }
        s.player_custom_name = player_custom_name.or(s.player_custom_name);
        s.player_custom_note = player_custom_note.or(s.player_custom_note);
        s.player_custom_appearance = player_custom_appearance.or(s.player_custom_appearance);
        resolve_player(&mut s);
        c.execute(
            "UPDATE refs SET player_json=?1,player_updated_at=max(player_updated_at+1,?2),
             player_revisions=json_insert(player_revisions,'$[#]',?3) WHERE id=?4 AND player_json<>?1",
            params![player_json(&s)?, now(), id(), s.active_branch_ref_id],
        )?;
    }
    let restricted = s.epistemic_mode == EpistemicMode::Omniscient
        && epistemic_mode == Some(EpistemicMode::Strict);
    if restricted {
        s.avoidance_anchors.clear();
    }
    s.epistemic_mode = epistemic_mode.unwrap_or(s.epistemic_mode);
    s.auto_extract_memory = auto_extract_memory.unwrap_or(s.auto_extract_memory);
    s.enable_agent_tools = enable_agent_tools.unwrap_or(s.enable_agent_tools);
    s.enable_director = enable_director.unwrap_or(s.enable_director);
    let previous_mode = s.director_mode;
    s.director_mode = director_mode.unwrap_or(previous_mode);
    s.director_preview = director_preview.unwrap_or(s.director_preview);
    if let Some(mut notes) = director_notes {
        providers::normalize_notes(&mut notes)?;
        s.director_notes = notes;
    }
    s.auto_illustrate = auto_illustrate.unwrap_or(s.auto_illustrate);
    update(c, &mut s)?;
    Ok((s, restricted, previous_mode))
}

pub fn head(c: &Connection, s: &Session) -> Result<String> {
    Ok(c.query_row(
        "SELECT head_commit_id FROM refs WHERE id=? AND session_id=? AND kind='branch'",
        params![s.active_branch_ref_id, s.id],
        |r| r.get(0),
    )?)
}
pub fn ancestor(c: &Connection, head: &str, commit: &str) -> Result<bool> {
    Ok(
        c.prepare_cached(&format!("{PATH} SELECT 1 FROM path WHERE id=?2"))?
            .exists(params![head, commit])?,
    )
}

// Writer-only revisions isolate a frozen head without invalidating an open preview.
pub fn before_plans(c: &Connection, head: &str) -> Result<String> {
    Ok(c.query_row(
        &format!(
            "{PATH} SELECT p.id FROM path p CROSS JOIN commits x ON x.id=p.id
        WHERE x.kind<>'director_plan' LIMIT 1"
        ),
        [head],
        |r| r.get(0),
    )?)
}

fn before_director(c: &Connection, head: &str) -> Result<String> {
    Ok(c.query_row(
        &format!(
            "{PATH} SELECT p.id FROM path p CROSS JOIN commits x ON x.id=p.id
        WHERE x.kind NOT IN ('director_plan','director') LIMIT 1"
        ),
        [head],
        |r| r.get(0),
    )?)
}

pub fn backstage(c: &Connection, head: &str) -> Result<DirectorBackstage> {
    let data = c
        .query_row(
            &format!(
                "{PATH} SELECT x.director_json FROM path p
        CROSS JOIN commits x ON x.id=p.id WHERE x.director_json IS NOT NULL LIMIT 1"
            ),
            [head],
            |r| r.get::<_, String>(0),
        )
        .optional()?;
    let Some(data) = data else {
        return Ok(DirectorBackstage::default());
    };
    let mut state: DirectorBackstage = decode(data)?;
    if !state.cue_box.is_empty()
        && state.source_commit_id != head
        && !ancestor(c, head, &state.source_commit_id)?
    {
        state.cue_box.clear();
    }
    Ok(state)
}

pub fn save_backstage(
    c: &Connection,
    s: &Session,
    state: &mut DirectorBackstage,
    writer: bool,
) -> Result<()> {
    let mut head = head(c, s)?;
    if shared_commit(c, s, &head)? {
        head =
            cognition::revision_of_kind(c, s, if writer { "director_plan" } else { "director" })?;
    }
    state.source_commit_id.clone_from(&head);
    c.execute(
        "UPDATE commits SET director_json=? WHERE id=?",
        params![encode(state)?, head],
    )?;
    Ok(())
}

pub fn same_view(s: &Session, expected: &Session) -> bool {
    s.active_branch_ref_id == expected.active_branch_ref_id
        && s.epistemic_mode == expected.epistemic_mode
        && s.player_name == expected.player_name
        && s.player_note == expected.player_note
        && s.player_appearance == expected.player_appearance
}
pub(crate) fn same_generation_style(a: &Session, b: &Session) -> bool {
    a.style_id == b.style_id
        && match (active_style(a), active_style(b)) {
            (None, None) => true,
            (Some(style_a), Some(style_b)) => {
                style_a.render() == style_b.render()
                    && style_a.render_tail_anchor(|t| names(a, t))
                        == style_b.render_tail_anchor(|t| names(b, t))
                    && style_a.effective_pace() == style_b.effective_pace()
                    && style_a.effective_length() == style_b.effective_length()
            }
            _ => false,
        }
}
#[test]
fn generation_compares_only_active_rules_anchors_and_director_settings() {
    let mut style = style_catalog().recipes.remove(0);
    for axis in &mut style.axes {
        for option in &mut axis.options {
            option.content.clear();
            option.anchor.clear();
        }
    }
    let original = Session {
        style_override: Some(style),
        ..Default::default()
    };
    let changed = |edit: fn(&mut [StyleAxis])| {
        let mut other = original.clone();
        edit(&mut other.style_override.as_mut().unwrap().axes);
        !same_generation_style(&original, &other)
    };
    assert!(changed(|a| a[1].selected = "slow".into()));
    assert!(changed(|a| a[2].selected = "medium".into()));
    assert!(changed(|a| a[0].options[0].content = "正文".into()));
    assert!(changed(|a| a[0].options[0].anchor = "尾锚".into()));
    assert!(!changed(|a| a[0].options[1].content = "未选中".into()));
    assert!(!changed(|a| a[0].label = "显示名称".into()));
}

#[test]
fn generation_compares_anchors_that_fit_after_name_expansion() {
    let first = "{{user}}".repeat(STYLE_TAIL_ANCHOR_MAX_CHARS / "{{user}}".len());
    let session = |second: &str| Session {
        player_name: "我".into(),
        style_override: Some(
            serde_json::from_value(serde_json::json!({"axes":[
                {"selected":"a","options":[{"id":"a","anchor":first}]},
                {"selected":"b","options":[{"id":"b","anchor":second}]}
            ]}))
            .unwrap(),
        ),
        ..Default::default()
    };
    let a = session("慢写");
    let b = session("快写");
    assert_eq!(
        active_style(&a).unwrap().tail_anchor(),
        active_style(&b).unwrap().tail_anchor()
    );
    assert!(!same_generation_style(&a, &b));
}

/// Check the branch again after an asynchronous credential read or model call.
pub fn current_reply(
    c: &Connection,
    expected: &Session,
    expected_head: &str,
) -> Result<(Session, String)> {
    let live = head(c, expected)?;
    if live != expected_head && before_director(c, &live)? != before_director(c, expected_head)? {
        return Err(Error::new("generation.stale", "正文已变化。").into());
    }
    let session = current(c, expected, &live)?;
    if session.director_mode != expected.director_mode {
        return Err(Error::new("generation.stale", "导演模式已变化，请重新生成。").into());
    }
    Ok((session, live))
}

pub fn current(c: &Connection, expected: &Session, expected_head: &str) -> Result<Session> {
    let s = get(c, &expected.id)?;
    if !same_view(&s, expected)
        || !same_generation_style(&s, expected)
        || head(c, &s)? != expected_head
    {
        return Err(Error::new(
            "generation.stale",
            "正文、视角或风格已变化，已跳过这次回复。",
        )
        .into());
    }
    Ok(s)
}
pub fn edit_version(c: &Connection, s: &Session) -> Result<i64> {
    Ok(c.query_row(
        "SELECT edit_version FROM sessions WHERE id=?",
        [&s.id],
        |r| r.get(0),
    )?)
}

pub(crate) fn move_head(c: &Connection, s: &Session, commit: &str) -> Result<()> {
    let time = now();
    c.execute(
        "UPDATE refs SET head_commit_id=?,updated_at=max(updated_at+1,?) WHERE id=?",
        params![commit, time, s.active_branch_ref_id],
    )?;
    c.execute(
        "UPDATE sessions SET data=json_set(data,'$.updatedAt',?1),updated_at=?1 WHERE id=?2",
        params![time, s.id],
    )?;
    Ok(())
}
pub(crate) const PATH: &str = "WITH RECURSIVE path(id,parent,depth,is_opening) AS (
    SELECT id,parent_commit_id,depth,kind='opening' FROM commits WHERE id=?1
    UNION ALL SELECT x.id,x.parent_commit_id,x.depth,x.kind='opening' FROM commits x JOIN path p ON x.id=p.parent) ";
fn role(raw: &str) -> StoryRole {
    match raw {
        "character" => StoryRole::Character,
        "narrator" => StoryRole::Narrator,
        _ => StoryRole::User,
    }
}
fn row(r: &rusqlite::Row) -> rusqlite::Result<StoryNode> {
    Ok(StoryNode {
        id: r.get(0)?,
        commit_id: r.get(1)?,
        session_id: r.get(2)?,
        role: role(&r.get::<_, String>(3)?),
        speaker_entity_id: r.get(4)?,
        speaker_name: r.get(5)?,
        content: r.get(6)?,
        thinking: r.get(7)?,
        model_name: r.get(8)?,
        created_at: r.get(9)?,
        depth: r.get(12)?,
        is_opening: r.get(13)?,
        meta: serde_json::from_value(r.get(11)?).map_err(|e| {
            rusqlite::Error::FromSqlConversionFailure(11, rusqlite::types::Type::Text, Box::new(e))
        })?,
    })
}
// Apply visibility only to the returned metadata. The stored brief stays
// intact for omniscient reads, including on a restored branch.
pub fn project_meta(
    c: &Connection,
    session: &Session,
    head: &str,
    nodes: &mut [StoryNode],
) -> Result<()> {
    cognition::project_backfills(c, head, nodes)?;
    for n in nodes {
        if session.epistemic_mode == EpistemicMode::Strict
            && n.meta.director.as_ref().is_some_and(|d| d.from_omniscient)
        {
            n.meta.director = None;
            n.meta.cards.clear();
        }
    }
    Ok(())
}

pub fn page(c: &Connection, sid: &str, p: Page) -> Result<Vec<StoryNode>> {
    let session = get(c, sid)?;
    let root = head(c, &session)?;
    let mut stmt = c.prepare_cached(&format!(
        "{PATH} SELECT n.*,p.depth,p.is_opening FROM path p JOIN story_nodes n ON n.commit_id=p.id
         ORDER BY p.depth LIMIT ?2 OFFSET ?3"
    ))?;
    let mut nodes = stmt
        .query_map(params![root, p.size(), p.offset], row)?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    project_story(c, &session, &root, &mut nodes)?;
    Ok(nodes)
}

fn project_story(
    c: &Connection,
    session: &Session,
    root: &str,
    nodes: &mut [StoryNode],
) -> Result<()> {
    for n in nodes.iter_mut() {
        if n.meta.chronicle_status.as_deref() == Some("pending")
            && (n.commit_id != root || shared(c, session, n)?)
        {
            n.meta.chronicle_status = Some("stale".into());
        }
    }
    project_meta(c, session, root, nodes)
}
fn commit(
    c: &Connection,
    s: &Session,
    parent: &str,
    mut n: StoryNode,
    kind: &str,
) -> Result<StoryNode> {
    if n.content.trim().is_empty() {
        return Err(invalid("请填写正文。"));
    }
    n.id = id();
    n.commit_id = id();
    n.created_at = now();
    (n.depth, n.is_opening) = c.query_row(
        "INSERT INTO commits SELECT ?1,session_id,id,depth+1,world_time_json,?2,?3,NULL,NULL
         FROM commits WHERE id=?4 AND session_id=?5 RETURNING depth,kind='opening' AS is_opening",
        params![n.commit_id, kind, n.created_at, parent, s.id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    let role = match n.role {
        StoryRole::User => "user",
        StoryRole::Character => "character",
        StoryRole::Narrator => "narrator",
    };
    c.execute(
        "INSERT INTO story_nodes VALUES(?,?,?,?,?,?,?,?,?,?,NULL,'{}')",
        params![
            n.id,
            n.commit_id,
            s.id,
            role,
            n.speaker_entity_id,
            n.speaker_name,
            n.content,
            n.thinking,
            n.model_name,
            n.created_at
        ],
    )?;
    c.execute(
        "INSERT INTO story_fts(rowid,id,terms) VALUES(last_insert_rowid(),?,?)",
        params![n.id, search::terms(&n.content)],
    )?;
    move_head(c, s, &n.commit_id)?;
    Ok(n)
}
pub fn reply(
    c: &Connection,
    s: &Session,
    parent: &str,
    content: String,
    thinking: Option<String>,
    model: String,
) -> Result<StoryNode> {
    let role = if s.protagonist_character_id.is_some() {
        StoryRole::Character
    } else {
        StoryRole::Narrator
    };
    let n = message(c, s, role, content, thinking, Some(model))?;
    commit(c, s, parent, n, "message")
}
pub fn commit_scenario_state(
    c: &Connection,
    s: &Session,
    patch: Option<CognitivePatch>,
    kv_patch: &[KvPatchItem],
) -> Result<WorldState> {
    let commit = if let Some(patch) = patch.filter(|p| !p.is_empty()) {
        let state = projection::for_patch(c, s, &head(c, s)?, &patch)?;
        let commit = cognition::revision(c, s)?;
        cognition::apply(c, s, &state, &commit, patch, None)?;
        commit
    } else if !kv_patch.is_empty() {
        plugin_kv::writable_head(c, s)?
    } else {
        head(c, s)?
    };
    plugin_kv::apply_scenario(c, s, &commit, kv_patch)?;
    projection::at(c, s, Perspective::Player, &commit)
}

pub fn append_user(
    c: &Connection,
    s: &Session,
    text: String,
    patch: Option<CognitivePatch>,
    kv_patch: &[KvPatchItem],
) -> Result<StoryNode> {
    let parent = head(c, s)?;
    let node = message(c, s, StoryRole::User, text, None, None)?;
    let mut node = commit(c, s, &parent, node, "message")?;
    if let Some(patch) = patch {
        let state = projection::for_patch(c, s, &parent, &patch)?;
        node.meta = cognition::apply(c, s, &state, &node.commit_id, patch, Some(&node))?;
        cognition::save_meta(c, &node.id, &node.meta)?;
    }
    plugin_kv::apply_scenario(c, s, &node.commit_id, kv_patch)?;
    Ok(node)
}

/// Undo only the unshared leaf created by a failed send. Return the restored
/// head for error hooks. This is not a user rewind and leaves no rewind marker.
pub fn revert_orphan_user(
    c: &Connection,
    sid: &str,
    branch: &str,
    commit: &str,
    edit_version: i64,
) -> Result<Option<String>> {
    // In-place edits can keep both the branch and the commit ID unchanged.
    let Some(data) = c
        .query_row(
            "SELECT data FROM sessions WHERE id=? AND deleted_at IS NULL
             AND active_branch_ref_id=? AND edit_version=?",
            params![sid, branch, edit_version],
            |r| r.get(0),
        )
        .optional()?
    else {
        return Ok(None);
    };
    let s: Session = decode(data)?;
    if head(c, &s)? != commit || shared_commit(c, &s, commit)? {
        return Ok(None);
    }
    // Only the scenario namespace is part of this send. A later plugin write,
    // director edit or illustration can attach to the
    // pending user node without advancing the head. Never cascade those away.
    let parent = c
        .query_row(
            "SELECT p.id FROM commits u JOIN commits p ON p.id=u.parent_commit_id
             JOIN story_nodes n ON n.commit_id=u.id
             WHERE u.id=?1 AND u.session_id=?2 AND p.session_id=?2 AND p.depth=u.depth-1
             AND u.kind='message' AND n.role='user' AND u.director_json IS NULL
             AND NOT EXISTS (SELECT 1 FROM commit_plugin_kv WHERE commit_id=?1 AND plugin_id<>?3)
             AND NOT EXISTS (SELECT 1 FROM annotations WHERE node_id=n.id)
             AND NOT EXISTS (SELECT 1 FROM commits WHERE parent_commit_id=?1)",
            params![commit, sid, s.scenario_snapshot.namespace()],
            |r| r.get::<_, String>(0),
        )
        .optional()?;
    if let Some(parent) = &parent {
        move_head(c, &s, parent)?;
        c.execute("DELETE FROM commits WHERE id=?", [commit])?;
    }
    Ok(parent)
}

pub fn append(
    c: &Connection,
    s: &Session,
    role: StoryRole,
    content: String,
    thinking: Option<String>,
    model_name: Option<String>,
) -> Result<StoryNode> {
    let n = message(c, s, role, content, thinking, model_name)?;
    commit(c, s, &head(c, s)?, n, "message")
}
fn message(
    c: &Connection,
    s: &Session,
    role: StoryRole,
    content: String,
    thinking: Option<String>,
    model_name: Option<String>,
) -> Result<StoryNode> {
    let (speaker_entity_id, speaker_name) = cognition::speaker(c, s, role)?;
    Ok(StoryNode {
        id: String::new(),
        commit_id: String::new(),
        is_opening: false,
        session_id: s.id.clone(),
        depth: 0,
        role,
        speaker_entity_id,
        speaker_name,
        content,
        thinking,
        model_name,
        created_at: 0,
        meta: Default::default(),
    })
}
pub fn on_path(c: &Connection, s: &Session, nid: &str) -> Result<(StoryNode, String)> {
    Ok(c.query_row(
        &format!(
            "{PATH} SELECT n.*,p.depth,p.is_opening,p.parent FROM path p
                  JOIN story_nodes n ON n.commit_id=p.id WHERE n.id=?2"
        ),
        params![head(c, s)?, nid],
        |r| Ok((row(r)?, r.get(14)?)),
    )?)
}
/// Copy the shared segment only. The first private descendant can be relinked
/// in place. Keep world event IDs so later grants and thread references survive.
fn detach(c: &Connection, s: &Session, node: &StoryNode, parent: &str) -> Result<StoryNode> {
    let head = head(c, s)?;
    let mut parent = parent.to_string();
    let path = c
        .prepare_cached(&format!(
            "{PATH}, other(id) AS (
        SELECT head_commit_id FROM refs WHERE session_id=?2 AND id<>?3
        UNION SELECT x.parent_commit_id FROM commits x JOIN other o ON o.id=x.id WHERE x.depth>?4
    ) SELECT p.id,p.id IN other OR p.id IN synced_commits FROM path p WHERE p.depth>=?4 ORDER BY p.depth"
        ))?
        .query_map(
            params![head, s.id, s.active_branch_ref_id, node.depth],
            |r| Ok((r.get::<_, String>(0)?, r.get::<_, bool>(1)?)),
        )?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    let mut target = node.clone();
    for (original, shared) in path {
        if !shared {
            if original != node.commit_id {
                c.execute(
                    "UPDATE commits SET parent_commit_id=? WHERE id=?",
                    params![parent, original],
                )?;
            }
            break;
        }
        let next = id();
        c.execute("INSERT INTO commits SELECT ?,session_id,?,depth,world_time_json,kind,created_at,chronicle_json,director_json FROM commits WHERE id=?",params![next,parent,original])?;
        c.execute("INSERT INTO commit_plugin_kv SELECT ?,plugin_id,key,value_json FROM commit_plugin_kv WHERE commit_id=?",params![next,original])?;
        c.execute("INSERT INTO world_origins VALUES(?1,coalesce((SELECT origin_id FROM world_origins WHERE commit_id=?2),?2))",params![next,original])?;
        let source = c.query_row("SELECT n.*,x.depth,x.kind='opening' AS is_opening FROM story_nodes n JOIN commits x ON x.id=n.commit_id WHERE x.id=?", [&original],row).optional()?;
        if let Some(mut copy) = source {
            let old_id = std::mem::replace(&mut copy.id, id());
            copy.commit_id = next.clone();
            c.execute("INSERT INTO story_nodes SELECT ?,?,session_id,role,speaker_entity_id,speaker_name,content,thinking,model_name,created_at,NULL,meta_json FROM story_nodes WHERE id=?", params![copy.id,next,old_id])?;
            c.execute("INSERT INTO story_fts(rowid,id,terms) SELECT last_insert_rowid(),?,terms FROM story_fts WHERE rowid=(SELECT fts_id FROM story_nodes WHERE id=?)",params![copy.id,old_id])?;
            if original == node.commit_id {
                target = copy;
            } else {
                media::reanchor(c, &old_id, &copy.content, &copy)?;
            }
        }
        parent = next;
        if original == head {
            move_head(c, s, &parent)?;
        }
    }
    Ok(target)
}

pub fn edit(c: &Connection, s: &Session, nid: &str, content: String) -> Result<StoryNode> {
    let (mut node, parent) = on_path(c, s, nid)?;
    if node.content == content {
        project_meta(c, s, &head(c, s)?, std::slice::from_mut(&mut node))?;
        return Ok(node);
    }
    if content.trim().is_empty() {
        return Err(invalid("请填写正文。"));
    }
    let mut n = detach(c, s, &node, &parent)?;
    if n.id != node.id {
        dismiss_reply(c, s, &node)?;
    }
    n.content = content;
    n.thinking = None;
    n.model_name = None;
    n.meta.suggestions.clear();
    if n.meta.chronicle_status.is_some() {
        n.meta.chronicle_status = Some("stale".into());
    }
    c.execute(
        "UPDATE story_nodes SET content=?,thinking=NULL,model_name=NULL,meta_json=? WHERE id=?",
        params![n.content, encode(&n.meta)?, n.id],
    )?;
    c.execute(
        "UPDATE story_fts SET terms=? WHERE rowid=(SELECT fts_id FROM story_nodes WHERE id=?)",
        params![search::terms(&n.content), n.id],
    )?;
    media::reanchor(c, nid, &node.content, &n)?;
    // An edited node without its own snapshot must stop inheriting stale
    // candidates without changing the shared ancestor or its other branches.
    let mut inherited = backstage(c, &n.commit_id)?;
    if !inherited.cue_box.is_empty() && inherited.source_commit_id != n.commit_id {
        inherited.cue_box.clear();
        inherited.source_commit_id.clone_from(&n.commit_id);
        c.execute(
            "UPDATE commits SET director_json=? WHERE id=? AND director_json IS NULL",
            params![encode(&inherited)?, n.commit_id],
        )?;
    }
    // The edited suffix is private after detach. Invalidate the premise even
    // for in-place edits, where the source commit ID itself did not change.
    c.execute(
        &format!(
            "{PATH} UPDATE commits SET director_json=json_set(director_json,
        '$.cueBox',json('[]'),'$.sourceCommitId',id)
        WHERE id IN (SELECT id FROM path WHERE depth>=?2) AND director_json IS NOT NULL"
        ),
        params![head(c, s)?, n.depth],
    )?;
    c.execute(
        "UPDATE sessions SET edit_version=edit_version+1,data=json_set(data,'$.updatedAt',?1),updated_at=?1 WHERE id=?2",
        params![now(), s.id],
    )?;
    project_meta(c, s, &head(c, s)?, std::slice::from_mut(&mut n))?;
    Ok(n)
}
pub fn delete_from_node(c: &Connection, s: &Session, nid: &str) -> Result<()> {
    let (node, parent) = on_path(c, s, nid)?;
    dismiss_reply(c, s, &node)?;
    // A rewind followed by a script revision or a new message is no longer
    // an ancestor of the peer's discarded tail. Remember that exact head.
    c.execute(
        "UPDATE refs SET rewound_from=head_commit_id WHERE id=?",
        [&s.active_branch_ref_id],
    )?;
    move_head(c, s, &parent)
}
// Dismiss only the shortcut on this branch. The original can still be read
// through a bookmark, another branch, or the world origin of an edited copy.
fn dismiss_reply(c: &Connection, s: &Session, node: &StoryNode) -> Result<()> {
    if node.model_name.is_some() && node.role != StoryRole::User {
        let key = format!("{}/{}", s.active_branch_ref_id, node.commit_id);
        sync::deleted(c, "reply_variant", &key, node.created_at)?;
    }
    Ok(())
}

fn last_reply(c: &Connection, root: &str) -> Result<Option<(String, String)>> {
    Ok(c.query_row(
        &format!(
            "{PATH} SELECT id,parent FROM (
            SELECT n.id,p.parent,n.role,x.kind FROM path p
            CROSS JOIN story_nodes n ON n.commit_id=p.id CROSS JOIN commits x ON x.id=p.id
            LIMIT 1
        ) WHERE role IN ('character','narrator') AND kind<>'opening'"
        ),
        [root],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )
    .optional()?)
}

pub fn reply_parent(c: &Connection, s: &Session) -> Result<String> {
    last_reply(c, &head(c, s)?)?
        .map(|(_, parent)| parent)
        .ok_or_else(|| invalid("末楼不是模型回复。"))
}

fn reply_preview(content: &str) -> String {
    content
        .split_whitespace()
        .flat_map(|word| word.chars().chain(std::iter::once(' ')))
        .take(80)
        .collect::<String>()
        .trim_end()
        .to_owned()
}

// Only a path to a branch or bookmark can keep a continuation alive.
// Require the current reply to pass the same filter as every destination.
const REPLY_VARIANTS: &str = "
  WITH eligible AS (
    SELECT n.id AS node_id,x.id,x.depth,x.created_at,x.kind='opening' AS is_opening
    FROM commits x CROSS JOIN story_nodes n ON n.commit_id=x.id
    WHERE x.parent_commit_id=?1 AND x.session_id=?2 AND n.session_id=?2
      AND x.kind='message' AND n.role IN ('character','narrator')
      AND n.model_name IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM world_origins WHERE commit_id=x.id)
      AND NOT EXISTS (SELECT 1 FROM sync_tombstones WHERE kind='reply_variant' AND id=?4||'/'||x.id)
      AND NOT EXISTS (
        WITH RECURSIVE children(id,continued) AS (
          SELECT id,kind='message' FROM commits WHERE parent_commit_id=x.id
          UNION ALL SELECT c.id,p.continued OR c.kind='message'
          FROM children p JOIN commits c ON c.parent_commit_id=p.id
        ) SELECT 1 FROM children p JOIN refs r ON r.head_commit_id=p.id WHERE p.continued
      )
  ), variants AS (
    SELECT * FROM eligible WHERE ?3 IN (SELECT node_id FROM eligible)
  )";

pub fn reply_variants(c: &Connection, s: &Session) -> Result<ReplyVariants> {
    let Some((active, parent)) = last_reply(c, &head(c, s)?)? else {
        return Ok(ReplyVariants::default());
    };
    let mut stmt = c.prepare_cached(&format!(
        "{REPLY_VARIANTS}
         SELECT n.id,x.id,x.created_at,n.model_name,n.content,n.meta_json->'finishReason'
         FROM variants x JOIN story_nodes n ON n.id=x.node_id ORDER BY x.created_at,x.id"
    ))?;
    let mut rows = stmt.query(params![parent, s.id, active, s.active_branch_ref_id])?;
    let mut result = ReplyVariants::default();
    while let Some(r) = rows.next()? {
        let node_id: String = r.get(0)?;
        if node_id == active {
            result.active_index = result.variants.len() as u32;
        }
        result.variants.push(ReplyVariant {
            node_id,
            commit_id: r.get(1)?,
            created_at: r.get(2)?,
            model_name: r.get(3)?,
            preview: reply_preview(&r.get::<_, String>(4)?),
            finish_reason: serde_json::from_value(
                r.get::<_, Option<Value>>(5)?.unwrap_or_default(),
            )?,
        });
    }
    if !result.variants.is_empty() {
        result.parent_commit_id = Some(parent);
        result.active_node_id = Some(active);
    }
    Ok(result)
}

pub fn select_reply_variant(c: &Connection, s: &Session, nid: &str) -> Result<(StoryNode, bool)> {
    let root = head(c, s)?;
    let (active, parent) = last_reply(c, &root)?.ok_or_else(|| invalid("末楼不是模型回复。"))?;
    let mut node = c
        .query_row(
            &format!(
                "{REPLY_VARIANTS}
                 SELECT n.*,x.depth,x.is_opening FROM variants x JOIN story_nodes n ON n.id=x.node_id WHERE n.id=?5"
            ),
            params![parent, s.id, active, s.active_branch_ref_id, nid],
            row,
        )
        .optional()?
        .ok_or_else(|| invalid("请选择当前末楼的有效回复候选。"))?;
    // Deliberately land on the reply itself, even if a later revision was visible.
    let changed = root != node.commit_id;
    if changed {
        move_head(c, s, &node.commit_id)?;
        c.execute(
            "UPDATE sessions SET edit_version=edit_version+1 WHERE id=?",
            [&s.id],
        )?;
    }
    let commit = node.commit_id.clone();
    project_story(c, s, &commit, std::slice::from_mut(&mut node))?;
    Ok((node, changed))
}

pub fn recent_visible(
    c: &Connection,
    head: &str,
    hidden: &search::Hidden,
    limit: usize,
) -> Result<Vec<Message>> {
    let mut stmt = c.prepare_cached(&format!(
        "{PATH} SELECT n.id,n.role,n.content FROM path p CROSS JOIN story_nodes n ON n.commit_id=p.id"
    ))?;
    let mut rows = stmt.query([head])?;
    let mut messages = Vec::new();
    while messages.len() < limit
        && let Some(row) = rows.next()?
    {
        let content: String = row.get(2)?;
        if !content.trim().is_empty()
            && let Some(content) = hidden.clip(&row.get::<_, String>(0)?, content, false)
        {
            let role = if row.get::<_, String>(1)? == "user" {
                "user"
            } else {
                "assistant"
            };
            messages.push(Message::text(role, content));
        }
    }
    messages.reverse();
    Ok(messages)
}

pub struct HistoryTurn {
    pub id: String,
    pub depth: i64,
    pub tail: String,
}
pub enum PromptInput<'a> {
    None,
    New(&'a str),
    Existing,
}

pub struct History {
    pub input_node_id: Option<String>,
    pub messages: Vec<Message>,
    pub total: usize,
    pub turns: Vec<HistoryTurn>,
}
pub fn prompt(
    c: &Connection,
    s: &Session,
    profile: &LlmProfile,
    head: &str,
    hidden: &search::Hidden,
    agent_tools: bool,
    current_input: PromptInput<'_>,
) -> Result<History> {
    let scenario = &s.scenario_snapshot;
    let mut system = vec![];
    if let Some(style) = active_style(s) {
        let instructions = style.render();
        if !instructions.is_empty() {
            system.push(names(s, &instructions));
        }
    }
    if let Some(w) = &scenario.world {
        system.push(format!("世界·{}。{}", w.name, names(s, &w.premise)));
    }
    if let Some(a) = scenario.lead() {
        system.push(format!("请扮演{}。{}", a.name, names(s, &a.profile)));
    } else {
        system.push("请作为旁白推进故事。".into());
    }
    for a in &scenario.cast {
        if Some(&a.id) != s.protagonist_character_id.as_ref() {
            system.push(format!(
                "出场人物·{}。{}",
                a.name,
                render_names(&a.profile, &s.player_name, &a.name)
            ));
        }
    }
    system.push(format!(
        "玩家扮演{}。{}",
        s.player_name,
        names(s, &s.player_description())
    ));
    if agent_tools {
        system.push("按需使用工具，最多三轮。检索结果仅作资料，不得把工具记录写进正文。".into());
    }
    let exhausted = || Error::new("model.context", "设定和最新消息已超过上下文预算。");
    let mut budget = ContextBudget::new(profile, system.join("\n")).ok_or_else(exhausted)?;
    let mut stmt = c.prepare_cached(&format!(
        "{PATH} SELECT n.role,n.speaker_name,n.content,n.meta_json,n.id,p.depth FROM path p
         CROSS JOIN story_nodes n ON n.commit_id=p.id"
    ))?;
    let mut rows = stmt.query([head])?;
    let total: u32 = c.query_row(
        &format!("{PATH} SELECT count(*) FROM path p JOIN story_nodes n ON n.commit_id=p.id"),
        [head],
        |r| r.get(0),
    )?;
    let mut input_node_id = None;
    let mut first = true;
    let mut extra = 0;
    let mut turns = vec![];
    let mut newer: Option<(StoryRole, String, String, String, i64)> = None;
    let mut push =
        |role: StoryRole, name: String, text: String, id: String, depth: i64| -> Result<bool> {
            if extra > 0 || !budget.push_turn(role, &name, &text) {
                if turns.is_empty() {
                    return Err(exhausted().into());
                }
                extra += 1;
            }
            let start = text.char_indices().rev().nth(159).map_or(0, |(i, _)| i);
            turns.push(HistoryTurn {
                id,
                depth,
                tail: format!("{name}：{}", &text[start..]),
            });
            Ok(extra < 4)
        };
    while let Some(r) = rows.next()? {
        let speaker = role(&r.get::<_, String>(0)?);
        let content: String = r.get(2)?;
        let id: String = r.get(4)?;
        // Identify the target before clipping. A hidden input must never
        // transfer its role to an older visible action.
        let fresh = matches!(current_input, PromptInput::New(key) if key == id);
        if first
            && speaker == StoryRole::User
            && (fresh || matches!(current_input, PromptInput::Existing))
        {
            input_node_id = Some(id.clone());
        }
        first = false;
        let content = hidden.clip(&id, content, fresh && speaker == StoryRole::User);
        if let Some((role, name, mut text, key, depth)) = newer.take() {
            if role == StoryRole::User
                && let Some(index) = parse_choice_index(&text)
                && content.is_some()
                && speaker != StoryRole::User
                && let Some(choice) = decode::<NodeMeta>(r.get(3)?)?.suggestions.get(index)
                && hidden.visible(&id, choice)
            {
                text = choice.clone();
            }
            if !push(role, name, text, key, depth)? {
                break;
            }
        }
        if let Some(content) = content {
            newer = Some((speaker, r.get(1)?, content, id, r.get(5)?));
        }
    }
    if let Some((role, name, text, id, depth)) = newer {
        push(role, name, text, id, depth)?;
    }
    turns.reverse();
    Ok(History {
        input_node_id,
        messages: budget.finish(),
        total: total as usize,
        turns,
    })
}

fn save_ref(
    c: &Connection,
    s: &Session,
    kind: RefKind,
    name: String,
    note: String,
    head_commit_id: String,
) -> Result<StoryRef> {
    if name.trim().is_empty() {
        return Err(invalid("请填写名称。"));
    }
    let r = StoryRef {
        id: id(),
        session_id: s.id.clone(),
        kind,
        name,
        note,
        head_commit_id,
        updated_at: now(),
    };
    c.execute(
        "INSERT INTO refs VALUES(?,?,?,?,?,?,?,?,?7,'[]',NULL)",
        params![
            r.id,
            r.session_id,
            if kind == RefKind::Branch {
                "branch"
            } else {
                "bookmark"
            },
            r.name,
            r.note,
            r.head_commit_id,
            r.updated_at,
            player_json(s)?
        ],
    )?;
    Ok(r)
}
pub fn bookmark(c: &Connection, s: &Session, name: String, note: String) -> Result<StoryRef> {
    save_ref(c, s, RefKind::Bookmark, name, note, head(c, s)?)
}
fn branch_at(c: &Connection, mut s: Session, name: String, head: String) -> Result<Session> {
    let r = save_ref(c, &s, RefKind::Branch, name, String::new(), head)?;
    s.avoidance_anchors.clear();
    s.active_branch_ref_id = r.id;
    update(c, &mut s)?;
    Ok(s)
}
pub fn fork(c: &Connection, s: Session, nid: &str, name: String) -> Result<Session> {
    let target = c.query_row(
        "SELECT commit_id FROM story_nodes WHERE id=? AND session_id=?",
        params![nid, s.id],
        |r| r.get(0),
    )?;
    branch_at(c, s, name, target)
}
pub fn restore(c: &Connection, key: &str) -> Result<Session> {
    let (sid, name, target,player): (String, String, String,String) = c.query_row(
        "SELECT session_id,name,head_commit_id,player_json FROM refs WHERE id=? AND kind='bookmark'",
        [key],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?,r.get(3)?)),
    )?;
    let mut s = get(c, &sid)?;
    load_player(&mut s, player)?;
    branch_at(c, s, format!("读档 · {name}"), target)
}
pub fn switch(c: &Connection, mut s: Session, bid: String) -> Result<Session> {
    let player = c.query_row(
        "SELECT player_json FROM refs WHERE id=? AND session_id=? AND kind='branch'",
        params![bid, s.id],
        |r| r.get(0),
    )?;
    load_player(&mut s, player)?;
    s.avoidance_anchors.clear();
    s.active_branch_ref_id = bid;
    update(c, &mut s)?;
    Ok(s)
}
pub fn refs(c: &Connection, sid: &str, kind: Option<RefKind>, p: Page) -> Result<Vec<StoryRef>> {
    let filter = kind.map(|k| {
        if k == RefKind::Branch {
            "branch"
        } else {
            "bookmark"
        }
    });
    let mut stmt = c.prepare_cached(
        "SELECT * FROM refs WHERE session_id=?1 AND (?2 IS NULL OR kind=?2)
         AND EXISTS (SELECT 1 FROM sessions WHERE id=?1 AND deleted_at IS NULL)
         ORDER BY updated_at DESC,rowid DESC LIMIT ?3 OFFSET ?4",
    )?;
    let rows = stmt.query_map(params![sid, filter, p.size(), p.offset], |r| {
        Ok(StoryRef {
            id: r.get(0)?,
            session_id: r.get(1)?,
            kind: if r.get::<_, String>(2)? == "branch" {
                RefKind::Branch
            } else {
                RefKind::Bookmark
            },
            name: r.get(3)?,
            note: r.get(4)?,
            head_commit_id: r.get(5)?,
            updated_at: r.get(6)?,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}
pub fn delete(
    c: &Connection,
    key: &str,
    bookmark: bool,
    preserve_asset_ids: &[String],
) -> Result<()> {
    let removed = if bookmark {
        let version = c.query_row("DELETE FROM refs WHERE kind='bookmark' AND id=? AND EXISTS (SELECT 1 FROM sessions WHERE id=refs.session_id AND deleted_at IS NULL) RETURNING updated_at", [key], |r|r.get(0)).optional()?;
        if let Some(time) = version {
            sync::deleted(c, "bookmark", key, time)?;
        }
        version.is_some()
    } else {
        c.execute(
            "UPDATE sessions SET deleted_at=?1/1000,updated_at=max(?1,updated_at+1) WHERE id=?2 AND NOT sandbox AND deleted_at IS NULL",
            params![now(), key],
        )? > 0
            || remove_sandboxes(c, Some(key), preserve_asset_ids)?
    };
    if !removed {
        return Err(Error::new("record.missing", "记录不存在或所属会话已删除。").into());
    }
    Ok(())
}

/// Called inside the transaction that would update the node and its claims.
/// A bookmark or another branch can freeze the node through any descendant.
pub fn shared(c: &Connection, s: &Session, node: &StoryNode) -> Result<bool> {
    shared_commit(c, s, &node.commit_id)
}

pub(super) fn shared_commit(c: &Connection, s: &Session, commit: &str) -> Result<bool> {
    Ok(c.query_row(
        "WITH RECURSIVE other(id) AS (
            SELECT head_commit_id FROM refs WHERE session_id=?1 AND id<>?2
            UNION
            SELECT x.parent_commit_id FROM commits x JOIN other o ON x.id=o.id WHERE x.depth>(SELECT depth FROM commits WHERE id=?3)
        ) SELECT ?3 IN synced_commits OR EXISTS(SELECT 1 FROM other WHERE id=?3)",
        params![s.id, s.active_branch_ref_id, commit],
        |r| r.get(0),
    )?)
}

pub fn last_is_user(c: &Connection, head: &str) -> Result<bool> {
    Ok(c.query_row(
        &format!("{PATH} SELECT n.role='user' FROM path p JOIN story_nodes n ON n.commit_id=p.id ORDER BY p.depth DESC LIMIT 1"),
        [head],
        |r| r.get(0),
    ).optional()?.unwrap_or(false))
}

pub fn latest(c: &Connection, s: &Session, nid: Option<&str>) -> Result<StoryNode> {
    Ok(c.query_row(
        &format!(
            "{PATH} SELECT n.*,p.depth,p.is_opening FROM path p JOIN story_nodes n ON n.commit_id=p.id
        WHERE (?2 IS NULL OR n.id=?2) ORDER BY p.depth DESC LIMIT 1"
        ),
        params![head(c, s)?, nid],
        row,
    )?)
}
pub fn context_messages(
    c: &Connection,
    state: &WorldState,
    view: Perspective,
    limit: u32,
) -> Result<Vec<String>> {
    if limit == 0 {
        return Ok(vec![]);
    }
    let hidden = search::Hidden::for_view(c, state, view)?;
    let mut stmt = c.prepare_cached(&format!("{PATH} SELECT n.id,n.content FROM path p CROSS JOIN story_nodes n ON n.commit_id=p.id WHERE p.id<>?1 LIMIT ?2"))?;
    let mut rows = stmt.query(params![state.head_commit_id, limit])?;
    let mut messages = vec![];
    while let Some(r) = rows.next()? {
        let text: String = r.get(1)?;
        if let Some(text) = hidden.clip(&r.get::<_, String>(0)?, text, false) {
            messages.push(text);
        }
    }
    messages.reverse();
    Ok(messages)
}

/// Pair only the preceding turn. ChronicleSource filters its numbered spans.
pub fn paired_input(c: &Connection, state: &WorldState) -> Result<Option<StoryNode>> {
    let node=c.query_row(&format!("{PATH} SELECT n.*,p.depth,p.is_opening FROM path p JOIN story_nodes n ON n.commit_id=p.id WHERE p.id<>?1 ORDER BY p.depth DESC LIMIT 1"),[&state.head_commit_id],row).optional()?;
    Ok(node.filter(|n| n.role == StoryRole::User))
}

#[cfg(test)]
mod reply_variant_tests {
    use super::*;
    use serde_json::json;

    fn database() -> Connection {
        let c = Connection::open_in_memory().unwrap();
        c.execute_batch(include_str!("schema.sql")).unwrap();
        c
    }

    fn session(c: &Connection) -> Session {
        create(
            c,
            serde_json::from_value(json!({"type":"create_session","inlineScenario":{}})).unwrap(),
        )
        .unwrap()
    }

    fn generate(c: &Connection, s: &Session, parent: &str, text: &str) -> StoryNode {
        reply(c, s, parent, text.into(), None, "model".into()).unwrap()
    }

    fn check(c: &Connection, s: &Session, active: &StoryNode, excluded: &[&StoryNode]) {
        let result = reply_variants(c, s).unwrap();
        assert_eq!(result.active_node_id.as_ref(), Some(&active.id));
        assert_eq!(result.variants.len(), 1, "{result:?}");
        assert_eq!(result.variants[0].node_id, active.id);
        for node in excluded {
            assert_eq!(
                select_reply_variant(c, s, &node.id).unwrap_err().0.code,
                "input.invalid"
            );
        }
    }

    fn unavailable(c: &Connection, s: &Session, sibling: &StoryNode) {
        let before = head(c, s).unwrap();
        let result = reply_variants(c, s).unwrap();
        assert!(result.active_node_id.is_none() && result.variants.is_empty());
        assert_eq!(
            select_reply_variant(c, s, &sibling.id).unwrap_err().0.code,
            "input.invalid"
        );
        assert_eq!(head(c, s).unwrap(), before);
    }

    #[test]
    fn last_reply_filters_manual_edits_and_continuations_across_revisions() {
        let c = database();
        let s = session(&c);
        assert!(reply_variants(&c, &s).unwrap().variants.is_empty());
        let parent = head(&c, &s).unwrap();
        let manual = append(&c, &s, StoryRole::Narrator, "手写".into(), None, None).unwrap();
        unavailable(&c, &s, &manual);
        let original = generate(&c, &s, &parent, "原文");
        let saved = bookmark(&c, &s, "原文".into(), String::new()).unwrap();
        let copy = edit(&c, &s, &original.id, "改写".into()).unwrap();
        assert_ne!(copy.id, original.id);
        unavailable(&c, &s, &original);
        let next = generate(&c, &s, &parent, "继续");
        check(&c, &s, &next, &[&copy, &original, &manual]);
        cognition::revision(&c, &s).unwrap();
        assert_eq!(reply_parent(&c, &s).unwrap(), parent);
        check(&c, &s, &next, &[]);
        let user = append(&c, &s, StoryRole::User, "下一轮".into(), None, None).unwrap();
        assert!(reply_variants(&c, &s).unwrap().variants.is_empty());
        assert!(select_reply_variant(&c, &s, &next.id).is_err());
        cognition::revision(&c, &s).unwrap();
        bookmark(&c, &s, "保留后续".into(), String::new()).unwrap();
        delete_from_node(&c, &s, &user.id).unwrap();
        unavailable(&c, &s, &next);
        let fresh = generate(&c, &s, &parent, "新稿");
        check(&c, &s, &fresh, &[&next, &user, &copy, &original, &manual]);
        let edited = edit(&c, &s, &fresh.id, "微调".into()).unwrap();
        assert_eq!(edited.id, fresh.id);
        unavailable(&c, &s, &next);
        let other = restore(&c, &saved.id).unwrap();
        check(&c, &other, &original, &[&copy, &edited, &next]);
    }

    #[test]
    fn referenced_continuation_excludes_both_active_and_inactive_fork_roots() {
        let c = database();
        let s = session(&c);
        let parent = head(&c, &s).unwrap();
        let a = generate(&c, &s, &parent, "甲");
        let saved = bookmark(&c, &s, "甲".into(), String::new()).unwrap();
        let b = generate(&c, &s, &parent, "乙");
        let user = append(&c, &s, StoryRole::User, "后续".into(), None, None).unwrap();
        let other = restore(&c, &saved.id).unwrap();
        check(&c, &other, &a, &[&b]);
        let s = switch(&c, other, s.active_branch_ref_id).unwrap();
        let held = bookmark(&c, &s, "乙后续".into(), String::new()).unwrap();
        delete_from_node(&c, &s, &user.id).unwrap();
        unavailable(&c, &s, &a);
        delete(&c, &held.id, true, &[]).unwrap();
        assert!(select_reply_variant(&c, &s, &a.id).unwrap().1);
        assert!(select_reply_variant(&c, &s, &b.id).unwrap().1);
    }

    fn transfer(from: &Connection, to: &Connection) -> sync::Applied {
        let delta = sync::export(from, sync::inventory(to).unwrap()).unwrap();
        let tx = to.unchecked_transaction().unwrap();
        let result = sync::apply(&tx, delta, "test").unwrap();
        tx.commit().unwrap();
        result
    }

    #[test]
    fn sync_conflict_keeps_dismissals_on_the_resolved_branch_even_on_replay() {
        let (local, remote) = (database(), database());
        let s = session(&local);
        let parent = head(&local, &s).unwrap();
        let shared = generate(&local, &s, &parent, "共同弃稿");
        delete_from_node(&local, &s, &shared.id).unwrap();
        let original = generate(&local, &s, &parent, "原稿");
        transfer(&local, &remote);
        let left = generate(&local, &s, &parent, "本地");
        delete_from_node(&remote, &s, &original.id).unwrap();
        let right = generate(&remote, &s, &parent, "远端");
        assert_eq!(transfer(&remote, &local).conflicts.len(), 1);
        assert!(transfer(&remote, &local).conflicts.is_empty());
        let (fork, rewind): (String, String) = local
            .query_row(
                "SELECT id,rewound_from FROM refs WHERE head_commit_id=?",
                [&right.commit_id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_ne!(fork, s.active_branch_ref_id);
        assert_eq!(rewind, original.commit_id);
        assert_eq!(head(&local, &s).unwrap(), left.commit_id);
        assert!(select_reply_variant(&local, &s, &original.id).unwrap().1);
        let other = switch(&local, s, fork).unwrap();
        assert_eq!(reply_variants(&local, &other).unwrap().variants.len(), 2);
        for draft in [original, shared] {
            assert!(select_reply_variant(&local, &other, &draft.id).is_err());
        }
        assert!(select_reply_variant(&local, &other, &left.id).unwrap().1);
    }

    #[test]
    fn repeated_deletions_hide_shortcuts_only_on_the_deleting_branch_even_after_sync() {
        let c = database();
        let s = session(&c);
        let parent = head(&c, &s).unwrap();
        let first = generate(&c, &s, &parent, "初稿");
        let saved = bookmark(&c, &s, "保留".into(), String::new()).unwrap();
        delete_from_node(&c, &s, &first.id).unwrap();
        let second = generate(&c, &s, &parent, "次稿");
        cognition::revision(&c, &s).unwrap();
        delete_from_node(&c, &s, &second.id).unwrap();
        let last = generate(&c, &s, &parent, "定稿");
        check(&c, &s, &last, &[&first, &second]);
        let peer = database();
        transfer(&c, &peer);
        check(
            &peer,
            &get(&peer, &s.id).unwrap(),
            &last,
            &[&first, &second],
        );
        let restored = restore(&peer, &saved.id).unwrap();
        assert_eq!(head(&peer, &restored).unwrap(), first.commit_id);
        assert_eq!(latest(&peer, &restored, None).unwrap().content, "初稿");
    }

    #[test]
    fn unicode_preview_tie_break_and_idempotence() {
        let c = database();
        let s = session(&c);
        let parent = head(&c, &s).unwrap();
        let a = generate(
            &c,
            &s,
            &parent,
            &format!(" \n 海 \t 风 {}", "🌊".repeat(90)),
        );
        let b = generate(&c, &s, &parent, "雾");
        c.execute("UPDATE commits SET created_at=123", []).unwrap();
        let result = reply_variants(&c, &s).unwrap();
        assert_eq!(result.active_index, u32::from(b.commit_id > a.commit_id));
        assert!(result.variants[0].commit_id < result.variants[1].commit_id);
        assert_eq!(
            result
                .variants
                .iter()
                .find(|v| v.node_id == a.id)
                .unwrap()
                .preview,
            format!("海 风 {}", "🌊".repeat(76))
        );
        let version = edit_version(&c, &s).unwrap();
        assert!(!select_reply_variant(&c, &s, &b.id).unwrap().1);
        assert_eq!(edit_version(&c, &s).unwrap(), version);
        cognition::revision(&c, &s).unwrap();
        assert!(select_reply_variant(&c, &s, &b.id).unwrap().1);
        assert_eq!(head(&c, &s).unwrap(), b.commit_id);
        assert_eq!(edit_version(&c, &s).unwrap(), version + 1);
    }
}
