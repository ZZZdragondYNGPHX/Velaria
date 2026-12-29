use super::*;
use api::{SearchKind::*, SearchProfile};
use serde_json::json;
pub async fn search(p: &SearchProfile, secret: Option<String>, query: &str) -> Result<Vec<Value>> {
    if !p.enabled || query.trim().is_empty() {
        return Err(configuration_error());
    }
    let url = endpoint(&p.base_url, "search")?;
    let client = client()?;
    let (request, field, excerpt) = match p.provider_kind {
        Tavily => {
            let mut req = client
                .post(url)
                .json(&json!({"query":query,"include_answer":false,"max_results":5}));
            if let Some(key) = &secret {
                req = req.bearer_auth(key);
            }
            (req, "results", "content")
        }
        Searxng => (
            client.get(url).query(&[("q", query), ("format", "json")]),
            "results",
            "content",
        ),
        Serper => {
            let mut req = client.post(url).json(&json!({"q":query,"num":5}));
            if let Some(key) = &secret {
                req = req.header("X-API-KEY", key);
            }
            (req, "organic", "snippet")
        }
    };
    let response = read_json(
        request.send().await.map_err(network_error)?,
        secret.as_deref().unwrap_or_default(),
    )
    .await?;
    Ok(response[field].as_array().ok_or_else(||protocol_error("Missing results"))?.iter().filter_map(|r|{
        let link=r["url"].as_str().or_else(||r["link"].as_str())?;
        if !matches!(Url::parse(link).ok()?.scheme(),"http"|"https"){return None;}
        Some(json!({"title":r["title"].as_str()?,"url":link,"excerpt":r[excerpt].as_str()?.chars().take(800).collect::<String>()}))
    }).take(5).collect())
}
