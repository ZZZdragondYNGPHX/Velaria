# 剧本与插件开发手册（SDK）

安全模式默认开启。请只为可信内容关闭安全模式，启用自定义界面和脚本。剧本脚本仅在所属会话中运行，插件可跨剧本使用。

## 一、自包含剧本包（`.vela`）

剧本包采用 `velaria-scenario-v2` 格式，完整携带剧本设定、演员、世界与日历、数值轨道、多开幕白、局内技艺、自定义 HTML 微前端与去重资产。公开样例见 [重生高中之我的大脑有AI.vela](../samples/重生高中之我的大脑有AI.vela)。

剧本和插件均使用 ZIP。压缩包与累计解压内容各限 300 MiB，最多 4096 个文件。单份 JSON 限 16 MiB，`ui.html` 限 4 MiB，单个脚本限 2 MiB，其他资产限 64 MiB。文件不能为空。`manifest.json` 的 `assets` 按原始字节的 SHA-256 去重，记录 `id`、`path`、`mimeType` 和 `byteSize`。

| 剧本文件 | 声明与用途 |
|---|---|
| `scenario.json` | 完整的 `Scenario`，含舞台模式、资产引用和可选媒体源 |
| `ui.html` | 可选界面入口，对应 `uiBundleAssetId` |
| `assets/<sha256>.<ext>` | 图片、音频等包内资产 |
| `data/*.json` | `dataAssets[]` 的 `name`、`dataAssetId` 指向只读数据 |
| `hooks/*.js` | `scripts[]` 声明 `id`、`name`、`event`、`order` 和 `scriptAssetId` |

新建工程可省略数据和脚本的资产 ID，使用 `data/items.json`（`name: "items"`）和 `hooks/0_loot.js`（`order: 0`、`id: "loot"`）等文件。解包后按清单路径编辑，重打包时自动更新引用。

剧本界面通过 `Velaria.data.list()` 和 `await Velaria.data.get(name)` 读取数据。Boa 沙箱中的剧本 Hook 使用同步的 `api.data.list()`、`api.data.get(name)` 和局内 `api.commitKv`。剧本脚本不能使用全局 `api.kv`、HTTP、模型调用或插件专用的 `on_quick_action`。

### `story-cli` 剧本工作流

```sh
story-cli check story.vela --json        # 0-Token 本地体检（含错误与告警定位）
story-cli unpack story.vela ./work       # 解包为可编辑的剧本工程
story-cli check ./work --json            # 编辑后直接校验源码目录
story-cli pack ./work -o dist/story.vela # 重算 SHA-256 并打回单文件包
```

用户导入时可选择另存副本或按 `workId` 原地升级；开局后剧本快照冻结到会话，不破坏已有存档。

---

## 二、开放插件包（`.velaplugin`）

单文件插件采用 `velaria-plugin-v2` 格式，聚合 **UI 扩展面板 + 生命周期 Hook + 内嵌资产 + 可选显式更新源**，导入后默认全部停用，由用户手动开启。简单 UI 扩展样例见 [extension-story-stats.json](../samples/extension-story-stats.json)。

### 目录布局与 `story-cli plugin` 工作流

```text
my-plugin/
├── manifest.json        # 清单（pluginId / name / version / extension / hooks / quickActions / modelSlots / updateUrl）
├── ui.html            # 可选 WebView 面板入口（支持 window.Velaria 桥）
├── hooks/             # 清单声明的 JS 脚本，文件名严格匹配 {order}_{id}.js
└── assets/            # 内嵌图片/图标等静态资产
```

```sh
story-cli plugin check ./my-plugin --json
story-cli plugin pack ./my-plugin -o dist/my-plugin.velaplugin
story-cli plugin unpack dist/my-plugin.velaplugin ./unpacked
```

打包时，脚本 Hook 的 `path` 指向 `hooks/<order>_<id>.js`。升级按组件 ID 保留启停状态，新组件保持停用。宿主对无凭据 HTTPS 更新请求设定 15 秒和 8 MiB 上限。检查通过后返回差异与一次性 `stagedToken`，由宿主确认应用或取消。同插件重新检查、退出或超过 10 分钟均会清理暂存文件。

桌面开发期可在 **设置 → 插件管理** 使用「本地目录重载」一键热刷修改后的插件目录，按组件保留既有启停态。

### 模型槽位

有界面和纯 Hook 插件都可在清单顶层声明 `modelSlots`。例如下列字段为插件 `notes` 增加一个由用户选配的模型。

```json
{
  "modelSlots": [
    {"id": "summary", "name": "摘要", "description": "整理本轮线索"}
  ]
}
```

每个插件最多 8 项。`id` 在插件内唯一，限 1–128 位 ASCII 字母、数字、点、下划线和连字符，首尾不能为点。去除首尾空白后，`name` 为 1–24 字，可选的 `description` 最多 80 字。升级时保持 `id` 稳定，移除槽位或卸载插件会清理对应绑定。

Hook 调用 `api.llm.complete({slot: "summary", prompt: text})`。宿主仅查询本插件声明的槽位，绑定键为 `plugin:notes:summary`。未声明会报错。未绑定、目标缺失或省略模型参数时使用默认正文 AI。也可单独指定 `profileId`，目标缺失时报错。`slot` 与 `profileId` 互斥。绑定、地址与密钥均由宿主管理，插件包只携带槽位声明。

### 舞台快捷动作

在 `manifest.json` 顶层声明 `quickActions`，每个插件最多 3 项。每项的 `id` 非空且包内唯一，`label` 为 1–20 字。插件启用且安全模式关闭时，动作出现在输入舱旁的闪电菜单。

```json
{"quickActions":[{"id":"clue","label":"查线索","kind":"run_action","payload":"最新"}]}
```

- `open_panel` 打开本插件面板，必须有 UI。`fill_draft` 追加草稿，`send_action` 直接发送，后两者需要非空 `payload`。生成中拒发，不排队。
- 声明 `run_action` 必须配套 `on_quick_action` 脚本 Hook。通过 `runPluginQuickAction(pluginId, actionId, sessionId: …)` 调用本插件已启用的 `on_quick_action` 脚本。输入含 `pluginId`、`actionId`、`payload` 和可选 `sessionId`。可返回 `{notice, fillDraft, sendAction, openPanel}`，前三项为字符串，末项为布尔值。多脚本按字段以后值为准，舞台依次提示、追加、发送、打开面板。切换会话后丢弃迟到结果。生成期间可读取局内状态、写全局 KV 或填入草稿，写入 `commitKv` 会被拒绝。
- 个人短语存于 `AppSettings.quickPhrases`，最多 16 项 `{id, label, text}`。点击只追加草稿，安全模式下仍可用。

---

## 三、全栈生命周期 Hook（纯 Rust 内嵌 JS）

所有内置 JS Hook 由进程内 `boa_engine` 同步执行（无需 Node/Python，Linux / Windows / Android 行为一致），按 `(order, id)` 顺序调度。导出 `function handle(event, api)` 并返回 JSON 对象。

| 事件 | 触发时机 | 典型能力 |
|---|---|---|
| `before_director` | 片场导演完成本地预装后、调用导演模型前 | 接收当前视角裁剪后的只读世界/幕后快照（含 `isPreview`），返回 `extraRules`、`extraNotes`、`preloadSkillIds`、`extraCues`（经危机门控与反白熊清洗）；预审期间禁止写 `kv` / `commitKv` |
| `after_director` | 导演产出 `DirectorBrief` 后、注入动态尾前 | 接收本轮台本、骰点与工具轨迹，返回 `briefPatch`、`appendNotes`、`cards`（正式成功落库才入 `NodeMeta.cards`，预审不落库、消费预审不重复执行） |
| `before_prompt_assemble` | 拼装提示词前 | 返回 `contributions`（稳定内容放入 `static_prefix`，本轮变化放入 `dynamic_tail`） |
| `before_llm_request` | 每轮（及多步工具循环）发包前 | 改写 `messages`（含多模态 `images`）、追加/覆写 `tools`、提供 `bodyPatch` 或 `{abort: true, reason}` |
| `before_http_body` | 厂商请求体序列化后、发网前 | 线级 JSON 适配与发包字节观测（接触不到密钥头与凭据库） |
| `on_stream_delta` | 每个流式增量与 `done: true` | 跨分片实时标签剥离、术语替换与零闪烁清洗（同一段复用 JS 上下文，每段续写都会初始化独立上下文，跨段状态放在 `event.hookState`。正常结束不再吐出已抑制尾段，仅异常/超时/断流时回填保底正文） |
| `on_tool_call` | 模型调用非内置/非 MCP 工具时 | 返回 `{handled: true, result, summary}`，零子进程实现跨端自定义 Agent 工具 |
| `after_llm_reply` | 回合正文落库前（含正文为空但存在思考内容时） | 最终正文清洗、空正文救援、结构化数据入 Commit-DAG KV 与运行指标归档（执行后仍为空正文才报 `generation.empty`） |
| `on_recoverable_error` | 模型调用发生可重试的 `provider.*` 错误，排除 HTTP 401/403（`provider.auth`） | 读取 `error`、`partialContent`、`attempt`，决定是否重试 |
| `on_quick_action` | 用户触发本插件的 `run_action` | 仅内置 JS，见舞台快捷动作 |
| `on_error` | 非取消错误发生后（异步只读） | 读取出错时的 `hookState` 与 `event.error.code` 记录诊断 |
| `on_rewind` | 删楼/回退/重刷切换分支后（异步） | 记录时间线回退事件（`commitKv` 已随分支自动对齐） |

### 工具、重试与楼层元数据

- `before_llm_request` 声明的插件工具独立于会话的 `enable_agent_tools` 开关。`on_tool_call` 读取 `toolName` 和 `arguments`，可返回 `{handled: true, finishTurn: true, content, thinking?, suggestions?, cards?}`，用非空正文结束工具循环，无需模型再答。
- `on_recoverable_error` 返回 `{retry: true, profileId?, delayMs?, bodyPatch?}` 可切换模型、延迟最多 5000 ms、修补请求体。`after_llm_reply` 可返回 `{retry: true, profileId?, guidance?}` 重写，或在正文非空时返回 `{continueTurn: true, prompt?}` 续写。首次 `attempt` 为 0，全轮重试与续写合计最多 2 次。重试发出 `reset_draft`，客户端清空临时正文、思考和工具状态，并根据 `pseudoStream` 更新本次请求的传输模式。续写追加到修订后的正文。续写请求失败或超出上下文窗口时保留已有正文，终止原因为 `length`。
- `after_director`、`after_llm_reply` 与终端工具均可提供附注 `cards`（每楼合计最多 8 张），`after_llm_reply` 与终端工具另可返回正文 `content`、思考 `thinking`、行动建议 `suggestions`（最多 6 条，每条 256 字）。建议与附注在正文成功落库时写入 `StoryNode.meta`。
- `PassageCard` 需要非空 `title`（64 字）与 `body`（4000 字），可选 `badge`（24 字）、`collapsed`（默认展开）与 `id`（缺失时自动生成）。宿主标记 `pluginId`，同一楼层内同一插件重复返回相同非空 `id` 会原位更新卡片。附注在插图后独立折叠，仅显示可复制的纯文本，不执行 HTML 或 JS，不进入模型历史、划词偏移、TTS 或插图定位。

### 插件 Hook 运行时 API

- **`hookState`（同插件全生命周期共享内存态）**：同 `pluginId` 下所有 Hook 共享当轮 `event.hookState`（上限 64 KiB，轮末销毁，不写 SQLite），跨阶段传递中间数据零落盘；试戏预审（`isPreview: true`）产生的 `hookState` 仅在该次预审内生效、不跨入后续正式发送；`on_error` 只读可见。
- **`api.kv` / `api.commitKv`**：按 `pluginId` 隔离的插件全局 KV 与随分支/书签自动回滚的 Commit-DAG KV（`get / set / delete`，单值上限 256 KiB）。试戏预审（`isPreview: true`）期间 `before_director` / `after_director` 禁止写入 `kv` 与 `commitKv` 以确保 SQLite 零写入。KV 中以 `*AssetId` 或 `assetId` 命名的文本资产 ID 自动纳入 `asset_usage` 视图，受 GC 保护并随非试演会话同步。
- **`api.llm.complete(opts)`** 由宿主独立代发，密钥不暴露给脚本。传 `prompt` 和可选 `system`，或传非空 `messages: [{role, content}]`（纯文本，角色为 `system/user/assistant`）。可选 `slot` 或 `profileId`，以及 `maxTokens`、`temperature`、`timeoutMs`（默认 120000，限制为 1000–300000）。同步返回 `{content, thinking, finishReason, model, usage}`，不提供流式输出，禁止在 `on_stream_delta` 中调用。单轮共享最多 3 次请求，不做隐式 HTTP 重试，遵循宿主取消与超时。显式传入的 `maxTokens` 和 `temperature` 优先于模型方案的 `extraBodyJson`。
- **`api.http.request(opts)`**：受限外部 HTTP 请求（`url / method / headers / body / timeoutMs`，禁用云元数据地址，自动脱敏响应鉴权头；回环地址强制直连，外部地址遵循环境变量 `HTTP_PROXY` / `HTTPS_PROXY` / `ALL_PROXY` / `NO_PROXY`），建议在 Hook 内设置严格超时预算并做降级。
- **Worker 复用与隔离**：非流式 JS Hook 按 `(hook.id, updatedAt, event, sessionId)` 在同一会话内复用已编译 Boa Worker，跨会话严格隔离，且在切分支/删楼/编辑/读档/重生成及插件变更时自动失效清理；运行时 JS 异常详情脱敏截断后仅记入实时开发者日志 `detail`，不进入崩溃日志或诊断快照。
- **`api.assets.list()`**：返回当前插件自有资产 ID 副本（无归属独立 Hook 返回 `[]`）。
- **多模态图像（`Message.images`）**：支持 `{mimeType, assetId}` 或 `{mimeType, base64}`（PNG / JPEG / WebP / GIF，单张 ≤ 8 MiB，整轮 ≤ 20 MiB），自动跨 OpenAI Chat/Responses、Anthropic、Gemini、Ollama 统一编码。

---

## 四、WebView 界面桥（`window.Velaria`）

三端均使用内嵌 WebView。Linux 动态加载可选的 `libwebkit2gtk-4.1.so.0`，Windows 使用 WebView2 Runtime，Android 使用系统 WebView。桌面缺少运行库时显示结构化预览，HTML 脚本不会执行。

桌面每个窗口只有一个原生槽位。普通弹窗暂时隐藏面板，关闭后恢复。隐藏期间新提交的舞台动作会收到拒绝回执，已受理的调用继续完成。其他面板接管槽位时会卸载原页面，返回时重新加载。舞台顶部卡可点「展开」进入大屏，窄屏从 HUD 打开。页面应在槽内自行滚动。

### 舞台模式与剧情桥

`Scenario.stageMode` 默认为 `inline`，自定义界面嵌在经典阅读页。`immersive` 让 `ui.html` 接管单机全舞台。缺少界面或开启安全模式时回到经典阅读。自定义界面启用时，宿主隐藏重复的原生 Tracker 状态条，轨道数据仍在 `Velaria.getState().trackers` 中。

`window.Velaria.story` 仅注入已连接会话的剧本舞台，插件和只读预览应先检查接口是否存在。

- `getState()` 返回当前分支最近 40 段 `passages`、`hasOlder`、生成状态和当前草稿 `streaming`。用 `await loadOlder(beforeId)` 从最早一段的 ID 向前再取至多 40 段。
- `onChange(fn)` 接收新快照，`onStream(fn)` 接收 `{type, text}`。遇到 `delta` 追加文本，`reset` 或 `end` 清空草稿。以快照为准刷新正文，避免重复拼接。两种订阅都返回取消函数。
- `send(text)`、`stop()`、`reroll()` 控制生成，`openBranches()`、`openBackstage()` 打开宿主面板。`setViewMode("classic" | "immersive")` 切换当前视图，运行时的 `classic` 对应经典阅读。这些动作均返回 Promise。

前台剧本页可用 `await window.Velaria.requestExpand(tab?)` 请求展开，结果为 `{ok, error?}`。可选的 `tab` 去除首尾空白后须为 1–64 个字符。新页面从 `Velaria.getState().initialTab` 取值，已展开或沉浸时监听 `velaria:navigate` 的 `event.detail.tab`。

### 局内状态与原子提交

`Velaria.state` 提供异步 `get`、`list`、`set`、`delete`，与剧本 Hook 的 `api.commitKv` 共享当前分支的状态。批量修改使用下列接口，`kvPatch` 可传键值对象或 `[{key, value}]`，显式传 `null` 删除键。

- `await Velaria.commitState({patch, kvPatch})` 对应 `CommitScenarioState`，在同一事务写入认知变更和剧本 KV，不追加正文，不调用模型，消耗零 Token。
- `await Velaria.commitAndSend({text, patch, kvPatch, outcomeBrief, skipReply})` 将非空行动、认知变更和 KV 一起写入玩家楼，分别对应 `SendMessage.content`、`prePatch` 和 `SendMessage.scenarioKvPatch`。可选的 `outcomeBrief` 提供结算摘要，`skipReply: true` 仅写玩家楼。模型回复另行生成。

### 状态与动作

- `Velaria.getState()` 返回当前快照，`Velaria.onStateChange(fn)` 订阅更新并返回取消函数。即使剧本没有 HTML，舞台上的 `stage_panel` 也会收到 `time`、`trackers`、`entities`、`threads` 和 `suggestions`。正文逐字生成时，相同快照不会反复推送。主题通过 `Velaria.theme` 读取。
- `Velaria.fillDraft(text)` 将非空字符串换行追加到舞台输入舱，保留已有草稿，由玩家确认发送。
  仅前台互动卡和已启用的舞台扩展可用，隐藏面板与只读预览不能填写。
- `Velaria.sendAction(text)` 仍同步返回投递结果。有效文本返回布尔值，空白或非字符串返回 `undefined`，页面限流返回 `{ok: false, error}`。间隔至少 1.2 秒，10 秒内最多 5 次。
- 可监听 `velaria:action` 获取宿主回执。受理表示已交给舞台，生成结果另行更新。预览、无活跃会话、生成中、切换会话或冷却时会说明拒绝原因。

```js
window.addEventListener('velaria:action', ({ detail: { text, ok, error } }) => {
  document.querySelector('#status').textContent = ok ? '已发送 ' + text : error;
});
```

### 同源图片

在工作台「界面贴图资产」上传图片并设置唯一逻辑名（1–64 个字符）。`Scenario.uiAssets` 是 `{name, imageAssetId}` 数组，`Velaria.getState().assets` 按名称映射到图片 ID。实时预览可直接使用未保存的贴图，编辑停顿 350 毫秒后刷新。解包后按 `manifest.json` 替换图片，重打包会更新 ID。

```html
<canvas id="map"></canvas>
<script>
  const image = new Image();
  image.onload = () => {
    const canvas = document.getElementById('map');
    canvas.width = image.width;
    canvas.height = image.height;
    canvas.getContext('2d').drawImage(image, 0, 0);
    const png = canvas.toDataURL();
  };
  image.src = Velaria.assetUrl(Velaria.getState().assets.map_bg);
</script>
```

`Velaria.assetUrl(id)` 生成本次挂载的同源地址。三端宿主都按白名单读取 SQLite 图片（含禁用脚本和外部资源的 SVG），`drawImage` 不污染画布，可用 `getImageData` 和 `toDataURL`。请持久化逻辑名或 ID。生成地址不会授予读取权限，未授权图片加载失败。

- 剧本可读取清单贴图、封面、演员及预设玩家的头像与参考图，以及当前会话的玩家头像和插画。
- 插件面板独立授权，通过 `Velaria.getState().assetIds[0]` 或 `assets[0]` 取得首个包内 ID。当前面板通过 `upload_asset` 成功上传的图片可立即使用。跨挂载复用时，用 `await Velaria.kv.set('icon', {imageAssetId: id})` 保存引用。仅本插件全局或当前会话 KV 值中的 `assetId`、`*AssetId` 字段作为引用。面板不能通过写入任意哈希取得权限。

### 远程媒体

`Scenario.mediaOrigins` 按优先级声明最多 4 个公网 HTTPS 前缀，不含凭据、查询串或片段。开局后按会话快照解析。安全模式关闭且已声明媒体源时，剧本页可用 `window.Velaria.remoteAssetUrl(relPath)` 生成本次挂载的同源代理地址 `/remote/<mountNonce>/<编码后的相对路径>`。接口不可用或初步校验失败时返回 `null`，加载失败时应保留本地占位图。

传入未编码的相对路径，如 `portraits/林.png`，最长 256 字符，不能含 `..`、百分号、冒号、反斜杠、查询串或片段。宿主校验目标和内容，支持 PNG、JPEG、WebP、GIF、AVIF、M4A、MP3、OGG、WAV、FLAC 和 JSON，单文件最多 16 MiB。独立磁盘缓存超过 512 MiB 时按修改时间清理至约 384 MiB，不进入剧本包、备份或同步。请只保存相对路径。

### 插件专用接口

- `Velaria.kv.get(key, sessionId?)`、`set(key, value, sessionId?)`、`delete(key, sessionId?)`、`list(sessionId?)` 与后端 JS Hook 共享同一 `pluginId` 命名空间。
- `Velaria.dispatch(request)` 异步调用公开 JSON 契约。包预览、导入、导出、开发目录重载和插件更新的检查、应用与取消仅限宿主，禁止通过此接口转发。停用扩展预览，以及被遮挡、隐藏或退至后台的面板只允许白名单内的本地只读查询，包括读取本插件的 KV。命令、局域网发现、远程备份列表和召回透视等请求会被拒绝。

完整字段定义、限制阈值与安全边界见 [本机 JSON 契约](../sdk/README.md) 与 [Rust 内核说明](../crates/README.md)。
