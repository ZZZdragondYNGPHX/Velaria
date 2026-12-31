pub use domain::*;
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

pub fn id() -> String {
    uuid::Uuid::new_v4().to_string()
}
pub type Result<T> = std::result::Result<T, Error>;

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Error {
    pub code: String,
    pub message: String,
    pub details: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub http_status: Option<u16>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub retry_after_ms: Option<u64>,
}

impl Error {
    pub fn new(code: &str, message: impl Into<String>) -> Self {
        Self {
            code: code.into(),
            message: message.into(),
            details: None,
            http_status: None,
            retry_after_ms: None,
        }
    }
    pub fn detail(mut self, details: impl Into<String>) -> Self {
        self.details = Some(details.into());
        self
    }
    pub fn invalid(message: impl Into<String>) -> Self {
        Self::new("input.invalid", message)
    }
}
impl From<serde_json::Error> for Error {
    fn from(e: serde_json::Error) -> Self {
        Self::new(
            "json.invalid",
            format!("数据格式错误（第 {} 行，第 {} 列）。", e.line(), e.column()),
        )
    }
}
impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{} ({})", self.message, self.code)
    }
}
impl std::error::Error for Error {}

#[derive(Clone, Copy, Debug, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum ResourceKind {
    Settings,
    Scenario,
    PlayerProfile,
    WebDav,
    Skill,
    SearchProfile,
    McpServer,
    Plugin,
    ExtensionPack,
    LifecycleHook,
    Character,
    World,
    NarrativeStyle,
    LlmProfile,
    ImageConnection,
    ImagePromptPreset,
    ImageProfile,
    ImageStylePreset,
    TtsProfile,
    SttProfile,
}

#[derive(Serialize, Deserialize, JsonSchema)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Request {
    Command { command: Box<Command> },
    Query { query: Query },
}

#[derive(Serialize, Deserialize, JsonSchema)]
#[serde(
    tag = "type",
    rename_all = "snake_case",
    rename_all_fields = "camelCase",
    deny_unknown_fields
)]
pub enum Command {
    StartLanSyncHost {
        device_name: Option<String>,
        port: Option<u16>,
    },
    StopLanSyncHost,
    RunLanSync {
        address: String,
        pairing_code: String,
        #[serde(default)]
        direction: LanSyncDirection,
    },
    PutPluginKv {
        plugin_id: String,
        key: String,
        value: serde_json::Value,
        session_id: Option<String>,
    },
    DeletePluginKv {
        plugin_id: String,
        key: String,
        session_id: Option<String>,
    },
    UndoChangeLog {
        id: String,
        #[serde(default)]
        force: bool,
    },
    ClearDevLogs,
    CancelTask {
        task_id: String,
    },
    RequestUrl {
        url: String,
        method: Option<String>,
        #[serde(default)]
        headers: std::collections::BTreeMap<String, String>,
        body: Option<String>,
        timeout_ms: Option<u64>,
    },
    BulkUpdateGroup {
        kind: ResourceKind,
        ids: Vec<String>,
        group: Option<String>,
    },
    BulkDeleteResources {
        kind: ResourceKind,
        ids: Vec<String>,
    },
    GarbageCollectAssets,
    DeleteMedia {
        media_id: String,
    },
    SelectMediaCandidate {
        media_id: String,
    },
    ToggleMediaFavorite {
        media_id: String,
    },
    SetMediaNsfw {
        media_id: String,
        nsfw: bool,
    },
    BindAssetToCharacter {
        asset_id: String,
        character_id: String,
        slot: AssetSlot,
    },
    CreateIllustrationDraft {
        session_id: String,
        node_id: String,
        start_char: Option<u32>,
        end_char: Option<u32>,
        style_id: Option<String>,
        image_profile_id: Option<String>,
        profile_id: Option<String>,
        auto_render: Option<bool>,
        #[serde(default)]
        mode: RenderMode,
    },
    RenderIllustration {
        annotation_id: String,
        draft: Option<IllustrationDraft>,
        image_profile_id: Option<String>,
        seed: Option<u32>,
        parent_media_id: Option<String>,
        mask_asset_id: Option<String>,
    },
    PrepareAudioScript {
        session_id: String,
        node_id: String,
        run_director: Option<bool>,
        tts_profile_id: Option<String>,
        profile_id: Option<String>,
    },
    UpdateAudioLine {
        annotation_id: String,
        spoken_text: Option<String>,
        expressive_text: Option<String>,
        speaker: Option<String>,
        emotion: Option<String>,
        direction: Option<String>,
    },
    SynthesizeAudioLine {
        annotation_id: String,
        tts_profile_id: Option<String>,
        voice: Option<String>,
        #[serde(default)]
        force: bool,
    },
    StopMedia {
        task_id: String,
    },
    ExtractCharacterVisuals {
        profile: String,
        profile_id: Option<String>,
    },
    PutScenario {
        value: Box<Scenario>,
    },
    PutPlayerProfile {
        value: PlayerProfile,
    },
    RestoreTrash {
        kind: TrashKind,
        id: String,
    },
    PurgeTrash {
        kind: Option<TrashKind>,
        id: Option<String>,
    },
    ReviewStyleDrift {
        session_id: String,
        #[serde(default)]
        turns: Option<u32>,
        #[serde(default)]
        profile_id: Option<String>,
    },
    ExtractStyleFromSample {
        sample_text: String,
        #[serde(default)]
        name: Option<String>,
        #[serde(default)]
        profile_id: Option<String>,
    },
    AssistText {
        mode: AssistTextMode,
        prompt: String,
        context: Option<String>,
        profile_id: Option<String>,
    },
    CocreateDraft {
        idea: String,
        profile_id: Option<String>,
        #[serde(default)]
        stage: Option<String>,
        #[serde(default)]
        current_scenario: Option<Box<Scenario>>,
        #[serde(default)]
        locked_fields: Vec<String>,
    },
    /// Host only. Never expose package paths or update tokens to Velaria.dispatch.
    ExportScenarioPackage {
        scenario_id: Option<String>,
        scenario: Option<Box<Scenario>>,
        output_path: String,
    },
    ImportScenarioPackage {
        path: String,
        mode: ScenarioImportMode,
        target_scenario_id: Option<String>,
    },
    PutWebDav {
        value: WebDavProfile,
    },
    TestWebDav {
        profile_id: String,
    },
    UploadWebDavBackup {
        profile_id: String,
        name: Option<String>,
        passphrase: Option<String>,
        #[serde(default)]
        include_secrets: bool,
    },
    RestoreWebDavBackup {
        profile_id: String,
        name: String,
        passphrase: Option<String>,
    },
    DeleteWebDavBackup {
        profile_id: String,
        name: String,
    },
    PutSkill {
        value: Skill,
    },
    PutSearchProfile {
        value: SearchProfile,
    },
    RunPluginQuickAction {
        plugin_id: String,
        action_id: String,
        #[serde(default)]
        session_id: Option<String>,
    },
    ExportPluginPackage {
        plugin_id: String,
        output_path: String,
    },
    ImportPluginPackage {
        path: String,
    },
    ApplyPluginUpdate {
        plugin_id: String,
        staged_token: String,
    },
    CancelPluginUpdate {
        plugin_id: String,
        staged_token: String,
    },
    TogglePlugin {
        plugin_id: String,
        enabled: bool,
    },
    UninstallPlugin {
        plugin_id: String,
        #[serde(default)]
        clear_kv: bool,
    },
    CheckAppUpdate,
    CheckPluginUpdate {
        plugin_id: String,
    },
    ReloadPluginFromDir {
        plugin_id: Option<String>,
        #[serde(default)]
        replace_existing: bool,
        dir: String,
    },
    PutExtension {
        value: ExtensionPack,
    },
    PutLifecycleHook {
        value: LifecycleHook,
    },
    PutMcpServer {
        value: McpServer,
    },
    CommitCognition {
        session_id: String,
        patch: CognitivePatch,
    },
    ForgetClaimForEntity {
        session_id: String,
        entity_id: String,
        claim_id: String,
    },
    ReviseEntityBelief {
        session_id: String,
        entity_id: String,
        claim_id: String,
        attitude: Attitude,
        believed_value: Option<String>,
        about_entity_id: Option<String>,
    },
    EditClaim {
        session_id: String,
        claim_id: String,
        value: String,
    },
    ChangeClaim {
        session_id: String,
        claim_id: String,
        action: ClaimAction,
    },
    AdvanceThread {
        session_id: String,
        thread_id: String,
    },
    BackfillChronicle {
        #[serde(default)]
        force: bool,
        session_id: String,
        node_id: String,
    },
    PutCharacter {
        value: Box<Character>,
    },
    PutWorld {
        value: World,
    },
    PutNarrativeStyle {
        value: NarrativeStyle,
    },
    PutLlmProfile {
        value: LlmProfile,
        api_key: Option<String>,
    },
    DuplicateLlmProfile {
        profile_id: String,
        #[serde(default)]
        name: Option<String>,
    },
    ListProviderModels {
        provider_kind: ProviderKind,
        base_url: String,
        #[serde(default)]
        profile_id: Option<String>,
        #[serde(default)]
        api_key: Option<String>,
        #[serde(default)]
        extra_headers: std::collections::BTreeMap<String, String>,
    },
    PutImageConnection {
        value: ImageConnection,
    },
    PutImagePromptPreset {
        value: ImagePromptPreset,
    },
    ImportStylePresetJson {
        json: String,
    },
    BindAssetToProfileCover {
        asset_id: String,
        profile_id: String,
    },
    PutMediaSettings {
        value: MediaSettings,
    },
    PutImageProfile {
        value: ImageProfile,
    },
    PutImageStylePreset {
        value: ImageStylePreset,
    },
    PutTtsProfile {
        value: Box<TtsProfile>,
    },
    PutSttProfile {
        value: SttProfile,
    },
    DeleteResource {
        kind: ResourceKind,
        id: String,
    },
    PutRecallSettings {
        value: RecallSettings,
    },
    PutAppSettings {
        value: AppSettings,
    },
    SetSecret {
        reference: String,
        secret: String,
    },
    CreateSession {
        title: Option<String>,
        scenario_id: Option<String>,
        inline_scenario: Option<Box<Scenario>>,
        #[serde(default)]
        sandbox: bool,
        protagonist_character_id: Option<String>,
        opening_index: Option<u32>,
        player_profile_id: Option<String>,
        #[serde(default)]
        player_override_mode: PlayerOverrideMode,
        player_custom_name: Option<String>,
        player_custom_note: Option<String>,
        player_custom_appearance: Option<String>,
        style_id: Option<String>,
        epistemic_mode: Option<EpistemicMode>,
        enable_agent_tools: Option<bool>,
        enable_director: Option<bool>,
        director_mode: Option<DirectorMode>,
        director_preview: Option<bool>,
        director_notes: Option<Vec<DirectorNote>>,
        auto_extract_memory: Option<bool>,
    },
    UpdateSession {
        session_id: String,
        title: Option<String>,
        style_id: Option<String>,
        #[serde(default)]
        style_override: Option<NarrativeStyle>,
        player_profile_id: Option<String>,
        player_override_mode: Option<PlayerOverrideMode>,
        player_custom_name: Option<String>,
        player_custom_note: Option<String>,
        player_custom_appearance: Option<String>,
        epistemic_mode: Option<EpistemicMode>,
        auto_extract_memory: Option<bool>,
        enable_agent_tools: Option<bool>,
        enable_director: Option<bool>,
        director_mode: Option<DirectorMode>,
        director_preview: Option<bool>,
        director_notes: Option<Vec<DirectorNote>>,
        auto_illustrate: Option<bool>,
    },
    DeleteSession {
        session_id: String,
        #[serde(default)]
        preserve_asset_ids: Vec<String>,
    },
    RefreshDirectorCues {
        session_id: String,
        profile_id: Option<String>,
    },
    ConferDirector {
        session_id: String,
        message: String,
        #[serde(default)]
        history: Vec<DirectorChatTurn>,
        profile_id: Option<String>,
    },
    ApplyDirectedTrack {
        session_id: String,
        track: Option<DirectedTrack>,
    },
    RollInstantCue {
        session_id: String,
        focus_hint: Option<String>,
        profile_id: Option<String>,
    },
    UpdateDirectorArc {
        session_id: String,
        activate_cue_id: Option<String>,
        custom_cue: Option<StoryCue>,
        #[serde(default)]
        abandon_active_arc: bool,
    },
    PreviewDirector {
        session_id: String,
        content: Option<String>,
        guidance: Option<String>,
        profile_id: Option<String>,
        #[serde(default)]
        regenerate: bool,
        #[serde(default)]
        retry_pending_user: bool,
        #[serde(default)]
        avoid_summary: Option<String>,
    },
    DiscardDirectorPreview {
        session_id: String,
        preview_id: Option<String>,
    },
    CommitScenarioState {
        session_id: String,
        patch: Option<CognitivePatch>,
        #[serde(default)]
        kv_patch: Vec<KvPatchItem>,
    },
    SendMessage {
        #[serde(default)]
        director_preview_id: Option<String>,
        #[serde(default)]
        director_brief_override: Option<DirectorBriefPatch>,
        session_id: String,
        content: String,
        profile_id: Option<String>,
        #[serde(default)]
        skip_reply: bool,
        #[serde(default)]
        pre_patch: Option<CognitivePatch>,
        #[serde(default)]
        scenario_kv_patch: Vec<KvPatchItem>,
        #[serde(default)]
        outcome_brief: Option<String>,
    },
    NextTurn {
        #[serde(default)]
        retry_pending_user: bool,
        #[serde(default)]
        director_preview_id: Option<String>,
        #[serde(default)]
        director_brief_override: Option<DirectorBriefPatch>,
        session_id: String,
        profile_id: Option<String>,
    },
    StopGeneration {
        session_id: String,
        generation_id: Option<String>,
    },
    RegenerateLast {
        #[serde(default)]
        director_preview_id: Option<String>,
        #[serde(default)]
        director_brief_override: Option<DirectorBriefPatch>,
        #[serde(default)]
        guidance: Option<String>,
        session_id: String,
        profile_id: Option<String>,
    },
    SelectReplyVariant {
        session_id: String,
        node_id: String,
    },
    DeleteFromNode {
        session_id: String,
        node_id: String,
    },
    EditNode {
        session_id: String,
        node_id: String,
        content: String,
    },
    AppendMessage {
        session_id: String,
        role: StoryRole,
        content: String,
    },
    ForkBranch {
        session_id: String,
        node_id: String,
        name: String,
    },
    SwitchBranch {
        session_id: String,
        ref_id: String,
    },
    CreateBookmark {
        session_id: String,
        name: String,
        #[serde(default)]
        note: String,
    },
    RestoreBookmark {
        ref_id: String,
    },
    DeleteBookmark {
        ref_id: String,
    },
    UploadAsset {
        mime_type: String,
        base64: String,
        #[serde(default)]
        cache: bool,
    },
    ClearCache,
    ResolveScenarioRemoteMedia {
        session_id: String,
        rel_path: String,
    },
    ClearRemoteMediaCache,
    Backup {
        path: String,
        passphrase: Option<String>,
        #[serde(default)]
        include_secrets: bool,
    },
    Restore {
        path: String,
        passphrase: Option<String>,
    },
    ImportResource {
        json: String,
    },
}
#[derive(Debug, Serialize, Deserialize, JsonSchema)]
#[serde(
    tag = "type",
    rename_all = "snake_case",
    rename_all_fields = "camelCase",
    deny_unknown_fields
)]
pub enum Query {
    DirectorState {
        session_id: String,
    },
    GetLanSyncStatus,
    DiscoverLanSyncPeers {
        timeout_ms: Option<u32>,
    },
    ListScenarioKv {
        session_id: String,
    },
    GetPluginKv {
        plugin_id: String,
        key: String,
        session_id: Option<String>,
    },
    ListPluginKv {
        plugin_id: String,
        session_id: Option<String>,
    },
    ListChangeLogs {
        limit: Option<u32>,
    },
    ListScenarios {
        #[serde(default)]
        page: Page,
    },
    ListPlayerProfiles {
        #[serde(default)]
        page: Page,
    },
    CheckScenarioHealth {
        scenario: Box<Scenario>,
    },
    ListTrash,
    DiagnosticsSnapshot,
    ListActiveTasks,
    ListDevLogs {
        category: Option<DevLogCategory>,
        level: Option<DevLogLevel>,
        trace_id: Option<String>,
        search: Option<String>,
        limit: Option<u32>,
    },
    ListWebDavProfiles {
        #[serde(default)]
        page: Page,
    },
    ListWebDavBackups {
        profile_id: String,
    },
    ListAnnotations {
        node_id: String,
    },
    ListAnnotationsForNodes {
        node_ids: Vec<String>,
    },
    ListMediaLibrary {
        kind: Option<MediaKind>,
        session_id: Option<String>,
        node_id: Option<String>,
        annotation_id: Option<String>,
        #[serde(default)]
        favorite_only: bool,
        keyword: Option<String>,
        #[serde(default)]
        page: Page,
    },
    StorageStats,
    ListSkills {
        #[serde(default)]
        page: Page,
    },
    ListSearchProfiles {
        #[serde(default)]
        page: Page,
    },
    ListExtensions {
        #[serde(default)]
        page: Page,
    },
    // Host-only file access. Excluded from the Velaria.dispatch allowlist.
    InspectScenarioPackage {
        path: String,
    },
    InspectPluginPackage {
        path: String,
    },
    ListPlugins,
    ListLifecycleHooks {
        #[serde(default)]
        page: Page,
    },
    ListMcpServers {
        #[serde(default)]
        page: Page,
    },
    StageState {
        session_id: String,
    },
    StarMap {
        session_id: String,
        viewer_entity_id: Option<String>,
        #[serde(default)]
        perspective: Perspective,
        max_depth: Option<u32>,
    },
    ExportCognition {
        session_id: String,
        perspective: Perspective,
    },
    RecallXRay {
        session_id: String,
        #[serde(default)]
        text: String,
        #[serde(default)]
        perspective: Perspective,
        profile_id: Option<String>,
    },
    Status,
    GetResource {
        kind: ResourceKind,
        id: String,
    },
    ListCharacters {
        #[serde(default)]
        page: Page,
    },
    ListWorlds {
        #[serde(default)]
        page: Page,
    },
    GetStyleCatalog,
    ListNarrativeStyles {
        #[serde(default)]
        page: Page,
    },
    ListLlmProfiles {
        #[serde(default)]
        page: Page,
    },
    GetMediaSettings,
    ListImageConnections {
        #[serde(default)]
        page: Page,
    },
    ListImagePromptPresets {
        #[serde(default)]
        page: Page,
    },
    ListImageProfiles {
        #[serde(default)]
        page: Page,
    },
    ListImageStylePresets {
        #[serde(default)]
        page: Page,
    },
    ListTtsProfiles {
        #[serde(default)]
        page: Page,
    },
    ListSttProfiles {
        #[serde(default)]
        page: Page,
    },
    RecallSettings,
    AppSettings,
    ListSessions {
        #[serde(default)]
        page: Page,
    },
    GetSession {
        session_id: String,
    },
    Story {
        session_id: String,
        #[serde(default)]
        page: Page,
    },
    ListReplyVariants {
        session_id: String,
    },
    Refs {
        session_id: String,
        kind: Option<RefKind>,
        #[serde(default)]
        page: Page,
    },
    Events {
        #[serde(default)]
        after: i64,
        #[serde(default)]
        wait_ms: u32,
        #[serde(default)]
        limit: u32,
    },
    AssetInfo {
        asset_id: String,
    },
    RemoteMediaCacheStats,
    ExportResource {
        kind: ResourceKind,
        id: String,
    },
    Search {
        text: String,
        #[serde(default)]
        page: Page,
    },
}
#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(
    tag = "type",
    rename_all = "snake_case",
    rename_all_fields = "camelCase"
)]
pub enum Event {
    PluginKvChanged {
        plugin_id: String,
        session_id: Option<String>,
    },
    DirectorBackstageUpdated {
        session_id: String,
    },
    Synced,
    LanSyncFinished {
        summary: Option<LanSyncSummary>,
        error: Option<Error>,
    },
    ActiveTasksChanged {
        tasks: Vec<ActiveTask>,
    },
    ToolStatus {
        session_id: String,
        generation_id: String,
        summary: String,
    },
    NodeEvolving {
        session_id: String,
        node_id: String,
    },
    NodeEvolved {
        session_id: String,
        node_id: String,
        meta: Box<NodeMeta>,
    },
    EvolutionFailed {
        session_id: String,
        node_id: String,
        error: Error,
    },
    SessionDeleted {
        session_id: String,
    },
    Started {
        #[serde(default)]
        pseudo_stream: bool,
        session_id: String,
        generation_id: String,
        character_id: Option<String>,
    },
    ResetDraft {
        #[serde(default)]
        pseudo_stream: bool,
        session_id: String,
        generation_id: String,
    },
    Delta {
        session_id: String,
        generation_id: String,
        text: String,
    },
    ThinkingDelta {
        session_id: String,
        generation_id: String,
        text: String,
    },
    Finished {
        session_id: String,
        generation_id: String,
        node_id: Option<String>,
        cancelled: bool,
        #[serde(default)]
        user_reverted: bool,
        #[serde(default)]
        finish_reason: Option<FinishReason>,
    },
    Failed {
        session_id: String,
        generation_id: String,
        #[serde(default)]
        user_reverted: bool,
        error: Error,
    },
    Restored,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct Page {
    pub offset: u32,
    pub limit: u32,
}

impl Page {
    pub fn size(&self) -> u32 {
        if self.limit == 0 {
            50
        } else {
            self.limit.min(200)
        }
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum TaskKind {
    Chat,
    Chronicle,
    Media,
    LanSync,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub struct ActiveTask {
    pub task_id: String,
    pub kind: TaskKind,
    pub session_id: Option<String>,
    pub subject_id: Option<String>,
    pub label: String,
}

fn default_true() -> bool {
    true
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            theme: String::new(),
            language: String::new(),
            font_size: None,
            reduce_motion: false,
            enable_historian: false,
            enable_director: false,
            director_notes: vec![],
            enable_agent_tools: false,
            enable_illustrations: false,
            enable_voice: false,
            safe_mode: true,
            model_bindings: Default::default(),
            quick_phrases: vec![],
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct AppSettings {
    #[serde(default)]
    pub model_bindings: std::collections::BTreeMap<String, String>,
    pub quick_phrases: Vec<QuickPhrase>,
    pub theme: String,
    pub language: String,
    pub font_size: Option<f32>,
    pub reduce_motion: bool,
    pub enable_historian: bool,
    pub enable_director: bool,
    pub director_notes: Vec<DirectorNote>,
    pub enable_agent_tools: bool,
    pub enable_illustrations: bool,
    pub enable_voice: bool,
    #[serde(default = "default_true")]
    pub safe_mode: bool,
}

pub mod model_slot {
    pub const HISTORIAN: &str = "historian";
    pub const DIRECTOR: &str = "director";
    pub const EMBEDDING: &str = "embedding";
    pub const RERANK: &str = "rerank";
    pub const PROMPT_WRITER: &str = "prompt_writer";
    pub const VOICE_DIRECTOR: &str = "voice_director";
    pub const ASSISTANT: &str = "assistant";
    pub const OFFICIAL: [&str; 7] = [
        HISTORIAN,
        DIRECTOR,
        EMBEDDING,
        RERANK,
        PROMPT_WRITER,
        VOICE_DIRECTOR,
        ASSISTANT,
    ];
}

impl AppSettings {
    pub fn agent_tools_enabled(&self, session: &Session) -> bool {
        self.enable_agent_tools && session.enable_agent_tools
    }

    pub fn historian_enabled(&self, session: &Session) -> bool {
        self.enable_historian && session.auto_extract_memory
    }

    pub fn director_enabled(&self, session: &Session) -> bool {
        self.enable_director && session.enable_director
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ConnectionInfo {
    pub schema_version: u32,
    pub event_cursor: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct AssetInfo {
    pub id: String,
    pub mime_type: String,
    pub byte_length: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ResolvedRemoteMedia {
    pub cache_path: String,
    pub mime_type: String,
    pub byte_length: u64,
    pub from_cache: bool,
}

#[derive(Debug, Default, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct RemoteMediaCacheStats {
    pub file_count: u64,
    pub total_bytes: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct EventRecord {
    pub cursor: i64,
    pub event: Event,
    pub created_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Generation {
    pub generation_id: String,
    pub session_id: String,
    pub cursor: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SearchHit {
    pub kind: String,
    pub id: String,
    pub title: String,
    pub text: String,
    pub session_id: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum TrashKind {
    Scenario,
    Session,
    Character,
    World,
    NarrativeStyle,
    Skill,
    PlayerProfile,
}

#[derive(Debug, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub struct TrashItem {
    pub kind: TrashKind,
    pub id: String,
    pub title: String,
    pub deleted_at: i64,
    pub expires_at: i64,
}

#[derive(Debug, Serialize, Deserialize, JsonSchema)]
pub struct ProviderSummary {
    pub name: String,
    pub kind: String,
    pub enabled: bool,
}

#[derive(Debug, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub struct DiagnosticsSnapshot {
    pub schema_version: u32,
    pub safe_mode: bool,
    pub active_tasks: Vec<ActiveTask>,
    pub recent_logs: Vec<DevLogEntry>,
    pub last_crash_log: Option<String>,
    pub provider_summary: Vec<ProviderSummary>,
}

#[derive(Debug, Serialize, Deserialize, JsonSchema)]
pub struct RequestUrlResponse {
    pub status: u16,
    pub headers: std::collections::BTreeMap<String, String>,
    pub body: String,
    pub encoding: String,
}

#[derive(Debug, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub struct ChangeLog {
    pub id: String,
    pub kind: ResourceKind,
    pub resource_id: String,
    pub summary: String,
    pub source: String,
    pub created_at: i64,
}

#[derive(Debug, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub struct ProviderModelList {
    pub models: Vec<ProviderModelInfo>,
}

#[derive(Debug, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub struct ProviderModelInfo {
    pub id: String,
    pub label: Option<String>,
}

#[derive(Debug, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub enum AppUpdateStatus {
    UpToDate,
    UpdateAvailable,
    NoRelease,
}

#[derive(Debug, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub struct AppUpdateAsset {
    pub name: String,
    pub download_url: String,
    pub size: u64,
}

#[derive(Debug, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase")]
pub struct AppUpdateInfo {
    pub status: AppUpdateStatus,
    pub has_update: bool,
    pub current_version: String,
    pub latest_version: Option<String>,
    pub release_name: Option<String>,
    pub notes: String,
    pub release_url: String,
    pub published_at: Option<String>,
    pub assets: Vec<AppUpdateAsset>,
}

#[derive(JsonSchema)]
#[allow(dead_code)]
struct Contract {
    request: Request,
    dev_log: DevLogEntry,
    error: Error,
    connection: ConnectionInfo,
    asset: AssetInfo,
    resolved_remote_media: ResolvedRemoteMedia,
    remote_media_cache_stats: RemoteMediaCacheStats,
    event: EventRecord,
    generation: Generation,
    director_preview: DirectorPreviewResult,
    director_state: DirectorStateView,
    director_confer: DirectorConferResult,
    session: Session,
    reference: StoryRef,
    node: StoryNode,
    reply_variants: ReplyVariants,

    hit: SearchHit,
    media: Media,
    annotation: Annotation,
    stats: StorageStats,
    webdav_backup: WebDavBackup,
    scenario: Scenario,
    scenario_package: ScenarioPackagePreview,
    quick_action_result: QuickActionResult,
    plugin_package: PluginPackagePreview,
    plugins: Vec<PluginGroup>,
    scenario_kv: Vec<PluginKvEntry>,
    plugin_update: PluginUpdatePreview,
    app_update: AppUpdateInfo,
    provider_models: ProviderModelList,
    message_image: MessageImage,
    scenario_draft: ScenarioDraftResult,
    assist_text: AssistTextResult,
    style_catalog: StyleCatalog,
    style_review: StyleReviewResult,
    package_export: PackageExportResult,
    scenario_health: Vec<ScenarioHealthIssue>,
    trash: Vec<TrashItem>,
    lan_sync_status: LanSyncHostStatus,
    lan_sync_peers: Vec<LanSyncPeer>,
    lan_sync_summary: LanSyncSummary,
    change_logs: Vec<ChangeLog>,
    diagnostics: DiagnosticsSnapshot,
    active_tasks: Vec<ActiveTask>,
    request_url_response: RequestUrlResponse,
    state: WorldState,
    graph: StarMap,
    recall: RecallXRay,
}
pub fn schema() -> schemars::Schema {
    schemars::schema_for!(Contract)
}
