use super::*;
use std::{
    collections::{HashMap, HashSet},
    sync::LazyLock,
};
static JIEBA: LazyLock<jieba_rs::Jieba> = LazyLock::new(jieba_rs::Jieba::new);
pub fn is_pronoun(word: &str) -> bool {
    matches!(word, "我" | "你" | "他" | "她" | "它" | "咱" | "您")
}
pub fn terms(s: &str) -> String {
    JIEBA
        .cut_for_search(s, false)
        .into_iter()
        .map(|t| t.word)
        .filter(|w| w.chars().any(char::is_alphanumeric))
        .collect::<Vec<_>>()
        .join(" ")
}
pub fn global(c: &Connection, text: &str, p: Page) -> Result<Vec<SearchHit>> {
    let query = terms(text)
        .split_whitespace()
        .take(32)
        .map(|w| format!("\"{}\"*", w.replace('"', "\"\"")))
        .collect::<Vec<_>>()
        .join(" ");
    if query.is_empty() {
        return Ok(vec![]);
    }
    let sql="WITH RECURSIVE active(id) AS (
        SELECT r.head_commit_id FROM sessions s JOIN refs r ON r.id=s.active_branch_ref_id WHERE s.deleted_at IS NULL AND NOT s.sandbox UNION ALL
        SELECT x.parent_commit_id FROM commits x JOIN active a ON a.id=x.id WHERE x.parent_commit_id IS NOT NULL)
        SELECT 'story',n.id,n.speaker_name,n.content,n.session_id FROM story_fts f JOIN story_nodes n ON n.id=f.id
        WHERE story_fts MATCH ?1 AND n.commit_id IN active
        UNION ALL SELECT 'character',id,name,profile,NULL FROM characters WHERE deleted_at IS NULL AND instr(lower(name||' '||profile),lower(?2))>0
        UNION ALL SELECT 'world',id,name,premise,NULL FROM worlds WHERE deleted_at IS NULL AND instr(lower(name||' '||premise),lower(?2))>0
        UNION ALL SELECT 'scenario',id,title,data->>'summary',NULL FROM scenarios WHERE deleted_at IS NULL AND instr(lower(title||' '||(data->>'summary')),lower(?2))>0
        UNION ALL SELECT 'session',id,title,'',id FROM sessions WHERE deleted_at IS NULL AND NOT sandbox AND instr(lower(title),lower(?2))>0
        ORDER BY 1,2 LIMIT ?3 OFFSET ?4";
    Ok(c.prepare_cached(sql)?
        .query_map(params![query, text, p.size(), p.offset], |r| {
            Ok(SearchHit {
                kind: r.get(0)?,
                id: r.get(1)?,
                title: r.get(2)?,
                text: r.get(3)?,
                session_id: r.get(4)?,
            })
        })?
        .collect::<rusqlite::Result<_>>()?)
}

/// Story nodes have no visibility flag. Exclude evidence for hidden claims,
/// and literal disclosures of private values or hidden entities in other prose.
#[derive(Default)]
pub struct Hidden {
    stale: HashSet<String>,
    ranges: HashMap<String, Vec<(u32, u32)>>,
    literals: HashSet<String>,
    single_letters: HashSet<char>,
}

impl Hidden {
    pub fn for_view(c: &Connection, state: &WorldState, view: Perspective) -> Result<Self> {
        Self::for_snapshot(c, state, view, &state.head_commit_id, &Default::default())
    }

    pub(crate) fn for_snapshot(
        c: &Connection,
        state: &WorldState,
        view: Perspective,
        privacy_head: &str,
        replaced: &std::collections::HashSet<String>,
    ) -> Result<Self> {
        if view == Perspective::Director {
            return Ok(Self::default());
        }
        let allowed: std::collections::HashSet<_> = state
            .claims
            .iter()
            .map(|v| &v.id)
            .chain(state.entities.iter().map(|v| &v.id))
            .chain(replaced)
            .collect();
        // A private update can share an ID with a public version. Conversely,
        // a public historian thread may be absent just because it was replaced.
        let visible_fields: std::collections::HashSet<_> = state
            .threads
            .iter()
            .flat_map(|t| {
                [&t.title, &t.summary, &t.trigger_condition]
                    .map(|field| (t.id.as_str(), field.trim()))
            })
            .collect();
        let mut hidden = Self::default();
        let path = projection::world_path();
        let direct: HashSet<_> = state
            .claims
            .iter()
            .filter(|f| f.visibility == Visibility::Public)
            .map(|f| &f.id)
            .chain(
                state
                    .knowledge
                    .iter()
                    .filter(|k| {
                        k.about_entity_id.is_none()
                            && k.observed_at.is_some()
                            && k.via == Via::Witnessed
                    })
                    .map(|k| &k.claim_id),
            )
            .chain(replaced)
            .collect();
        let observed: HashSet<_> = state
            .knowledge
            .iter()
            .filter(|k| k.observed_at.is_some() && k.about_entity_id.is_none())
            .filter_map(|k| k.evidence.as_ref().map(|v| (&k.claim_id, v)))
            .chain(
                state
                    .claims
                    .iter()
                    .flat_map(|f| f.evidences.iter().map(|v| (&f.id, v))),
            )
            .map(|(claim, v)| (claim, &v.node_id, v.start_char, v.end_char))
            .collect();
        let mut stmt=c.prepare_cached(&format!("{path}, private_claims AS MATERIALIZED (
            SELECT f.id,f.predicate,f.object_value,f.scene_tag FROM world_path s JOIN claims f ON f.valid_from_commit_id=s.id
            JOIN entities e ON e.id=f.subject_entity_id
            WHERE f.visibility='secret' OR e.visibility='secret'
            OR EXISTS(SELECT 1 FROM claim_changes d JOIN world_path w ON w.id=d.commit_id WHERE d.claim_id=f.id AND d.action='forget')
            OR EXISTS(SELECT 1 FROM belief_revisions b JOIN world_path w ON w.id=b.commit_id WHERE b.claim_id=f.id AND b.action='forget')
            OR EXISTS(SELECT 1 FROM entities x WHERE x.id=f.object_entity_id AND x.visibility='secret')
            OR EXISTS(SELECT 1 FROM claim_participants a JOIN entities x ON x.id=a.entity_id WHERE a.claim_id=f.id AND x.visibility='secret')),
            restricted_threads AS MATERIALIZED (
            SELECT t.id,t.title,t.summary,t.trigger_condition FROM world_path s
            JOIN threads t ON t.commit_id=s.id JOIN commits x ON x.id=s.id
            WHERE x.chronicle_json IS NULL OR s.story_depth>?2 OR t.visibility='secret'
            OR EXISTS(SELECT 1 FROM entities e WHERE e.id=t.owner_entity_id AND e.visibility='secret')
            OR EXISTS(SELECT 1 FROM json_each(t.involved_entity_ids) i JOIN entities e ON e.id=i.value WHERE e.visibility='secret')
            OR EXISTS(SELECT 1 FROM json_each(t.evidence_claim_ids) i JOIN private_claims f ON f.id=i.value)),
            proofs AS (
            SELECT f.id,v.node_id,v.start_char,v.end_char,v.quote,
                CASE v.target_kind WHEN 'statement' THEN 2 ELSE 0 END AS relay FROM private_claims f
            JOIN evidence v ON v.target_id=f.id AND v.target_kind IN ('claim','statement')
            UNION ALL SELECT a.claim_id,a.evidence_node_id,a.evidence_start,a.evidence_end,a.evidence_quote,1
            FROM world_path p JOIN observations a ON a.commit_id=p.id WHERE a.evidence_node_id IS NOT NULL)
            SELECT v.id,n.id,v.quote,v.relay,
                CASE WHEN substr(n.content,v.start_char+1,v.end_char-v.start_char)=v.quote
                THEN v.start_char ELSE instr(n.content,v.quote)-1 END
            FROM proofs v JOIN story_nodes src ON src.id=v.node_id LEFT JOIN world_origins o ON o.commit_id=src.commit_id
            JOIN world_path ep ON ep.id=coalesce(o.origin_id,src.commit_id) JOIN story_nodes n ON n.commit_id=ep.actual
            UNION ALL SELECT id,NULL,object_value,0,NULL FROM private_claims WHERE predicate NOT LIKE 'tracker:%'
            UNION ALL SELECT f.id,NULL,CASE WHEN item.type IN ('true','false') THEN item.type ELSE CAST(item.value AS TEXT) END,0,NULL FROM private_claims f
                JOIN json_each(CASE WHEN f.predicate LIKE 'tracker:%' THEN f.object_value END) item WHERE item.value IS NOT NULL
            UNION ALL SELECT id,NULL,scene_tag,1,NULL FROM private_claims WHERE scene_tag IS NOT NULL
            UNION ALL SELECT e.id,NULL,a.alias,0,NULL FROM world_path s JOIN entity_aliases a ON a.commit_id=s.id JOIN entities e ON e.id=a.entity_id WHERE e.visibility='secret'
            UNION ALL SELECT coalesce(e.base_entity_id,e.id),NULL,name,0,NULL FROM world_path s JOIN entities e ON e.commit_id=s.id WHERE visibility='secret'
            UNION ALL SELECT coalesce(e.base_entity_id,e.id),NULL,description,0,NULL FROM world_path s JOIN entities e ON e.commit_id=s.id WHERE visibility='secret'
            UNION ALL SELECT id,NULL,title,0,NULL FROM restricted_threads
            UNION ALL SELECT id,NULL,summary,0,NULL FROM restricted_threads
            UNION ALL SELECT id,NULL,trigger_condition,0,NULL FROM restricted_threads"))?;
        let mut rows = stmt.query(params![privacy_head, state.depth])?;
        while let Some(row) = rows.next()? {
            let id: String = row.get(0)?;
            let text: String = row.get(2)?;
            let literal = text.trim();
            let kind: i64 = row.get(3)?;
            let special = kind != 0;
            if let Some(node) = row.get::<_, Option<String>>(1)? {
                if kind != 1 && direct.contains(&id) {
                    continue;
                }
                if let Ok(start) = u32::try_from(row.get::<_, i64>(4)?) {
                    let end = start + text.chars().count() as u32;
                    if special && observed.contains(&(&id, &node, start, end)) {
                        continue;
                    }
                    hidden.ranges.entry(node).or_default().push((start, end));
                } else {
                    hidden.stale.insert(node);
                }
            } else if (if special {
                direct.contains(&id)
            } else {
                allowed.contains(&id)
            }) || visible_fields.contains(&(id.as_str(), literal))
            {
                continue;
            }
            if let Some(ch) = literal.chars().next() {
                if !special
                    && row.get::<_, Option<String>>(1)?.is_none()
                    && ch.is_alphabetic()
                    && ch.len_utf8() == literal.len()
                {
                    hidden.single_letters.insert(ch);
                } else {
                    hidden.literals.insert(literal.to_owned());
                }
            }
        }
        Ok(hidden)
    }

    pub fn matches(&self, text: &str) -> bool {
        if self.literals.iter().any(|value| text.contains(value)) {
            return true;
        }
        // A single unanchored character can also be part of an ordinary word
        // (门 in 从红门出发). Exact evidence and quoted text always take priority.
        !self.single_letters.is_empty()
            && text.char_indices().any(|(i, ch)| {
                self.single_letters.contains(&ch)
                    && !(text[..i].ends_with(char::is_alphabetic)
                        && text[i + ch.len_utf8()..].starts_with(char::is_alphabetic))
            })
    }

    pub fn visible(&self, id: &str, content: &str) -> bool {
        !self.stale.contains(id) && !self.ranges.contains_key(id) && !self.matches(content)
    }

    pub fn allows_proof(&self, v: &Evidence) -> bool {
        self.allows_span(&v.node_id, v.start_char, v.end_char, &v.quote)
    }

    pub fn allows_span(&self, node: &str, start: u32, end: u32, text: &str) -> bool {
        !self.stale.contains(node)
            && !self.matches(text)
            && !self
                .ranges
                .get(node)
                .is_some_and(|ranges| ranges.iter().any(|&(a, b)| a < end && b > start))
    }

    /// Clip before budgeting, taking tails or locating FTS snippets. A stale
    /// anchor has no safe boundary, so hide its source until re-extraction.
    pub fn clip(&self, id: &str, text: String, current_input: bool) -> Option<String> {
        if self.stale.contains(id) {
            return None;
        }
        let ranges = self.ranges.get(id);
        if ranges.is_none() && (current_input || !self.matches(&text)) {
            return Some(text);
        }
        let mut start = 0;
        let mut out = String::new();
        for sentence in text.split_inclusive(['。', '！', '？', '!', '?', '；', '\n', '”', '」'])
        {
            let end = start + sentence.chars().count() as u32;
            if !ranges.is_some_and(|rs| rs.iter().any(|&(a, b)| a < end && b > start))
                && !self.matches(sentence)
            {
                out.push_str(sentence);
            }
            start = end;
        }
        (out.chars().any(char::is_alphanumeric) && !self.matches(&out)).then_some(out)
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Fragment {
    node_id: String,
    depth: i64,
    speaker: String,
    snippet: String,
}
pub fn history(
    c: &Connection,
    head: &str,
    hidden: &Hidden,
    text: &str,
    node_id: Option<&str>,
    radius: u32,
) -> Result<Vec<Fragment>> {
    let terms = terms(text);
    let query = terms
        .split_whitespace()
        .take(24)
        .map(|v| format!("\"{}\"", v.replace('"', "\"\"")))
        .collect::<Vec<_>>()
        .join(" OR ");
    let mut out = vec![];
    if let Some(node) = node_id {
        let mut stmt=c.prepare_cached(&format!("{}, ordered AS (
            SELECT n.id,p.depth,n.speaker_name,n.content,row_number() OVER (ORDER BY p.depth) AS idx
            FROM path p JOIN story_nodes n ON n.commit_id=p.id)
            SELECT id,depth,speaker_name,content FROM ordered WHERE abs(idx-(SELECT idx FROM ordered WHERE id=?2))<=?3 ORDER BY idx",story::PATH))?;
        let mut rows = stmt.query(params![head, node, radius.min(3)])?;
        let mut found = false;
        while let Some(row) = rows.next()? {
            let node_id: String = row.get(0)?;
            let Some(snippet) = hidden.clip(&node_id, row.get(3)?, false) else {
                continue;
            };
            found |= node_id == node;
            let limit = if node_id == node { 1000 } else { 180 };
            let snippet = snippet.chars().take(limit).collect();
            out.push(Fragment {
                node_id,
                depth: row.get(1)?,
                speaker: row.get(2)?,
                snippet,
            });
        }
        if !found {
            out.clear();
        }
    } else if !query.is_empty() {
        let mut stmt=c.prepare_cached(&format!("{} SELECT n.id,p.depth,n.speaker_name,n.content
            FROM story_fts JOIN story_nodes n ON n.fts_id=story_fts.rowid JOIN path p ON p.id=n.commit_id
            WHERE story_fts MATCH ?2 ORDER BY bm25(story_fts),p.depth DESC",story::PATH))?;
        let mut rows = stmt.query(params![head, query])?;
        while let Some(row) = rows.next()? {
            let node_id: String = row.get(0)?;
            let Some(text) = hidden.clip(&node_id, row.get(3)?, false) else {
                continue;
            };
            let Some(hit) = terms.split_whitespace().filter_map(|w| text.find(w)).min() else {
                continue;
            };
            let start = text[..hit].chars().count().saturating_sub(48);
            let snippet = text.chars().skip(start).take(160).collect();
            out.push(Fragment {
                node_id,
                depth: row.get(1)?,
                speaker: row.get(2)?,
                snippet,
            });
            if out.len() == 8 {
                break;
            }
        }
    }
    Ok(out)
}
