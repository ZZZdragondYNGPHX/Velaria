use super::*;
use crate::image_writer::{Shot, Writer, expand_slots};
use ai::images::ImageInput;
use storage::{Connection, media as db};

pub(super) type AssetCounts = Arc<std::sync::Mutex<HashMap<String, usize>>>;

pub(super) struct RenderAssets {
    counts: AssetCounts,
    ids: Vec<String>,
}
impl RenderAssets {
    pub(super) fn pin(counts: AssetCounts, ids: Vec<String>) -> Self {
        {
            let mut active = counts.lock().unwrap();
            for key in &ids {
                *active.entry(key.clone()).or_default() += 1;
            }
        }
        Self { counts, ids }
    }
}
impl Drop for RenderAssets {
    fn drop(&mut self) {
        let mut active = self.counts.lock().unwrap();
        for key in &self.ids {
            let count = active.get_mut(key).unwrap();
            *count -= 1;
            if *count == 0 {
                active.remove(key);
            }
        }
    }
}

fn check(cancel: &CancellationToken) -> Result<()> {
    if cancel.is_cancelled() {
        Err(ai::cancelled())
    } else {
        Ok(())
    }
}
fn player_reference(s: &Session) -> Option<&String> {
    s.player_reference_asset_id
        .as_ref()
        .or(s.player_avatar_asset_id.as_ref())
}
fn current(c: &Connection, s: &Session, node: &str) -> storage::Result<StoryNode> {
    let now = story::get(c, &s.id)?;
    if !story::same_view(&now, s) || player_reference(&now) != player_reference(s) {
        return Err(Error::new("generation.stale", "分支、视角或玩家形象已更改。").into());
    }
    story::latest(c, &now, Some(node))
}
fn roster(c: &Connection, a: &Annotation) -> storage::Result<Vec<Character>> {
    let session = story::get(c, &a.session_id)?;
    let node = story::latest(c, &session, Some(&a.node_id))?;
    let state = projection::at(
        c,
        &session,
        projection::actor_view(&session),
        &node.commit_id,
    )?;
    Ok(visible_cast(&session, &state))
}

fn visible_cast(s: &Session, state: &WorldState) -> Vec<Character> {
    let mut cast: Vec<_> = state
        .entities
        .iter()
        .filter_map(|e| s.scenario_snapshot.character(e.character_id.as_deref()?))
        .cloned()
        .collect();
    if state.entities.iter().any(|e| e.kind == "player") {
        cast.push(Character {
            name: s.player_name.clone(),
            profile: s.player_note.clone(),
            appearance: CharacterAppearance {
                description: s.player_appearance.clone(),
                avatar_asset_id: s.player_avatar_asset_id.clone(),
                reference_asset_id: player_reference(s).cloned(),
                ..Default::default()
            },
            ..Default::default()
        });
    }
    cast
}
pub(super) fn edit_line(
    c: &Connection,
    key: &str,
    text: Option<String>,
    expressive: Option<String>,
    speaker: Option<String>,
    emotion: Option<String>,
    direction: Option<String>,
) -> storage::Result<Value> {
    let mut a = db::get(c, key)?;
    let line = a
        .line
        .as_mut()
        .ok_or_else(|| Error::invalid("请选择语音片段。"))?;
    let old = json!(line);
    if let Some(t) = text {
        let t = sanitize_spoken_text(&t);
        if t.is_empty() {
            return Err(Error::invalid("台词不能为空。").into());
        }
        if t != line.spoken_text {
            line.spoken_text = t;
            line.expressive_text = None;
            line.expressive_dialect = None;
        }
    }
    if let Some(t) = expressive {
        let text = (!t.trim().is_empty()).then(|| t.trim().to_owned());
        if text != line.expressive_text {
            line.expressive_text = text;
            line.expressive_dialect = None;
        }
    }
    if let Some(t) = speaker {
        line.speaker = t
    }
    if let Some(t) = emotion {
        line.emotion = normalize_emotion(&t).into()
    }
    if let Some(t) = direction {
        line.direction = t
    }
    if old != json!(line) {
        db::save(c, &a)?;
        db::deselect(c, key)?;
    }
    Ok(json!(a))
}

impl Engine {
    pub(super) async fn media_task(&self, cmd: Command) -> Result<Value> {
        use Command::*;
        let (task, label) = match &cmd {
            CreateIllustrationDraft { node_id, .. } => (node_id.as_str(), "插画草稿"),
            PrepareAudioScript { node_id, .. } => (node_id.as_str(), "准备台词"),
            RenderIllustration { annotation_id, .. } => (annotation_id.as_str(), "生成插画"),
            SynthesizeAudioLine { annotation_id, .. } => (annotation_id.as_str(), "合成语音"),
            ExtractCharacterVisuals { .. } => ("extract_character_visuals", "提取外貌"),
            AssistText {
                mode: AssistTextMode::RewriteSelection,
                ..
            } => ("rewrite_selection", "局部改写"),
            AssistText {
                mode: AssistTextMode::Diagnose,
                ..
            } => ("diagnose", "诊断建议"),
            ReviewStyleDrift { .. } => ("review_style_drift", "文风审校"),
            ExtractStyleFromSample { .. } => ("extract_style_from_sample", "范文提炼"),
            CocreateDraft { .. } => ("cocreate_draft", "共创草稿"),
            _ => unreachable!(),
        };
        let key = format!("media:{task}");
        let work = self.task().await;
        let cancel = &work.cancel;
        let session_id = match &cmd {
            ReviewStyleDrift { session_id, .. }
            | CreateIllustrationDraft { session_id, .. }
            | PrepareAudioScript { session_id, .. } => Some(session_id.clone()),
            RenderIllustration { annotation_id, .. }
            | SynthesizeAudioLine { annotation_id, .. } => {
                let id = annotation_id.clone();
                Some(work.db.read(move |c| db::session_id(c, &id)).await?)
            }
            _ => None,
        };
        let _registration = self.register(
            &work,
            key,
            ActiveTask {
                task_id: id(),
                kind: TaskKind::Media,
                session_id,
                subject_id: Some(task.into()),
                label: label.into(),
            },
        )?;
        let trace = self.trace(Category::Media, id());
        let result = trace
            .run(
                label,
                Box::pin(async {
                    match cmd {
                        CreateIllustrationDraft { .. } => self.illustrate(cmd, &work, &trace).await,
                        RenderIllustration { .. } => self.render(cmd, &work, &trace).await,
                        PrepareAudioScript {
                            session_id,
                            node_id,
                            run_director,
                            tts_profile_id,
                            profile_id,
                        } => {
                            self.script(
                                session_id,
                                node_id,
                                run_director,
                                profile_id,
                                tts_profile_id,
                                &work,
                            )
                            .await
                        }
                        SynthesizeAudioLine { .. } => self.synthesize(cmd, &work, &trace).await,
                        ExtractCharacterVisuals {
                            profile,
                            profile_id,
                        } => self.visuals(profile, profile_id, cancel).await,
                        AssistText {
                            mode,
                            prompt,
                            context,
                            profile_id,
                        } => {
                            self.assist_text(mode, prompt, context, profile_id, cancel)
                                .await
                        }
                        ReviewStyleDrift {
                            session_id,
                            turns,
                            profile_id,
                        } => {
                            self.review_style(session_id, turns, profile_id, cancel)
                                .await
                        }
                        ExtractStyleFromSample {
                            sample_text,
                            name,
                            profile_id,
                        } => {
                            self.extract_style(sample_text, name, profile_id, cancel)
                                .await
                        }
                        CocreateDraft { .. } => self.cocreate(cmd, cancel).await,
                        _ => unreachable!(),
                    }
                }),
            )
            .await;
        work.current()?;
        result
    }
    async fn illustrate(&self, cmd: Command, work: &Task, trace: &Trace) -> Result<Value> {
        let cancel = &work.cancel;
        let Command::CreateIllustrationDraft {
            session_id,
            node_id,
            start_char,
            end_char,
            style_id,
            image_profile_id,
            profile_id,
            auto_render,
            mode,
        } = cmd
        else {
            unreachable!()
        };
        let p = self
            .creative_model(model_slot::PROMPT_WRITER, profile_id)
            .await?;
        let (s, n, mut input, writer) = self
            .db
            .read(move |c| {
                let s = story::get(c, &session_id)?;
                let n = story::latest(c, &s, Some(&node_id))?;
                let state = projection::at(c, &s, projection::actor_view(&s), &n.commit_id)?;
                let writer = Writer::load(c, image_profile_id.as_deref(), style_id.as_deref(), mode)?;
                let cast=visible_cast(&s,&state).into_iter().map(|card|
                    json!({"name":card.name,"aliases":card.aliases,"profile":card.profile,
                        "appearance":card.appearance.description,"defaultOutfit":card.appearance.default_outfit})
                ).collect::<Vec<_>>();
                let facts = state
                    .prompt_claims()
                    .rev()
                    .take(12)
                    .filter_map(|f| {
                        let subject = state
                            .entities
                            .iter()
                            .find(|e| e.id == f.subject_entity_id)?;
                        Some(json!([subject.name, f.predicate, f.value]))
                    })
                    .collect::<Vec<_>>();
                let input = json!({
                    "正文":n.content, "上文":story::context_messages(c, &state, projection::actor_view(&s), writer.settings.context_previous_messages)?,
                    "角色":cast, "事实":facts, "模式":writer.mode,"多格":writer.preset.multi_panel,"提示类型":writer.profile.prompt_mode, "风格":writer.style.name
                });
                Ok((s, n, input, writer))
            })
            .await?;
        let selection = match (start_char, end_char) {
            (Some(l), Some(r)) if l < r && r as usize <= n.content.chars().count() => {
                let q = n
                    .content
                    .chars()
                    .skip(l as usize)
                    .take((r - l) as usize)
                    .collect::<String>();
                input["选区"] = json!(q);
                Some((l, r, q))
            }
            (None, None) => None,
            _ => return Err(Error::invalid("选区超出正文范围。")),
        };
        let value: Value = self
            .structured_with_cancel(p, &writer.instructions(selection.is_some()), input, cancel)
            .await?;
        let shots: Vec<Shot> = if value.is_object() {
            vec![serde_json::from_value(value)?]
        } else {
            serde_json::from_value(value)?
        };
        let mut drafts = vec![];
        for shot in shots {
            let (start_char, end_char, quote) = if let Some(range) = &selection {
                range.clone()
            } else {
                let anchor = reanchor_text(&n.content, 0, 0, &shot.quote, "", "");
                if anchor.status != "exact" {
                    continue;
                }
                (anchor.start, anchor.end, shot.quote.clone())
            };
            if drafts
                .iter()
                .any(|a: &Annotation| a.start_char == start_char && a.end_char == end_char)
            {
                continue;
            }
            drafts.push(Annotation {
                id: id(),
                session_id: s.id.clone(),
                node_id: n.id.clone(),
                kind: "illustration".into(),
                start_char,
                end_char,
                quote,
                status: "exact".into(),
                draft: Some(writer.draft(shot)?),
                line: None,
            });
            if selection.is_some()
                || drafts.len() >= writer.settings.auto_select_max_sentences as usize
            {
                break;
            }
        }
        if drafts.is_empty() {
            return Err(Error::invalid("未找到唯一对应的画面，请手动划词。"));
        }
        let token = cancel.clone();
        let drafts = work
            .write(move |c| {
                check(&token)?;
                if current(c, &s, &n.id)?.content != n.content {
                    return Err(
                        Error::new("generation.stale", "正文已修改，请重新选择画面。").into(),
                    );
                }
                for a in &drafts {
                    db::save(c, a)?
                }
                Ok(drafts)
            })
            .await?;
        if auto_render.unwrap_or(writer.settings.auto_generate_after_prompt) {
            for a in &drafts {
                self.render(
                    Command::RenderIllustration {
                        annotation_id: a.id.clone(),
                        draft: None,
                        image_profile_id: None,
                        seed: None,
                        parent_media_id: None,
                        mask_asset_id: None,
                    },
                    work,
                    trace,
                )
                .await?;
            }
        }
        Ok(json!(drafts))
    }
    async fn wait_for_image_slot(&self, interval: f64) {
        let mut last = self.last_image_request.lock().await;
        if let Some(at) = *last
            && interval > 0.
        {
            tokio::time::sleep_until(at + std::time::Duration::from_secs_f64(interval)).await;
        }
        *last = Some(tokio::time::Instant::now());
    }
    async fn render(&self, cmd: Command, work: &Task, trace: &Trace) -> Result<Value> {
        let cancel = &work.cancel;
        let Command::RenderIllustration {
            annotation_id,
            draft,
            image_profile_id,
            seed,
            parent_media_id,
            mask_asset_id,
        } = cmd
        else {
            unreachable!()
        };
        // Register references in the same writer queue as GC, before yielding
        // to the provider. The guard spans the final commit and all error paths.
        let counts = self.in_flight_assets.clone();
        let (session, a, p, connection, interval, input, parent, mask, _assets) = work
            .write(move |c| {
                let mut a = db::get(c, &annotation_id)?;
                if a.draft.is_none() {
                    return Err(Error::invalid("请选择插画标注。").into());
                }
                let mut d = draft.or_else(|| a.draft.take()).unwrap();
                if d.positive.trim().is_empty() {
                    return Err(Error::invalid("请填写正向提示词。").into());
                }
                let session = story::get(c, &a.session_id)?;
                let p: ImageProfile = providers::pick(
                    c,
                    "image",
                    image_profile_id
                        .or_else(|| d.image_profile_id.clone())
                        .as_deref(),
                )?;
                d.image_profile_id = Some(p.id.clone());
                a.draft = Some(d.clone());
                let cards = roster(c, &a)?;
                let connection: ImageConnection = match &p.connection_id {
                    Some(key) => templates::get(c, ResourceKind::ImageConnection, key)?,
                    None => p.direct_connection(),
                };
                let interval =
                    providers::settings::<MediaSettings>(c, "media")?.image_request_interval_sec;
                expand_slots(&mut d, &cards, &p, mask_asset_id.is_some());
                let mut ids: Vec<_> = d.references.iter().map(|r| r.asset_id.clone()).collect();
                ids.extend(mask_asset_id.iter().cloned());
                let load = |key: &String| -> storage::Result<_> {
                    let img = assets::bytes(c, key)?;
                    if !img.0.starts_with("image/") {
                        return Err(Error::invalid("请选择图片资产。").into());
                    }
                    Ok(img)
                };
                let base = if let Some(key) = &parent_media_id {
                    let m = db::candidate(c, key)?;
                    if m.annotation_id != a.id || m.kind != MediaKind::Image {
                        return Err(Error::invalid("底图不属于当前插画。").into());
                    }
                    ids.push(m.asset_id.clone());
                    Some(load(&m.asset_id)?)
                } else {
                    None
                };
                let input = ImageInput {
                    references: d
                        .references
                        .iter()
                        .map(|r| load(&r.asset_id))
                        .collect::<storage::Result<_>>()?,
                    base,
                    mask: mask_asset_id.as_ref().map(load).transpose()?,
                    draft: d,
                    seed: seed
                        .or_else(|| {
                            p.nai_params
                                .as_ref()?
                                .seed
                                .filter(|_| p.backend_type == ImageBackendType::Nai)
                        })
                        .unwrap_or_else(rand::random),
                };
                Ok((
                    session,
                    a,
                    p,
                    connection,
                    interval,
                    input,
                    parent_media_id,
                    mask_asset_id,
                    RenderAssets::pin(counts, ids),
                ))
            })
            .await?;
        let (width, height) = p.dimensions();
        let timer = trace.child(Category::Media);
        let label = format!(
            "生图 {:?} · {} · {width}x{height} · seed={} · 参考图 {} · 遮罩 {}",
            p.backend_type,
            p.name,
            input.seed,
            input.references.len(),
            input.mask.is_some()
        );
        let (mime, bytes) = timer
            .run(&label, async {
                let secret = self.secret(&connection.secret_ref).await?;
                let provider = ai::ImageProvider::connected(p.clone(), connection, secret)?;
                tokio::select! {
                    biased;
                    _=cancel.cancelled()=>return Err(ai::cancelled()),
                    _=self.wait_for_image_slot(interval)=>()
                }
                provider.generate(&input, cancel).await
            })
            .await?;
        let token = cancel.clone();
        work.write(move |c| {
            check(&token)?;
            current(c, &session, &a.node_id)?;
            let anchor = db::get(c, &a.id)?;
            if anchor.quote != a.quote || anchor.status != a.status {
                return Err(Error::new("generation.stale", "画面锚点已改变。").into());
            }
            for key in input
                .draft
                .references
                .iter()
                .map(|r| &r.asset_id)
                .chain(mask.iter())
            {
                assets::info(c, key)?;
            }
            db::save(c, &a)?;
            let asset = assets::put(c, &mime, &bytes, false)?;
            let d = input.draft;
            let hint = nsfw_hint(&d.positive)
                || nsfw_hint(&d.nl_prompt)
                || d.characters.iter().any(|v| nsfw_hint(&v.positive));
            let mut prompt = json!(d);
            if let Some(mask) = mask {
                prompt["maskAssetId"] = mask.into();
            }
            Ok(json!(db::add(
                c,
                Media {
                    annotation_id: a.id,
                    asset_id: asset.id,
                    parent_media_id: parent,
                    kind: MediaKind::Image,
                    provider_name: p.name,
                    prompt,
                    seed: Some(input.seed),
                    nsfw_hint: hint,
                    ..Default::default()
                }
            )?))
        })
        .await
    }
    async fn script(
        &self,
        sid: String,
        node: String,
        direct: Option<bool>,
        profile: Option<String>,
        tts_id: Option<String>,
        work: &Task,
    ) -> Result<Value> {
        let cancel = &work.cancel;
        let token = cancel.clone();
        let (s, lines, director) = work
            .write(move |c| {
                let s = story::get(c, &sid)?;
                let n = story::latest(c, &s, Some(&node))?;
                let state = projection::at(c, &s, projection::actor_view(&s), &n.commit_id)?;
                let lines = db::script(c, &n, &state.entities)?;
                check(&token)?;
                let settings: MediaSettings = providers::settings(c, "media")?;
                let director = if !lines.is_empty()
                    && direct.unwrap_or(settings.tts_script_mode == TtsScriptMode::Director)
                {
                    Some(voice_director::Director::load(
                        c,
                        &n,
                        (&s.scenario_snapshot, &state.entities),
                        story::context_messages(
                            c,
                            &state,
                            projection::actor_view(&s),
                            settings.context_previous_messages,
                        )?,
                        &lines,
                        &settings,
                        tts_id.as_deref(),
                    )?)
                } else {
                    None
                };
                Ok((s, lines, director))
            })
            .await?;
        let Some(mut director) = director else {
            return Ok(json!(lines));
        };
        let p = self
            .creative_model(model_slot::VOICE_DIRECTOR, profile)
            .await?;
        let notes: Vec<Value> = self
            .structured_with_cancel(p, &director.instructions, director.input.take(), cancel)
            .await?;
        let token = cancel.clone();
        work.write(move |c| {
            check(&token)?;
            current(c, &s, &lines[0].node_id)?;
            let mut indexed = HashMap::new();
            for row in notes {
                if let Some(index) = row["index"].as_u64().and_then(|i| i.checked_sub(1)) {
                    indexed
                        .entry(index as usize)
                        .and_modify(|v| *v = None)
                        .or_insert(Some(row));
                }
            }
            let node_id = lines[0].node_id.clone();
            for (i, mut a) in lines.into_iter().enumerate() {
                let Some(Some(row)) = indexed.get(&i) else {
                    continue;
                };
                let old = json!(a.line);
                if json!(db::get(c, &a.id)?.line) != old {
                    continue;
                }
                if let Some(line) = &mut a.line {
                    director.annotate(line, row);
                }
                if json!(a.line) != old {
                    db::save(c, &a)?;
                    db::deselect(c, &a.id)?;
                }
            }
            Ok(json!(
                db::list(c, &node_id)?
                    .into_iter()
                    .filter(|a| a.line.is_some() && a.status != "detached")
                    .collect::<Vec<_>>()
            ))
        })
        .await
    }
    async fn synthesize(&self, cmd: Command, work: &Task, trace: &Trace) -> Result<Value> {
        let cancel = &work.cancel;
        use sha2::{Digest, Sha256};
        let Command::SynthesizeAudioLine {
            annotation_id: key,
            tts_profile_id: profile,
            voice,
            force,
        } = cmd
        else {
            unreachable!()
        };
        let (a, s, line, p, pitch, cache_key) = self
            .db
            .read(move |c| {
                let a = db::get(c, &key)?;
                let line = a
                    .line
                    .clone()
                    .ok_or_else(|| Error::invalid("请选择语音片段。"))?;
                let s = story::get(c, &a.session_id)?;
                let card = roster(c, &a)?
                    .into_iter()
                    .find(|v| v.name == line.speaker || v.aliases.contains(&line.speaker))
                    .map(|v| v.voice);
                let mut p: TtsProfile = providers::pick(
                    c,
                    "tts",
                    profile
                        .as_ref()
                        .or_else(|| card.as_ref()?.tts_profile_id.as_ref())
                        .map(String::as_str),
                )?;
                let mut pitch = 0.;
                if let Some(card) = card {
                    let over = card.emotion_overrides.get(&line.emotion);
                    if let Some(id) = over.and_then(|o| o.voice_id.clone()).or(card.voice_id) {
                        p.voice_id = id
                    }
                    pitch = over.and_then(|o| o.pitch).unwrap_or(card.pitch);
                    p.speed *= over.and_then(|o| o.speed).unwrap_or(card.speed);
                    if let Some(style) = over.and_then(|o| o.instructions.as_ref()) {
                        p.instructions = join_prompts(&[&p.instructions, style])
                    }
                }
                if let Some(voice) = voice {
                    p.narrator_voice_id = None;
                    p.voice_id = voice
                }
                let mut recipe = json!(p);
                for k in ["name", "createdAt", "updatedAt", "isDefault", "secretRef"] {
                    recipe.as_object_mut().unwrap().remove(k);
                }
                let hash = format!(
                    "{:x}",
                    Sha256::digest(serde_json::to_vec(&(recipe, &line, pitch))?)
                );
                Ok((a, s, line, p, pitch, hash))
            })
            .await?;
        let token = cancel.clone();
        let provider_name = p.name.clone();
        let prompt = json!({"cacheKey":cache_key,"line":a.line,"ttsProfileId":p.id,"voice":p.voice_for(&line)});
        let persist = move |c: &Connection,
                            output: Option<(String, Vec<u8>)>|
              -> storage::Result<Option<Media>> {
            check(&token)?;
            current(c, &s, &a.node_id)?;
            let current = db::get(c, &a.id)?;
            if current.status != a.status || json!(current.line) != json!(a.line) {
                return Err(Error::invalid("台词已更改，已跳过过期结果。").into());
            }
            let asset_id = if let Some((mime, bytes)) = output {
                assets::put(c, &mime, &bytes, false)?.id
            } else if let Some(id) = db::cached(c, &cache_key, &a.id)? {
                let m = db::candidate(c, &id)?;
                if m.annotation_id == a.id && m.prompt["line"] == prompt["line"] {
                    return Ok(Some(db::select(c, &id)?));
                }
                m.asset_id
            } else {
                return Ok(None);
            };
            Ok(Some(db::add(
                c,
                Media {
                    annotation_id: a.id.clone(),
                    asset_id,
                    kind: MediaKind::Audio,
                    provider_name: provider_name.clone(),
                    prompt: prompt.clone(),
                    ..Default::default()
                },
            )?))
        };
        let label = format!(
            "TTS {:?} · {} · 声线 {} · 语速 {} · 音高 {pitch} · {:?} · {} 字符",
            p.provider_kind,
            p.model_name(),
            p.voice_for(&line),
            p.speed,
            p.format,
            line.spoken_text.chars().count()
        );
        if !force {
            let lookup = persist.clone();
            if let Some(m) = work.write(move |c| lookup(c, None)).await? {
                trace.info(&format!("{label} · 缓存命中"));
                return Ok(json!(m));
            }
        }
        let output = trace
            .child(Category::Media)
            .run(&label, async {
                let secret = self.secret(&p.secret_ref).await?;
                ai::TtsProvider::new(p, secret)
                    .synthesize(&line, pitch, cancel)
                    .await
            })
            .await?;
        Ok(json!(work.write(move |c| persist(c, Some(output))).await?))
    }
}

#[test]
fn player_visuals_use_snapshot_reference_then_avatar() {
    let state = WorldState {
        entities: vec![Entity {
            kind: "player".into(),
            ..Default::default()
        }],
        ..Default::default()
    };
    let mut session = Session {
        player_name: "小雨".into(),
        player_appearance: "短发".into(),
        player_reference_asset_id: Some("reference".into()),
        player_avatar_asset_id: Some("avatar".into()),
        ..Default::default()
    };
    let profile = ImageProfile {
        backend_type: ImageBackendType::OpenAi,
        ..Default::default()
    };
    for expected in ["reference", "avatar"] {
        let mut draft = IllustrationDraft {
            characters: vec![CharacterCaption {
                name: "小雨".into(),
                ..Default::default()
            }],
            ..Default::default()
        };
        expand_slots(&mut draft, &visible_cast(&session, &state), &profile, false);
        assert_eq!(draft.references[0].asset_id, expected);
        assert!(draft.characters[0].positive.contains("短发"));
        session.player_reference_asset_id = None;
    }
}
