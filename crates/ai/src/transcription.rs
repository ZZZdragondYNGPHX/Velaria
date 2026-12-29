use super::*;
use api::AssetInfo;
const MAX_TRANSCRIPTION_AUDIO_BYTES: u64 = 25 * 1024 * 1024;
#[derive(Clone)]
pub struct TranscriptionConfiguration {
    pub service: ModelService,
    pub language: String,
    pub prompt: String,
}
pub struct AudioTranscript {
    pub text: String,
    pub asset: AssetInfo,
    pub language: Option<String>,
}
use reqwest::multipart::{Form, Part};

pub fn validate_transcription(configuration: &TranscriptionConfiguration) -> Result<Url> {
    let endpoint = validate_service(&configuration.service).map_err(|_| {
        Error::new(
            "transcription.configuration",
            "请检查识别服务地址、模型和参数。",
        )
    })?;
    if (!configuration.language.is_empty()
        && (!(2..=3).contains(&configuration.language.len())
            || !configuration
                .language
                .bytes()
                .all(|byte| byte.is_ascii_lowercase())))
        || configuration.prompt.chars().count() > 4000
        || configuration.service.parameters.keys().any(|key| {
            matches!(
                key.as_str(),
                "file" | "response_format" | "language" | "prompt"
            )
        })
    {
        return Err(Error::new(
            "transcription.configuration",
            "请检查识别语言和提示；语言可留空自动识别。",
        ));
    }
    Ok(endpoint)
}

pub struct PreparedTranscription {
    provider: OpenAi,
    configuration: TranscriptionConfiguration,
    asset: AssetInfo,
    bytes: Vec<u8>,
    request_id: String,
}
impl PreparedTranscription {
    pub fn prepare(
        configuration: &TranscriptionConfiguration,
        secret: String,
        asset: AssetInfo,
        bytes: Vec<u8>,
        request_id: &str,
        prompt_hint: Option<&str>,
    ) -> Result<Self> {
        let endpoint = validate_transcription(configuration)?;
        if bytes.len() as u64 > MAX_TRANSCRIPTION_AUDIO_BYTES {
            return Err(Error::new(
                "transcription.size",
                "音频超过识别接口的 25 MB 限制，请使用较短录音。",
            ));
        }
        let provider = OpenAi::connect(
            endpoint,
            Some(secret),
            false,
            Client::builder().read_timeout(Duration::from_secs(300)),
        )?;
        let mut configuration = configuration.clone();
        let guide = if matches!(configuration.language.as_str(), "" | "zh") {
            "请用简体中文，补全标点。"
        } else {
            ""
        };
        configuration.prompt = [
            configuration.prompt.trim(),
            prompt_hint.unwrap_or_default().trim(),
            guide,
        ]
        .into_iter()
        .filter(|s| !s.is_empty())
        .collect::<Vec<_>>()
        .join("\n");
        Ok(Self {
            provider,
            configuration,
            asset,
            bytes,
            request_id: request_id.into(),
        })
    }

    async fn send(&self, bytes: Vec<u8>, prompt: bool) -> Result<Response> {
        let configuration = &self.configuration;
        let mut form = Form::new()
            .text("model", configuration.service.model.clone())
            .text("response_format", "json")
            .part(
                "file",
                Part::bytes(bytes)
                    .file_name("recording.wav")
                    .mime_str("audio/wav")
                    .map_err(|_| Error::new("transcription.input", "录音无法读取。"))?,
            );
        if !configuration.language.is_empty() {
            form = form.text("language", configuration.language.clone());
        }
        if prompt {
            form = form.text("prompt", configuration.prompt.clone());
        }
        for (key, value) in &configuration.service.parameters {
            form = form.text(
                key.clone(),
                value
                    .as_str()
                    .map(str::to_owned)
                    .unwrap_or_else(|| value.to_string()),
            );
        }
        self.provider
            .client
            .post(self.provider.endpoint.clone())
            .bearer_auth(&self.provider.secret)
            .header("Idempotency-Key", &self.request_id)
            .multipart(form)
            .send()
            .await
            .map_err(network_error)
    }

    pub async fn generate(mut self, cancel: &CancellationToken) -> Result<AudioTranscript> {
        let request = async {
            let bytes = std::mem::take(&mut self.bytes);
            let mut response = if self.configuration.prompt.is_empty() {
                self.send(bytes, false).await?
            } else {
                let first = self.send(bytes.clone(), true).await?;
                if matches!(first.status().as_u16(), 400 | 422) {
                    self.send(bytes, false).await?
                } else {
                    first
                }
            };
            let input_language = self.configuration.language;
            check_response(&mut response, Some(&self.provider.secret)).await?;
            const MAX_RESPONSE: usize = 2 * 1024 * 1024;
            if response
                .content_length()
                .is_some_and(|length| length > MAX_RESPONSE as u64)
            {
                return Err(invalid());
            }
            let mut result = Vec::new();
            while let Some(part) = response.chunk().await.map_err(network_error)? {
                if result.len() + part.len() > MAX_RESPONSE {
                    return Err(invalid());
                }
                result.extend_from_slice(&part);
            }
            let value: Value = serde_json::from_slice(&result).map_err(|_| invalid())?;
            let text = value["text"]
                .as_str()
                .filter(|text| text.chars().count() <= 64000)
                .map(strip_controls)
                .ok_or_else(invalid)?;
            let language = value["language"]
                .as_str()
                .filter(|text| text.len() <= 100)
                .map(str::to_owned)
                .or_else(|| (!input_language.is_empty()).then_some(input_language));
            Ok(AudioTranscript {
                text,
                asset: self.asset,
                language,
            })
        };
        tokio::select! { biased; _=cancel.cancelled()=>Err(cancelled()), result=tokio::time::timeout(Duration::from_secs(300),request)=>result.map_err(|_|Error::new("provider.uncertain","识别请求已发出，但未能确认结果。"))? }
    }
}
fn invalid() -> Error {
    Error::new(
        "transcription.response",
        "识别服务未返回完整文字，请检查设置后再试。",
    )
}

fn strip_controls(mut text: &str) -> String {
    let mut clean = String::with_capacity(text.len());
    while let Some((before, tag)) = text.split_once("<|") {
        clean.push_str(before);
        let Some((_, rest)) = tag.split_once("|>") else {
            clean.push_str("<|");
            text = tag;
            break;
        };
        text = rest;
    }
    clean.push_str(text);
    clean.trim().to_owned()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test_http::Server;

    #[test]
    fn strips_sensevoice_tags_and_keeps_unclosed_text() {
        assert_eq!(
            strip_controls("<|zh|><|NEUTRAL|><|Speech|><|woitn|>你好，<|zh|>林默。"),
            "你好，林默。"
        );
        assert_eq!(strip_controls("a <| 2"), "a <| 2");
    }

    #[tokio::test]
    async fn prompt_retried_once_without_changing_recording() {
        for status in [400, 422] {
            let server = Server::new().await;
            let config = TranscriptionConfiguration {
                service: ModelService {
                    name: "stt".into(),
                    model: "test".into(),
                    endpoint: server.url.clone(),
                    parameters: Default::default(),
                },
                prompt: "地名".into(),
                language: "zh".into(),
            };
            let asset = AssetInfo {
                id: "rec".into(),
                mime_type: "audio/wav".into(),
                byte_length: 4,
            };
            let prepared = PreparedTranscription::prepare(
                &config,
                "key".into(),
                asset,
                b"wave".to_vec(),
                "rec",
                Some("林默"),
            )
            .unwrap();
            let serve = async {
                for code in [status, 200] {
                    let (mut socket, raw) = server.accept().await;
                    assert!(raw.contains("wave") && raw.contains("recording.wav"));
                    assert_eq!(raw.contains("name=\"prompt\""), code != 200);
                    assert_eq!(
                        raw.contains("地名\n林默\n请用简体中文，补全标点。"),
                        code != 200
                    );
                    Server::reply(
                        &mut socket,
                        code,
                        "application/json",
                        if code == 200 {
                            r#"{"text":"<|zh|>你好。"}"#
                        } else {
                            "unsupported prompt"
                        },
                    )
                    .await;
                }
            };
            let cancel = CancellationToken::new();
            let (result, ()) = tokio::join!(prepared.generate(&cancel), serve);
            assert_eq!(result.unwrap().text, "你好。");
        }
    }
}
