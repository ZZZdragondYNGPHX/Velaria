# Velaria v1 本机契约

[Rust 类型](../crates/api/src/lib.rs) 定义请求和事件。[Dart SDK](dart/README.md) 通过本机 FRB 桥传递请求，二进制文件使用独立的分块接口。

在仓库根目录执行以下命令同步类型。

```sh
export CARGO_TARGET_DIR="$(cd .. && pwd)/VelariaBuild/backend-target"
cargo run --locked -p api --example schema > sdk/schema/api-v1.json
python3 sdk/tools/generate_dart.py
python3 sdk/tools/generate_dart.py --check
```

协议使用 `type` 区分操作，字段采用 camelCase。响应包含 `result` 和 `error`。业务类型变动时只需同步 Schema 和 Dart 模型。桥接方法签名变动才需要在仓库根目录运行 `flutter_rust_bridge_codegen generate` 重新生成原生绑定。

## 请求扩展与本地 Hook

- 对话模型默认上下文为 128000。未设最大输出时，默认预留半个窗口（向下取整，至少 1）。角色或默认角色含 `chat` 时上限为 16384，其他方案为 8192。
- OpenAI 和 Gemini 的 `reasoningEffort` 留空表示自动，`none` 表示关闭，其余档位为 `low`、`medium`、`high`、`xhigh`。Gemini 3 关闭时发送 `minimal` 并隐藏思考，`xhigh` 映射为 `high`。Gemini 2.5 关闭时预算为 0，其余四档在未手填预算时分别使用 1024、8192、16384、24576。
- `streamMode` 默认为 `streaming`。客户端按 `started.pseudoStream` 和每次 `reset_draft.pseudoStream` 更新当前模式。`pseudo_stream` 请求完整 JSON，客户端在 `finished` 后显示落库正文。此模式下，若在 `after_llm_reply` 期间停止，服务端取消后处理并保存完整原文，终止原因为 `cancelled`。
- 对话模型的普通 `extraHeaders` 与 `extraBodyJson` 保存在配置中；敏感鉴权头（如 `Authorization`、`X-API-Key`、`X-Goog-API-Key` 等）统一转存系统凭据库，不在数据库、撤销日志或普通快照中留存明文。密钥优先使用 `secretRef`；显式配置鉴权头会替代默认密钥鉴权。请求体合并一层子对象，保留流式协议。更多插件开发范例见 [插件开发手册](../docs/PLUGIN_SDK.md)。
- `ExtensionPack` 保存最多 4 MiB 的入口 HTML，支持单独导入和导出。后端只存储扩展包。
- 安全模式关闭时，按 `(order, id)` 顺序调用启用的 Hook。`event` 标识触发时机，返回 `{}` 可保持原样。本地命令以当前用户权限运行，通过 stdin/stdout 交换 JSON，Android 跳过本地命令。HTTP 使用 POST。命令和 HTTP 默认超时 5 秒，请仅启用可信的扩展。`on_stream_delta` 和 `on_tool_call` 仅支持内置 JS。
- 从 `before_prompt_assemble` 到 `after_llm_reply`，同一 `pluginId` 的 Hook 共用当轮 `hookState`，独立 Hook 按自身 ID 隔离。返回 `hookState` 替换当前值，省略则保留。每个命名空间最多 64 KiB，轮末销毁，不写入 KV。`on_error` 可读取出错时的值，返回的状态不生效。
- `before_llm_request` 接收 `sessionId`、`generationId`、`model`、`provider`、从 0 开始的 `step`、`messages` 和 `tools`。可返回替换后的消息、工具数组和 `bodyPatch`，或用 `{"abort":true,"reason":"…"}` 中止生成。后续步骤包含此前的工具交互，改写时保留助手的 `toolCalls`、`reasoningContent`、`reasoningBlocks` 和工具消息的 `toolCallId`、`name`。
- 纯图片消息可省略 `content`。每个 `images` 元素提供 `mimeType` 和 `assetId` 或 `base64`，支持 PNG、JPEG、WebP、GIF。单张最多 8 MiB，所有消息的图片合计最多 20 MiB，按解码后的字节数计算。归属插件的脚本可用 `api.assets.list()` 获取本插件的资产 ID 副本。
- 会话启用工具后，可在 `before_llm_request` 追加工具定义。内置工具和已连接的 MCP 路由优先，其余调用依次交给 `on_tool_call`。脚本收到 `sessionId`、`generationId`、`step`、`toolName`、`arguments` 和 `hookState`。返回 `{handled: true, result}` 认领，`result` 为 JSON 值。可选的 `summary` 用于段落微标，`hookState` 用于更新当轮状态。无人认领时向模型返回工具未启用错误。
- `after_llm_reply` 接收 `sessionId`、`model`、`content`、`thinking` 和 `finishReason`。返回非空 `content` 可替换入库正文，已发送的流式增量保持原样。
