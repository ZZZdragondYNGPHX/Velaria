use super::*;
use api::{
    IllustrationDraft, ImageBackendType::*, ImageConnection, ImageProfile, ImageReferenceRole,
    NaiModel, NaiSampler, OpenAiImageApiMode, OpenAiImageResponseFormat, OpenAiImageSizeParam,
    RenderMode,
};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use reqwest::{
    RequestBuilder,
    multipart::{Form, Part},
};
use serde_json::json;
use std::{
    collections::HashMap,
    io::{Cursor, Read},
};

const LIMIT: usize = 64 * 1024 * 1024;
pub type Image = (String, Vec<u8>);
#[derive(Default)]
pub struct ImageInput {
    pub draft: IllustrationDraft,
    pub seed: u32,
    pub references: Vec<Image>,
    pub base: Option<Image>,
    pub mask: Option<Image>,
}
pub struct ImageProvider {
    client: Client,
    profile: ImageProfile,
    connection: ImageConnection,
    secret: Option<String>,
}
fn invalid() -> Error {
    Error::new("image.response", "图片服务没有返回有效图片。")
}
fn image(bytes: Vec<u8>) -> Result<Image> {
    let mime = if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        "image/png"
    } else if bytes.starts_with(&[255, 216, 255]) {
        "image/jpeg"
    } else if bytes.get(8..12) == Some(b"WEBP") {
        "image/webp"
    } else {
        return Err(invalid());
    };
    if bytes.len() > LIMIT {
        return Err(invalid());
    }
    Ok((mime.into(), bytes))
}
fn unpack(bytes: Vec<u8>) -> Result<Image> {
    if !bytes.starts_with(b"PK") {
        return image(bytes);
    }
    let mut zip = zip::ZipArchive::new(Cursor::new(bytes)).map_err(|_| invalid())?;
    for i in 0..zip.len() {
        let file = zip.by_index(i).map_err(|_| invalid())?;
        if file
            .name()
            .map_err(|_| invalid())?
            .to_ascii_lowercase()
            .ends_with(".png")
            && file.size() <= LIMIT as u64
        {
            let mut data = Vec::new();
            file.take(LIMIT as u64 + 1)
                .read_to_end(&mut data)
                .map_err(|_| invalid())?;
            return image(data);
        }
    }
    Err(invalid())
}
fn encoded(v: &Value) -> Option<&str> {
    match v {
        Value::String(s) => s
            .split_once("data:image/")?
            .1
            .split_once(";base64,")?
            .1
            .split(|c: char| !c.is_ascii_alphanumeric() && !"+/=".contains(c))
            .next(),
        Value::Array(items) => items.iter().find_map(encoded),
        Value::Object(obj) => v["b64_json"]
            .as_str()
            .or_else(|| v["inlineData"]["data"].as_str())
            .or_else(|| v["inline_data"]["data"].as_str())
            .or_else(|| obj.values().find_map(encoded)),
        _ => None,
    }
}
fn part(img: &Image) -> Result<Part> {
    let ext = img
        .0
        .strip_prefix("image/")
        .ok_or_else(configuration_error)?;
    Part::bytes(img.1.clone())
        .file_name(format!("{}.{}", api::id(), ext))
        .mime_str(&img.0)
        .map_err(|_| configuration_error())
}
fn data_url(img: &Image) -> String {
    format!("data:{};base64,{}", img.0, STANDARD.encode(&img.1))
}
fn prompt(d: &IllustrationDraft) -> String {
    let mut parts = vec![d.positive.as_str()];
    parts.extend(d.characters.iter().map(|c| c.positive.as_str()));
    api::join_prompts(&parts)
}
fn center(v: Option<f64>, snap: bool) -> f64 {
    let x = v.unwrap_or(0.5).clamp(0.05, 0.95);
    if snap {
        ((x * 5.).floor().min(4.) * 2. + 1.) / 10.
    } else {
        x
    }
}
fn normalize_nai_reference(img: &Image, v5: bool) -> Result<Vec<u8>> {
    use image::{ImageFormat, RgbaImage, imageops};
    use std::cmp::Ordering::*;
    let invalid = |_| Error::invalid("参考图格式无法解析。");
    let format = image::guess_format(&img.1).map_err(invalid)?;
    let source = image::load_from_memory_with_format(&img.1, format).map_err(invalid)?;
    let (w, h) = (source.width(), source.height());
    let (tw, th) = match (v5, w.cmp(&h)) {
        (true, Equal) => (1024, 1024),
        (true, Greater) => (1216, 832),
        (true, Less) => (832, 1216),
        (false, Equal) => (1472, 1472),
        (false, Greater) => (1536, 1024),
        (false, Less) => (1024, 1536),
    };
    if format == ImageFormat::Png && (w, h) == (tw, th) {
        return Ok(img.1.clone());
    }
    let scaled = source
        .resize(tw, th, imageops::FilterType::Triangle)
        .into_rgba8();
    let left = (tw - scaled.width()) / 2;
    let top = (th - scaled.height()) / 2;
    let canvas = RgbaImage::from_fn(tw, th, |x, y| {
        *scaled.get_pixel(
            x.saturating_sub(left).min(scaled.width() - 1),
            y.saturating_sub(top).min(scaled.height() - 1),
        )
    });
    let mut png = Cursor::new(Vec::new());
    canvas
        .write_to(&mut png, ImageFormat::Png)
        .map_err(|_| Error::invalid("参考图 PNG 编码失败。"))?;
    Ok(png.into_inner())
}

fn nai(p: &ImageProfile, r: &ImageInput) -> Result<Value> {
    let d = &r.draft;
    let params = p.nai_params.clone().unwrap_or_default();
    let model = match (params.model, r.mask.is_some()) {
        (NaiModel::V5Curated, true) => "nai-diffusion-4-5-curated-inpainting".into(),
        (model, true) => format!("{}-inpainting", model.as_str()),
        (model, false) => model.as_str().to_owned(),
    };
    let v5 = model.starts_with("nai-diffusion-5-");
    let medium = params.model == NaiModel::V5FullMedium;
    let n = r.references.len();
    let panel = d.mode == RenderMode::NaiMultiPanel;
    if n > 4
        || medium && (n > 0 || r.base.is_some())
        || v5 && r.mask.is_some() && n > 0
        || panel && !v5
        || params.steps == 0
    {
        return Err(Error::invalid(
            "请检查当前 NAI 模型的步数、分格、参考图或重绘参数。",
        ));
    }
    let limit = if !panel && !params.use_char_captions {
        0
    } else if v5 {
        22
    } else {
        6
    };
    let (slots, overflow) = d.characters.split_at(limit.min(d.characters.len()));
    let mut parts = vec![d.positive.as_str()];
    parts.extend(overflow.iter().map(|slot| slot.positive.as_str()));
    let positive = api::join_prompts(&parts);
    let negative = if medium {
        api::NAI_V5_HEAVY_UC
    } else {
        &d.negative
    };
    let captions = |neg: bool| {
        slots
            .iter()
            .map(|c| {
                json!({
                    "char_caption":if neg{if medium{""}else{&c.negative}}else{&c.positive},
                    "centers":[{"x":center(c.x,!v5),"y":center(c.y,!v5)}]
                })
            })
            .collect::<Vec<_>>()
    };
    let coords = panel || slots.iter().any(|c| c.x.is_some() || c.y.is_some());
    let (width, height) = p.dimensions();
    let mut body = json!({
        "params_version":if v5{4}else{3},"width":width,"height":height,"seed":r.seed,"extra_noise_seed":r.seed,"n_samples":1,
        "steps":if medium{14}else{params.steps},"scale":params.scale,
        "sampler":if medium{NaiSampler::KEulerAncestral}else{params.sampler},
        "cfg_rescale":if medium{0.}else{params.cfg_rescale},"noise_schedule":params.noise_schedule,
        "legacy":false,"legacy_v3_extend":false,"dynamic_thresholding":params.decrisper,
        "deliberate_euler_ancestral_bug":false,"prefer_brownian":true,"sm":false,"sm_dyn":false,
        "add_original_image":true,"controlnet_strength":1,
        "negative_prompt":negative,"ucPreset":if medium{2}else{0},"qualityToggle":false,
        "v4_prompt":{"caption":{"base_caption":positive,"char_captions":captions(false)},"use_coords":coords,"use_order":true},
        "v4_negative_prompt":{"caption":{"base_caption":negative,"char_captions":captions(true)},"legacy_uc":!v5 && params.legacy_uc}
    });
    if coords {
        body["use_coords"] = true.into();
    }
    if v5 {
        body["straight_alpha"] = true.into();
    } else if params.variety_boost {
        body["skip_cfg_above_sigma"] =
            json!(58. * ((width as f64 * height as f64) / (832. * 1216.)).sqrt());
    }
    if n > 0 {
        let mut images = vec![];
        let mut descriptions = vec![];
        let mut strengths = vec![];
        let mut secondary = vec![];
        for (i, img) in r.references.iter().enumerate() {
            let reference = d.references.get(i).cloned().unwrap_or_default();
            let caption = match reference.role {
                ImageReferenceRole::Identity => "character",
                ImageReferenceRole::Outfit if v5 => "costume",
                ImageReferenceRole::Outfit => "character&style",
                ImageReferenceRole::Style => "style",
            };
            images.push(STANDARD.encode(normalize_nai_reference(img, v5)?));
            descriptions.push(
                json!({"caption":{"base_caption":caption,"char_captions":[]},"legacy_uc":false}),
            );
            strengths.push(reference.strength.clamp(0., 1.));
            secondary.push(if v5 {
                0.
            } else {
                ((1. - reference.fidelity).clamp(0., 1.) * 10000.).round() / 10000.
            });
        }
        body["director_reference_images"] = images.into();
        body["director_reference_descriptions"] = descriptions.into();
        body["director_reference_strength_values"] = strengths.into();
        body["director_reference_secondary_strength_values"] = secondary.into();
        body["director_reference_information_extracted"] = json!(vec![1; n]);
    }
    let mut action = "generate";
    if let Some(base) = &r.base {
        action = "img2img";
        body["image"] = STANDARD.encode(&base.1).into();
        body["strength"] = params.edit_strength.clamp(0.01, 0.99).into();
        body["noise"] = params.edit_noise.clamp(0., 0.99).into();
        if let Some(mask) = &r.mask {
            action = "infill";
            body["mask"] = STANDARD.encode(&mask.1).into();
        }
    }
    Ok(json!({"input":positive,"model":model,"action":action,"parameters":body}))
}

fn aspect_ratio(width: u32, height: u32) -> String {
    let ratio = width as f64 / height as f64;
    let (w, h) = [
        (1, 1),
        (2, 3),
        (3, 2),
        (3, 4),
        (4, 3),
        (4, 5),
        (5, 4),
        (9, 16),
        (16, 9),
        (21, 9),
    ]
    .into_iter()
    .min_by(|a, b| {
        let distance = |(w, h): (u32, u32)| (ratio * h as f64 / w as f64).ln().abs();
        distance(*a).total_cmp(&distance(*b))
    })
    .unwrap();
    format!("{w}:{h}")
}

fn openai(p: &ImageProfile, r: &ImageInput) -> Result<Value> {
    let params = p
        .openai_params
        .as_ref()
        .filter(|v| !v.model.trim().is_empty())
        .ok_or_else(configuration_error)?;
    let (width, height) = p.dimensions();
    let chat = params.api_mode == OpenAiImageApiMode::Chat;
    let mut body = json!({"model":params.model});
    let mut text = prompt(&r.draft);
    let first = 1 + usize::from(r.base.is_some());
    let labels = r
        .draft
        .references
        .iter()
        .take(r.references.len())
        .enumerate()
        .filter_map(|(i, reference)| {
            let name = reference.label.as_deref()?.trim();
            (!name.is_empty()).then(|| format!("[{}] {name}", first + i))
        })
        .collect::<Vec<_>>();
    if labels.len() > 1 {
        text = format!("Reference images: {}\n{text}", labels.join("; "));
    }
    if !r.draft.nl_prompt.trim().is_empty() {
        text.push_str("\n\n");
        text.push_str(&r.draft.nl_prompt);
    }
    if chat {
        let mut parts = vec![];
        for img in r.base.iter().chain(&r.references).chain(&r.mask) {
            parts.push(json!({"type":"image_url","image_url":{"url":data_url(img)}}));
        }
        let content = if parts.is_empty() {
            json!(text)
        } else {
            parts.push(json!({"type":"text","text":text}));
            json!(parts)
        };
        body["messages"] = json!([{"role":"user","content":content}]);
        body["stream"] = false.into();
    } else {
        body["prompt"] = text.into();
        body["n"] = 1.into();
        if params.response_format != OpenAiImageResponseFormat::Auto {
            body["response_format"] = json!(params.response_format);
        }
    }
    match params.size_param {
        OpenAiImageSizeParam::Size => body["size"] = format!("{width}x{height}").into(),
        OpenAiImageSizeParam::AspectRatio if chat => {
            body["image_config"] = json!({"aspect_ratio":aspect_ratio(width,height)})
        }
        OpenAiImageSizeParam::AspectRatio => {
            body["aspect_ratio"] = aspect_ratio(width, height).into()
        }
        OpenAiImageSizeParam::None => (),
    }
    if !params.quality.is_empty() {
        if body["image_config"].is_object() {
            body["image_config"]["image_size"] = json!(params.quality);
        } else {
            body["quality"] = json!(params.quality);
        }
    }
    for (key, value) in api::parse_extra_body(&params.extra_body_json).map_err(Error::invalid)? {
        match key.as_str() {
            "model" | "prompt" | "n" | "image" | "images" | "mask" | "messages" | "stream"
            | "response_format" => (),
            "image_config" if body["image_config"].is_object() && value.is_object() => {
                body["image_config"]
                    .as_object_mut()
                    .unwrap()
                    .extend(value.as_object().unwrap().clone())
            }
            _ => body[key] = value,
        }
    }
    Ok(body)
}
impl ImageProvider {
    pub fn new(profile: ImageProfile, secret: Option<String>) -> Result<Self> {
        let connection = profile.direct_connection();
        Self::connected(profile, connection, secret)
    }
    pub fn connected(
        profile: ImageProfile,
        connection: ImageConnection,
        secret: Option<String>,
    ) -> Result<Self> {
        endpoint(&connection.endpoint, "")?;
        let (width, height) = profile.dimensions();
        if profile.backend_type != connection.backend_type
            || width == 0
            || height == 0
            || connection.timeout_ms == 0
        {
            return Err(configuration_error());
        }
        Ok(Self {
            profile,
            secret,
            client: Client::builder()
                .timeout(Duration::from_millis(connection.timeout_ms))
                .redirect(reqwest::redirect::Policy::none())
                .build()
                .map_err(network_error)?,
            connection,
        })
    }
    fn request(&self, req: RequestBuilder) -> RequestBuilder {
        let Some(key) = &self.secret else { return req };
        match self.connection.auth_header_name.as_deref().map(str::trim) {
            Some(name) if !name.is_empty() && !name.eq_ignore_ascii_case("authorization") => {
                req.header(name, key)
            }
            _ => req.bearer_auth(key),
        }
    }
    pub async fn generate(&self, r: &ImageInput, cancel: &CancellationToken) -> Result<Image> {
        if cancel.is_cancelled() {
            return Err(cancelled());
        }
        if r.mask.is_some() && r.base.is_none() {
            return Err(Error::invalid("遮罩需要底图。"));
        }
        if r.draft.mode == RenderMode::NaiMultiPanel && self.profile.backend_type != Nai {
            return Err(Error::invalid("多格模式需要 NAI V5。"));
        }
        if self.profile.backend_type == ComfyUi {
            return self.comfy(r, cancel).await;
        }
        tokio::select! {biased;_=cancel.cancelled()=>Err(cancelled()),result=self.direct(r)=>result}
    }
    async fn direct(&self, r: &ImageInput) -> Result<Image> {
        let secret = self.secret.as_deref().unwrap_or_default();
        let p = &self.profile;
        let base = &self.connection.endpoint;
        let append = self.connection.auto_append_path;
        if p.backend_type == Nai {
            let url = endpoint(base, if append { "ai/generate-image" } else { "" })?;
            let req = self.client.post(url).json(&nai(p, r)?);
            let bytes = binary(
                self.request(req).send().await.map_err(network_error)?,
                LIMIT + 1024 * 1024,
                secret,
            )
            .await?;
            return tokio::task::spawn_blocking(move || unpack(bytes))
                .await
                .map_err(|_| invalid())?;
        }
        let body = openai(p, r)?;
        let chat = body["messages"].is_array();
        let edits = !chat && (r.base.is_some() || !r.references.is_empty());
        let url = if !append {
            endpoint(base, "")?
        } else {
            let root = base
                .trim_end_matches('/')
                .trim_end_matches("/images/generations")
                .trim_end_matches("/images/edits")
                .trim_end_matches("/chat/completions");
            v1_endpoint(
                root,
                if edits {
                    "images/edits"
                } else if chat {
                    "chat/completions"
                } else {
                    "images/generations"
                },
            )?
        };
        let request = self.client.post(url);
        let request = if edits {
            let mut form = Form::new();
            for (key, v) in body.as_object().unwrap() {
                form = form.text(
                    key.clone(),
                    v.as_str()
                        .map(str::to_owned)
                        .unwrap_or_else(|| v.to_string()),
                );
            }
            for img in r.base.iter().chain(&r.references) {
                form = form.part("image[]", part(img)?);
            }
            if let Some(mask) = &r.mask {
                form = form.part("mask", part(mask)?);
            }
            request.multipart(form)
        } else {
            request.json(&body)
        };
        let bytes = binary(
            self.request(request).send().await.map_err(network_error)?,
            LIMIT * 2,
            secret,
        )
        .await?;
        enum Output {
            Inline(Image),
            Remote(Url),
        }
        let output = tokio::task::spawn_blocking(move || -> Result<_> {
            let response: Value = serde_json::from_slice(&bytes)?;
            if let Some(data) = encoded(&response) {
                return image(STANDARD.decode(data).map_err(|_| invalid())?).map(Output::Inline);
            }
            let raw = response["data"][0]["url"]
                .as_str()
                .or_else(|| {
                    response["choices"][0]["message"]["images"][0]["image_url"]["url"].as_str()
                })
                .ok_or_else(invalid)?;
            Url::parse(raw).map(Output::Remote).map_err(|_| invalid())
        })
        .await
        .map_err(|_| invalid())??;
        let url = match output {
            Output::Inline(img) => return Ok(img),
            Output::Remote(url) => url,
        };
        // Image URLs can carry a temporary signature. Never transfer the provider's credentials.
        if !(url.scheme() == "https" || url.scheme() == "http" && is_loopback(&url))
            || !url.username().is_empty()
            || url.password().is_some()
        {
            return Err(invalid());
        }
        image(
            binary(
                self.client.get(url).send().await.map_err(network_error)?,
                LIMIT,
                "",
            )
            .await?,
        )
    }
    async fn comfy(&self, r: &ImageInput, cancel: &CancellationToken) -> Result<Image> {
        let secret = self.secret.as_deref().unwrap_or_default();
        let base = self
            .connection
            .endpoint
            .trim_end_matches('/')
            .trim_end_matches("/prompt");
        let url = |s: &str| {
            if s == "prompt" && !self.connection.auto_append_path {
                endpoint(&self.connection.endpoint, "")
            } else {
                endpoint(base, s)
            }
        };
        let mut submitted = None;
        let run = async {
            let p = &self.profile;
            let template = p
                .comfy_params
                .as_ref()
                .map(|v| v.workflow_json.as_str())
                .filter(|s| s.contains("%prompt%") || s.contains("%nl%"))
                .ok_or_else(configuration_error)?;
            let (width, height) = p.dimensions();
            let mut text = prompt(&r.draft);
            if !template.contains("%nl%") {
                text = api::join_prompts(&[&text, &r.draft.nl_prompt]);
            }
            let mut vars = HashMap::from([
                ("%prompt%".into(), json!(text)),
                ("%nl%".into(), json!(r.draft.nl_prompt)),
                ("%negative_prompt%".into(), json!(r.draft.negative)),
                ("%edit_strength%".into(), json!(0.55)),
                ("%negative%".into(), json!(r.draft.negative)),
                ("%seed%".into(), json!(r.seed)),
                ("%width%".into(), json!(width)),
                ("%height%".into(), json!(height)),
                (
                    "%char_coords%".into(),
                    json!(
                        r.draft
                            .characters
                            .iter()
                            .map(|c| json!({"x":center(c.x,false),"y":center(c.y,false)}))
                            .collect::<Vec<_>>()
                    ),
                ),
            ]);
            for (index, slot) in r.draft.characters.iter().enumerate() {
                let i = index + 1;
                vars.insert(format!("%char_{i}_prompt%"), json!(slot.positive));
                vars.insert(format!("%char_{i}_x%"), json!(center(slot.x, false)));
                vars.insert(format!("%char_{i}_y%"), json!(center(slot.y, false)));
            }
            let files = r
                .references
                .iter()
                .enumerate()
                .map(|(i, v)| (format!("%ref_image_{}%", i + 1), v))
                .chain(r.base.iter().map(|v| ("%base_image%".into(), v)))
                .chain(r.mask.iter().map(|v| ("%mask_image%".into(), v)))
                .collect::<Vec<_>>();
            // Check every placeholder before uploading any input image.
            for (key, _) in &files {
                let alias = key == "%ref_image_1%" && template.contains("%ref_image%");
                if !alias && !template.contains(key) {
                    return Err(Error::invalid("工作流缺少图片占位符。"));
                }
                vars.insert(key.clone(), json!("pending.png"));
                if alias {
                    vars.insert("%ref_image%".into(), json!("pending.png"));
                }
            }
            if !files.is_empty() {
                replace(template, &vars)?;
            }
            for (key, img) in files {
                let form = Form::new().part("image", part(img)?);
                let response = self
                    .request(self.client.post(url("upload/image")?).multipart(form))
                    .send()
                    .await
                    .map_err(network_error)?;
                let uploaded = read_json(response, secret).await?;
                let name = uploaded["name"].as_str().ok_or_else(invalid)?;
                if key == "%ref_image_1%" {
                    vars.insert("%ref_image%".into(), json!(name));
                }
                vars.insert(key, json!(name));
            }
            let workflow = replace(template, &vars)?;
            let response = self
                .request(
                    self.client
                        .post(url("prompt")?)
                        .json(&json!({"prompt":workflow})),
                )
                .send()
                .await
                .map_err(network_error)?;
            let job = read_json(response, secret).await?;
            let id = job["prompt_id"]
                .as_str()
                .filter(|s| {
                    !s.is_empty()
                        && s.chars()
                            .all(|c| c.is_ascii_alphanumeric() || "-_".contains(c))
                })
                .ok_or_else(invalid)?;
            submitted = Some(id.to_owned());
            loop {
                let history = read_json(
                    self.request(self.client.get(url(&format!("history/{id}"))?))
                        .send()
                        .await
                        .map_err(network_error)?,
                    secret,
                )
                .await?;
                let row = &history[id];
                if row["status"]["status_str"] == "error" {
                    diagnostic(&row["status"].to_string(), secret);
                    return Err(invalid());
                }
                if let Some(file) = row["outputs"]
                    .as_object()
                    .and_then(|o| o.values().find_map(|v| v["images"].get(0)))
                {
                    let mut view = url("view")?;
                    for k in ["filename", "subfolder", "type"] {
                        if let Some(v) = file[k].as_str() {
                            view.query_pairs_mut().append_pair(k, v);
                        }
                    }
                    return image(
                        binary(
                            self.request(self.client.get(view))
                                .send()
                                .await
                                .map_err(network_error)?,
                            LIMIT,
                            secret,
                        )
                        .await?,
                    );
                }
                if row["status"]["completed"] == true {
                    return Err(invalid());
                }
                tokio::time::sleep(Duration::from_millis(400)).await;
            }
        };
        let result = tokio::select! {biased;_=cancel.cancelled()=>Err(cancelled()),result=tokio::time::timeout(Duration::from_millis(self.connection.timeout_ms),run)=>result.unwrap_or_else(|_|Err(Error::new("image.timeout","图片生成超时。")))};
        if (cancel.is_cancelled() || result.as_ref().is_err_and(|e| e.code == "image.timeout"))
            && let Some(id) = submitted
        {
            let _ = self
                .request(
                    self.client
                        .post(url("interrupt")?)
                        .json(&json!({"prompt_id":id})),
                )
                .timeout(Duration::from_secs(3))
                .send()
                .await;
        }
        result
    }
}
// Substitute once, escaping strings in place. A bare token or a complete quoted
// placeholder retains its JSON type, including coordinates and integer seeds.
fn replace(template: &str, vars: &HashMap<String, Value>) -> Result<Value> {
    let mut out = String::new();
    let mut quoted = false;
    let mut escaped = false;
    let mut rest = template;
    while !rest.is_empty() {
        let ch = rest.chars().next().unwrap();
        if ch == '%'
            && let Some(end) = rest[1..].find('%')
        {
            let key = &rest[..end + 2];
            if key[1..key.len() - 1]
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || c == '_')
            {
                let val = vars
                    .get(key)
                    .ok_or_else(|| Error::invalid("工作流占位符缺少输入。"))?;
                rest = &rest[key.len()..];
                if quoted && out.ends_with('"') && rest.starts_with('"') {
                    out.pop();
                    out.push_str(&val.to_string());
                    rest = &rest[1..];
                    quoted = false;
                } else if quoted {
                    let s = json!(
                        val.as_str()
                            .map(str::to_owned)
                            .unwrap_or_else(|| val.to_string())
                    )
                    .to_string();
                    out.push_str(&s[1..s.len() - 1]);
                } else {
                    out.push_str(&val.to_string())
                }
                continue;
            }
        }
        if !escaped && ch == '"' {
            quoted = !quoted
        }
        escaped = !escaped && ch == '\\';
        out.push(ch);
        rest = &rest[ch.len_utf8()..];
    }
    Ok(serde_json::from_str(&out)?)
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{ImageFormat, Rgb, RgbImage};

    fn png(w: u32, h: u32) -> Image {
        let mut data = Cursor::new(Vec::new());
        RgbImage::from_pixel(w, h, Rgb([255, 0, 0]))
            .write_to(&mut data, ImageFormat::Png)
            .unwrap();
        ("image/png".into(), data.into_inner())
    }

    #[test]
    fn nai_reference_buckets_and_padding() {
        for (w, h, v5, v45) in [
            (5, 10, (832, 1216), (1024, 1536)),
            (10, 5, (1216, 832), (1536, 1024)),
            (5, 5, (1024, 1024), (1472, 1472)),
        ] {
            for (generation, (tw, th)) in [(true, v5), (false, v45)] {
                let bytes = normalize_nai_reference(&png(w, h), generation).unwrap();
                let decoded = image::load_from_memory_with_format(&bytes, ImageFormat::Png)
                    .unwrap()
                    .into_rgba8();
                assert_eq!(decoded.dimensions(), (tw, th));
                assert_eq!(decoded.get_pixel(tw / 2, th / 2).0, [255, 0, 0, 255]);
                if w != h {
                    assert_eq!(decoded.get_pixel(0, 0).0, [255, 0, 0, 255]);
                    assert_eq!(decoded.get_pixel(tw - 1, th - 1).0, [255, 0, 0, 255]);
                }
            }
        }
    }
    #[test]
    fn reference_legend_uses_attachment_order_in_images_and_gemini_chat() {
        let mut r = ImageInput::default();
        r.draft.positive = "rain".into();
        for name in ["甲", "", "乙"] {
            r.draft.references.push(api::ImageReference {
                label: Some(name.into()),
                ..Default::default()
            });
            r.references.push(png(1, 1));
        }
        let mut p = ImageProfile {
            openai_params: Some(api::OpenAiImageParams {
                model: "gemini-3".into(),
                ..Default::default()
            }),
            ..Default::default()
        };
        assert_eq!(
            openai(&p, &r).unwrap()["prompt"],
            "Reference images: [1] 甲; [3] 乙\nrain"
        );
        r.base = Some(png(1, 1));
        p.openai_params.as_mut().unwrap().api_mode = OpenAiImageApiMode::Chat;
        assert_eq!(
            openai(&p, &r).unwrap()["messages"][0]["content"][4]["text"],
            "Reference images: [2] 甲; [4] 乙\nrain"
        );
        r.references.truncate(1);
        assert_eq!(
            openai(&p, &r).unwrap()["messages"][0]["content"][2]["text"],
            "rain"
        );
    }

    #[test]
    fn nai_preserves_bucket_png_and_rejects_corruption() {
        let input = png(1024, 1024);
        assert_eq!(normalize_nai_reference(&input, true).unwrap(), input.1);
        assert_eq!(
            normalize_nai_reference(&("image/png".into(), vec![1]), true)
                .unwrap_err()
                .message,
            "参考图格式无法解析。"
        );
    }
}
