use super::*;

record!(PlayerProfile {
    id: String,
    name: String,
    note: String,
    appearance: String,
    avatar_asset_id: Option<String>,
    reference_asset_id: Option<String>,
    is_default: bool,
    created_at: i64,
    updated_at: i64,
    deleted_at: Option<i64>,
});
record!(ScenarioPlayerPreset {
    name: String,
    note: String,
    appearance: String,
    avatar_asset_id: Option<String>,
    reference_asset_id: Option<String>,
    fixed: bool,
});
tags!(PlayerOverrideMode {
    ScenarioPreset,
    MergeIdentity,
    CustomProfile
});
tags!(StageMode { Inline, Immersive });

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ScenarioUiAsset {
    pub name: String,
    pub image_asset_id: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ScenarioDataAsset {
    pub name: String,
    #[serde(default)]
    pub data_asset_id: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ScenarioScript {
    pub id: String,
    pub name: String,
    pub event: HookEvent,
    #[serde(default)]
    pub order: i32,
    #[serde(default)]
    pub script_asset_id: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct KvPatchItem {
    pub key: String,
    pub value: Option<serde_json::Value>,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PluginKvEntry {
    pub key: String,
    pub value: serde_json::Value,
}

#[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub struct Scenario {
    pub id: String,
    pub work_id: String,
    pub version: String,
    pub group: Option<String>,
    pub title: String,
    pub summary: String,
    pub author: String,
    pub tags: Vec<String>,
    pub cover_asset_id: Option<String>,
    pub openings: Vec<String>,
    pub cast: Vec<Character>,
    pub lead_character_id: Option<String>,
    pub world: Option<World>,
    pub trackers: Vec<TrackerDef>,
    pub stage_mode: StageMode,
    pub ui_bundle_asset_id: Option<String>,
    #[serde(default)]
    pub ui_assets: Vec<ScenarioUiAsset>,
    #[serde(default)]
    pub media_origins: Vec<String>,
    #[serde(default)]
    pub data_assets: Vec<ScenarioDataAsset>,
    #[serde(default)]
    pub scripts: Vec<ScenarioScript>,
    pub style: Option<NarrativeStyle>,
    pub skills: Vec<Skill>,
    pub default_player_preset: Option<ScenarioPlayerPreset>,
    pub epistemic_mode: EpistemicMode,
    pub enable_agent_tools: bool,
    pub enable_director: bool,
    pub director_notes: Vec<DirectorNote>,
    pub auto_extract_memory: bool,
    pub created_at: i64,
    pub updated_at: i64,
    pub deleted_at: Option<i64>,
}

impl Default for Scenario {
    fn default() -> Self {
        Self {
            id: String::new(),
            work_id: String::new(),
            version: "1.0.0".into(),
            group: None,
            title: String::new(),
            summary: String::new(),
            author: String::new(),
            tags: vec![],
            cover_asset_id: None,
            openings: vec![],
            cast: vec![],
            lead_character_id: None,
            world: None,
            trackers: vec![],
            stage_mode: StageMode::Inline,
            ui_bundle_asset_id: None,
            ui_assets: vec![],
            media_origins: vec![],
            data_assets: vec![],
            scripts: vec![],
            style: None,
            skills: vec![],
            default_player_preset: None,
            epistemic_mode: EpistemicMode::Strict,
            enable_agent_tools: false,
            enable_director: false,
            director_notes: vec![],
            auto_extract_memory: false,
            created_at: 0,
            updated_at: 0,
            deleted_at: None,
        }
    }
}
impl Scenario {
    pub fn namespace(&self) -> String {
        let work = if self.work_id.trim().is_empty() {
            &self.id
        } else {
            &self.work_id
        };
        format!("scenario:{work}")
    }

    pub fn character(&self, key: &str) -> Option<&Character> {
        self.cast.iter().find(|a| a.id == key)
    }
    pub fn lead(&self) -> Option<&Character> {
        match &self.lead_character_id {
            Some(id) => self.character(id),
            None => self.cast.first(),
        }
    }
}
impl Session {
    pub fn player_description(&self) -> String {
        [self.player_note.trim(), self.player_appearance.trim()]
            .into_iter()
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>()
            .join("\n")
    }
}

record!(ScenarioDraftResult {
    scenario: Scenario,
    summary: String,
    changed_fields: Vec<String>,
});
record!(ScenarioHealthIssue {
    severity: String,
    path: String,
    message: String,
});
tags!(ScenarioImportMode { Copy, Upgrade });
record!(PackageExportResult {
    path: String,
    byte_size: u64,
    asset_count: usize
});
record!(ScenarioPackageMatch {
    scenario_id: String,
    title: String,
    version: String,
    updated_at: i64,
});
record!(ScenarioPackagePreview {
    work_id: String,
    version: String,
    title: String,
    summary: String,
    has_ui: bool,
    media_origins: Vec<String>,
    has_scripts: bool,
    script_count: usize,
    data_asset_count: usize,
    asset_count: usize,
    total_asset_bytes: u64,
    existing_matches: Vec<ScenarioPackageMatch>,
    existing_scenario_id: Option<String>,
    existing_title: Option<String>,
    existing_version: Option<String>,
});
