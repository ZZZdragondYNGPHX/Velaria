macro_rules! record {
    ($name:ident {$($key:ident : $ty:ty),* $(,)?})=>{
        #[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
        #[serde(default,rename_all="camelCase",deny_unknown_fields)]
        pub struct $name {$(pub $key:$ty),*}
    }
}
macro_rules! tags {
    ($name:ident {$first:ident $(,$rest:ident)*})=>{
        #[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
        #[serde(rename_all="snake_case")]
        pub enum $name {#[default] $first,$($rest),*}
    }
}

tags!(LanSyncDirection {
    Bidirectional,
    Pull,
    Push
});

#[derive(Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub struct LanSyncHostStatus {
    pub active: bool,
    pub device_name: String,
    pub addresses: Vec<String>,
    pub port: u16,
    pub pairing_code: Option<String>,
    pub expires_at: Option<i64>,
    pub attempts_remaining: u8,
}
#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub struct LanSyncPeer {
    pub device_name: String,
    pub address: String,
    pub port: u16,
}
#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub struct LanSyncSummary {
    pub peer_name: String,
    pub direction: LanSyncDirection,
    pub pulled_sessions: u32,
    pub pushed_sessions: u32,
    pub conflict_branches: Vec<String>,
    pub transferred_assets: u32,
    pub transferred_bytes: u64,
    pub updated_resources: u32,
}

tags!(QuickActionKind {
    OpenPanel,
    FillDraft,
    SendAction,
    RunAction
});
#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PluginModelSlot {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub description: String,
}

record!(PluginQuickAction {
    id: String,
    label: String,
    kind: QuickActionKind,
    payload: String
});
record!(QuickActionResult { notice:Option<String>, fill_draft:Option<String>, send_action:Option<String>, open_panel:bool });
record!(QuickPhrase {
    id: String,
    label: String,
    text: String
});

tags!(ExtensionSlot {
    SidebarPage,
    StagePanel
});
fn plugin_version() -> String {
    "1.0.0".into()
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct ExtensionPack {
    #[serde(default)]
    pub model_slots: Vec<PluginModelSlot>,
    #[serde(default)]
    pub quick_actions: Vec<PluginQuickAction>,
    pub id: String,
    pub plugin_id: String,
    pub name: String,
    pub version: String,
    pub author: String,
    pub description: String,
    pub slot: ExtensionSlot,
    pub enabled: bool,
    pub entry_html: String,
    pub asset_ids: Vec<String>,
    pub update_url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub dev_dir: Option<String>,
    pub created_at: i64,
    pub updated_at: i64,
}
impl Default for ExtensionPack {
    fn default() -> Self {
        Self {
            id: String::new(),
            plugin_id: String::new(),
            name: String::new(),
            version: plugin_version(),
            model_slots: vec![],
            quick_actions: vec![],
            author: String::new(),
            description: String::new(),
            slot: ExtensionSlot::default(),
            enabled: false,
            entry_html: String::new(),
            asset_ids: vec![],
            update_url: None,
            dev_dir: None,
            created_at: 0,
            updated_at: 0,
        }
    }
}

record!(PluginPackagePreview {
    plugin_id: String,
    name: String,
    version: String,
    description: String,
    update_url: Option<String>,
    existing_version: Option<String>,
    hook_count: usize,
    has_ui: bool,
    quick_action_count: usize,
    model_slot_count: usize,
    asset_count: usize,
    total_asset_bytes: u64,
});
record!(PluginGroup {
    model_slots:Vec<PluginModelSlot>,
    quick_actions:Vec<PluginQuickAction>,
    plugin_id:String, name:String, version:String, author:String, description:String,
    enabled:bool, has_ui:bool, slot:Option<ExtensionSlot>, hook_count:usize,
    hook_events:Vec<HookEvent>, asset_count:usize, update_url:Option<String>,
    dev_dir:Option<String>, extension_id:Option<String>, hook_ids:Vec<String>
});
record!(PluginUpdatePreview {
    plugin_id:String, name:String, current_version:String, latest_version:String, has_update:bool,
    update_url:String, host:String, description:String, added_hooks:Vec<String>,
    removed_hooks:Vec<String>, changed_hooks:Vec<String>, staged_token:String,
    ui_changed:bool, assets_changed:bool, next_update_url:Option<String>, downgrade:bool
});
tags!(HookEvent {
    BeforeLlmRequest,
    AfterLlmReply,
    BeforeDirector,
    AfterDirector,
    BeforePromptAssemble,
    OnError,
    OnRecoverableError,
    OnQuickAction,
    OnRewind,
    OnStreamDelta,
    OnToolCall,
    BeforeHttpBody
});
tags!(HookTransport {
    Command,
    Http,
    Script
});
pub const HOOK_LIMIT: usize = 2 * 1024 * 1024;
record!(LifecycleHook {
    plugin_id: Option<String>,
    order: i32,
    id: String,
    name: String,
    event: HookEvent,
    transport: HookTransport,
    script: String,
    command: String,
    args: Vec<String>,
    url: String,
    enabled: bool,
    timeout_ms: u32,
    created_at: i64,
    updated_at: i64,
});

impl LifecycleHook {
    pub fn namespace(&self) -> &str {
        self.plugin_id
            .as_deref()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(&self.id)
    }

    pub fn effective_timeout_ms(&self) -> u32 {
        match (self.transport, self.timeout_ms) {
            (HookTransport::Script, 0) => 2000,
            (HookTransport::Script, ms) => ms.min(5000),
            (_, 0) => 5000,
            (_, ms) => ms.clamp(500, 30000),
        }
    }
}

tags!(DevLogLevel { Info, Warn, Error });
tags!(DevLogCategory {
    Llm,
    AgentTool,
    Cognition,
    Media,
    Backup,
    System
});
record!(DevLogEntry {
    id: u64,
    timestamp_ms: i64,
    trace_id: String,
    level: DevLogLevel,
    category: DevLogCategory,
    summary: String,
    duration_ms: Option<u64>,
    details: Option<String>
});

mod scenario;
pub use scenario::*;
mod media_profiles;
pub use media_profiles::*;
pub mod media;
pub use media::*;
pub mod cognition;
mod text;
pub use cognition::*;
mod clock;
pub use clock::elapsed_hint;
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
pub use text::*;

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum CalendarMode {
    #[default]
    Relative,
    Gregorian,
    Custom,
}

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum Visibility {
    #[default]
    Public,
    Secret,
}

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum RefKind {
    #[default]
    Branch,
    Bookmark,
}
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum EpistemicMode {
    #[default]
    Strict,
    Omniscient,
}

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum StoryRole {
    #[default]
    User,
    Character,
    Narrator,
}

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum ProviderKind {
    #[default]
    OpenAiCompat,
    Anthropic,
    Gemini,
    Ollama,
}

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum TtsProviderKind {
    #[default]
    OpenAi,
    FishAudio,
    MiMo,
    MiniMax,
    GptSovits,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct CharacterAppearance {
    pub description: String,
    pub default_outfit: Outfit,
    pub avatar_asset_id: Option<String>,
    pub reference_asset_id: Option<String>,
}
#[derive(Debug, Default, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(tag = "type", content = "value", rename_all = "snake_case")]
pub enum Outfit {
    #[default]
    Inherit,
    #[serde(rename = "clear")]
    Cleared,
    #[serde(rename = "custom")]
    Override(String),
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct VoiceEmotionOverride {
    pub voice_id: Option<String>,
    pub speed: Option<f64>,
    pub pitch: Option<f64>,
    pub instructions: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct CharacterVoiceProfile {
    pub tts_profile_id: Option<String>,
    pub voice_id: Option<String>,
    pub speed: f64,
    pub pitch: f64,
    pub emotion_overrides: BTreeMap<String, VoiceEmotionOverride>,
}

impl Default for CharacterVoiceProfile {
    fn default() -> Self {
        Self {
            tts_profile_id: Default::default(),
            voice_id: Default::default(),
            speed: 1.0,
            pitch: Default::default(),
            emotion_overrides: Default::default(),
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct Character {
    pub group: Option<String>,
    pub id: String,
    pub name: String,
    pub aliases: Vec<String>,
    pub profile: String,
    pub tags: Vec<String>,
    pub appearance: CharacterAppearance,
    pub voice: CharacterVoiceProfile,
    pub created_at: i64,
    pub updated_at: i64,
    pub deleted_at: Option<i64>,
}
impl Character {
    pub fn summary(&self) -> &str {
        self.profile.trim().split("\n\n").next().unwrap_or_default()
    }
}
#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct CalendarConfig {
    pub mode: CalendarMode,
    pub month_lengths: Vec<u32>,
    pub era_name: Option<String>,
    pub year: i32,
    pub month: u32,
    pub day: u32,
    pub hour: u32,
    pub minute: u32,
}

impl Default for CalendarConfig {
    fn default() -> Self {
        Self {
            mode: Default::default(),
            era_name: Default::default(),
            month_lengths: vec![],
            year: 1,
            month: 1,
            day: 1,
            hour: Default::default(),
            minute: Default::default(),
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct WorldClockState {
    pub calendar: CalendarConfig,
    pub elapsed_minutes: i64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct World {
    pub group: Option<String>,
    pub id: String,
    pub name: String,
    pub premise: String,
    pub calendar: CalendarConfig,
    pub seed_entities: Vec<WorldSeedEntity>,
    pub seed_facts: Vec<WorldSeedFact>,
    pub seed_threads: Vec<Thread>,
    pub tags: Vec<String>,
    pub created_at: i64,
    pub updated_at: i64,
    pub deleted_at: Option<i64>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct WorldSeedFact {
    pub subject: String,
    pub predicate: String,
    pub value: String,
    pub visibility: Visibility,
}
#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct WorldSeedEntity {
    pub name: String,
    pub kind: String,
    pub description: String,
    pub visibility: Visibility,
}

tags!(NarrativePace {
    Adaptive,
    Slow,
    Standard,
    Fast
});
tags!(NarrativeLength {
    Adaptive,
    Concise,
    Medium,
    Detailed
});

#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct StyleAxisOption {
    pub id: String,
    pub label: String,
    pub content: String,
    pub anchor: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct StyleAxis {
    pub id: String,
    pub label: String,
    pub selected: String,
    pub options: Vec<StyleAxisOption>,
}

record!(StyleComponent {
    id: String,
    category: String,
    title: String,
    summary: String,
    content: String,
    recommended: bool,
});
record!(StyleCatalog {
    recipes: Vec<NarrativeStyle>,
    axes: Vec<StyleAxis>,
    components: Vec<StyleComponent>,
});
record!(StyleReviewResult {
    summary: String,
    keep: Vec<String>,
    issues: Vec<String>,
    next_guidance: String,
});

#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct StyleBlock {
    pub id: String,
    pub title: String,
    pub content: String,
    pub enabled: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct NarrativeStyle {
    pub group: Option<String>,
    pub id: String,
    pub name: String,
    pub instructions: String,
    #[serde(default)]
    pub summary: String,
    #[serde(default)]
    pub axes: Vec<StyleAxis>,
    pub blocks: Vec<StyleBlock>,
    pub is_default: bool,
    pub deleted_at: Option<i64>,
}
#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct Session {
    pub id: String,
    pub title: String,
    pub active_branch_ref_id: String,
    pub protagonist_character_id: Option<String>,
    pub scenario_id: Option<String>,
    pub scenario_snapshot: Box<Scenario>,
    pub sandbox: bool,
    pub player_profile_id: Option<String>,
    pub player_profile_snapshot: Option<Box<ScenarioPlayerPreset>>,
    pub player_override_mode: PlayerOverrideMode,
    pub player_name: String,
    pub player_note: String,
    pub player_appearance: String,
    pub player_avatar_asset_id: Option<String>,
    pub player_reference_asset_id: Option<String>,
    pub player_custom_name: Option<String>,
    pub player_custom_note: Option<String>,
    pub player_custom_appearance: Option<String>,
    pub style_override: Option<NarrativeStyle>,
    pub style_id: Option<String>,
    pub epistemic_mode: EpistemicMode,
    pub auto_extract_memory: bool,
    pub enable_agent_tools: bool,
    pub enable_director: bool,
    pub director_notes: Vec<DirectorNote>,
    pub director_mode: DirectorMode,
    pub director_preview: bool,
    pub avoidance_anchors: Vec<AvoidanceAnchor>,
    pub auto_illustrate: bool,
    pub created_at: i64,
    pub updated_at: i64,
    pub deleted_at: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct StoryRef {
    pub id: String,
    pub session_id: String,
    pub kind: RefKind,
    pub name: String,
    pub note: String,
    pub head_commit_id: String,
    pub updated_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct StoryNode {
    pub id: String,
    #[serde(default)]
    pub is_opening: bool,
    pub commit_id: String,
    pub session_id: String,
    pub depth: i64,
    pub role: StoryRole,
    pub speaker_entity_id: Option<String>,
    pub speaker_name: String,
    pub content: String,
    pub thinking: Option<String>,
    pub model_name: Option<String>,
    #[serde(default)]
    pub meta: NodeMeta,
    pub created_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ReplyVariant {
    pub node_id: String,
    pub commit_id: String,
    pub created_at: i64,
    pub model_name: Option<String>,
    pub preview: String,
    pub finish_reason: Option<FinishReason>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ReplyVariants {
    pub parent_commit_id: Option<String>,
    pub active_node_id: Option<String>,
    /// Zero-based position in creation order.
    pub active_index: u32,
    pub variants: Vec<ReplyVariant>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum FinishReason {
    Stop,
    Length,
    ContentFilter,
    ToolCalls,
    Cancelled,
    Other,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum ReasoningEffort {
    None,
    Low,
    Medium,
    High,
    Xhigh,
}

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum StreamMode {
    #[default]
    Streaming,
    PseudoStream,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct LlmProfile {
    pub id: String,
    pub name: String,
    pub provider_kind: ProviderKind,
    pub base_url: String,
    pub model: String,
    pub secret_ref: Option<String>,
    #[serde(default)]
    pub extra_headers: BTreeMap<String, String>,
    #[serde(default)]
    pub extra_body_json: String,
    pub stream_mode: StreamMode,
    pub context_window: u32,
    pub temperature: Option<f32>,
    pub top_p: Option<f32>,
    pub top_k: Option<u32>,
    pub frequency_penalty: Option<f32>,
    pub presence_penalty: Option<f32>,
    pub thinking_budget: Option<u32>,
    pub reasoning_effort: Option<ReasoningEffort>,
    pub max_output_tokens: Option<u32>,
    pub is_default: bool,
    pub created_at: i64,
    pub updated_at: i64,
}

impl Default for LlmProfile {
    fn default() -> Self {
        Self {
            id: Default::default(),
            name: Default::default(),
            provider_kind: Default::default(),
            base_url: Default::default(),
            model: Default::default(),
            secret_ref: Default::default(),
            extra_headers: Default::default(),
            extra_body_json: String::new(),
            stream_mode: StreamMode::Streaming,
            context_window: 128_000,
            temperature: None,
            top_p: None,
            top_k: None,
            frequency_penalty: None,
            presence_penalty: None,
            thinking_budget: None,
            reasoning_effort: None,
            max_output_tokens: None,
            is_default: Default::default(),
            created_at: Default::default(),
            updated_at: Default::default(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct TtsProfile {
    pub narrator_voice_id: Option<String>,
    pub volume: Option<f64>,
    pub openai_params: Option<OpenAiTtsParams>,
    pub fish_audio_params: Option<FishAudioParams>,
    pub mimo_params: Option<MimoParams>,
    pub minimax_params: Option<MiniMaxParams>,
    pub gptsovits_params: Option<GptSovitsParams>,

    pub reference: Option<AudioReference>,
    pub emotion_references: BTreeMap<String, AudioReference>,
    pub format: AudioFormat,
    pub id: String,
    pub name: String,
    pub provider_kind: TtsProviderKind,
    pub base_url: String,
    pub model: String,
    pub secret_ref: Option<String>,
    pub voice_id: String,
    pub speed: f64,
    pub instructions: String,
    pub is_default: bool,
    pub created_at: i64,
    pub updated_at: i64,
}

impl Default for TtsProfile {
    fn default() -> Self {
        Self {
            narrator_voice_id: None,
            volume: None,
            openai_params: None,
            fish_audio_params: None,
            mimo_params: None,
            minimax_params: None,
            gptsovits_params: None,
            reference: None,
            emotion_references: Default::default(),
            format: Default::default(),
            id: Default::default(),
            name: Default::default(),
            provider_kind: Default::default(),
            base_url: Default::default(),
            model: Default::default(),
            secret_ref: Default::default(),
            voice_id: Default::default(),
            speed: 1.0,
            instructions: Default::default(),
            is_default: Default::default(),
            created_at: Default::default(),
            updated_at: Default::default(),
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct SttProfile {
    pub id: String,
    pub name: String,
    pub base_url: String,
    pub model: String,
    pub secret_ref: Option<String>,
    pub language: String,
    pub prompt: String,
    pub is_default: bool,
    pub created_at: i64,
    pub updated_at: i64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct RecallSettings {
    pub enable_embedding: bool,
    pub enable_rerank: bool,
}
