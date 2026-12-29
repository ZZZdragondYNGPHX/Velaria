use super::*;
pub async fn rerank(
    p: &api::LlmProfile,
    secret: Option<String>,
    query: &str,
    documents: &[String],
) -> Result<Vec<f64>> {
    let response = model_post(
        p,
        secret,
        "rerank",
        serde_json::json!({"model":p.model,"query":query,"documents":documents}),
    )
    .await?;
    let bad = || protocol_error("Invalid ranking");
    let mut scores = vec![0.; documents.len()];
    for row in response["results"].as_array().ok_or_else(bad)? {
        let i = row["index"].as_u64().ok_or_else(bad)? as usize;
        *scores.get_mut(i).ok_or_else(bad)? = row["relevance_score"].as_f64().ok_or_else(bad)?;
    }
    Ok(scores)
}
