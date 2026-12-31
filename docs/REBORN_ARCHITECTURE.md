# Velaria 新生架构总纲

Rust 内核通过本机 API v1 向 Flutter 客户端提供叙事、存储、模型和扩展能力。Linux、Windows 和 Android 共用同一套领域模型。

## 1. 核心对象与边界

- **世界（World）** 用 ChronoWeave 认知图谱记录实体、事实、角色认知、数值轨道和局势时钟。严格视角只召回公开内容和角色已获知的信息。转述、推断与态度分开记录。
- **故事（Story）** 用 Commit DAG 保存历史。每个正文节点只有一份正文，分支与书签共享不可变前缀。编辑、重生成和续写保留历史边界，不在原楼拼接或存放多个变体。流式增量仅在内存短暂保留。
- **舞台（Stage）** 提供经典阅读与单机沉浸视图。插画和朗读附着于正文，游戏卡通过宿主桥访问局内投影。自定义界面不直接操作宿主 UI。

只支持当前数据库和包格式，不导入 SillyTavern 角色卡或世界书。角色模板只描述演员，玩法与界面归剧本。认知与召回由结构化数据驱动，不使用关键词世界书、可写宏、用户正则清洗表或固定比例的记忆分区。

安全模式默认开启。扩展按需启用，宿主保留授权与操作确认。内核不提供自主接管应用的代理、多智能体工作流、群聊轮询、远程多人服务或独立游戏引擎与 IDE。

## 2. 数据与运行时（Schema v9，API v1）

### 2.1 数据模型

- **自包含剧本（`scenarios` / `.vela`）**。剧本按 `workId` 和 `version` 标识，携带开场白、演员、世界、轨道、界面、风格、技艺和可选玩家预设。导入和原地升级只更新书架。开局冻结剧本快照，已有存档独立于后续模板修改。临时试演使用 `sandbox` 会话。
- **轻量玩家身份（`player_profiles`）**：
  - 极简玩家马甲（`name`、`note`、可选 `appearance`、头像/参考图、`is_default`；无开幕白、无声线、无玩法轨道）；开局支持 3 种身份模式（采用剧本预设 / 保留剧本背景+换用我的姓名外貌 / 完全使用我的身份），并支持局内切换。
- **个人素材库（Copy-on-Use，只存用户自建或主动收藏的可复用素材）**：
  - `characters`：纯演员模板（`name`、`aliases`、单一 Markdown `profile`、单一 `appearance` + 常服三态 + 头像/参考图、`voice` 默认声线与情绪覆盖）
  - `worlds`：纯活态世界蓝本（`name`、`premise`、`calendar`、`seed_entities`、`seed_facts`、`seed_threads`）
  - `narrative_styles`：两层模块化叙事风格（基础 `instructions` + 开放互斥单选控制轴 `axes: Vec<StyleAxis>` + 有序可开关固定模块 `blocks: Vec<StyleBlock>`，1 套大一统内置预设：7 个内置控制轴 + 14 块可开关组件、默认启用 6 块，支持顶部正文与 ≤160 字尾部近因短锚双轨）
  - `skills`：极简按需 Agent Skill（全局个人技艺 + 剧本作用域内置技艺，平时仅挂目录摘要，按需 `read_skill` 读取）
- **故事与历史（Git 式 Commit DAG）**：
  - `sessions`（舞台入口、`active_branch_ref_id`、`scenario_id` + 局内静态快照、玩家身份与覆盖模式、`style_id`、`epistemic_mode: Strict|Omniscient`、`enable_agent_tools`、`enable_director`、`director_mode`、`director_preview`、`director_notes`、`avoidance_anchors`、`sandbox`）
  - `commits`（不可变父链、`depth`、`world_time_json`、`kind`、`chronicle_json`、`director_json`；支持非破坏式带指导重生成与 CoW 节点编辑）
  - `story_nodes`（单正文 `content`、独立 `thinking`、`role`、`speaker_entity_id`、`speaker_name`、`meta_json` 含导演场记/工具轨迹/骰子记录/已结算轨道/建议行动芯片/透明 `finish_reason`）
  - 末楼回复候选由 `ListReplyVariants` 按创建时间与提交 ID 升序列出，`activeIndex` 从 0 起算。当前正文之后的认知修订不影响末楼识别。`SelectReplyVariant` 只移动活动分支到目标回复提交，恢复该提交内的史官、导演和剧本 KV 状态，跳过其后的手动修订。编辑替换或显式删除的回复在本分支隐藏，共享历史保留。
  - `refs`（统一分支 `Branch` 与命名书签 `Bookmark`，分叉与读档均 O(1) 共享不可变前缀）
- **动态世界与认知（ChronoWeave）**：
  - `entities`（局内人物/地点/物品/势力，含完整玩家实体描述）
  - `claims`（世界事实/事件/类型化状态与数值轨道槽位，含 `Bool`/`Enum`、`max_step` 单轮限幅、`inject_in_prompt` 开关、`confirmed` 用户事实锁，支持分支自动回滚）
  - `knowledge`（谁通过 `Witnessed|Heard|Told|Inferred` 获知哪条 `claim_id`，含 `source_entity_id` 与确定性转述断链校验 `relay_broken`、态度 `Accepts|Doubts|Rejects|Unknown`——坚守「听见 ≠ 相信」，支持有界二阶 `about_entity_id`）
  - `evidence`（精确 `node_id + start_char + end_char + quote` 证据锚点）
  - `threads`（统一伏笔/任务/目标/离场局势，原生双类时钟 `objective_deadline` 客观期限钟 / `event_pressure` 事件压力钟、触发条件、逐条白名单 `evidence_claim_ids` 支持精确回退）
- **多媒体（SceneWeave）**：
  - `assets`（内容寻址去重二进制库，图片/音频/微前端包，由 `asset_usage` 视图统一护航安全 GC，含 30 天轻回收站引用保护与 Top-N 空间诊断）
  - `annotations`（正文选区锚点 `node_id + start_char + end_char + quote`，支持 `exact → context → fuzzy` 柔顺重锚）
  - `media`（插画/音频多候选、父子血缘 `parent_media_id`、提示词与 Seed 快照、收藏、NSFW 提示；NAI V5/V4.5 参考图采用 1px 边缘拉伸填边标准化；5 家 TTS 与品牌语音导演双轨 `spokenText / expressiveText`）
- **配置与开放扩展**：`providers`（2026 LLM 全协议含 Anthropic 缓存断点守卫/Responses/Gemini 思考与签名/多工具原生调用及开放 `extraHeaders / extraBodyJson` / Embedding / Rerank / 生图连接・模型方案・8 套内置写词预设・画风预设 / 5 家 TTS / STT / 搜索源 / MCP Server / `ExtensionPack` 本地 HTML 扩展包 / `LifecycleHook` 本地脚本钩子）、`secret_refs`（永不对外明文暴露）、`app_settings`（默认 `safe_mode = true`）、OS 独占 `<db>.lock`、中文 FTS5 与 RRF+filter-first 异步补齐向量索引。

#### 模型预设与路由

Schema v9 拒绝旧版本数据库。`LlmProfile.isDefault` 只标记默认正文 AI，全库至多一个。未指定预设时，正文按默认标记、更新时间降序、ID 升序选取。显式 ID 缺失报 `model.missing`。显式 `maxOutputTokens` 优先，否则正文上限 16,384，辅助上限 8,192，均限制在上下文窗口的一半以内，至少为 1。

`AppSettings.modelBindings` 将槽位映射到预设 ID，最多 128 项，空白值清除绑定。允许预设稍后同步。绑定随应用设置参与 LAN 同步，`safeMode` 只保留在本机。删除预设时同步清理引用。

- 自动史官 `historian`、片场导演 `director`、语义向量 `embedding`、交叉精排 `rerank` 各自要求开关开启且绑定有效。`historian`、`embedding`、`rerank` 缺少绑定时跳过对应调用。`director` 缺少有效绑定或正式生成时调用失败，均回落到本地规则预装，显式预审时调用失败则返回原始错误，供玩家重试或跳过预审。
- 手动推进线索与历史补抽复用史官槽位。插图写词 `prompt_writer`、语音导演 `voice_director`、创作辅助 `assistant` 优先使用显式参数，没有有效绑定时回落默认正文 AI。
- 插件通过 `modelSlots` 声明 `plugin:<pluginId>:<slotId>`，调用与生命周期见 [插件手册](PLUGIN_SDK.md#模型槽位)。

### 2.2 片场导演与后台史官

导演和史官默认关闭，启用时同时检查应用与会话设置。

- **开拍前**，本地规则预装技艺，按视角整理轨道、到期线索和避雷便签。绑定导演模型后可预演检索、骰点和轨道变更，最多两轮工具调用。导演台本放入 `<scene_context>`，正文成功时一并提交骰点和轨道。导演关闭时，正文可直接调用已启用的内置工具和 MCP。
- **预审**允许玩家先查看、修改或重抽台本，预演不写 SQLite。每局只保留最新一份预审，发送时校验有效性。
- **幕后**提供纯场记、微澜、变奏和命轨四档模式。除纯场记外，系统可在后台结合期限、压力时钟和灵感种子准备事件切口，按开端、核心、深化、收束推进事件弧。导演耳麦返回私下答复与提案，玩家决定是否采用 1–4 拍的安排。即时情境投掷只读。
- **史官**在正文提交后异步提取实体、事实、认知和线索进展。按 `(subjectEntityId, key)` 跳过本轮已结算的轨道，取消或过时结果不落库。支持手动推进离场局势和补抽历史楼层。

### 2.3 游戏卡与舞台

`.vela` 采用 `velaria-scenario-v2` ZIP 格式。`manifest.json` 记录按内容去重的资产，`scenario.json` 引用界面、数据和脚本。开局后，宿主按会话快照解析这些引用。

- **界面**。`Scenario.stageMode` 默认为 `inline`，`immersive` 让 `ui.html` 接管单机全舞台。无界面或安全模式开启时使用经典阅读。启用自定义界面后隐藏原生 Tracker 条，状态快照仍提供轨道数据。内联、抽屉与沉浸视图共用一个可见剧本页面。`window.Velaria.requestExpand(tab?)` 请求展开或向已展开页面发送导航事件。
- **剧情**。`window.Velaria.story` 独立于世界状态桥。宿主按当前分支分页提供正文和附注，用 `onChange` 更新快照，用 `onStream` 推送 `reset`、`delta`、`end`。发送、停止、重生成和切换视图均由宿主执行。插件面板和只读预览不接入剧情桥。
- **数据与脚本**。`dataAssets` 引用 `data/*.json` 只读数据，`scripts` 引用 `hooks/*.js`。剧本 Hook 在 Boa 沙箱内执行，与界面共享随分支回滚的剧本 KV，无全局 KV、HTTP 或模型调用权限。
- **结算**。`CommitScenarioState` 在同一事务写入认知补丁与剧本 KV，不新增正文或调用模型。`SendMessage.scenarioKvPatch` 和 `prePatch` 随玩家楼原子提交，模型回复独立提交。`skipReply` 可跳过回复。
- **媒体**。`Scenario.mediaOrigins` 最多声明 4 个公网 HTTPS 前缀。`window.Velaria.remoteAssetUrl(relPath)` 映射到本次挂载的 `/remote/<mountNonce>/` 同源代理。宿主按顺序尝试来源，校验路径、目标、大小与内容。独立磁盘缓存不进入 SQLite、备份或同步。安全模式停用远程媒体。

接口、包布局和限制见[剧本与插件开发手册](PLUGIN_SDK.md)。

### 2.4 模型、插件与数据交换

- **模型请求**。`LlmProfile` 支持 `extraHeaders`、`extraBodyJson` 与多模态消息。敏感鉴权头转存系统凭据库。系统指令和 `static_prefix` 保持稳定，本轮场景、导演台本和 `dynamic_tail` 放在末尾。95% KV Cache 复用是设计目标，命中率取决于请求内容和服务端缓存策略。
- **插件**。`.velaplugin` 采用 `velaria-plugin-v2`，聚合面板、Hook、快捷动作、模型槽位与资产。新组件默认停用，升级保留已有组件的开关。桌面开发目录仅存本机。HTTPS 更新须先预览并确认。
- **生命周期**。Hook 按 `(order, id)` 调度，涵盖导演预审、提示词组装、模型请求、流式增量、工具、回复、重试、快捷动作、错误与回退。插件内各阶段共享当轮 `hookState`，持久状态区分全局 `plugin_kv` 和随分支变化的 `commit_plugin_kv`。
- **分发与同步**。`story-cli` 支持剧本和插件的离线检查、打包与解包。本地和 WebDAV 使用单文件快照，包含密钥时必须加密。局域网同步通过一次性配对码与临时密钥建立端到端加密连接，按提交和资产差集传输，正文冲突保留分支。密钥、安全模式和试演局留在本机。详见 [Rust 内核说明](../crates/README.md)。

## 3. 客户端与三域导航

`VelaRailShell` 在宽屏使用可折叠侧栏，在窄屏使用底栏并适配安全区。

- **舞台**提供书页与气泡阅读、划词改写、原位插画、朗读和生成预审。幕后抽屉常驻世界与状态、分支与书签。导演席、记忆星图、召回透视、插画墙和扩展面板按需出现。
- **资源库**管理剧本、玩家身份和可复用的演员、世界、风格、技艺与媒体。剧本工作台分为大纲、结构化编辑和共创预览，临时试演独立运行。回收站保留 30 天，清理资产前检查引用。
- **设置**管理模型、媒体、叙事视角、外观、备份、存储、扩展与诊断。安全模式控制自定义 HTML、脚本、远程媒体、`requestUrl` 和本地 stdio MCP。开发日志使用 500 条内存缓冲区，崩溃记录写入 `last-crash.log`，诊断摘要按需生成。

人设、叙事指令和开场白仅支持只读称呼占位符 `{{user}}` 与 `{{char}}`，实例化时一次替换。阅读与工坊各提供明暗主题，阅读页可调字号、行高和行宽。
