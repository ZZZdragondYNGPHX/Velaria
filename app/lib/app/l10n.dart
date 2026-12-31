/// Velaria 全局自然中文词库。
///
/// 遵循奥卡姆剃刀：直白、短促、无工程黑话与说明墙。
abstract final class VelaL10n {
  static const String brandName = 'Velaria';
  static const String brandSubtitle = '叙事舞台';

  static const nav = VelaNavL10n();
  static const stage = VelaStageL10n();
  static const audio = VelaAudioL10n();
  static const gallery = VelaGalleryL10n();
  static const memory = VelaMemoryL10n();
  static const game = VelaGameL10n();
  static const library = VelaLibraryL10n();
  static const workshop = VelaWorkshopL10n();
  static const common = VelaCommonL10n();
}

/// 顶层 3 域导航与任务指示（舞台 · 资源库 · 设置）。
final class VelaNavL10n {
  const VelaNavL10n();

  String get stage => '舞台';
  String get library => '资源库';
  String get settings => '设置';
  String get workshop => settings;

  String get expandRail => '展开导航';
  String get collapseRail => '收起导航';
  String get quickSearch => '快速直达 (Ctrl+K)';
  String get tasksTitle => '正在进行的任务';
  String get tasksIdle => '当前空闲';
  String get noActiveTasks => '暂无正在运行的后台任务';

  String activeTasksCount(int count) => '$count 项进行中';
}

/// 一体化叙事舞台、段落动作、划词配图与静默演化微标。
final class VelaStageL10n {
  const VelaStageL10n();

  String get sending => '发送中';
  String get stopGenerating => '停止生成';
  String get regenerate => '重新生成';
  String get reroll => '重刷';
  String get rerollHint => '重刷（长按可填指导）';
  String get rerollWithGuidance => '带指导重刷';
  String get prevReplyVariant => '上一版回复';
  String get nextReplyVariant => '下一版回复';
  String get branchWorldline => '分叉';
  String get nextTurn => '续一轮';
  String get edit => '编辑';
  String get readAloud => '朗读';
  String get stopReading => '停止';
  String get illustrate => '配图';
  String get switchOpening => '切换开场白';
  String get annotateIllustrate => '划词配图';
  String get backToLatest => '回到最新';
  String get newProgressPill => '舞台有了新进展';
  String get continueStory => '继续演绎';
  String get recentSessions => '最近继续';
  String get characterGallery => '角色与剧本';
  String get enterStage => '登台演绎';
  String get openingOptions => '开场选项';
  String get inputPlaceholder => '写下你的行动或对话…';
  String get openBackstage => '幕后抽屉';
  String get imageWorkshop => '单图工坊';
  String get stageHome => '返回开场页';

  String get thinkingTitle => '思考过程';
  String get thinkingExpand => '展开思考';
  String get thinkingCollapse => '收起思考';
  String get playerLabel => '我';
  String get narrationLabel => '旁白';

  String get jumpToQuote => '定位原文';
  String get prevCandidate => '上一张候选';
  String get nextCandidate => '下一张候选';
  String get openLightbox => '全屏查看';

  String get evolutionLabel => '世界演化';
  String get directorLog => '导演场记';
  String get worldUpdated => '已静默更新世界状态';
  String get diceAndTools => '行动与掷骰';
  String get chronicleStale => '待补抽';
  String get chronicleFailed => '抽取失败';
  String get chronicleDone => '已抽取';
  String get chronicleUnextracted => '未抽取';
  String get chronicleEvolving => '史官抽取中…';
  String get chronicleFailedRetry => '史官失败 · 重试';
  String get backfillChronicle => '补抽记忆';
  String get reextractChronicle => '重新抽取';
  String get backfillingChronicle => '补抽中…';
  String get backfillAll => '全部补抽';

  String evolutionSummary(int changes) => '已记录 $changes 项变化';

  String get intentIllustration => '插画';
  String get intentComic => '多格漫画';
  String get intentMultiPanel => '一图多格';

  String get autoPickGenerate => 'AI 挑句一键生成';
  String get autoPickComic => 'AI 挑句拆漫';
  String get autoPickMultiPanel => 'AI 一图多格';
  String get modelForThisRun => '本次生图方案';
  String get modelForThisRunHint => '仅本次生效，不改默认设置';
  String get desktopSelectHint => '拖选原文片段，或直接一键生成';
  String get mobileSelectHint => '轻触选整句，长按可扩选范围';
  String get cannotCrossSaved => '不能越过已有配图标注';
  String get multiPanelUnsupported => '当前方案不支持一图多格';

  String selectedSegments(int count) => '已选 $count 处';
  String generatePrompts(int count) => '生成提示词 ($count)';
  String generateComic(int count) => '拆成漫画 ($count)';
  String generateMultiPanel(int count) => '一图多格 ($count)';
}

/// 原位朗读与贴底纤薄迷你播控条。
final class VelaAudioL10n {
  const VelaAudioL10n();

  String get play => '播放';
  String get pause => '暂停';
  String get continuousPlay => '连续播放';
  String get continuousOn => '连播已开';
  String get continuousOff => '单段播放';
  String get regenerateVoice => '重配';
  String get switchVoice => '切声线';
  String get stopPlayback => '停止朗读';
  String get nowReading => '正在朗读';
  String get voiceLabel => '声线';
  String get expressiveDrawer => '表现台词';
}

/// 配图、画廊、灯箱与拉帘对比。
final class VelaGalleryL10n {
  const VelaGalleryL10n();

  String get title => '图片与音频';
  String get compare => '拉帘对比';
  String get exitCompare => '退出对比';
  String get exitLightbox => '退出灯箱';
  String get emptyLightbox => '当前没有可查看的画面';
  String get favorite => '收藏';
  String get favorited => '已收藏';
  String get setAsAvatar => '设为头像';
  String get setAsReference => '设为参考图';
  String get setAsProfileCover => '设为方案封面';
  String get detailsDrawer => '参数与谱系';
  String get positivePrompt => '正向提示词';
  String get negativePrompt => '反向提示词';
  String get modelLabel => '生图模型';
  String get styleLabel => '画风预设';
  String get resolutionLabel => '画面尺寸';
  String get durationLabel => '耗时';
  String get seedLabel => '随机种子';
  String get lineageTitle => '血缘谱系';
  String get jumpToParent => '查看父图';
  String get leftImage => '左图';
  String get rightImage => '右图';
  String get resetZoom => '还原缩放';
  String get nsfwFoldedTitle => '已折叠敏感画面';
  String get nsfwReveal => '掀开查看';
  String get nsfwRefold => '重新折叠';

  String get opGenerate => '初次生成';
  String get opImg2Img => '以图生图';
  String get opInpaint => '局部重绘';
  String get opEdit => '定向修图';

  String counter(int index, int total) => '$index / $total';
  String compactCounter(int index, int total) => '$index/$total';
}

/// 幕后认知、记忆星图与时间切片。
final class VelaMemoryL10n {
  const VelaMemoryL10n();

  String get worldAndState => '世界与状态';
  String get directorDesk => '导演席';
  String get starMap => '记忆星图';
  String get recallXRay => '召回透视';
  String get branchesAndGallery => '分支与插画';

  String get kindEntity => '实体';
  String get kindEvent => '事件';
  String get kindFact => '事实';
  String get kindLoop => '线索';
  String get kindRift => '认知裂隙';
  String get kindSecret => '秘密';

  String get historyScrubbing => '历史回溯';
  String get fitAll => '全览';
  String get replayRipple => '重播召回波纹';
  String get actorFogOn => '严格角色视角';
  String get actorFogOff => '上帝全知视角';
  String get viewerLensAll => '全知全局';
  String get knowledgeKnown => '已知';
  String get knowledgeBelieved => '相信';
  String get knowledgeMisbelieved => '错信';
  String get knowledgeUnaware => '不知情';
  String get knowledgeConflicted => '存疑冲突';
  String get knowledgeUnknown => '未知';
  String get beliefAccept => '相信';
  String get beliefDoubt => '存疑';
  String get beliefReject => '否认';
  String get beliefForget => '令其遗忘';
  String get prewarming => '星图整理中…';
  String get loadingStarMap => '正在投影记忆星图…';
  String get starMapLoadFailed => '记忆星图投影失败';
  String get emptyStarMap => '当前尚未织入记忆节点';
  String get recallLivePreview => '实时召回预览';
  String get recallLastGeneration => '上轮生成实测';
  String get advanceOffscreen => '推进离场局势';
  String get evidenceStaleHint => '正文已改动，引文待核对';
  String get modalityClaim => '说辞';
  String get modalityBelief => '信念';
  String get modalityPlan => '计划';
  String get zoneFar => '远期';
  String get zoneBridge => '热桥接';
  String get zoneActive => '活跃窗';

  String floorSlice(int current, int max) => '第 $current / $max 层';
  String semanticStatsSummary({
    required int entities,
    int events = 0,
    required int facts,
    required int threads,
    required int edges,
    int invalidEdges = 0,
    int secrets = 0,
    int rifts = 0,
  }) {
    final parts = <String>[
      '实体 $entities',
      if (events > 0) '事件 $events',
      '事实 $facts',
      '线索 $threads',
      if (rifts > 0) '裂隙 $rifts',
      if (secrets > 0) '秘密 $secrets',
      if (invalidEdges > 0) '有效 $edges · 失效 $invalidEdges' else '关联 $edges',
    ];
    return parts.join(' · ');
  }
}

/// A + B 双层游戏前端卡与玩法轨道。
final class VelaGameL10n {
  const VelaGameL10n();

  String get statusTrackers => '玩法轨道';
  String get inventory => '随身物品';
  String get emptyInventory => '行囊空空';
  String get actionSuggestions => '行动灵感';
  String get sendDirect => '直发';
  String get diceRoll => '掷骰';
  String get criticalSuccess => '大成功';
  String get criticalFailure => '大失败';
  String get useItem => '使用';
  String get itemDetail => '物品详情';
  String get interactiveCard => '互动卡片';
  String get sandboxIsolated => '已安全隔离';
  String get sandboxPreviewHint => '当前处于安全预览态，接入真实画布后将渲染完整交互面板';
  String get liveState => '当前状态';
  String get lastAction => '最近行动';
  String get triggerAction => '触发行动';
}

/// 个人素材库（演员 · 世界 · 风格与技艺 · 图片与音频）。
final class VelaLibraryL10n {
  const VelaLibraryL10n();

  String get characters => '演员';
  String get worlds => '世界';
  String get stylesAndSkills => '风格与技艺';
  String get media => '图片与音频';

  String get worldAndCalendar => '世界与历法';
  String get narrativeStyles => '叙事风格';
  String get skills => 'Agent 技艺';
  String get trackers => '玩法轨道';
  String get customCardUi => '互动卡片界面';
  String get appearance => '外貌与常服';
  String get voiceProfile => '声线与情绪';
  String get openings => '开场白';

  String get allGroups => '全部';
  String get ungrouped => '未分组';
  String get batchOrganize => '批量整理';
  String get finishOrganize => '完成整理';
  String get moveToGroup => '移至分组';
  String get safeDelete => '安全删除';
  String get aiCoCreator => 'AI 共创助手';
  String get directToStage => '直接登台';
  String get storageCleanup => '空间清理';
}

/// 设置与模型工坊（模型与媒体 · 叙事与视角 · 外观与阅读 · 备份与存储）。
final class VelaWorkshopL10n {
  const VelaWorkshopL10n();

  String get modelsAndMedia => '模型与媒体';
  String get memoryAndNarrative => '叙事与视角';
  String get appearanceAndReading => '外观与阅读';
  String get backupAndStorage => '备份与存储';
  String get extensionsAndScripts => '扩展与模块';
  String get searchAndMcp => '搜索与 MCP';

  String get reduceMotion => '减弱动态效果';
  String get lightPaper => '暖绒纸页';
  String get darkCurtain => '暗场剧幕';
  String get serifFont => '人文衬线';
  String get sansFont => '现代无衬线';
  String get standardBackup => '本地普通备份';
  String get encryptedBackup => '端到端加密全量备份';
  String get webdavTitle => 'WebDAV 云端快照';
  String get safeGcCleanup => '一键安全清理';
}

/// 通用动作与反馈。
final class VelaCommonL10n {
  const VelaCommonL10n();

  String get confirm => '确定';
  String get cancel => '取消';
  String get clear => '清空';
  String get close => '关闭';
  String get copy => '复制';
  String get copied => '已复制';
  String get retry => '重试';
  String get delete => '删除';
  String get undo => '撤销';
  String get save => '保存';
  String get search => '搜索';
  String get reset => '重置';
  String get empty => '暂无内容';
}
