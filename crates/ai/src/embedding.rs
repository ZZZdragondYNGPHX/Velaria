use super::*;
pub async fn embed(
    p: &api::LlmProfile,
    secret: Option<String>,
    input: &[String],
) -> Result<Vec<Vec<f32>>> {
    let response = model_post(
        p,
        secret,
        "embeddings",
        serde_json::json!({"model":p.model,"input":input}),
    )
    .await?;
    let bad = || protocol_error("Invalid embeddings");
    let mut vectors = vec![vec![]; input.len()];
    for (i, row) in response["data"]
        .as_array()
        .ok_or_else(bad)?
        .iter()
        .enumerate()
    {
        let slot = row["index"].as_u64().map_or(i, |n| n as usize);
        let v = vectors.get_mut(slot).ok_or_else(bad)?;
        *v = serde_json::from_value::<Vec<f32>>(row["embedding"].clone()).map_err(|_| bad())?;
    }
    if vectors
        .iter()
        .any(|v| v.is_empty() || v.len() != vectors[0].len() || !v.iter().all(|x| x.is_finite()))
    {
        return Err(bad());
    }
    Ok(vectors)
}
