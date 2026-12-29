-- Velaria v1. JSON documents own the editable template fields.
CREATE TABLE characters(
    id TEXT PRIMARY KEY, data TEXT NOT NULL CHECK(json_valid(data)), deleted_at INTEGER, updated_at INTEGER NOT NULL,
    name TEXT AS (data->>'name'), aliases TEXT AS (data->'aliases'), profile TEXT AS (data->>'profile'),
    appearance TEXT AS (data->'appearance'), voice TEXT AS (data->'voice'));
CREATE INDEX characters_recent ON characters(updated_at DESC,id);
CREATE TABLE worlds(
    id TEXT PRIMARY KEY, data TEXT NOT NULL CHECK(json_valid(data)), deleted_at INTEGER, updated_at INTEGER NOT NULL,
    name TEXT AS (data->>'name'), premise TEXT AS (data->>'premise'), calendar TEXT AS (data->'calendar'),
    seed_json TEXT AS (json_object('entities',data->'seedEntities','facts',data->'seedFacts','threads',data->'seedThreads')));
CREATE INDEX worlds_recent ON worlds(updated_at DESC,id);
CREATE TABLE narrative_styles(
    id TEXT PRIMARY KEY, data TEXT NOT NULL CHECK(json_valid(data)), deleted_at INTEGER, updated_at INTEGER NOT NULL,
    name TEXT AS (data->>'name'), instructions TEXT AS (data->>'instructions'), is_default INTEGER AS (data->>'isDefault'));
CREATE INDEX styles_recent ON narrative_styles(updated_at DESC,id);
CREATE TABLE skills(id TEXT PRIMARY KEY,data TEXT NOT NULL CHECK(json_valid(data)),deleted_at INTEGER, updated_at INTEGER NOT NULL);
CREATE TABLE scenarios(
    id TEXT PRIMARY KEY,data TEXT NOT NULL CHECK(json_valid(data)),deleted_at INTEGER, updated_at INTEGER NOT NULL,
    work_id TEXT AS (data->>'workId'), title TEXT AS (data->>'title'));
CREATE INDEX scenarios_recent ON scenarios(updated_at DESC,id);
CREATE INDEX scenarios_work ON scenarios(work_id);
CREATE TABLE player_profiles(
    id TEXT PRIMARY KEY,data TEXT NOT NULL CHECK(json_valid(data)),deleted_at INTEGER, updated_at INTEGER NOT NULL,
    name TEXT AS (data->>'name'), is_default INTEGER AS (data->>'isDefault'));

CREATE TABLE providers(
    kind TEXT NOT NULL,id TEXT NOT NULL,data TEXT NOT NULL CHECK(json_valid(data)),updated_at INTEGER NOT NULL,
    PRIMARY KEY(kind,id));
CREATE INDEX providers_recent ON providers(kind,updated_at DESC,id);
CREATE TABLE secret_refs(reference TEXT PRIMARY KEY);
CREATE TABLE app_settings(key TEXT PRIMARY KEY,data TEXT NOT NULL,updated_at INTEGER NOT NULL DEFAULT 0);
INSERT INTO app_settings(key,data) VALUES('schema_version','9');

CREATE TABLE change_logs(
    id TEXT PRIMARY KEY, kind TEXT NOT NULL, resource_id TEXT NOT NULL, summary TEXT NOT NULL,
    before_json TEXT, after_json TEXT, source TEXT NOT NULL, created_at INTEGER NOT NULL, before_deleted INTEGER, after_deleted INTEGER, related_json TEXT);
CREATE TABLE plugin_kv(
    plugin_id TEXT NOT NULL, key TEXT NOT NULL, value_json TEXT NOT NULL, updated_at INTEGER NOT NULL,
    PRIMARY KEY(plugin_id,key));

CREATE TABLE sessions(
    id TEXT PRIMARY KEY,data TEXT NOT NULL CHECK(json_valid(data)),deleted_at INTEGER, updated_at INTEGER NOT NULL,
    player_entity_id TEXT, actor_entity_id TEXT, edit_version INTEGER NOT NULL DEFAULT 0,
    title TEXT AS (data->>'title'), active_branch_ref_id TEXT AS (data->>'activeBranchRefId'),
    scenario_id TEXT AS (data->>'scenarioId'), scenario_snapshot TEXT AS (data->'scenarioSnapshot'),
    sandbox INTEGER AS (data->>'sandbox'));
CREATE INDEX sessions_recent ON sessions(updated_at DESC,id);
CREATE TABLE commits(
    id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE,
    parent_commit_id TEXT REFERENCES commits DEFERRABLE INITIALLY DEFERRED,
    depth INTEGER NOT NULL, world_time_json TEXT NOT NULL, kind TEXT NOT NULL, created_at INTEGER NOT NULL,
    chronicle_json TEXT CHECK(chronicle_json IS NULL OR json_valid(chronicle_json)),
    director_json TEXT CHECK(director_json IS NULL OR json_valid(director_json)));
CREATE TABLE sync_tombstones(
    kind TEXT NOT NULL, id TEXT NOT NULL, deleted_at INTEGER NOT NULL, PRIMARY KEY(kind,id));
-- Exported history is shared even before a second local branch exists.
CREATE TABLE synced_commits(id TEXT PRIMARY KEY REFERENCES commits ON DELETE CASCADE);
CREATE TABLE commit_plugin_kv(
    commit_id TEXT NOT NULL REFERENCES commits(id) ON DELETE CASCADE, plugin_id TEXT NOT NULL,
    key TEXT NOT NULL, value_json TEXT NOT NULL, PRIMARY KEY(commit_id,plugin_id,key));
CREATE INDEX commit_session ON commits(session_id);
CREATE INDEX commit_parent ON commits(parent_commit_id);
-- Edited copies share the original, immutable world events at that depth.
CREATE TABLE world_origins(
    commit_id TEXT PRIMARY KEY REFERENCES commits ON DELETE CASCADE,
    origin_id TEXT NOT NULL REFERENCES commits ON DELETE CASCADE);
CREATE TABLE refs(
    id TEXT PRIMARY KEY,session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK(kind IN ('branch','bookmark')),name TEXT NOT NULL,note TEXT NOT NULL,
    head_commit_id TEXT NOT NULL REFERENCES commits DEFERRABLE INITIALLY DEFERRED,updated_at INTEGER NOT NULL,
    player_json TEXT NOT NULL CHECK(json_valid(player_json)),player_updated_at INTEGER NOT NULL,
    player_revisions TEXT NOT NULL DEFAULT '[]',rewound_from TEXT);
CREATE INDEX refs_session ON refs(session_id,kind,updated_at DESC);
CREATE TABLE story_nodes(
    id TEXT NOT NULL UNIQUE, commit_id TEXT NOT NULL UNIQUE REFERENCES commits ON DELETE CASCADE,
    session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE,
    role TEXT NOT NULL CHECK(role IN ('user','character','narrator')),speaker_entity_id TEXT REFERENCES entities,
    speaker_name TEXT NOT NULL, content TEXT NOT NULL, thinking TEXT, model_name TEXT, created_at INTEGER NOT NULL,
    fts_id INTEGER PRIMARY KEY, meta_json TEXT NOT NULL DEFAULT '{}' CHECK(json_valid(meta_json)));
CREATE INDEX story_session ON story_nodes(session_id);

CREATE TABLE entities(
    id TEXT PRIMARY KEY,session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE,
    commit_id TEXT NOT NULL REFERENCES commits ON DELETE CASCADE, character_id TEXT,
    base_entity_id TEXT REFERENCES entities ON DELETE CASCADE,
    kind TEXT NOT NULL,name TEXT NOT NULL,description TEXT NOT NULL,visibility TEXT NOT NULL);
CREATE INDEX entities_base ON entities(base_entity_id);
CREATE INDEX entities_commit ON entities(commit_id);
CREATE INDEX story_speaker ON story_nodes(speaker_entity_id);
CREATE INDEX entities_session ON entities(session_id,character_id);
CREATE TABLE claims(
    id TEXT NOT NULL UNIQUE,session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE,
    subject_entity_id TEXT NOT NULL REFERENCES entities ON DELETE CASCADE,predicate TEXT NOT NULL,object_value TEXT NOT NULL,
    kind TEXT NOT NULL CHECK(kind IN ('fact','state','event')),valid_from_commit_id TEXT NOT NULL REFERENCES commits ON DELETE CASCADE,
    visibility TEXT NOT NULL,fts_id INTEGER PRIMARY KEY,
    object_entity_id TEXT REFERENCES entities ON DELETE CASCADE,
    modality TEXT NOT NULL DEFAULT 'fact' CHECK(modality IN ('fact','claim','belief','plan')),
    sequence INTEGER NOT NULL DEFAULT 0,salience REAL NOT NULL DEFAULT 0.5 CHECK(salience BETWEEN 0 AND 1),
    scene_tag TEXT,event_time_offset INTEGER);
CREATE TABLE entity_aliases(
    entity_id TEXT NOT NULL REFERENCES entities ON DELETE CASCADE,commit_id TEXT NOT NULL REFERENCES commits ON DELETE CASCADE,
    alias TEXT NOT NULL, PRIMARY KEY(entity_id,commit_id,alias));
CREATE INDEX aliases_commit ON entity_aliases(commit_id);
CREATE TABLE claim_participants(
    claim_id TEXT NOT NULL REFERENCES claims(id) ON DELETE CASCADE,entity_id TEXT NOT NULL REFERENCES entities ON DELETE CASCADE,
    role TEXT NOT NULL CHECK(role IN ('actor','target','witness','mentioned')), PRIMARY KEY(claim_id,entity_id,role));
CREATE TABLE claim_edges(
    id TEXT PRIMARY KEY,session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE,
    commit_id TEXT NOT NULL REFERENCES commits ON DELETE CASCADE,
    from_claim_id TEXT NOT NULL REFERENCES claims(id) ON DELETE CASCADE,to_claim_id TEXT NOT NULL REFERENCES claims(id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK(kind IN ('causes','enables','fulfills','contradicts','follows')), weight REAL NOT NULL DEFAULT 1.0);
CREATE INDEX edges_commit ON claim_edges(commit_id);
CREATE INDEX edges_from ON claim_edges(from_claim_id);
CREATE INDEX edges_to ON claim_edges(to_claim_id);
CREATE TABLE claim_edge_changes(
    commit_id TEXT NOT NULL REFERENCES commits ON DELETE CASCADE,edge_id TEXT NOT NULL REFERENCES claim_edges ON DELETE CASCADE,
    action TEXT NOT NULL CHECK(action='retract'),PRIMARY KEY(commit_id,edge_id));
CREATE INDEX claims_source ON claims(valid_from_commit_id,visibility);
CREATE INDEX claims_subject ON claims(subject_entity_id,predicate);
CREATE TABLE claim_changes(commit_id TEXT NOT NULL REFERENCES commits ON DELETE CASCADE,
    claim_id TEXT NOT NULL REFERENCES claims(id) ON DELETE CASCADE,
    action TEXT NOT NULL CHECK(action IN ('confirm','retract','forget')),PRIMARY KEY(commit_id,claim_id));
CREATE INDEX changes_claim ON claim_changes(claim_id);
CREATE TABLE observations(
    id TEXT PRIMARY KEY,commit_id TEXT NOT NULL REFERENCES commits ON DELETE CASCADE,
    entity_id TEXT NOT NULL REFERENCES entities ON DELETE CASCADE,claim_id TEXT NOT NULL REFERENCES claims(id) ON DELETE CASCADE,
    via TEXT NOT NULL CHECK(via IN ('witnessed','heard','told','inferred')),
    source_entity_id TEXT REFERENCES entities ON DELETE CASCADE,sequence INTEGER NOT NULL,
    evidence_node_id TEXT REFERENCES story_nodes(id) ON DELETE CASCADE,
    evidence_start INTEGER,evidence_end INTEGER,evidence_quote TEXT,
    CHECK(evidence_start>=0 AND evidence_end>evidence_start));
CREATE INDEX observations_holder ON observations(entity_id,claim_id);
CREATE INDEX observations_commit ON observations(commit_id);
CREATE INDEX observations_claim ON observations(claim_id);
CREATE INDEX observations_source ON observations(source_entity_id);
CREATE INDEX observations_node ON observations(evidence_node_id);
CREATE TABLE belief_revisions(
    id TEXT PRIMARY KEY,commit_id TEXT NOT NULL REFERENCES commits ON DELETE CASCADE,
    holder_entity_id TEXT NOT NULL REFERENCES entities ON DELETE CASCADE,claim_id TEXT NOT NULL REFERENCES claims(id) ON DELETE CASCADE,
    about_entity_id TEXT REFERENCES entities ON DELETE CASCADE,
    action TEXT NOT NULL CHECK(action IN ('revise','forget')),
    attitude TEXT NOT NULL CHECK(attitude IN ('accepts','doubts','rejects','unknown')),
    believed_value TEXT,sequence INTEGER NOT NULL);
CREATE INDEX beliefs_about ON belief_revisions(about_entity_id);
CREATE INDEX beliefs_holder ON belief_revisions(holder_entity_id,claim_id);
CREATE INDEX beliefs_commit ON belief_revisions(commit_id);
CREATE INDEX beliefs_claim ON belief_revisions(claim_id);
CREATE TABLE evidence(
    id TEXT PRIMARY KEY,target_kind TEXT NOT NULL,target_id TEXT NOT NULL,node_id TEXT NOT NULL REFERENCES story_nodes(id) ON DELETE CASCADE,
    start_char INTEGER NOT NULL,end_char INTEGER NOT NULL,quote TEXT NOT NULL,CHECK(start_char>=0 AND end_char>=start_char));
CREATE INDEX evidence_target ON evidence(target_kind,target_id);
CREATE TABLE threads(
    id TEXT NOT NULL,session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE,commit_id TEXT NOT NULL REFERENCES commits ON DELETE CASCADE,
    kind TEXT NOT NULL,title TEXT NOT NULL,summary TEXT NOT NULL,owner_entity_id TEXT REFERENCES entities ON DELETE SET NULL,
    involved_entity_ids TEXT NOT NULL DEFAULT '[]',status TEXT NOT NULL,due_world_time INTEGER,evidence_claim_ids TEXT NOT NULL DEFAULT '[]',
    visibility TEXT NOT NULL, trigger_condition TEXT NOT NULL,
    clock_kind TEXT NOT NULL DEFAULT 'objective_deadline', pressure INTEGER NOT NULL DEFAULT 0,
    pressure_max INTEGER NOT NULL DEFAULT 4, PRIMARY KEY(id,commit_id));
CREATE INDEX threads_owner ON threads(owner_entity_id);
CREATE INDEX threads_commit ON threads(commit_id);
CREATE INDEX threads_session ON threads(session_id,status);
CREATE INDEX evidence_node ON evidence(node_id);
CREATE INDEX claims_session ON claims(session_id);
CREATE INDEX refs_head ON refs(head_commit_id);
CREATE TABLE assets(id TEXT PRIMARY KEY,mime_type TEXT NOT NULL,bytes BLOB NOT NULL,cache INTEGER NOT NULL,created_at INTEGER NOT NULL);
CREATE TABLE annotations(
    id TEXT PRIMARY KEY,session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE,node_id TEXT NOT NULL REFERENCES story_nodes(id) ON DELETE CASCADE,
    kind TEXT NOT NULL,start_char INTEGER NOT NULL,end_char INTEGER NOT NULL,quote TEXT NOT NULL,status TEXT NOT NULL,
    meta_json TEXT NOT NULL,updated_at INTEGER NOT NULL,selection_updated_at INTEGER NOT NULL DEFAULT 0,CHECK(start_char>=0 AND end_char>=start_char));
CREATE INDEX annotations_node ON annotations(node_id,start_char);
CREATE TABLE media(
    id TEXT PRIMARY KEY,annotation_id TEXT NOT NULL REFERENCES annotations ON DELETE CASCADE,
    asset_id TEXT NOT NULL REFERENCES assets,parent_media_id TEXT REFERENCES media ON DELETE SET NULL,kind TEXT NOT NULL,
    prompt_json TEXT NOT NULL,provider_name TEXT NOT NULL,seed INTEGER,is_selected INTEGER NOT NULL DEFAULT 0,
    is_favorite INTEGER NOT NULL DEFAULT 0,nsfw_hint INTEGER NOT NULL DEFAULT 0,created_at INTEGER NOT NULL,updated_at INTEGER NOT NULL);
CREATE INDEX media_annotation ON media(annotation_id,created_at);
CREATE INDEX media_asset ON media(asset_id);
CREATE UNIQUE INDEX media_selected ON media(annotation_id) WHERE is_selected=1;
CREATE INDEX media_audio_cache ON media((prompt_json->>'cacheKey')) WHERE kind='audio';
-- Include soft-deleted rows until purge. session_id attributes media and draft references to their story.
CREATE VIEW asset_usage(asset_id,kind,id,name,session_id) AS
 SELECT asset_id,CASE m.kind WHEN 'image' THEN 'illustration' ELSE 'audio' END,m.id,s.title,s.id
 FROM media m JOIN annotations a ON a.id=m.annotation_id JOIN sessions s ON s.id=a.session_id
 UNION ALL SELECT appearance->>'avatarAssetId','avatar',id,name,NULL FROM characters
 UNION ALL SELECT appearance->>'referenceAssetId','reference',id,name,NULL FROM characters
 UNION ALL SELECT j.atom,'change_log',l.id,l.summary,NULL FROM change_logs l,json_tree(l.before_json) j
    WHERE (j.key GLOB '*AssetId' OR j.key='assetId') AND j.type='text'
 UNION ALL SELECT DISTINCT j.atom,'change_log',l.id,l.summary,NULL FROM change_logs l,json_tree(l.related_json) j
    WHERE (j.key GLOB '*AssetId' OR j.key='assetId') AND j.type='text'
 UNION ALL SELECT j.atom,'plugin_kv',k.plugin_id,k.key,NULL FROM plugin_kv k,json_tree(k.value_json) j
    WHERE (j.key GLOB '*AssetId' OR j.key='assetId') AND j.type='text'
 -- Session KV uses empty text for deletion tombstones.
 UNION ALL SELECT j.atom,'commit_plugin_kv',k.plugin_id,k.key,c.session_id
    FROM commit_plugin_kv k JOIN commits c ON c.id=k.commit_id,
         json_tree(CASE WHEN json_valid(k.value_json) THEN k.value_json END) j
    WHERE (j.key GLOB '*AssetId' OR j.key='assetId') AND j.type='text'
 UNION ALL SELECT j.atom,'scenario',s.id,s.title,NULL FROM scenarios s,json_tree(s.data) j
    WHERE (j.key GLOB '*AssetId' OR j.key='assetId') AND j.type='text'
 UNION ALL SELECT j.atom,'session',s.id,s.title,s.id FROM sessions s,json_tree(s.data) j
    WHERE (j.key GLOB '*AssetId' OR j.key='assetId') AND j.type='text'
 UNION ALL SELECT j.atom,'session',s.id,s.title,s.id FROM refs r JOIN sessions s ON s.id=r.session_id,json_tree(r.player_json) j
    WHERE r.id<>s.active_branch_ref_id AND j.key GLOB '*AssetId' AND j.type='text'
 UNION ALL SELECT j.atom,'player_profile',p.id,p.name,NULL FROM player_profiles p,json_each(p.data) j
    WHERE (j.key GLOB '*AssetId' OR j.key='assetId') AND j.type='text'
 UNION ALL SELECT j.value,'extension',p.id,p.data->>'name',NULL FROM providers p,json_each(p.data,'$.assetIds') j WHERE p.kind='extension'
 UNION ALL SELECT j.atom,'change_log',l.id,l.summary,NULL FROM change_logs l,json_tree(l.before_json) j
    WHERE j.path IN ('$.assetIds','$.extension.assetIds') AND j.type='text'
 UNION ALL SELECT data->>'coverAssetId','profile_cover',id,data->>'name',NULL FROM providers WHERE kind='image'
 UNION ALL SELECT j.value->>'assetId','draft_reference',a.id,a.quote,a.session_id FROM annotations a,json_each(a.meta_json,'$.references') j WHERE a.kind='illustration'
 UNION ALL SELECT j.value->>'assetId','image_reference',m.id,m.provider_name,a.session_id FROM media m JOIN annotations a ON a.id=m.annotation_id,json_each(m.prompt_json,'$.references') j WHERE m.kind='image'
 UNION ALL SELECT m.prompt_json->>'maskAssetId','mask',m.id,m.provider_name,a.session_id FROM media m JOIN annotations a ON a.id=m.annotation_id WHERE m.kind='image';

CREATE VIRTUAL TABLE story_fts USING fts5(id UNINDEXED,terms);
CREATE VIRTUAL TABLE cog_fts USING fts5(id UNINDEXED,terms);
CREATE TABLE vectors(claim_id TEXT NOT NULL REFERENCES claims(id) ON DELETE CASCADE,model TEXT NOT NULL,
    dimensions INTEGER NOT NULL,embedding BLOB NOT NULL,PRIMARY KEY(claim_id,model));
CREATE TRIGGER story_cleanup AFTER DELETE ON story_nodes BEGIN DELETE FROM story_fts WHERE rowid=old.fts_id; END;
CREATE TRIGGER claim_cleanup AFTER DELETE ON claims BEGIN DELETE FROM cog_fts WHERE rowid=old.fts_id; END;
