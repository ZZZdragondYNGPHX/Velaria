use super::*;

/// Scan the template once. Inserted names are always literal text.
pub fn render_names(mut text: &str, user_name: &str, char_name: &str) -> String {
    let mut result = String::with_capacity(text.len());
    while let Some((before, rest)) = text.split_once("{{") {
        result.push_str(before);
        let (name, tail) = match rest {
            s if s.starts_with("user}}") => (user_name, &s[6..]),
            s if s.starts_with("char}}") => (char_name, &s[6..]),
            _ => ("{{", rest),
        };
        result.push_str(name);
        text = tail;
    }
    result.push_str(text);
    result
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ToolCall {
    pub id: String,
    pub name: String,
    pub arguments_raw: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub thought_signature: Option<String>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct MessageImage {
    pub mime_type: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub base64: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub asset_id: Option<String>,
}
#[derive(Debug, Clone, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Message {
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub images: Vec<MessageImage>,
    pub role: &'static str,
    pub content: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tool_call_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub tool_calls: Vec<ToolCall>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reasoning_content: Option<String>,
    /// Signed or encrypted reasoning items for this provider's tool round trip.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub reasoning_blocks: Vec<serde_json::Value>,
    #[serde(skip)]
    pub cache_control: bool,
}

impl Message {
    pub fn text(role: &'static str, content: impl Into<String>) -> Self {
        Self {
            role,
            content: content.into(),
            ..Default::default()
        }
    }

    pub fn tool(call: &ToolCall, content: String) -> Self {
        Self {
            tool_call_id: Some(call.id.clone()),
            name: Some(call.name.clone()),
            ..Self::text("tool", content)
        }
    }
}

pub const STYLE_TAIL_ANCHOR_MAX_CHARS: usize = 160;

impl StyleAxis {
    pub fn active_option(&self) -> Option<&StyleAxisOption> {
        if self.selected.is_empty() {
            return None;
        }
        self.options.iter().find(|o| o.id == self.selected)
    }
}

impl NarrativeStyle {
    fn selected_id(&self, axis: &str) -> Option<&str> {
        self.axes
            .iter()
            .find(|a| a.id == axis)
            .and_then(StyleAxis::active_option)
            .map(|o| o.id.as_str())
    }

    pub fn effective_pace(&self) -> NarrativePace {
        match self.selected_id("pace") {
            Some("slow") => NarrativePace::Slow,
            Some("standard") => NarrativePace::Standard,
            Some("fast") => NarrativePace::Fast,
            _ => NarrativePace::Adaptive,
        }
    }

    pub fn effective_length(&self) -> NarrativeLength {
        match self.selected_id("length") {
            Some("concise") => NarrativeLength::Concise,
            Some("medium") => NarrativeLength::Medium,
            Some("detailed") => NarrativeLength::Detailed,
            _ => NarrativeLength::Adaptive,
        }
    }

    pub fn tail_anchor(&self) -> String {
        self.render_tail_anchor(str::to_owned)
    }

    /// Resolve placeholders before budgeting, so long names cannot overrun the reserve.
    pub fn render_tail_anchor(&self, expand: impl Fn(&str) -> String) -> String {
        const PREFIX: &str = "本轮约束：";
        const SEP: &str = " · ";
        let enabled = |id: &str| self.blocks.iter().any(|b| b.enabled && b.id == id);
        let mut parts = self
            .axes
            .iter()
            .filter_map(StyleAxis::active_option)
            .map(|o| o.anchor.trim())
            .chain(enabled("anti-slop-prose").then_some("禁否定对照与紫文"))
            .chain(
                enabled("active-handoff")
                    .then_some("道具翻篇，停在具体事件或抉择点，禁景物静物收尾"),
            )
            .filter(|s| !s.is_empty())
            .map(expand)
            .filter(|s| !s.trim().is_empty());
        let Some(first) = parts.next() else {
            return String::new();
        };
        let mut anchor = PREFIX.to_owned();
        let budget = STYLE_TAIL_ANCHOR_MAX_CHARS - 1;
        anchor.extend(first.trim().chars().take(budget - PREFIX.chars().count()));
        let mut remaining = budget - anchor.chars().count();
        for part in parts {
            let part = part.trim();
            let cost = SEP.chars().count() + part.chars().count();
            if cost > remaining {
                break;
            }
            anchor.push_str(SEP);
            anchor.push_str(part);
            remaining -= cost;
        }
        anchor.push('。');
        anchor
    }

    pub fn render(&self) -> String {
        std::iter::once(self.instructions.trim())
            .chain(
                self.axes
                    .iter()
                    .filter_map(StyleAxis::active_option)
                    .map(|o| o.content.trim()),
            )
            .chain(
                self.blocks
                    .iter()
                    .filter(|b| b.enabled)
                    .map(|b| b.content.trim()),
            )
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>()
            .join("\n\n")
    }
}

/// The caller supplies a URL-decoded query key.
pub fn is_credential_query_key(key: &str) -> bool {
    matches!(
        key.trim()
            .to_ascii_lowercase()
            .replace(['-', '_'], "")
            .as_str(),
        "key"
            | "apikey"
            | "token"
            | "accesstoken"
            | "refreshtoken"
            | "idtoken"
            | "clientsecret"
            | "passwd"
            | "secret"
            | "password"
            | "auth"
            | "authorization"
            | "sig"
            | "signature"
            | "xapikey"
            | "xgoogapikey"
    )
}

impl LlmProfile {
    pub fn auth_header(key: &str) -> bool {
        ["authorization", "x-api-key", "x-goog-api-key"]
            .iter()
            .any(|name| key.eq_ignore_ascii_case(name))
    }
    pub fn has_custom_auth(&self) -> bool {
        self.extra_headers.keys().any(|key| Self::auth_header(key))
    }

    pub fn extra_body(&self) -> Result<serde_json::Map<String, serde_json::Value>, &'static str> {
        if self.extra_body_json.trim().is_empty() {
            return Ok(Default::default());
        }
        serde_json::from_str(&self.extra_body_json)
            .map_err(|_| "额外请求参数需要有效的 JSON 对象。")
    }

    pub fn output_limit(&self) -> u32 {
        self.max_output_tokens
            .unwrap_or_else(|| (self.context_window / 2).clamp(1, 16_384))
    }

    /// Resolve once on the per-request copy, before budgeting, validation and transport.
    pub fn for_auxiliary(mut self) -> Self {
        self.max_output_tokens
            .get_or_insert((self.context_window / 2).clamp(1, 8_192));
        self
    }
    pub fn valid_sampling(&self) -> bool {
        self.validate_sampling().is_ok()
    }

    pub fn validate_sampling(&self) -> Result<(), &'static str> {
        if !self.extra_body_json.is_empty() {
            self.extra_body()?;
        }
        for (name, value) in &self.extra_headers {
            if name.contains(['\r', '\n'])
                || (!name.trim().is_empty()
                    && http::header::HeaderName::from_bytes(name.as_bytes()).is_err())
                || http::header::HeaderValue::from_str(value).is_err()
            {
                return Err("额外请求头名称或值无效。");
            }
        }
        let limit = self.output_limit();
        if limit == 0 || limit >= self.context_window {
            return Err("最大输出量必须大于 0 且小于上下文窗口。");
        }
        if self.provider_kind == ProviderKind::Anthropic
            && self.thinking_budget.is_none_or(|b| b == 0)
        {
            if self.temperature.is_some_and(|t| !(0.0..=1.0).contains(&t)) {
                return Err("Anthropic 非思考模式的温度必须在 0 到 1 之间。");
            }
        } else if self.temperature.is_some_and(|t| !(0.0..=2.0).contains(&t)) {
            return Err("温度必须在 0 到 2 之间。");
        }
        if self.top_p.is_some_and(|p| !(p > 0.0 && p <= 1.0)) {
            return Err("Top P 必须大于 0 且不超过 1。");
        }
        if self.top_k == Some(0) {
            return Err("Top K 必须大于 0。");
        }
        if [self.frequency_penalty, self.presence_penalty]
            .into_iter()
            .flatten()
            .any(|v| !(-2.0..=2.0).contains(&v))
        {
            return Err("频率惩罚与存在惩罚必须在 -2 到 2 之间。");
        }
        if self.provider_kind == ProviderKind::Anthropic
            && self
                .thinking_budget
                .is_some_and(|b| b > 0 && !(1024..limit).contains(&b))
        {
            return Err("Anthropic 思考预算必须为 0，或至少为 1024 且小于最大输出量。");
        }
        Ok(())
    }
}

/// One shared budget. The newest complete turn has priority over optional
/// context. This is a character estimate, independent of a vendor tokenizer.
pub struct ContextBudget {
    remaining: usize,
    system: String,
    history: Vec<Message>,
}
impl ContextBudget {
    pub fn new(profile: &LlmProfile, system: String) -> Option<Self> {
        let available = profile.context_window.checked_sub(profile.output_limit())? as usize;
        let remaining = available.checked_sub(system.chars().count() + 4)?;
        Some(Self {
            remaining,
            system,
            history: Vec::new(),
        })
    }
    pub fn push_turn(&mut self, role: StoryRole, name: &str, text: &str) -> bool {
        let cost = name.chars().count() + text.chars().count() + 5;
        if cost > self.remaining {
            return false;
        }
        self.remaining -= cost;
        self.history.push(Message {
            role: if role == StoryRole::User {
                "user"
            } else {
                "assistant"
            },
            content: format!("{name}：{text}"),
            ..Default::default()
        });
        true
    }
    pub fn push_context(&mut self, text: &str) -> bool {
        let cost = text.chars().count() + 1;
        if cost > self.remaining {
            return false;
        }
        self.remaining -= cost;
        self.system.push('\n');
        self.system.push_str(text);
        true
    }
    pub fn finish(mut self) -> Vec<Message> {
        self.history.push(Message::text("system", self.system));
        self.history.reverse();
        self.history
    }
}
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn custom_axes_follow_selection_and_order() {
        let mut style = NarrativeStyle {
            instructions: "  开头  ".into(),
            blocks: vec![StyleBlock {
                content: " 收尾 ".into(),
                enabled: true,
                ..Default::default()
            }],
            ..Default::default()
        };
        assert!(style.tail_anchor().is_empty());
        let axis = StyleAxis {
            selected: "a".into(),
            options: vec![
                StyleAxisOption {
                    id: "a".into(),
                    content: " {{user}}落笔 ".into(),
                    anchor: " 甲 ".into(),
                    ..Default::default()
                },
                StyleAxisOption {
                    id: "b".into(),
                    content: "乙".into(),
                    anchor: "乙".into(),
                    ..Default::default()
                },
            ],
            ..Default::default()
        };
        style.axes = vec![axis.clone(), axis];
        style.axes[1].selected = "b".into();
        assert_eq!(
            render_names(&style.render(), "小舟", ""),
            "开头\n\n小舟落笔\n\n乙\n\n收尾"
        );
        assert_eq!(style.tail_anchor(), "本轮约束：甲 · 乙。");
        style.axes.remove(0);
        style.axes[0].options[1].content = "改写".into();
        assert_eq!(style.render(), "开头\n\n改写\n\n收尾");
        style.axes[0].selected = "missing".into();
        assert_eq!(style.render(), "开头\n\n收尾");
        style.axes[0].selected.clear();
        style.axes[0].options[0].id.clear();
        assert!(style.axes[0].active_option().is_none());
    }

    #[test]
    fn tail_anchor_keeps_whole_entries_and_truncates_only_the_first() {
        let axis = |text: &str| StyleAxis {
            selected: "x".into(),
            options: vec![StyleAxisOption {
                id: "x".into(),
                anchor: text.into(),
                ..Default::default()
            }],
            ..Default::default()
        };
        let long = "界".repeat(STYLE_TAIL_ANCHOR_MAX_CHARS);
        let mut style = NarrativeStyle {
            axes: vec![axis("  "), axis("短"), axis(&long), axis("末")],
            ..Default::default()
        };
        assert_eq!(style.tail_anchor(), "本轮约束：短。");
        style.axes.drain(..2);
        let anchor = style.tail_anchor();
        assert_eq!(anchor.chars().count(), STYLE_TAIL_ANCHOR_MAX_CHARS);
        assert_eq!(
            anchor,
            format!(
                "本轮约束：{}。",
                "界".repeat(STYLE_TAIL_ANCHOR_MAX_CHARS - "本轮约束：。".chars().count())
            )
        );
        style.axes = vec![axis("{{user}}")];
        assert_eq!(
            style.render_tail_anchor(|s| render_names(s, &long, "")),
            anchor
        );
    }

    #[test]
    fn output_limit_tracks_call_site_and_small_windows() {
        let mut p = LlmProfile::default();
        assert_eq!(p.context_window, 128_000);
        assert_eq!(p.stream_mode, StreamMode::Streaming);
        assert_eq!(p.output_limit(), 16_384);
        assert_eq!(p.clone().for_auxiliary().output_limit(), 8_192);
        for (window, limit) in [(16_385, 8192), (16_384, 8192), (999, 499), (1, 1)] {
            p.context_window = window;
            assert_eq!(p.output_limit(), limit);
        }
        p.context_window = 100;
        p.max_output_tokens = Some(99);
        assert_eq!(p.clone().for_auxiliary().output_limit(), 99);
        p.max_output_tokens = Some(100);
        assert_eq!(p.output_limit(), 100);
        assert!(!p.valid_sampling());
    }

    #[test]
    fn temperature_limit_tracks_anthropic_thinking() {
        let mut p = LlmProfile {
            provider_kind: ProviderKind::Anthropic,
            max_output_tokens: Some(2048),
            ..Default::default()
        };
        for budget in [None, Some(0)] {
            p.thinking_budget = budget;
            p.temperature = Some(1.2);
            assert!(!p.valid_sampling());
            p.temperature = Some(1.0);
            assert!(p.valid_sampling());
        }
        p.thinking_budget = Some(1024);
        p.temperature = Some(1.5);
        assert!(p.valid_sampling());
        p.provider_kind = ProviderKind::OpenAiCompat;
        p.thinking_budget = None;
        assert!(p.valid_sampling());
    }

    #[test]
    fn names_are_literal() {
        assert_eq!(
            render_names("{{user}}{{char}} {{user}} {{other}}", "{{char}}", "林"),
            "{{char}}林 {{char}} {{other}}"
        );
    }
    #[test]
    fn shared_budget_preserves_latest_input() {
        let p = LlmProfile {
            context_window: 24,
            max_output_tokens: Some(4),
            ..Default::default()
        };
        let mut b = ContextBudget::new(&p, "舞台".into()).unwrap();
        assert!(b.push_turn(StoryRole::User, "我", "你好"));
        assert!(!b.push_context("放不下的长篇资料"));
        assert!(b.push_context("港口"));
        assert!(!b.push_turn(StoryRole::Character, "她", "你好"));
        let messages = b.finish();
        assert_eq!(messages.len(), 2);
        assert_eq!(messages[1].content, "我：你好");
    }
}

/// Repair common model formatting errors only after trying the original JSON.
pub fn loose_json<T: serde::de::DeserializeOwned>(mut text: &str) -> serde_json::Result<T> {
    loop {
        text = text.trim_start();
        let end = if text.starts_with("<think>") {
            "</think>"
        } else if text.starts_with("<thinking>") {
            "</thinking>"
        } else {
            break;
        };
        let Some((_, rest)) = text.split_once(end) else {
            break;
        };
        text = rest;
    }
    if let Some(start) = text.find(['{', '[']) {
        let close = if text[start..].starts_with('{') {
            '}'
        } else {
            ']'
        };
        if let Some(end) = text[start..].rfind(close) {
            text = &text[start..=start + end];
        }
    }
    if let Ok(value) = serde_json::from_str(text) {
        return Ok(value);
    }
    let mut repaired = String::with_capacity(text.len());
    let mut quoted = false;
    let mut chars = text.chars();
    while let Some(ch) = chars.next() {
        match ch {
            '\\' if quoted => {
                repaired.push(ch);
                if let Some(escaped) = chars.next() {
                    repaired.push(escaped);
                }
            }
            '"' => {
                if quoted
                    && !chars
                        .as_str()
                        .trim_start()
                        .starts_with([':', ',', '}', ']'])
                {
                    repaired.push('\\');
                } else {
                    quoted = !quoted;
                }
                repaired.push(ch);
            }
            '\n' if quoted => repaired.push_str("\\n"),
            '\r' if quoted => repaired.push_str("\\r"),
            '\t' if quoted => repaired.push_str("\\t"),
            ',' if !quoted && chars.as_str().trim_start().starts_with(['}', ']']) => (),
            _ => repaired.push(ch),
        }
    }
    serde_json::from_str(&repaired)
}

pub fn parse_choice_index(text: &str) -> Option<usize> {
    let text = text.trim();
    match text.strip_prefix('选').unwrap_or(text).as_bytes() {
        [n @ b'1'..=b'9'] => Some((n - b'1') as usize),
        _ => None,
    }
}

#[test]
fn loose_json_preserves_quotes_and_evidence() {
    let doc = "<thinking>{}</thinking> 结果\n\x60\x60\x60json\n{\"quote\":\"她说\"你好\"。\n再见\", \"list\":[1,2,],}\n\x60\x60\x60";
    let value: serde_json::Value = loose_json(doc).unwrap();
    assert_eq!(value["quote"], "她说\"你好\"。\n再见");
    assert_eq!(
        loose_json::<Vec<String>>("<think>[]</think> [\"a\\\"b\",] 完").unwrap(),
        ["a\"b"]
    );
    assert!(loose_json::<serde_json::Value>("没有结果").is_err());
    assert_eq!(parse_choice_index(" 选9 "), Some(8));
    for other in ["0", "选 1", "10", "1。", "选选1"] {
        assert_eq!(parse_choice_index(other), None);
    }
}
