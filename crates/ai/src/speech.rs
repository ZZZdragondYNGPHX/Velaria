use super::*;
use api::{AudioFormat, AudioLine, ExpressiveDialect, MimoModel, TtsProfile, TtsProviderKind::*};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use serde_json::json;

pub struct TtsProvider {
    profile: TtsProfile,
    secret: Option<String>,
}
fn decode(raw: &str, hex: bool) -> Result<Vec<u8>> {
    let raw = raw.trim();
    if hex && raw.len().is_multiple_of(2) && raw.bytes().all(|b| b.is_ascii_hexdigit()) {
        return (0..raw.len())
            .step_by(2)
            .map(|i| {
                u8::from_str_radix(&raw[i..i + 2], 16).map_err(|_| protocol_error("Audio hex"))
            })
            .collect();
    }
    STANDARD
        .decode(raw.split_once(";base64,").map_or(raw, |(_, s)| s))
        .map_err(|_| protocol_error("Audio base64"))
}
impl TtsProvider {
    pub fn new(profile: TtsProfile, secret: Option<String>) -> Self {
        Self { profile, secret }
    }
    pub async fn synthesize(
        &self,
        line: &AudioLine,
        pitch: f64,
        cancel: &CancellationToken,
    ) -> Result<(String, Vec<u8>)> {
        tokio::select! {biased;_=cancel.cancelled()=>Err(cancelled()),output=self.run(line,pitch)=>output}
    }
    async fn run(&self, line: &AudioLine, pitch: f64) -> Result<(String, Vec<u8>)> {
        let p = &self.profile;
        let plain = api::sanitize_spoken_text(&line.spoken_text);
        if plain.is_empty() || p.speed <= 0.0 {
            return Err(configuration_error());
        }
        let format = match p.format {
            AudioFormat::Mp3 => "mp3",
            AudioFormat::Ogg => "opus",
            AudioFormat::Wav => "wav",
        };
        let voice = p.voice_for(line);
        let emotion = api::normalize_emotion(&line.emotion);
        let expressive = |dialect| {
            line.expressive_text
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty() && line.expressive_dialect.is_none_or(|d| d == dialect))
        };
        let volume = p.volume.unwrap_or(1.);
        let mut fish_model = None;
        let (url, body) = match p.provider_kind {
            OpenAi => {
                let params = p.openai_params.clone().unwrap_or_default();
                let mut extra =
                    api::parse_extra_body(&params.extra_body_json).map_err(Error::invalid)?;
                for key in ["instructions", "stream", "stream_format"] {
                    extra.remove(key);
                }
                let mut body = json!({"model":p.model_name(),"input":plain,"voice":voice,"speed":p.speed,"response_format":format});
                for (key, value) in extra {
                    if body.get(&key).is_none() {
                        body[key] = value;
                    }
                }
                let instructions = [
                    params.instructions.as_str(),
                    &p.instructions,
                    &line.direction,
                    if emotion == "neutral" { "" } else { emotion },
                ]
                .into_iter()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .collect::<Vec<_>>()
                .join("\n");
                if !instructions.is_empty() {
                    body["instructions"] = instructions.into();
                }
                (v1_endpoint(&p.base_url, "audio/speech")?, body)
            }
            FishAudio => {
                let params = p.fish_audio_params.clone().unwrap_or_default();
                fish_model = Some(params.model.as_str());
                let text = if !params.emotion_tags {
                    plain
                } else if let Some(text) = expressive(ExpressiveDialect::FishAudio) {
                    text.into()
                } else {
                    match emotion {
                        "neutral" => plain,
                        "fear" => format!("[scared] {plain}"),
                        "tender" => format!("[soft tone] {plain}"),
                        e => format!("[{e}] {plain}"),
                    }
                };
                (
                    v1_endpoint(&p.base_url, "tts")?,
                    json!({"text":text,"reference_id":voice,"latency":params.latency,"normalize":params.normalize,
                        "prosody":{"speed":p.speed,"volume":(20.*volume.max(0.1).log10()).clamp(-20.,20.)},"format":format}),
                )
            }
            MiMo => {
                let params = p.mimo_params.clone().unwrap_or_default();
                let design = params.model == MimoModel::VoiceDesign;
                let mut audio = json!({"format":if format=="wav"{"wav"}else{"mp3"}});
                if !design {
                    audio["voice"] = json!(if voice.is_empty() {
                        "mimo_default"
                    } else {
                        voice
                    });
                }
                let hint = match emotion {
                    "happy" => "开心轻快的语气",
                    "sad" => "低落悲伤的语气",
                    "angry" => "愤怒有力的语气",
                    "fear" => "紧张害怕的语气",
                    "whisper" => "轻声耳语、带气声",
                    "excited" => "兴奋激动的语气",
                    "tender" => "温柔柔和的语气",
                    "sarcastic" => "略带讽刺调侃的语气",
                    _ => "",
                };
                let speed = if p.speed == 1. {
                    String::new()
                } else {
                    format!("语速约 {} 倍", p.speed)
                };
                let style = [
                    if design { voice } else { "" },
                    &params.style_instruction,
                    &p.instructions,
                    &line.direction,
                    if params.emotion_tags { hint } else { "" },
                    &speed,
                ]
                .into_iter()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .collect::<Vec<_>>()
                .join("；");
                let text = expressive(ExpressiveDialect::MimoTts)
                    .filter(|_| params.emotion_tags)
                    .unwrap_or(&plain);
                let mut messages = vec![];
                if !style.is_empty() {
                    messages.push(json!({"role":"user","content":style}));
                }
                messages.push(json!({"role":"assistant","content":text}));
                (
                    v1_endpoint(&p.base_url, "chat/completions")?,
                    json!({"model":params.model,"messages":messages,"audio":audio,"stream":false}),
                )
            }
            MiniMax => {
                let params = p.minimax_params.clone().unwrap_or_default();
                let mut url = v1_endpoint(&p.base_url, "t2a_v2")?;
                if !params.group_id.trim().is_empty() {
                    url.query_pairs_mut()
                        .append_pair("GroupId", params.group_id.trim());
                }
                let mut voice = json!({"voice_id":voice,"speed":p.speed,"pitch":pitch.round() as i32,"vol":volume});
                if !matches!(emotion, "tender" | "sarcastic") {
                    voice["emotion"] = json!(match emotion {
                        "neutral" => "calm",
                        "fear" => "fearful",
                        "excited" => "surprised",
                        e => e,
                    })
                }
                let mut body = json!({"model":p.model_name(),"text":plain,"stream":false,"output_format":"hex","voice_setting":voice,
                    "audio_setting":{"format":format,"sample_rate":params.sample_rate,"bitrate":params.bitrate,"channel":1}});
                if !params.language_boost.is_empty() {
                    body["language_boost"] = params.language_boost.into();
                }
                (url, body)
            }
            GptSovits => {
                let params = p.gptsovits_params.clone().unwrap_or_default();
                let sample = p
                    .emotion_references
                    .get(emotion)
                    .or(p.reference.as_ref())
                    .filter(|r| !r.path.is_empty());
                let path = sample.map_or(&params.ref_audio_path, |r| &r.path);
                if path.trim().is_empty() {
                    return Err(configuration_error());
                }
                let language = sample
                    .map(|r| &r.language)
                    .filter(|v| !v.is_empty())
                    .unwrap_or(&params.prompt_lang);
                (
                    endpoint(&p.base_url, "tts")?,
                    json!({"text":plain,"text_lang":params.text_lang,"ref_audio_path":path,
                    "prompt_text":sample.map_or(&params.prompt_text,|r| &r.prompt),"prompt_lang":language,
                    "top_k":params.top_k,"top_p":params.top_p,"temperature":params.temperature,"text_split_method":params.text_split_method,
                    "media_type":if format=="opus"{"ogg"}else{"wav"},"speed_factor":p.speed,"streaming_mode":false}),
                )
            }
        };
        let mut req = client()?
            .post(url)
            .timeout(Duration::from_secs(300))
            .json(&body);
        if let Some(secret) = &self.secret {
            req = req.bearer_auth(secret)
        }
        if let Some(model) = fish_model {
            req = req.header("model", model)
        }
        let response = req.send().await.map_err(network_error)?;
        let mime = response
            .headers()
            .get("Content-Type")
            .and_then(|v| v.to_str().ok())
            .unwrap_or_default()
            .split(';')
            .next()
            .unwrap_or_default()
            .trim()
            .to_ascii_lowercase();
        let bytes = match p.provider_kind {
            MiMo | MiniMax => {
                let v = read_json(response, self.secret.as_deref().unwrap_or_default()).await?;
                let mini = p.provider_kind == MiniMax;
                if v["base_resp"]["status_code"]
                    .as_i64()
                    .is_some_and(|s| s != 0)
                {
                    diagnostic(
                        &v["base_resp"].to_string(),
                        self.secret.as_deref().unwrap_or_default(),
                    );
                    return Err(protocol_error("MiniMax status"));
                }
                let raw = if mini {
                    &v["data"]["audio"]
                } else {
                    &v["choices"][0]["message"]["audio"]["data"]
                };
                decode(
                    raw.as_str().ok_or_else(|| protocol_error("Audio data"))?,
                    mini,
                )?
            }
            _ => {
                if response.status().is_success()
                    && !mime.strip_prefix("audio/").is_some_and(|v| !v.is_empty())
                    && mime != "application/octet-stream"
                {
                    return Err(protocol_error("Expected audio"));
                }
                binary(
                    response,
                    64 * 1024 * 1024,
                    self.secret.as_deref().unwrap_or_default(),
                )
                .await?
            }
        };
        if bytes.is_empty() {
            return Err(protocol_error("Empty audio"));
        }
        let mime = if bytes.starts_with(b"RIFF") || mime.starts_with("audio/wav") {
            "audio/wav"
        } else if bytes.starts_with(b"OggS") || mime.starts_with("audio/ogg") {
            "audio/ogg"
        } else if bytes.starts_with(b"ID3") || bytes[0] == 0xff || mime.starts_with("audio/mpeg") {
            "audio/mpeg"
        } else {
            match p.format {
                AudioFormat::Mp3 => "audio/mpeg",
                AudioFormat::Ogg => "audio/ogg",
                AudioFormat::Wav => "audio/wav",
            }
        };
        Ok((mime.into(), bytes))
    }
}
