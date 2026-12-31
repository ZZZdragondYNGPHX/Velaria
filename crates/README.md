# Velaria 原生叙事内核

Rust 工作区包含纯领域模型 `domain`、协议 `api`、SQLite 存储 `storage`、模型适配 `ai`、调度 `runtime`、命令行 `headless-cli` 和 Flutter 桥 `native-adapter`。设计依据见 [新生架构总纲](../docs/REBORN_ARCHITECTURE.md)。

## 运行与验证

从仓库根目录执行。所有构建和缓存使用同级工作区外的 VelariaBuild。

```sh
export VELARIA_BUILD="$(cd .. && pwd)/VelariaBuild"
export CARGO_TARGET_DIR="$VELARIA_BUILD/backend-target"
export CARGO_HOME="$VELARIA_BUILD/cargo" PUB_CACHE="$VELARIA_BUILD/pub-cache" TMPDIR="$VELARIA_BUILD/tmp"
bash scripts/rust/build-linux.sh --verify
cargo run --locked -p headless-cli -- "$VELARIA_BUILD/stage.sqlite"
```

CLI 从标准输入逐行读取 JSON，每个请求输出一行结果。查询示例为 `{"type":"query","query":{"type":"list_scenarios"}}`。模型生成异步返回，进程需保持运行并通过 `events` 等待结果。

对话模型通过 HTTP 接入 OpenAI 兼容服务、Anthropic、Gemini 或 Ollama。可将 Ollama 等独立服务部署在本机并使用回环地址。

## 离线剧本工程

`story-cli check` 接受自包含包或解包目录。加 `--json` 后输出 `{valid, errors, warnings, issues}`，其中两项计数为整数，每个问题含 `severity`、`path` 和 `message`。存在错误时退出码非零。三个命令只使用内存数据库。

```sh
story-cli check story.vela --json
story-cli unpack story.vela work
# 编辑 work/scenario.json、work/ui.html 或 work/assets/ 下的文件
story-cli check work --json
story-cli pack work -o updated.vela
story-cli check updated.vela --json
```

解包使用新目录或空目录。`manifest.json` 的 `assets` 数组保存 `{id, path, mimeType, byteSize}`，路径相对工程根目录。打包按文件内容重新计算 SHA-256，更新剧本资产引用并去重。无微前端的工程可直接新建 `ui.html`。

## 脚本与插件存储

安全模式默认开启，禁用全部生命周期 Hook 和插件存储读写。导入或恢复后需要重新启用 Hook。将 `transport` 设为 `script`，在 `script` 中提供同步 `function handle(event, api)`、函数表达式、对象表达式或 `module.exports`。结果须为 JSON 对象。以下示例适用于 `before_prompt_assemble`。

```js
function handle(event, api) {
    const visits = (api.commitKv.get("visits") ?? 0) + 1;
    api.commitKv.set("visits", visits);
    return { contributions: [
        { tier: "static_prefix", content: "保持书信体。" },
        { tier: "dynamic_tail", content: "已访问 " + visits + " 次。" }
    ] };
}
```

- 事件字段、当轮共享状态和自定义工具见[本地 Hook 契约](../sdk/README.md#请求扩展与本地-hook)与[插件开发手册](../docs/PLUGIN_SDK.md)。`before_prompt_assemble` 收到 `sessionId`、`provider`、`model` 和 `turnDepth`。贡献按 `(order, id)` 排序，`tier` 也可写作 `cacheTier`。固定内容放入系统前缀，随回合变化的内容放在末尾的 `<scene_context>`，空间不足时先保留用户正文和导向。
- `before_llm_request` 可返回 `messages` 或 `{abort: true, reason}`，`after_llm_reply` 可返回 `{content}`。`on_error` 仅通知非取消错误，携带 `sessionId` 和 `error.code`。`on_rewind` 携带 `sessionId`、`branchRefId`、`headCommitId` 和触发命令名 `reason`。通知异步执行，返回 `{}` 即可。
- `api.kv` 为插件全局存储，`api.commitKv` 为提交状态，均提供 `get(key)`、`set(key, value)` 和 `delete(key)`，单值上限 256 KiB。生成中从待回复的父提交读取，成功完成时随新回复写入。取消、失败和流式中断会丢弃待提交状态。通知写入前复核分支与提交，目标变化时跳过提交状态写入。通知和带 `sessionId` 的 KV 命令遇到已同步、已存书签或其他分支共享的提交时，先追加一个无正文提交。`list_plugin_kv` 返回键值对象，`get_plugin_kv` 在键缺失时返回 `null`。
- 脚本通过受限的 `api.http.request` 发起网络请求（回环地址始终直连，外部目标遵循标准环境变量代理，始终禁用云元数据地址与重定向），无法直接访问文件、命令、环境变量或密钥。非流式脚本按会话隔离复用已编译 Boa Worker，切分支/删楼/变更时自动失效。脚本源码和常规输出各限 2 MiB，默认超时 2 秒，最长 5 秒。循环、调用深度和单个二进制缓冲区有限制；脱敏后的 JS 异常详情仅写入实时开发者日志，不落入崩溃文件或诊断快照。进程内 JS 引擎没有独立的总堆内存配额，只启用可信脚本。

## 资源撤销

`list_change_logs` 按新到旧列出最近 100 条素材、剧本、玩家身份、模型及同步写入记录，可传 `limit`。切换默认玩家和模型时，撤销会同时校验并恢复被取消默认的记录。`undo_change_log` 接受 `id`，撤销新建会将支持回收的资源移入回收站，服务配置则直接删除。目标与写入后的快照不一致时返回 `undo.conflict`，显式传 `force: true` 可覆盖后续修改。成功撤销会移除该条记录。快照仍需使用的旧资产受 GC 保护，彻底删除资源时同步清除相关快照。

## 存储与运行边界

- 只接收新库和数据库版本为 9 的 Velaria 库。新库首次打开时导入唯一内置剧本《重生高中之我的大脑有AI》和默认风格「通用叙事」，同时写入 NovelAI 官方连接、NAI V5 默认方案、8 套写词预设与 4 套画风。使用生图前请配置连接密钥。角色、世界、玩家身份和技艺的个人库初始为空。世界种子在建局时写入根提交。每局为种子线索分配新 ID，忽略模板中无法关联的证据引用。
- 每个分支或书签指向一个提交。分叉、存书签和从书签另开分支都只写引用。编辑从原节点的父提交写入新正文，删除将分支头回退至目标的父提交。需要直接重返原走向时，先建书签。
- 重刷以末楼的父提交作为生成起点。只有新回复成功提交才移动分支头，网络错误或取消保持原走向。普通生成取消时保留已接收的可见正文。
- 召回先沿当前分支投影视角，再以中文全文检索、实体、时间、线索和轨道参与同一窗口的字符预算。严格视角使用公开信息和该角色直接获知的事实，保留其认知途径和态度。推理不进入正文检索。
- 内置工具、自动抽取和片场导演默认关闭。每项功能都需应用和会话同时开启。应用的 `enableAgentTools`、`enableHistorian`、`enableDirector` 分别对应会话的 `enableAgentTools`、`autoExtractMemory`、`enableDirector`。建局时各项优先采用显式参数，省略时只要应用或剧本有一方开启，会话就会开启该项。
- 开启导演后，本地规则预装至多三份技艺。配置 `director` 模型后，导演按当前视角准备台本，开启工具时最多调用两轮。正文只接收动态场景信息和插件显式提供的工具。关闭导演后，正文可直接调用最多三轮工具。已启用的 stdio MCP 服务按本机进程权限运行。
- 导演模式为 `director`（默认变奏）、`stagehand`（纯场记）、`gentle`（微澜，禁危机）和 `arc`（命轨）。除纯场记外，正文成功结算后在史官之后按需异步编剧，落库发布 `director_backstage_updated`。用 `director_state` 查询当前分支的切口、事件弧、轻轨道与可见时钟。客观期限按局内时间推进，距到期 60 分钟内就绪。事件压力每次最多加 1，满格就绪。
- `confer_director` 和 `roll_instant_cue` 只读，使用导演模型。用 `apply_directed_track` 采纳 1 至 4 拍的方案或传 `track: null` 清除。用 `update_director_arc` 传 `activateCueId`、`customCue` 或 `abandonActiveArc: true` 三者之一。手动变更使预审失效，后台补充切口保留预审。共享提交的变更通过追加无正文提交隔离。
- `preview_director` 只读预演，每局暂存最新一份。发送、续写或重刷时传回 `directorPreviewId`，可附 `directorBriefOverride`。过期返回 `director.preview_stale`，放弃使用 `discard_director_preview`。正文成功后，骰点与轨道和正文一同提交。
- `commit_cognition` 在当前分支追加认知提交，`advanceMinutes` 以局内分钟推进时钟。撤回与遗忘只影响所在分支的后续投影，历史提交和其他分支保留。从回收站彻底删除会话时，才会一并清除故事数据。
- 自动抽取依赖 `historian` 绑定，跳过本轮已结算的主体与轨道键组合。书签和其他分支引用的历史节点跳过迟到的抽取结果。插件可将行动建议写入 `NodeMeta.suggestions`。
- 流式事件只在本进程的短时内存缓冲区内重放。超出范围时重新查询正文和状态。关闭连接不会撤销已开始的生成。
- 正式开局使用 `scenarioId`，快速单聊使用 `protagonistCharacterId`，试演使用 `inlineScenario` 和 `sandbox: true`。剧本、玩家和风格在开局时复制到会话，后续模板改动不会影响存档。试演删除后直接清除，其他会话、剧本与个人素材进入回收站，打开数据库时清理已删除超过 30 天的记录。编辑正文在新节点重锚，无法唯一定位时保留标注和候选并标为 `detached`。
- `asset_usage` 统一列出剧本、玩家身份、会话快照、个人素材、模型方案封面、微前端包、插件 `plugin_kv` / `commit_plugin_kv` 中以 `*AssetId` / `assetId` 命名的文本引用、插画与语音、草稿和渲染输入的引用，覆盖尚未清空的回收站。删除候选只移除媒体记录。清缓存和 GC 都核对持久引用与渲染中的输入，GC 还会删除未绑定的上传文件。占用统计以 SQLite 页和去重后的二进制长度为准，回收空间可由 SQLite 复用。
- `.vela` 和 `.velaplugin` 使用标准 ZIP，布局与限制见[开发手册](../docs/PLUGIN_SDK.md)。包预览只读清单，导入在单个事务中校验资产并写库。剧本按 `workId` 匹配最近修改的未删除版本，预览与升级使用同一规则。内置技艺仅在本局生效，角色不携带本机 TTS 配置引用。

## 局域网同步

接收端调用 `start_lan_sync_host` 后可用 `get_lan_sync_status` 查看地址、端口和 6 位配对码。配对码 120 秒有效，成功一次或连续失败三次即失效。`stop_lan_sync_host` 停止接收。UDP 47836 发现响应只包含设备名和 TCP 端口。广播不可用时，可直接输入可达的 `host:port`。

连接端调用 `run_lan_sync`，方向为 `bidirectional`、`pull` 或 `push`，默认双向。两端交换随机数承诺与明文随机数，用 Argon2id 派生主密钥，结合临时 X25519 共享值做双向确认和分方向密钥派生。握手后的帧使用 XChaCha20-Poly1305 认证加密，单帧最多 8 MiB，单个清单或元数据包最多 128 MiB，单资产最多 64 MiB。

- 同步按提交 ID 和资产 SHA-256 补齐缺项。分支头和玩家身份独立合并，显式回退按分支版本生效。正文分叉和双方独立修改的不同身份保留在 `sync-<peer>-<timestamp>`。已同步历史使用写时复制。
- 资源、服务配置、外观、回收站状态、标注和媒体按更新时间合并。每个标注独立同步选中候选。删除书签、删除服务配置和清空回收站时记录删除时间，防止旧副本复活。导入的扩展、Hook 和 stdio MCP 均停用。密钥库、密钥引用、模型自定义请求头与顶层附加请求体、安全模式、全局插件 KV 和试演独占内容留在本机。
- 本机合并事务提交后立即发布 `synced`，后续断连仍可刷新本机数据。连接端返回摘要，接收端通过 `lan_sync_finished` 通知结果。两端分别提交，已校验的资产逐个入库。中断后可重新配对补齐差集，未引用的资产可由安全清理回收。

## 本地与 WebDAV 快照

普通快照保存独立的 SQLite 文件。提供非空口令后生成 `VELAENC1` 加密包，`includeSecrets=true` 必须提供口令。密钥范围为本库通过 `set_secret` 登记或由服务配置引用的所有密钥，读取失败会中止备份。口令不保存。WebDAV 使用 `webdav` 服务配置与系统凭据库，仅手动操作单文件，远端使用 `.velaria.db` 和 `.velaria.enc` 后缀，上传与下载的单文件上限均为 2 GiB。

加密格式依次为 8 字节魔数、版本 1、16 字节随机盐、24 字节随机 nonce、附认证标签的密文。明文依次为 4 字节大端元数据长度、UTF-8 JSON 元数据和 SQLite 原始字节。Argon2id v1.3 以 64 MiB、3 轮、4 通道派生 32 字节密钥。XChaCha20-Poly1305 认证整个头部与快照内容。

启动本地或 WebDAV 恢复会取消进行中的生成、认知和媒体任务，即使恢复失败也不会自动重启这些任务。内核验证加密包、表结构、完整性与外键，再在当前库旁保留 `before-restore` 安全快照。密钥写入失败或 SQLite 原子复制失败时尝试回滚已修改的密钥。系统密钥库与数据库无法跨进程崩溃共同提交。加密和 WebDAV 快照在内存处理，大库需要预留额外内存。
