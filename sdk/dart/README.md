# interactive_client

[本机契约](../README.md)的 Flutter / Dart 客户端以 `NativeClient` 持有一个原生连接。设置 `VELARIA_NATIVE_LIBRARY` 或传入 `libraryPath` 指向本机库。

```dart
import 'package:interactive_client/interactive_client.dart';

Future<void> openStory(String databasePath) async {
  final client = await NativeClient.open(databasePath: databasePath);
  try {
    final scenario = (await client.listScenarios()).first;
    final story = await client.createSession(
      scenarioId: scenario.id,
      playerOverrideMode: PlayerOverrideMode.mergeIdentity,
      openingIndex: 0,
      playerCustomName: '林归',
    );
    final page = await client.story(story.id);
    print(page.first.content);
  } finally {
    await client.close();
  }
}
```

- `createSession` 从 `scenarioId`、`inlineScenario` 和 `protagonistCharacterId` 中任选一个。试演传 `sandbox: true`，结束时调用 `deleteSession` 直接清除。
- `putPlayerProfile` 保存玩家身份。`scenarioPreset` 采用剧本预设，缺省时使用默认身份。`mergeIdentity` 保留预设背景。`customProfile` 使用选定身份或手填信息。`updateSession` 可切换身份与风格，传 `styleId: ''` 恢复开局时的剧本风格。
- `checkScenarioHealth` 本地体检不调用模型。`cocreateDraft` 可传 `currentScenario` 和 `lockedFields`，锁定字段支持 `world.premise`、`cast:<id>` 等路径。
- 回收站的 `deletedAt` 与 `expiresAt` 使用 Unix 秒。使用 `listTrash`、`restoreTrash` 和 `purgeTrash` 管理删除的记录。`diagnosticsSnapshot` 按需读取脱敏诊断信息。
- 使用 `putLlmProfile` 保存对话配置，使用 `setSecret` 写入系统凭据库。模型只持有 `secretRef`。
- `sendMessage` 支持 `prePatch`、`outcomeBrief`、`directorPreviewId` 与 `directorBriefOverride`。传入 `skipReply: true` 时直接返回已写入的 `StoryNode`，无需监听生成事件。`regenerateLast` 可传 `guidance` 与导演预审参数。`previewDirector` / `discardDirectorPreview` 用于片场导演试戏预审。
- 默认的 `sendMessage`、`nextTurn` 和 `regenerateLast` 返回 `Generation`。调用 `follow(generation)` 从接收请求时的内存游标开始读取。仅将 `EventDelta` 用作正文增量，完成后读取持久正文。
- `stopGeneration` 可传入生成标识，避免取消新的请求。`stream.expired` 表示需要重新加载正文和游标。
- `forkBranch`、`createBookmark` 和 `restoreBookmark` 共享提交。先用 `refs` 查询分支或书签。读档会建立新分支。
- `follow` 在会话删除或整库恢复后结束。自动史官需要配置辅助模型。使用 `eventPoller` 监听 `EventNodeEvolving`，按 `sessionId` 和 `nodeId` 匹配终态。收到 `EventNodeEvolved` 后可通过 `story` 重读节点的 `meta`，收到 `EventEvolutionFailed` 后结束等待（含取消或分支过期）。
- `stageState` 返回玩家可见的时间、轨道、线索与世界状态。`starMap` 支持 `maxDepth` 历史切片。`recallXRay` 默认按玩家视角查询。`exportCognition` 默认仅公开信息，指定 `Perspective.actor` 或 `Perspective.director` 获取角色或导演视角。
- `commitCognition` 的实体、事实可用临时 ID 相互引用。单值谓词为 `location`、`holder`、`life`、`faction`、`health`、`tracker:<key>`。轨道值在声明和舞台状态中使用 JSON 类型，在事实中存为 JSON 字符串。使用 `changeClaim` 确认、撤回或在当前分支遗忘事实。
- `CognitivePatch.knowledge` 接收 `KnowledgePatch`。私密变更标为 `Visibility.secret`，只给亲历者写 `Via.witnessed`。转述用 `Via.told` 或 `Via.heard`，提供 `sourceEntityId`、`sequence` 和本次传递的 `spanIds`。欺骗时将说辞写入 `deceptiveClaim`，听者只观察独立说辞。
- 带 `spanIds` 或引文的认知写入通过 `sendMessage` 的 `prePatch` 或史官抽取关联正文。`told` 和 `heard` 需要有效来源，无来源转述或 `inferred` 推断不会授予秘密访问权。
- `reviseEntityBelief` 调整角色态度和主观值，可用 `aboutEntityId` 指明二阶认知。`forgetClaimForEntity` 仅清除该角色在当前分支的一阶认知。两者都追加提交。仅 `Perspective.director` 返回 `rifts`，并支持在 `starMap` 传入 `viewerEntityId` 查看指定角色的知情状态。
- `asset(id)` 返回 `AssetReader`，可按范围读取或订阅 `chunks()`。SDK 不启动后台计时器。
- `Scenario.mediaOrigins` 最多声明 4 个 HTTPS 媒体前缀，导入预览可读取同名字段。关闭安全模式后，宿主用 `resolveScenarioRemoteMedia(sessionId, relPath)` 按开局快照解析相对路径。返回的 `cachePath` 仅供宿主读取，勿转发给插件或网页。独立磁盘缓存不参与备份与同步，宿主可用 `remoteMediaCacheStats()` 统计、`clearRemoteMediaCache()` 清空。

## 媒体与备份

- `getMediaSettings` 和 `putMediaSettings` 读取和保存媒体偏好。省略 `autoRender` 或 `runDirector` 时采用全局设置，显式传入布尔值可单次覆盖。播放倍速和跨楼续播由宿主读取并应用。
- `listImageConnections`、`listImagePromptPresets` 和 `listImageStylePresets` 分别列出连接、写词规则和画风。`putImageProfile` 按同一后端绑定这三类资源。未绑定连接时使用方案的 `baseUrl` 和 `secretRef`。可用 `importStylePresetJson` 导入单份画风，用 `bindAssetToProfileCover(assetId, profileId)` 设置方案封面。
- `createIllustrationDraft(sessionId, nodeId)` 返回标注数组。可传 Unicode 标量起止位置，范围左闭右开。省略选区时默认最多选两句，读取同一分支的前三条消息。默认只存草稿，`autoRender: true` 继续生成。可用 `renderIllustration` 传入改词后的草稿、同标注底图候选 ID 与遮罩资产 ID。草稿的 `references` 按资产记录参考角色、强度和保真度。
- `prepareAudioScript` 先保存逐句标注，`runDirector: true` 再补导演标注。`profileId` 指定导演语言模型，`ttsProfileId` 指定目标语音方案。通过 `updateAudioLine` 修改 `spokenText` 和 `expressiveText` 并用 `synthesizeAudioLine` 合成。屏幕展示使用 `spokenText`，导演生成的表现标记仅用于对应品牌。相同内容复用音频，`force: true` 重新生成。切回旧候选会同步该次台词。
- `listAnnotations(nodeId)` 查询锚点。用 `listMediaLibrary` 查询候选和实时引用，`selectMediaCandidate` 切换。取消写词或切句传 `stopMedia(nodeId)`，取消渲染或合成传 `stopMedia(annotationId)`。共创和外貌提取的取消标识分别为 `cocreate_draft` 和 `extract_character_visuals`。
- 宿主通过 `inspectScenarioPackage(path)` 预览，`importScenarioPackage(path, mode: ...)` 返回剧本，默认复制，升级匹配同一 `workId` 最近修改的剧本。`exportScenarioPackage(outputPath: ..., scenario: ...)` 中 `scenario` 与 `scenarioId` 必须二选一。
- 插件使用 `inspectPluginPackage(path)`、`importPluginPackage(path)` 和 `exportPluginPackage(pluginId, outputPath: ...)`。导入和开发目录重载返回 `PluginGroup`。检查更新后，使用 `applyPluginUpdate(pluginId, stagedToken)` 或 `cancelPluginUpdate(pluginId, stagedToken)` 消费凭证。以上操作仅限宿主，原始 `Velaria.dispatch` 转发入口会拒绝。
- `backup(path, passphrase: pass, includeSecrets: true)` 创建含密钥的加密包，`restore(path, passphrase: pass)` 恢复。省略口令时只能创建不含密钥的普通快照。WebDAV 使用 `setSecret`、`putWebDav`、`testWebDav` 配置，上传、列出、恢复和删除均由调用方显式触发。

从 `sdk/dart` 目录运行（Linux，先构建原生库）。

```sh
dart pub get --enforce-lockfile
dart analyze
VELARIA_NATIVE_LIBRARY="$(cd ../../.. && pwd)/VelariaBuild/backend-target/debug/libnative_adapter.so" dart test
```
