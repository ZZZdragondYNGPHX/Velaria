use super::*;
pub fn put(c: &Connection, mime: &str, bytes: &[u8], cache: bool) -> Result<AssetInfo> {
    if bytes.is_empty() || bytes.len() > package::ASSET || mime.trim().is_empty() {
        return Err(invalid("请提供有效类型和 64 MB 以内的文件。"));
    }
    put_hashed(c, &package::digest(bytes), mime, bytes, cache)
}
pub(crate) fn put_hashed(
    c: &Connection,
    id: &str,
    mime: &str,
    bytes: &[u8],
    cache: bool,
) -> Result<AssetInfo> {
    c.execute("INSERT INTO assets VALUES(?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET cache=min(cache,excluded.cache)",params![id,mime,bytes,cache,now()])?;
    info(c, id)
}
pub fn info(c: &Connection, id: &str) -> Result<AssetInfo> {
    Ok(c.query_row(
        "SELECT mime_type,length(bytes) FROM assets WHERE id=?",
        [id],
        |r| {
            Ok(AssetInfo {
                id: id.into(),
                mime_type: r.get(0)?,
                byte_length: r.get(1)?,
            })
        },
    )?)
}
pub fn chunk(c: &Connection, id: &str, offset: u32, limit: u32) -> Result<Vec<u8>> {
    if !(1..=1024 * 1024).contains(&limit) {
        return Err(invalid("单次读取范围为 1 B 到 1 MB。"));
    }
    let row = c.query_row("SELECT rowid FROM assets WHERE id=?", [id], |r| r.get(0))?;
    let blob = c.blob_open(rusqlite::MAIN_DB, c"assets", c"bytes", row, true)?;
    let start = offset as usize;
    let mut data = vec![0; blob.len().saturating_sub(start).min(limit as usize)];
    if !data.is_empty() {
        blob.read_at_exact(&mut data, start)?;
    }
    Ok(data)
}
pub fn bytes(c: &Connection, key: &str) -> Result<(String, Vec<u8>)> {
    Ok(c.query_row(
        "SELECT mime_type,bytes FROM assets WHERE id=?",
        [key],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?)
}
pub fn collect(c: &Connection, cache_only: bool, in_flight: &[String]) -> Result<usize> {
    Ok(c.execute(
        "DELETE FROM assets WHERE (NOT ? OR cache=1) AND id NOT IN
        (SELECT asset_id FROM asset_usage WHERE asset_id IS NOT NULL
         UNION ALL SELECT value FROM json_each(?))",
        params![cache_only, encode(&in_flight)?],
    )?)
}
pub fn stats(c: &Connection) -> Result<StorageStats> {
    let database_bytes = c.query_row(
        "SELECT page_count*page_size FROM pragma_page_count,pragma_page_size",
        [],
        |r| r.get(0),
    )?;
    let story_bytes=c.query_row("SELECT coalesce(sum(pgsize),0) FROM dbstat JOIN sqlite_schema s ON s.name=dbstat.name
        WHERE s.tbl_name IN ('sessions','story_nodes','refs','commits','entities','claims','claim_changes','claim_participants','claim_edges','entity_aliases','claim_edge_changes','observations','belief_revisions','evidence','threads','vectors','annotations')
        OR s.tbl_name GLOB 'story_fts_*' OR s.tbl_name GLOB 'cog_fts_*'",[],|r|r.get(0))?;
    let top_consumers=docs(c, "WITH owners(kind,id,name,body) AS (
        SELECT 'scenario',id,title,length(CAST(data AS BLOB)) FROM scenarios
        UNION ALL SELECT 'session',s.id,s.title,length(CAST(s.data AS BLOB))+
            coalesce((SELECT sum(length(CAST(content AS BLOB))+coalesce(length(CAST(thinking AS BLOB)),0))
                FROM story_nodes WHERE session_id=s.id),0) FROM sessions s WHERE NOT sandbox
    ), links(kind,id,asset_id) AS (
        SELECT DISTINCT CASE WHEN session_id IS NULL THEN 'scenario' ELSE 'session' END,
            coalesce(session_id,id),asset_id FROM asset_usage WHERE kind='scenario' OR session_id IS NOT NULL
    ), totals AS (
        SELECT l.kind,l.id,sum(length(a.bytes)) AS size FROM links l JOIN assets a ON a.id=l.asset_id GROUP BY l.kind,l.id
    )
    SELECT json_object('kind',o.kind,'id',o.id,'name',o.name,'byteLength',body+coalesce(size,0))
    FROM owners o LEFT JOIN totals USING(kind,id) ORDER BY body+coalesce(size,0) DESC,o.kind,o.id LIMIT 10",[])?;
    Ok(c.query_row("WITH usage AS (SELECT DISTINCT asset_id FROM asset_usage WHERE asset_id IS NOT NULL)
        SELECT coalesce(sum(length(bytes)) FILTER(WHERE mime_type LIKE 'image/%'),0),
        coalesce(sum(length(bytes)) FILTER(WHERE mime_type LIKE 'audio/%'),0),
        coalesce(sum(length(bytes)) FILTER(WHERE mime_type IN ('text/html','application/zip','application/x-velaria-ui')),0),
        coalesce(sum(length(bytes)) FILTER(WHERE asset_id IS NULL),0)
        FROM assets LEFT JOIN usage ON assets.id=asset_id",[],|r|Ok(StorageStats{top_consumers,database_bytes,story_bytes,image_bytes:r.get(0)?,audio_bytes:r.get(1)?,ui_bundle_bytes:r.get(2)?,reclaimable_bytes:r.get(3)?}))?)
}
pub fn bind(c: &Connection, key: &str, character: &str, slot: AssetSlot) -> Result<Value> {
    if !info(c, key)?.mime_type.starts_with("image/") {
        return Err(invalid("请选择图片。"));
    }
    let mut card: Character = templates::get(c, ResourceKind::Character, character)?;
    match slot {
        AssetSlot::Avatar => card.appearance.avatar_asset_id = Some(key.into()),
        AssetSlot::Reference => card.appearance.reference_asset_id = Some(key.into()),
    }
    templates::put(c, ResourceKind::Character, card)
}

#[test]
fn incremental_blob_reads_cross_page_and_eof() {
    let c = backup::workspace().unwrap();
    let bytes: Vec<u8> = (0..(1 << 20) + 71).map(|i| (i % 251) as u8).collect();
    let a = put(&c, "audio/ogg", &bytes, false).unwrap();
    assert_eq!(
        chunk(&c, &a.id, 7, 1 << 20).unwrap(),
        bytes[7..(1 << 20) + 7]
    );
    assert_eq!(chunk(&c, &a.id, 1 << 20, 1024).unwrap(), bytes[1 << 20..]);
    assert!(chunk(&c, &a.id, u32::MAX, 10).unwrap().is_empty());
    assert!(chunk(&c, &a.id, 0, 0).is_err());
    assert!(chunk(&c, &a.id, 0, (1 << 20) + 1).is_err());
}
