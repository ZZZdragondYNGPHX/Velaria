use api::*;
const VOICE_DIRECTOR_SYSTEM_PROMPT: &str = r##"你是有声剧语音导演。正文已经按顺序切句，请为每个编号提供一条标注，只返回 JSON 数组。不得合并、拆分或复述原文。
index 为从 1 开始的原句编号，其他字段均可省略。speaker 使用角色名或名录 ref，旁白用 narrator。
emotion 取值为 neutral、happy、sad、angry、fear、whisper、excited、tender、sarcastic。direction 用简短中文标注语气、呼吸或节奏。
仅需修正读法时提供 spokenText，带有引擎表现标记的文本放入 expressiveText。不要输出其他字段。
[{"index":1,"speaker":"narrator"},{"index":2,"speaker":"林深","emotion":"tender","direction":"轻声安抚"}]"##;
const MIMO_GUIDE: &str = r##"MiMo-V2.5-TTS 语音表现控制指南（当前启用模型：{models}）：
除上述字段外，请为每条 segment 额外输出可选字段 "expressiveText"（嵌入 MiMo-V2.5 行内音频/风格标签的朗读文本），同时保持 "spokenText" 为干净的纯台词（不含任何控制标签）。本引擎会同时把你的 "direction" 作为自然语言全局风格指令传给模型，因此 "direction" 应精准写明本句的语气基调、复合情绪、语速或气息质感（如「压抑愤怒，语速偏慢」「轻快带笑，尾音微微上扬」）。

expressiveText 编写规范：
1. 忠实保留 spokenText 的完整台词文本，不得增删剧情台词或改写原意，仅在合适位置插入控制标签。
2. 风格与局部情绪标签（使用半角圆括号 (...)，支持简短中文或多维度组合）：
   - 放在句首或句中情绪转折处，引导语气、音量、语速与状态切换，例如 (调侃)、(声音变轻)、(突然停顿)、(轻笑｜带点释然)、(低声｜情绪塌陷般平静)、(急促｜呼喊)、(爆发，愤怒压不住)。
3. 副语言与节奏点标签（使用方括号 [...] 或圆括号 (...)，放在实际发生处）：
   - 例如 [pause]、[sigh]、[sniffles]、[crying]、[whispering]、(叹气)、(轻笑)、(深吸一口气)。
4. 仅在明确为歌词演唱的片段且模型为 mimo-v2.5-tts 时，可在句首使用 (唱歌) 标签；普通对白与旁白禁止使用 (唱歌)。
5. 严禁输出尖括号 XML 标签（如 <whisper>...</whisper>）或多说话人标记（如 <|speaker:0|>）。
6. 克制自然原则：全局基调优先交给 direction 表达；平静旁白或无明显句内转折的普通句子可省略 expressiveText；每句内联标签建议不超过 2～3 处，避免过度标注。"##;
const FISH_GUIDE: &str = r##"Fish Audio 语音表现控制指南（当前启用模型：{models}）：
除上述字段外，请为每条 segment 额外输出可选字段 "expressiveText"（带 Fish Audio 表现控制标记的朗读文本），同时保持 "spokenText" 为干净的纯台词（不含任何控制标签）。

expressiveText 编写规范：
1. 忠实保留 spokenText 的完整台词文本，不得增删剧情台词或改写原意，仅在合适位置插入控制标签。
2. 方括号行内指令 [...]（使用简短英文）：
   - 情绪/语气与自然语言演出指导：放在句首或情绪转折前，例如 [happy]、[sad]、[angry]、[scared]、[excited]、[whisper]、[soft tone]、[sarcastic]、[warm, reassuring]、[voice breaking]、[barely holding it together, forcing a smile]；
   - 停顿与副语言点标签：放在实际发生处，例如 [pause]、[long pause]、[breath]、[sigh]、[chuckle]、[laughing]、[shaky breath]、[gasp]。
3. 成对作用域标签 <tag>...</tag>（仅用于需要局部强调或变调的少数关键词句）：
   - 仅允许使用以下 7 种官方标签：<whisper>...</whisper>、<soft>...</soft>、<emphasis>...</emphasis>、<stress>...</stress>、<forceful>...</forceful>、<slow>...</slow>、<fast>...</fast>；
   - 标签必须严格成对闭合，不得嵌套同名标签，不得自造其他尖括号标签。
4. 严禁使用已弃用的圆括号情绪标签（如 (happy)、(whispering)），严禁输出多说话人标记（如 <|speaker:0|>）。
5. 克制自然原则：平静旁白或普通陈述句可省略 expressiveText（或仅加少量 [pause]）；每句控制标签建议不超过 2～3 处，避免堆砌导致发声失真。"##;
const MIMO_EXAMPLE: &str = r##"含 expressiveText 的输出示例：
[{"index":1,"speaker":"角色名","spokenText":"今天的雨下得有点久，不过没关系，你辛苦了。","expressiveText":"今天的雨下得有点久。[pause] (声音变轻) 不过没关系，[sniffles] 你辛苦了。","emotion":"tender","direction":"克制温柔，略带疲惫，语速放缓"}]"##;
const FISH_EXAMPLE: &str = r##"含 expressiveText 的输出示例：
[{"index":1,"speaker":"角色名","spokenText":"我没事，你先走吧。","expressiveText":"[soft tone] 我没事。[pause] <whisper>你先走吧。</whisper>","emotion":"tender","direction":"强装镇定，末尾轻声"}]"##;
const DESIGN: &str = r##"VoiceDesign 音色定制提示：当前包含 mimo-v2.5-tts-voicedesign 模型，该模型依据自然语言指令实时塑造音色与情绪，不支持 (唱歌) 标签。请在 direction 中兼顾当句语气、语速与发声质感（如气声、沙哑、清亮、克制），以便与角色/方案的音色描述自然融合。"##;
const DRAMA: &str = r##"Drama 3 戏剧化增强提示：当前包含 drama-3 模型，适合有声剧与强情绪角色演绎。在情绪爆发、压抑哭腔、轻笑试探或语速骤变的关键对白中，可更充分地使用自然语言方括号演出指令（如 [voice trembling, holding back tears]）、副语言点标签与局部作用域标签来拉开戏剧张力；常规过渡句仍保持克制。"##;

use serde_json::{Value, json};
use storage::{Connection, providers};

#[derive(Default)]
struct Guidance {
    dialect: Option<ExpressiveDialect>,
    models: Vec<&'static str>,
}

fn resolve_director_voice_guidance(profiles: Vec<TtsProfile>) -> Guidance {
    let mut guidance = Guidance::default();
    for profile in profiles {
        let (dialect, model) = match profile.provider_kind {
            TtsProviderKind::FishAudio => {
                let p = profile.fish_audio_params.unwrap_or_default();
                if !p.emotion_tags {
                    continue;
                }
                (ExpressiveDialect::FishAudio, p.model.as_str())
            }
            TtsProviderKind::MiMo => {
                let p = profile.mimo_params.unwrap_or_default();
                if !p.emotion_tags {
                    continue;
                }
                (ExpressiveDialect::MimoTts, p.model.as_str())
            }
            _ => continue,
        };
        if guidance.dialect.get_or_insert(dialect) == &dialect && !guidance.models.contains(&model)
        {
            guidance.models.push(model);
        }
    }
    guidance.models.sort_by_key(|model| match *model {
        "s3-pro-free" | "mimo-v2.5-tts" => 0,
        "s3-pro" => 1,
        _ => 2,
    });
    guidance
}

fn build_voice_director_system_prompt(g: &Guidance, extra: &str) -> String {
    let mut parts = vec![VOICE_DIRECTOR_SYSTEM_PROMPT.to_owned()];
    if let Some(dialect) = g.dialect {
        let (guide, special, model, example) = match dialect {
            ExpressiveDialect::FishAudio => (FISH_GUIDE, DRAMA, "drama-3", FISH_EXAMPLE),
            ExpressiveDialect::MimoTts => (
                MIMO_GUIDE,
                DESIGN,
                "mimo-v2.5-tts-voicedesign",
                MIMO_EXAMPLE,
            ),
        };
        parts.push(guide.replace("{models}", &g.models.join("、")));
        if g.models.contains(&model) {
            parts.push(special.into());
        }
        parts.push(example.into());
    }
    if !extra.trim().is_empty() {
        parts.push(extra.trim().into());
    }
    parts.join("\n\n")
}

pub(super) struct Director {
    pub instructions: String,
    pub input: Value,
    pub dialect: Option<ExpressiveDialect>,
    names: Vec<(String, Vec<String>)>,
}
impl Director {
    pub fn load(
        c: &Connection,
        n: &StoryNode,
        (scenario, entities): (&Scenario, &[Entity]),
        previous: Vec<String>,
        lines: &[Annotation],
        settings: &MediaSettings,
        tts_id: Option<&str>,
    ) -> storage::Result<Self> {
        let mut profiles = Vec::new();
        if let Some(id) = tts_id {
            profiles.push(providers::pick(c, "tts", Some(id))?);
        } else if let Some(p) = providers::pick_optional(c, "tts", None)? {
            profiles.push(p);
        }
        let mut names = vec![];
        let mut cast = vec![];
        for e in entities {
            let (name, aliases) = if let Some(card) = e
                .character_id
                .as_deref()
                .and_then(|id| scenario.character(id))
            {
                if let Some(key) = &card.voice.tts_profile_id
                    && let Some(p) = providers::pick_optional(c, "tts", Some(key))?
                {
                    profiles.push(p);
                }
                (card.name.clone(), card.aliases.clone())
            } else {
                (e.name.clone(), vec![])
            };
            cast.push(json!({"name":name,"aliases":aliases}));
            names.push((name, aliases));
        }
        let guidance = resolve_director_voice_guidance(profiles);
        let script = lines
            .iter()
            .enumerate()
            .map(|(i, a)| json!({"index":i+1,"text":a.quote}))
            .collect::<Vec<_>>();
        let input = json!({"cast":cast,"defaultSpeaker":n.speaker_name,"lines":script,
            "上文（仅供参考，不要朗读）":previous});
        Ok(Self {
            instructions: build_voice_director_system_prompt(
                &guidance,
                &settings.tts_director_extra_rules,
            ),
            input,
            dialect: guidance.dialect,
            names,
        })
    }
    pub fn annotate(&self, line: &mut AudioLine, row: &Value) {
        let field = |key: &str| row[key].as_str().map(str::trim).filter(|s| !s.is_empty());
        if let Some(name) = field("speaker") {
            let name = name.trim_start_matches(['@', '＠']);
            if name.eq_ignore_ascii_case("narrator") || name == "旁白" {
                line.speaker = "旁白".into();
            } else if let Some((name, _)) = self
                .names
                .iter()
                .find(|(n, a)| n == name || a.iter().any(|v| v == name))
            {
                line.speaker.clone_from(name);
            }
        }
        if let Some(v) = field("spokenText")
            .map(sanitize_spoken_text)
            .filter(|v| !v.is_empty())
        {
            line.spoken_text = v;
        }
        line.expressive_text = self
            .dialect
            .and_then(|_| field("expressiveText"))
            .map(|s| s.split_whitespace().collect::<Vec<_>>().join(" "));
        line.expressive_dialect = line.expressive_text.as_ref().and(self.dialect);
        if let Some(v) = field("emotion") {
            line.emotion = normalize_emotion(v).into();
        }
        if let Some(v) = field("direction") {
            line.direction = v.chars().take(40).collect();
        }
    }
}
