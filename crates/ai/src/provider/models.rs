use super::*;
use api::{ProviderModelInfo, ProviderModelList};

pub fn resolve_models_endpoint(kind: ProviderKind, base: &str) -> Result<Url> {
    let mut url = service_url(base)?;
    if url.fragment() == Some("") {
        url.set_fragment(None);
        return Ok(url);
    }
    let path = url.path().trim_end_matches('/');
    let suffixes: &[&str] = match kind {
        OpenAiCompat => &["/chat/completions", "/responses", "/completions"],
        Anthropic => &["/messages"],
        Ollama => &["/chat", "/generate"],
        Gemini => &[],
    };
    let prefix = suffixes
        .iter()
        .find_map(|suffix| path.strip_suffix(suffix))
        .unwrap_or(path);
    let resolved = match kind {
        Ollama if prefix.ends_with("/tags") => prefix.to_owned(),
        Ollama if prefix.ends_with("/api") => format!("{prefix}/tags"),
        Ollama => format!("{prefix}/api/tags"),
        Gemini if let Some((root, _)) = prefix.split_once("/models/") => format!("{root}/models"),
        Gemini if prefix.is_empty() => "/v1beta/models".into(),
        _ if prefix.is_empty() => "/v1/models".into(),
        _ if prefix.ends_with("/models") => prefix.to_owned(),
        _ => format!("{prefix}/models"),
    };
    url.set_path(&resolved);
    if kind == Gemini {
        remove_alt(&mut url);
    }
    Ok(url)
}

pub async fn list_provider_models(
    kind: ProviderKind,
    endpoint: Url,
    headers: &BTreeMap<String, String>,
    secret: Option<String>,
) -> Result<ProviderModelList> {
    let custom_auth = headers.keys().any(|name| LlmProfile::auth_header(name));
    let secret = secret.filter(|_| !custom_auth).unwrap_or_default();
    if (secret.trim().is_empty() && !custom_auth && !is_loopback(&endpoint))
        || reqwest::header::HeaderValue::from_str(&secret).is_err()
    {
        return Err(Error::new("model.credential", "请填写模型服务密钥。"));
    }
    let client = Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .retry(reqwest::retry::never())
        .timeout(Duration::from_secs(20))
        .build()
        .map_err(network_error)?;
    let mut response = provider_headers(client.get(endpoint), kind, headers, &secret)
        .send()
        .await
        .map_err(network_error)?;
    // A proxy can echo credentials or routing parameters in error bodies and request IDs.
    let data = read_limited_json(&mut response, None, 4 << 20).await?;
    parse_models(kind, &data)
}

fn parse_models(kind: ProviderKind, data: &Value) -> Result<ProviderModelList> {
    let rows = match kind {
        OpenAiCompat | Anthropic => data["data"].as_array().or_else(|| data.as_array()),
        Gemini | Ollama => data["models"].as_array(),
    }
    .ok_or_else(|| protocol_error("Missing models array"))?;
    let mut models = BTreeMap::new();
    for row in rows {
        let field = |key: &str| row[key].as_str().map(str::trim).filter(|s| !s.is_empty());
        let (id, label) = match kind {
            OpenAiCompat | Anthropic => (field("id"), field("display_name")),
            Gemini => (
                field("name").map(|s| s.strip_prefix("models/").unwrap_or(s).trim()),
                field("displayName"),
            ),
            Ollama => (field("name").or_else(|| field("model")), None),
        };
        if let Some(id) = id.filter(|s| !s.is_empty()) {
            let saved = models.entry(id).or_insert(None);
            if saved.is_none() {
                *saved = label;
            }
        }
    }
    Ok(ProviderModelList {
        models: models
            .into_iter()
            .take(2000)
            .map(|(id, label)| ProviderModelInfo {
                id: id.into(),
                label: label.map(str::to_owned),
            })
            .collect(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn derives_list_routes_without_losing_routing_parameters() {
        for (kind, base, expected) in [
            (OpenAiCompat, "", "/v1/models"),
            (OpenAiCompat, "/api/v3", "/api/v3/models"),
            (
                OpenAiCompat,
                "/api/paas/v4/chat/completions/?api-version=3&route=x%20y",
                "/api/paas/v4/models?api-version=3&route=x%20y",
            ),
            (
                OpenAiCompat,
                "/v1beta/openai/completions",
                "/v1beta/openai/models",
            ),
            (OpenAiCompat, "/v1/responses", "/v1/models"),
            (OpenAiCompat, "/models/", "/models"),
            (Anthropic, "", "/v1/models"),
            (Anthropic, "/custom/messages", "/custom/models"),
            (Anthropic, "/v1/models", "/v1/models"),
            (Gemini, "", "/v1beta/models"),
            (
                Gemini,
                "/x/models/a:streamGenerateContent?route=a&%61lt=sse&route=b",
                "/x/models?route=a&route=b",
            ),
            (Gemini, "/models/a:generateContent", "/models"),
            (Gemini, "/x/models/m", "/x/models"),
            (Gemini, "/v1/models?alt=sse", "/v1/models"),
            (Gemini, "/manual?alt=x#", "/manual?alt=x"),
            (Ollama, "", "/api/tags"),
            (Ollama, "/prefix/api/chat", "/prefix/api/tags"),
            (Ollama, "/api/generate", "/api/tags"),
            (Ollama, "/custom", "/custom/api/tags"),
            (Ollama, "/tags", "/tags"),
            (Ollama, "/api/tags", "/api/tags"),
        ] {
            let url = resolve_models_endpoint(kind, &format!("https://example.org{base}")).unwrap();
            assert_eq!(
                url.as_str(),
                format!("https://example.org{expected}"),
                "{base}"
            );
        }
        for base in [
            "https://user@example.org",
            "https://example.org?api%4bey=x#",
            "https://example.org/#bad",
            "ftp://example.org",
        ] {
            assert_eq!(
                resolve_models_endpoint(OpenAiCompat, base)
                    .unwrap_err()
                    .code,
                "model.configuration"
            );
        }
    }

    #[test]
    fn normalize_before_sorting_and_limiting() {
        let rows = (0..2010)
            .rev()
            .map(|n| json!({"id":format!("m{n:04}")}))
            .collect();
        let list = parse_models(OpenAiCompat, &Value::Array(rows)).unwrap();
        assert_eq!(list.models.len(), 2000);
        assert_eq!(list.models[0].id, "m0000");
        assert_eq!(list.models[1999].id, "m1999");
        assert_eq!(
            parse_models(Gemini, &json!({})).unwrap_err().code,
            "provider.protocol"
        );
    }
}
