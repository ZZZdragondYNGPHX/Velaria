use super::*;

tags!(ImageBackendType {
    Nai,
    ComfyUi,
    OpenAi
});
tags!(PromptMode {
    Tags,
    Hybrid,
    Natural
});
tags!(SizePreset {
    Portrait,
    Landscape,
    Square,
    Custom
});
tags!(NaiNoiseSchedule {
    Karras,
    Native,
    Exponential,
    Polyexponential
});
tags!(OpenAiImageApiMode { Images, Chat });
tags!(OpenAiImageSizeParam {
    Size,
    AspectRatio,
    None
});
tags!(OpenAiImageResponseFormat { Auto, B64Json, Url });
tags!(ImageReferenceRole {
    Identity,
    Outfit,
    Style
});
tags!(FishAudioLatency { Normal, Balanced });
tags!(ExpressiveDialect { FishAudio, MimoTts });
tags!(TtsScriptMode { Rule, Director });

// Provider identifiers are wire literals, including punctuation and digits.
macro_rules! identifiers {
    ($name:ident { $first:ident => $value:literal, $($key:ident => $id:literal),+ $(,)? }) => {
        #[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize, JsonSchema)]
        pub enum $name {
            #[default] #[serde(rename=$value)] $first,
            $(#[serde(rename=$id)] $key),+
        }
        impl $name {
            pub fn as_str(self) -> &'static str {
                match self {Self::$first => $value, $(Self::$key => $id),+}
            }
        }
    }
}
identifiers!(NaiModel {
    V5Full => "nai-diffusion-5-full",
    V5FullMedium => "nai-diffusion-5-full-medium",
    V5Curated => "nai-diffusion-5-curated",
    V45Full => "nai-diffusion-4-5-full",
    V45Curated => "nai-diffusion-4-5-curated",
});
identifiers!(NaiSampler {
    KEulerAncestral => "k_euler_ancestral",
    KEuler => "k_euler",
    KDpmpp2sAncestral => "k_dpmpp_2s_ancestral",
    KDpmpp2m => "k_dpmpp_2m",
    KDpmpp2mSde => "k_dpmpp_2m_sde",
    KDpmppSde => "k_dpmpp_sde",
    Ddim => "ddim",
});
identifiers!(FishAudioModel {
    S3ProFree => "s3-pro-free", S3Pro => "s3-pro", Drama3 => "drama-3"
});
identifiers!(MimoModel {
    V25 => "mimo-v2.5-tts", VoiceDesign => "mimo-v2.5-tts-voicedesign"
});

macro_rules! settings {
    ($name:ident {$($key:ident : $ty:ty = $default:expr),* $(,)?})=>{
        #[derive(Debug, Clone, Serialize, Deserialize, JsonSchema)]
        #[serde(default,rename_all="camelCase",deny_unknown_fields)]
        pub struct $name {$(pub $key:$ty),*}
        impl Default for $name {
            fn default() -> Self {Self { $($key:$default),* }}
        }
    }
}

settings!(MediaSettings {
    context_previous_messages: u32 = 3,
    auto_select_max_sentences: u32 = 2,
    auto_generate_after_prompt: bool = false,
    image_request_interval_sec: f64 = 0.,
    tts_script_mode: TtsScriptMode = TtsScriptMode::Rule,
    tts_auto_continue_next_floor: bool = false,
    tts_playback_rate: f64 = 1.,
    tts_director_extra_rules: String = String::new(),
});
settings!(ImageConnection {
    id: String = String::new(),
    name: String = String::new(),
    backend_type: ImageBackendType = ImageBackendType::Nai,
    endpoint: String = String::new(),
    auto_append_path: bool = true,
    auth_header_name: Option<String> = None,
    secret_ref: Option<String> = None,
    timeout_ms: u64 = 120_000,
    created_at: i64 = 0,
    updated_at: i64 = 0,
});
record!(ImagePromptPreset {
    id: String,
    name: String,
    note: String,
    builtin: bool,
    backend_type: ImageBackendType,
    multi_panel: bool,
    system_rules: String,
    extra_rules: String,
    context_template: String,
    created_at: i64,
    updated_at: i64
});
record!(ImageStylePreset {
    id: String,
    name: String,
    builtin: bool,
    backend_type: ImageBackendType,
    positive_prefix: String,
    positive_suffix: String,
    negative_prompt: String,
    is_default: bool,
    created_at: i64,
    updated_at: i64
});
settings!(ImageProfile {
    id: String = String::new(),
    name: String = String::new(),
    backend_type: ImageBackendType = ImageBackendType::Nai,
    connection_id: Option<String> = None,
    base_url: String = String::new(),
    secret_ref: Option<String> = None,
    prompt_mode: PromptMode = PromptMode::Tags,
    llm_preset_id: Option<String> = None,
    default_style_preset_id: Option<String> = None,
    default_size: SizePreset = SizePreset::Portrait,
    width: u32 = 832,
    height: u32 = 1216,
    cover_asset_id: Option<String> = None,
    nai_params: Option<NaiSamplingParams> = None,
    comfy_params: Option<ComfyProfileParams> = None,
    openai_params: Option<OpenAiImageParams> = None,
    is_default: bool = false,
    created_at: i64 = 0,
    updated_at: i64 = 0,
});
impl ImageProfile {
    pub fn direct_connection(&self) -> ImageConnection {
        ImageConnection {
            backend_type: self.backend_type,
            endpoint: self.base_url.clone(),
            secret_ref: self.secret_ref.clone(),
            ..Default::default()
        }
    }
    pub fn dimensions(&self) -> (u32, u32) {
        match self.default_size {
            SizePreset::Portrait => (832, 1216),
            SizePreset::Landscape => (1216, 832),
            SizePreset::Square => (1024, 1024),
            SizePreset::Custom => (self.width, self.height),
        }
    }
}
settings!(NaiSamplingParams {
    model: NaiModel = NaiModel::V5Full,
    steps: u32 = 23,
    scale: f64 = 5.,
    cfg_rescale: f64 = 0.,
    sampler: NaiSampler = NaiSampler::KEulerAncestral,
    noise_schedule: NaiNoiseSchedule = NaiNoiseSchedule::Karras,
    use_char_captions: bool = true,
    legacy_uc: bool = false,
    variety_boost: bool = false,
    decrisper: bool = false,
    seed: Option<u32> = None,
    edit_strength: f64 = 0.55,
    edit_noise: f64 = 0.05,
});
record!(OpenAiImageParams {
    model: String,
    api_mode: OpenAiImageApiMode,
    size_param: OpenAiImageSizeParam,
    response_format: OpenAiImageResponseFormat,
    quality: String,
    extra_body_json: String,
});
record!(ComfyProfileParams {
    workflow_json: String
});
settings!(ImageReference {
    label: Option<String> = None,
    asset_id: String = String::new(),
    role: ImageReferenceRole = ImageReferenceRole::Identity,
    strength: f64 = 0.8,
    fidelity: f64 = 0.6,
});
settings!(FishAudioParams {
    model: FishAudioModel = FishAudioModel::S3ProFree,
    latency: FishAudioLatency = FishAudioLatency::Normal,
    normalize: bool = true,
    emotion_tags: bool = true,
});
settings!(MimoParams {
    model: MimoModel = MimoModel::V25,
    style_instruction: String = String::new(),
    emotion_tags: bool = true,
});
settings!(OpenAiTtsParams {
    model: String = "gpt-4o-mini-tts".into(),
    instructions: String = String::new(),
    extra_body_json: String = String::new(),
});
settings!(MiniMaxParams {
    group_id: String = String::new(),
    model: String = "speech-2.8-hd".into(),
    sample_rate: u32 = 32000,
    bitrate: u32 = 128000,
    language_boost: String = String::new(),
});
settings!(GptSovitsParams {
    text_lang: String = "zh".into(),
    prompt_lang: String = "zh".into(),
    ref_audio_path: String = String::new(),
    prompt_text: String = String::new(),
    top_k: u32 = 5,
    top_p: f64 = 1.,
    temperature: f64 = 1.,
    text_split_method: String = "cut5".into(),
});
pub const NAI_V5_HEAVY_UC: &str = "lowres, artistic error, film grain, scan artifacts, worst quality, bad quality, jpeg artifacts, very displeasing, chromatic aberration, dithering, halftone, screentone, multiple views, logo, too many watermarks, negative space, blank page";

pub fn parse_extra_body(
    raw: &str,
) -> Result<serde_json::Map<String, serde_json::Value>, &'static str> {
    use serde_json::Value;
    fn contains_credentials(v: &Value) -> bool {
        match v {
            Value::Object(obj) => obj.iter().any(|(k, v)| {
                matches!(
                    k.to_ascii_lowercase().replace(['-', '_'], "").as_str(),
                    "apikey" | "authorization" | "accesstoken" | "password" | "secret" | "token"
                ) || contains_credentials(v)
            }),
            Value::Array(a) => a.iter().any(contains_credentials),
            _ => false,
        }
    }
    if raw.trim().is_empty() {
        return Ok(Default::default());
    }
    match serde_json::from_str(raw) {
        Ok(v) if contains_credentials(&v) => Err("扩展参数不能包含凭据，请使用密钥库。"),
        Ok(Value::Object(map)) => Ok(map),
        _ => Err("扩展参数必须为 JSON 对象。"),
    }
}

impl TtsProfile {
    pub fn voice_for(&self, line: &AudioLine) -> &str {
        if line.speaker == "旁白" || line.speaker.eq_ignore_ascii_case("narrator") {
            self.narrator_voice_id
                .as_deref()
                .filter(|v| !v.trim().is_empty())
                .unwrap_or(&self.voice_id)
        } else {
            &self.voice_id
        }
    }
    pub fn model_name(&self) -> &str {
        use TtsProviderKind::*;
        let fallback = |default: &'static str| {
            if self.model.is_empty() {
                default
            } else {
                self.model.as_str()
            }
        };
        match self.provider_kind {
            OpenAi => self
                .openai_params
                .as_ref()
                .map(|p| p.model.as_str())
                .filter(|v| !v.is_empty())
                .unwrap_or_else(|| fallback("gpt-4o-mini-tts")),
            FishAudio => self
                .fish_audio_params
                .as_ref()
                .map(|p| p.model)
                .unwrap_or_default()
                .as_str(),
            MiMo => self
                .mimo_params
                .as_ref()
                .map(|p| p.model)
                .unwrap_or_default()
                .as_str(),
            MiniMax => self
                .minimax_params
                .as_ref()
                .map(|p| p.model.as_str())
                .filter(|v| !v.is_empty())
                .unwrap_or_else(|| fallback("speech-2.8-hd")),
            GptSovits => "GPT-SoVITS",
        }
    }
}
