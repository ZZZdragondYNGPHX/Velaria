use super::*;

impl Scene<'_> {
    pub(super) fn complete_event(
        &self,
        data: &mut Value,
        event: HookEvent,
        turn: &DirectorTurnPlan,
    ) {
        redact(data, &self.plan.hidden);
        data["event"] = json!(event);
        data["sessionId"] = json!(self.session.id);
        data["turnDepth"] = json!(self.depth);
        data["isPreview"] = json!(self.is_preview);
        data["mode"] = json!(self.session.director_mode);
        data["epistemicMode"] = json!(self.session.epistemic_mode);
        data["matchedSkills"] = json!(turn.brief.preloaded_skills);
    }
}

// Also cover free text such as guidance and tool summaries outside the world projection.
fn redact(value: &mut Value, hidden: &search::Hidden) {
    match value {
        Value::String(text) if hidden.matches(text) => text.clear(),
        Value::Array(items) => items.iter_mut().for_each(|v| redact(v, hidden)),
        Value::Object(fields) => fields.values_mut().for_each(|v| redact(v, hidden)),
        _ => {}
    }
}

fn lines<'a>(
    items: &'a Value,
    limit: usize,
    hidden: &'a search::Hidden,
) -> impl Iterator<Item = String> + 'a {
    items
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .take(4)
        .map(move |s| clean(s, limit, hidden))
        .filter(|s| !s.is_empty())
}

impl DirectorTurnPlan {
    pub(super) fn before(
        &mut self,
        scene: &Scene<'_>,
        output: &Value,
        rules: &mut Vec<String>,
        cues: &mut Vec<StoryCue>,
    ) {
        let plan = scene.plan;
        let config = plan.director.as_ref().unwrap();
        rules.extend(lines(&output["extraRules"], 200, &plan.hidden));
        for note in lines(&output["extraNotes"], 200, &plan.hidden) {
            if !self.notes.contains(&note) {
                self.notes.push(note);
            }
        }
        for key in output["preloadSkillIds"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            if let Some(skill) = plan
                .skills
                .iter()
                .find(|s| s.id == key)
                .or_else(|| plan.skills.iter().find(|s| s.name.trim() == key))
            {
                self.preload(skill);
            }
        }
        for item in output["extraCues"].as_array().into_iter().flatten().take(3) {
            let Ok(mut cue) = StoryCue::deserialize(item) else {
                continue;
            };
            cue.premise_hash.clone_from(&config.premise);
            if !backstage::allowed(&cue, scene.session)
                || !backstage::sanitize(&mut cue, &plan.hidden)
            {
                continue;
            }
            if cue.id.trim().is_empty()
                || cue.id.len() > 128
                || plan.hidden.matches(&cue.id)
                || config
                    .backstage
                    .cue_box
                    .iter()
                    .chain(cues.iter())
                    .any(|c| c.id == cue.id)
            {
                cue.id = id();
            }
            cue.seed_id = None;
            cues.push(cue);
        }
    }

    pub(super) fn after(&mut self, plan: &memory::Plan, hook: &LifecycleHook, mut output: Value) {
        if let Ok(patch) = DirectorBriefPatch::deserialize(&output["briefPatch"]) {
            self.apply(patch, plan);
        }
        self.notes
            .extend(lines(&output["appendNotes"], 160, &plan.hidden));
        if let Some(cards) = output.get_mut("cards") {
            redact(cards, &plan.hidden);
            if let Some(items) = cards.as_array_mut() {
                for item in items {
                    for (field, limit) in [("title", 64), ("badge", 24), ("body", 4000)] {
                        if let Some(text) = item.get(field).and_then(Value::as_str) {
                            item[field] = json!(clean(text, limit, &plan.hidden));
                        }
                    }
                }
            }
            hooks::cards(&mut self.cards, &output, hook.plugin_id.as_deref());
        }
    }
}
