use super::*;
use serde_json::Value;

tags!(AssistTextMode {
    RewriteSelection,
    Diagnose
});
record!(AssistTextResult { text: String });
tags!(MediaKind { Image, Audio });
tags!(AssetSlot { Avatar, Reference });
tags!(RenderMode {
    Single,
    NaiMultiPanel
});
tags!(AudioFormat { Mp3, Ogg, Wav });
record!(AudioReference {
    path: String,
    prompt: String,
    language: String
});
record!(WebDavProfile {
    id: String,
    name: String,
    base_url: String,
    username: String,
    secret_ref: String,
    remote_dir: String,
    created_at: i64,
    updated_at: i64
});
record!(WebDavBackup {
    name: String,
    size: u64,
    modified: String,
    encrypted: bool
});
record!(CharacterCaption {
    name: String,
    positive: String,
    negative: String,
    x: Option<f64>,
    y: Option<f64>,
    outfit: Outfit,
    suppress_static: bool
});
record!(IllustrationDraft {
    positive: String,
    negative: String,
    characters: Vec<CharacterCaption>,
    nl_prompt: String,
    references: Vec<ImageReference>,
    image_profile_id: Option<String>,
    mode: RenderMode
});
record!(AudioLine {
    spoken_text: String,
    expressive_text: Option<String>,
    expressive_dialect: Option<ExpressiveDialect>,
    speaker: String,
    emotion: String,
    direction: String
});
record!(Annotation {
    id: String,
    session_id: String,
    node_id: String,
    kind: String,
    start_char: u32,
    end_char: u32,
    quote: String,
    status: String,
    draft: Option<IllustrationDraft>,
    line: Option<AudioLine>
});
record!(AssetUsage {
    kind: String,
    id: String,
    name: String
});
record!(Media {
    id: String,
    annotation_id: String,
    node_id: String,
    session_id: String,
    asset_id: String,
    parent_media_id: Option<String>,
    kind: MediaKind,
    prompt: Value,
    provider_name: String,
    seed: Option<u32>,
    is_selected: bool,
    is_favorite: bool,
    nsfw_hint: bool,
    created_at: i64,
    used_by: Vec<AssetUsage>,
    mime_type: String,
    byte_length: i64,
    quote: String
});
record!(StorageStats {
    database_bytes: i64,
    story_bytes: i64,
    image_bytes: i64,
    audio_bytes: i64,
    ui_bundle_bytes: i64,
    reclaimable_bytes: i64,
    top_consumers: Vec<StorageConsumer>
});
record!(StorageConsumer {
    kind: String,
    id: String,
    name: String,
    byte_length: i64
});

pub fn expand_visual(a: &CharacterAppearance, outfit: &Outfit, suppress_static: bool) -> String {
    let dynamic = match outfit {
        Outfit::Inherit => &a.default_outfit,
        other => other,
    };
    let clothes = match dynamic {
        Outfit::Override(value) => value.as_str(),
        _ => "",
    };
    join_prompts(&[if suppress_static { "" } else { &a.description }, clothes])
}
pub fn join_prompts(parts: &[&str]) -> String {
    parts
        .iter()
        .map(|s| s.trim().trim_matches([',', '，']).trim())
        .filter(|s| !s.is_empty())
        .collect::<Vec<_>>()
        .join(", ")
}

pub fn nsfw_hint(text: &str) -> bool {
    let text = text.to_lowercase().replace(['_', '-'], " ");
    text.split(['，', ',', '。', '.', ';', '；', '!', '！', '\n', '但', '却'])
        .any(|clause| {
            let mut denied = false;
            for word in clause.split(|c: char| !c.is_alphanumeric()) {
                if matches!(word, "but" | "however") {
                    denied = false;
                }
                if matches!(
                    word,
                    "no" | "never" | "not" | "avoid" | "without" | "禁止" | "避免"
                ) {
                    denied = true;
                }
                if !denied
                    && matches!(
                        word,
                        "nsfw"
                            | "explicit"
                            | "questionable"
                            | "nude"
                            | "nudity"
                            | "naked"
                            | "topless"
                            | "sex"
                            | "uncensored"
                    )
                {
                    return true;
                }
            }
            [
                "裸体", "全裸", "半裸", "赤裸", "裸露", "露点", "性交", "色情",
            ]
            .iter()
            .any(|term| {
                clause.match_indices(term).any(|(i, _)| {
                    !clause[..i]
                        .chars()
                        .rev()
                        .take(6)
                        .any(|c| "没未不无非禁避".contains(c))
                })
            })
        })
}

#[derive(Debug, PartialEq)]
pub struct Anchor {
    pub start: u32,
    pub end: u32,
    pub status: &'static str,
}
pub fn reanchor_text(
    new_content: &str,
    old_start: u32,
    old_end: u32,
    quote: &str,
    ctx_before: &str,
    ctx_after: &str,
) -> Anchor {
    let detached = Anchor {
        start: old_start,
        end: old_end,
        status: "detached",
    };
    if quote.is_empty() {
        return detached;
    }
    let text: Vec<_> = new_content.chars().collect();
    let q: Vec<_> = quote.chars().collect();
    let before: Vec<_> = ctx_before.chars().collect();
    let after: Vec<_> = ctx_after.chars().collect();
    let hit = |start: usize, end: usize, status| Anchor {
        start: start as u32,
        end: end as u32,
        status,
    };
    let exact: Vec<_> = text
        .windows(q.len())
        .enumerate()
        .filter_map(|(i, w)| (w == q).then_some(i))
        .collect();
    if let [i] = exact.as_slice() {
        return hit(*i, *i + q.len(), "exact");
    }
    let score = |i: usize, j: usize| {
        let left = text[..i]
            .iter()
            .rev()
            .zip(before.iter().rev())
            .take_while(|(a, b)| a == b)
            .count();
        let right = text[j..]
            .iter()
            .zip(&after)
            .take_while(|(a, b)| a == b)
            .count();
        left + right
    };
    if !exact.is_empty() {
        let best = exact.iter().map(|i| score(*i, *i + q.len())).max().unwrap();
        let mut found = exact
            .into_iter()
            .filter(|i| score(*i, *i + q.len()) == best);
        if let Some(i) = found.next()
            && found.next().is_none()
        {
            return hit(i, i + q.len(), "context");
        }
        return detached;
    }
    // A unique pair of unchanged boundaries can identify even a short revised quote.
    if !before.is_empty() && !after.is_empty() {
        let mut starts = text
            .windows(before.len())
            .enumerate()
            .filter_map(|(i, w)| (w == before).then_some(i + before.len()));
        let mut ends = text
            .windows(after.len())
            .enumerate()
            .filter_map(|(i, w)| (w == after).then_some(i));
        if let (Some(i), Some(j)) = (starts.next(), ends.next())
            && i < j
            && starts.next().is_none()
            && ends.next().is_none()
            && (j - i).abs_diff(q.len()) <= q.len().max(2)
            && text[i..j].iter().any(|v| q.contains(v))
        {
            return hit(i, j, "context");
        }
    }
    // Semiglobal edit distance. Track the winning start alongside each cell.
    // Bound work for long selections and refuse ambiguous matches.
    if q.len() < 3 || q.len().saturating_mul(text.len()) > 8_000_000 {
        return detached;
    }
    let mut row: Vec<_> = (0..=text.len()).map(|i| (0usize, i)).collect();
    for (i, a) in q.iter().enumerate() {
        let mut diag = row[0];
        row[0] = (i + 1, 0);
        for (j, b) in text.iter().enumerate() {
            let old = row[j + 1];
            row[j + 1] = (diag.0 + usize::from(a != b), diag.1)
                .min((old.0 + 1, old.1))
                .min((row[j].0 + 1, row[j].1));
            diag = old;
        }
    }
    let mut best = None;
    let mut ambiguous = false;
    for (j, (cost, i)) in row.into_iter().enumerate() {
        if cost * 3 > q.len() || i >= j {
            continue;
        }
        let context = score(i, j);
        let rank = (q.len() - cost, context);
        match best {
            Some((old, _, _)) if old > rank => (),
            Some((old, _, _)) if old == rank => ambiguous = true,
            _ => {
                best = Some((rank, i, j));
                ambiguous = false;
            }
        }
    }
    match best {
        Some(((_, context), i, j)) if !ambiguous => hit(
            i,
            j,
            if context > 0 && context == before.len() + after.len() {
                "context"
            } else {
                "fuzzy"
            },
        ),
        _ => detached,
    }
}

pub fn normalize_emotion(raw: &str) -> &'static str {
    match raw.trim().to_ascii_lowercase().as_str() {
        "neutral" | "calm" | "normal" | "flat" | "plain" | "serious" | "solemn" | "composed"
        | "steady" | "平静" | "中性" | "正常" | "冷静" | "严肃" => "neutral",
        "happy" | "joy" | "joyful" | "cheerful" | "glad" | "delighted" | "amused" | "playful"
        | "smiling" | "lighthearted" | "开心" | "高兴" | "愉快" | "愉悦" | "欢快" | "喜悦"
        | "轻松" | "轻快" => "happy",
        "sad" | "sorrow" | "sorrowful" | "melancholy" | "depressed" | "gloomy" | "grief"
        | "crying" | "tearful" | "hurt" | "lonely" | "regret" | "bitter" | "悲伤" | "难过"
        | "低落" | "失落" | "忧郁" | "哀伤" | "痛苦" | "哭泣" | "哽咽" | "遗憾" => {
            "sad"
        }
        "angry" | "anger" | "furious" | "mad" | "rage" | "irritated" | "annoyed" | "hostile"
        | "stern" | "harsh" | "cold" | "sharp" | "indignant" | "frustrated" | "愤怒" | "生气"
        | "恼怒" | "暴怒" | "烦躁" | "不耐烦" | "冷厉" | "严厉" => "angry",
        "fear" | "fearful" | "scared" | "afraid" | "terrified" | "anxious" | "nervous"
        | "tense" | "panicked" | "panic" | "worried" | "uneasy" | "hesitant" | "shy" | "timid"
        | "害怕" | "恐惧" | "惊恐" | "紧张" | "焦虑" | "慌张" | "不安" | "担心" | "畏惧"
        | "忐忑" => "fear",
        "whisper" | "whispering" | "quiet" | "hushed" | "murmur" | "murmuring" | "mutter"
        | "muttering" | "low" | "softly" | "breathless" | "耳语" | "低语" | "轻声" | "小声"
        | "喃喃" | "呢喃" | "气声" => "whisper",
        "excited" | "excitement" | "enthusiastic" | "energetic" | "eager" | "thrilled"
        | "surprised" | "surprise" | "shocked" | "amazed" | "astonished" | "passionate"
        | "urgent" | "兴奋" | "激动" | "热情" | "惊讶" | "震惊" | "惊喜" | "急切" | "振奋" => {
            "excited"
        }
        "tender" | "gentle" | "warm" | "soft" | "affectionate" | "loving" | "love" | "caring"
        | "comforting" | "reassuring" | "soothing" | "sweet" | "intimate" | "fond" | "温柔"
        | "柔和" | "温和" | "体贴" | "宠溺" | "深情" | "安抚" | "温暖" | "轻柔" => {
            "tender"
        }
        "sarcastic" | "sarcasm" | "mocking" | "ironic" | "teasing" | "smug" | "cynical"
        | "scornful" | "disdainful" | "contempt" | "wry" | "dry" | "讽刺" | "嘲讽" | "调侃"
        | "戏谑" | "讥讽" | "轻蔑" | "挖苦" => "sarcastic",
        _ => "neutral",
    }
}

pub fn sanitize_spoken_text(raw: &str) -> String {
    use regex::Regex;
    use std::sync::LazyLock;
    static FACES: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(
        r"[（(][\s~～*☆★♪ノヽづっゝ▽ω艸∀﹏︶◕•́ʕʔ≧≦╯╰┬┻益Д゜ﾟ°＾^_><;；TQA0oOvV-]{2,}[）)]|\^[_-]?\^|[TQಥ]_[TQಥ]|>_<|[Oo]_+[Oo]"
    ).unwrap()
    });
    static DIVIDER: LazyLock<Regex> = LazyLock::new(|| Regex::new("-{3,}").unwrap());
    static MARKS: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"[*\x60]+|_{2,}|(?-u:\b_|_\b)").unwrap());
    let text = FACES.replace_all(raw, "");
    let text = DIVIDER.replace_all(&text, " ");
    MARKS
        .replace_all(&text, "")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

pub fn split_audio(text: &str, entities: &[Entity], default_speaker: &str) -> Vec<Annotation> {
    let chars: Vec<_> = text.chars().collect();
    let mut lines = vec![];
    let mut start = 0;
    let mut closing = Vec::new();
    let mut speaker = String::from("旁白");
    let mut flush = |mut left: usize, mut right: usize, who: &str| {
        while left < right && chars[left].is_whitespace() {
            left += 1
        }
        while right > left && chars[right - 1].is_whitespace() {
            right -= 1
        }
        if left >= right {
            return;
        }
        let quote = chars[left..right].iter().collect::<String>();
        let spoken_text = sanitize_spoken_text(&quote);
        if !spoken_text.chars().any(char::is_alphanumeric) {
            return;
        }
        lines.push(Annotation {
            start_char: left as u32,
            end_char: right as u32,
            quote: quote.clone(),
            kind: "audio_script".into(),
            status: "exact".into(),
            line: Some(AudioLine {
                spoken_text,
                speaker: who.into(),
                emotion: "neutral".into(),
                ..Default::default()
            }),
            ..Default::default()
        });
    };
    for (i, &ch) in chars.iter().enumerate() {
        if closing.last() == Some(&ch) {
            closing.pop();
            if closing.is_empty() {
                flush(start, i, &speaker);
                start = i + 1;
                speaker = "旁白".into();
            }
            continue;
        }
        let end = match ch {
            '“' => Some('”'),
            '「' => Some('」'),
            '『' => Some('』'),
            '"' => Some('"'),
            '‘' => Some('’'),
            _ => None,
        };
        // An inner quote (even of the same kind) cannot start a speaker label.
        if !closing.is_empty() {
            if let Some(end) = end {
                closing.push(end);
            }
        } else {
            if end.is_some() || matches!(ch, ':' | '：') {
                let intro: String = chars[start..i].iter().collect();
                let named = entities
                    .iter()
                    .filter(|e| !e.name.is_empty())
                    .filter_map(|e| intro.rfind(&e.name).map(|at| (at, &e.name)))
                    .max_by_key(|(at, n)| (*at, n.len()));
                let label = named.is_some_and(|(_, n)| intro.trim() == n);
                if end.is_some() || label {
                    if !label {
                        flush(start, i, &speaker)
                    }
                    speaker = named.map(|(_, name)| name.clone()).unwrap_or_else(|| {
                        if speaker != "旁白" {
                            speaker.clone()
                        } else {
                            default_speaker.into()
                        }
                    });
                    closing.extend(end);
                    start = i + 1;
                    continue;
                }
            }
        }
        let next = chars.get(i + 1).copied();
        if "。！？!?；;\n".contains(ch)
            || ch == '.' && next.is_none_or(|n| n.is_whitespace() || closing.last() == Some(&n))
        {
            if next.is_some_and(|n| "。！？!?".contains(n)) {
                continue;
            }
            flush(start, i + 1, &speaker);
            start = i + 1;
            if closing.is_empty() && ch == '\n' {
                speaker = "旁白".into()
            }
        }
    }
    flush(start, chars.len(), &speaker);
    lines
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn unicode_anchor_and_context_are_unambiguous() {
        let a = reanchor_text("😀门开了。", 0, 3, "门开了", "", "。");
        assert_eq!((a.start, a.end, a.status), (1, 4, "exact"));
        assert_eq!(
            reanchor_text("她说好，他说好", 0, 1, "好", "他说", "").start,
            7 - 1
        );
        assert_eq!(
            reanchor_text("好，好", 0, 1, "好", "", "").status,
            "detached"
        );
        let f = reanchor_text("⚓港口的灯又亮了。", 0, 6, "港口的灯亮了", "", "");
        assert_eq!((f.start, f.end, f.status), (1, 8, "fuzzy"));
        assert_eq!(
            reanchor_text("另一段", 0, 3, "灯灭了", "", "").status,
            "detached"
        );
    }
    #[test]
    fn reading_is_clean_but_anchors_keep_original_markdown() {
        let raw = "**早安** (≧▽≦) --- _天气_  foo_bar T_T ^_^。";
        let lines = split_audio(raw, &[], "我");
        assert_eq!(lines[0].quote, raw);
        assert_eq!(
            lines[0].line.as_ref().unwrap().spoken_text,
            "早安 天气 foo_bar 。"
        );
        for (english, chinese, canonical) in [
            ("CALM", "平静", "neutral"),
            ("glad", "愉快", "happy"),
            ("crying", "难过", "sad"),
            ("furious", "愤怒", "angry"),
            ("panic", "忐忑", "fear"),
            ("whispering", "耳语", "whisper"),
            ("thrilled", "急切", "excited"),
            ("gentle", "宠溺", "tender"),
            ("ironic", "戏谑", "sarcastic"),
        ] {
            assert_eq!(normalize_emotion(english), canonical);
            assert_eq!(normalize_emotion(chinese), canonical);
        }
    }
    #[test]
    fn mentions_inside_dialogue_do_not_change_speaker() {
        let cast = ["林默", "苏晚"].map(|name| Entity {
            name: name.into(),
            ..Default::default()
        });
        for source in [
            "「别提苏晚了」",
            "“去找林默吧”",
            "“听见“喂”以后。林默：快走！”",
            "「『走吧』苏晚：“等等！”」",
        ] {
            let lines = split_audio(source, &cast, "我");
            assert!(!lines.is_empty());
            assert!(
                lines
                    .iter()
                    .all(|line| line.line.as_ref().unwrap().speaker == "我"),
                "{source}"
            );
        }
        let lines = split_audio("林默：「别提苏晚了」苏晚：“去找林默吧”", &cast, "我");
        assert_eq!(lines[0].line.as_ref().unwrap().speaker, "林默");
        assert_eq!(lines[1].line.as_ref().unwrap().speaker, "苏晚");
    }
    #[test]
    fn voice_keeps_scalar_ranges_and_infers_labels() {
        let source = "🌧雨停了。林归：“走吧！快点。”\nMary: Hello. Good bye!";
        let cast = ["林归", "Mary"].map(|name| Entity {
            name: name.into(),
            ..Default::default()
        });
        let result = split_audio(source, &cast, "我");
        let speakers = result
            .iter()
            .map(|a| a.line.as_ref().unwrap().speaker.as_str())
            .collect::<Vec<_>>();
        assert_eq!(speakers, ["旁白", "林归", "林归", "Mary", "Mary"]);
        for a in result {
            assert_eq!(
                source
                    .chars()
                    .skip(a.start_char as usize)
                    .take((a.end_char - a.start_char) as usize)
                    .collect::<String>(),
                a.quote
            )
        }
    }
    #[test]
    fn visual_outfit_and_local_hints() {
        let custom = |v: &str| Outfit::Override(v.into());
        let a = CharacterAppearance {
            description: "black hair".into(),
            default_outfit: custom("coat"),
            ..Default::default()
        };
        assert_eq!(
            expand_visual(&a, &Outfit::Inherit, false),
            "black hair, coat"
        );
        assert_eq!(expand_visual(&a, &Outfit::Cleared, false), "black hair");
        assert_eq!(expand_visual(&a, &custom("gloves"), true), "gloves");
        assert!(!nsfw_hint("no nudity, 避免裸露"));
        assert!(nsfw_hint("no nudity, but NSFW"));
    }
}
