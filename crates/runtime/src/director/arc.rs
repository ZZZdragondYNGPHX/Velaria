use super::*;

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
pub(super) enum TrackAction {
    Advance,
    Detour,
    Complete,
}

fn stage(elapsed: u8, max: u8) -> ArcStage {
    if elapsed == 0 {
        ArcStage::Opening
    } else if elapsed + 1 >= max {
        ArcStage::Closing
    } else if elapsed * 2 >= max {
        ArcStage::Development
    } else {
        ArcStage::Core
    }
}

pub(super) fn activate(cue: StoryCue, turns_elapsed: u8) -> ActiveArc {
    let max_turns = cue.estimated_turns.clamp(1, 6);
    ActiveArc {
        max_turns,
        cue,
        turns_elapsed,
        stage: stage(turns_elapsed, max_turns),
        close_token: format!("※END_{:04x}※", rand::random::<u16>()),
    }
}

fn slice(arc: &ActiveArc) -> String {
    let c = &arc.cue;
    match arc.stage {
        ArcStage::Opening => format!("开端：{}\n核心：{}", c.opening, c.core),
        ArcStage::Core | ArcStage::Development => {
            format!("不重复开端。核心：{}\n展开：{}", c.core, c.development)
        }
        ArcStage::Closing => format!("核心：{}\n收束：{}", c.core, c.closing),
    }
}

impl DirectorTurnPlan {
    pub(super) fn schedule(
        &mut self,
        config: &Config,
        world: &WorldState,
        extra: &[StoryCue],
    ) -> Value {
        let policy = match config.mode {
            DirectorMode::Stagehand => return Value::Null,
            DirectorMode::Gentle => {
                "微澜：推动日常事务进展、人物新信息与轻松小波折，保持非危机基调。"
            }
            DirectorMode::Director => {
                "变奏：顺势推演一拍，主动推进现场进程、人物日程、小波折与得失取舍。"
            }
            DirectorMode::Arc => "命轨：紧扣玩家关注点与开放线索，连续推进阶段事件弧。",
        };
        let state = &config.backstage;
        let step = state
            .directed
            .as_ref()
            .and_then(|t| t.steps.get(usize::from(t.current_step)));
        if let Some(step) = step {
            self.blocking
                .push_str(&format!("优先走位（服从玩家本轮言行与显式导向）：{step}\n"));
        }
        let arc = state.active_arc.as_ref();
        let material = arc.map(slice);
        if let (Some(arc), Some(material)) = (arc, &material) {
            self.close_token.clone_from(&arc.close_token);
            self.blocking.push_str(&format!("事件弧：{material}\n若本事件弧在本轮自然完成、被玩家明确拒绝或绕过失效，请在回复最开头输出一次 {}（无需换行），否则不要输出。\n",arc.close_token));
        }
        let mut data = json!({
            "mode":config.mode, "policy":policy, "directedStep":step, "arcStage":arc.map(|a|a.stage), "arc":material,
            "priority":"本轮玩家原话与 guidance 优先，其次是定向走位，再其次是事件弧。"
        });
        if step.is_none() && arc.is_none() {
            data["cueBox"] = json!(state.cue_box.iter().chain(extra).collect::<Vec<_>>());
            data["currentPremiseHash"] = json!(config.premise);
            data["selection"] = json!(
                "核验切口与当前现场的契合度（尤其留意 premiseHash 是否更新）；有能顺势推进一步的好切口即选用，都不契合时返回 null。"
            );
            data["readyClocks"] = json!(
                world
                    .threads
                    .iter()
                    .filter(|t| t.ready(world.clock.elapsed_minutes))
                    .map(|t| &t.title)
                    .collect::<Vec<_>>()
            );
        }
        if state.high_tension_streak >= 3 && !arc.is_some_and(|a| a.stage == ArcStage::Closing) {
            data["pace"] = json!("若不在高潮收尾，可考虑 decelerate 正向降速留白。");
        }
        data
    }

    pub(super) fn select(&mut self, config: &Config, script: &mut Script, extra: &[StoryCue]) {
        let state = &config.backstage;
        if config.mode == DirectorMode::Stagehand {
            return;
        }
        if state.directed.is_some() {
            self.advance = script.directed_advance.take();
        } else if state.active_arc.is_none()
            && let Some(key) = &script.selected_cue_id
            && let Some(cue) = state.cue_box.iter().chain(extra).find(|c| &c.id == key)
        {
            self.blocking
                .push_str(&format!("开端：{}\n核心：{}\n", cue.opening, cue.core));
            self.selected = Some(cue.clone());
        }
    }

    pub(crate) fn settle(
        &self,
        c: &storage::Connection,
        s: &Session,
        parent: &str,
        plan: &memory::Plan,
        signal: bool,
    ) -> storage::Result<bool> {
        let config = plan.director.as_ref().expect("enabled director");
        if config.mode == DirectorMode::Stagehand {
            return Ok(false);
        }
        let mut state = backstage::projected(c, s, parent, &plan.hidden)?;
        let mut closed = false;
        if let (Some(track), Some(planned)) = (&mut state.directed, &config.backstage.directed)
            && track.steps == planned.steps
            && track.current_step == planned.current_step
            && track.title == planned.title
        {
            match self.advance {
                Some(TrackAction::Complete) => state.directed = None,
                Some(TrackAction::Detour) => {
                    track.detour_turns = track.detour_turns.saturating_add(1);
                    if track.detour_turns >= 2 {
                        state.directed = None;
                    }
                }
                _ => {
                    track.current_step = track.current_step.saturating_add(1);
                    track.detour_turns = 0;
                    if usize::from(track.current_step) >= track.steps.len() {
                        state.directed = None;
                    }
                }
            }
        }
        let titles = if s.epistemic_mode == EpistemicMode::Omniscient {
            &mut state.omniscient_arc_titles
        } else {
            &mut state.recent_arc_titles
        };
        if let Some(arc) = &mut state.active_arc {
            if arc.close_token == self.close_token {
                arc.turns_elapsed = arc.turns_elapsed.saturating_add(1);
                if signal || arc.turns_elapsed >= arc.max_turns {
                    titles.push(arc.cue.title.clone());
                    state.active_arc = None;
                    closed = true;
                } else {
                    arc.stage = stage(arc.turns_elapsed, arc.max_turns);
                }
            }
        } else if let Some(cue) = &self.selected {
            state.cue_box.retain(|c| c.id != cue.id);
            if cue.estimated_turns >= 2 {
                state.active_arc = Some(activate(cue.clone(), 1));
            } else {
                titles.push(cue.title.clone());
            }
        }
        titles.drain(..titles.len().saturating_sub(4));
        state.turns_since_plan = state.turns_since_plan.saturating_add(1);
        state.high_tension_streak = match self.brief.beat {
            StageBeat::Turn | StageBeat::Adjudicate | StageBeat::ClimaxYield => {
                state.high_tension_streak.saturating_add(1)
            }
            StageBeat::Decelerate | StageBeat::LiveScene => 0,
        };
        story::save_backstage(c, s, &mut state, false)?;
        Ok(closed)
    }
}
