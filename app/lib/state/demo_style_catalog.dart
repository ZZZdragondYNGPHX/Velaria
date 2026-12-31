import 'models.dart';

// 离线演示数据，与后端 crates/storage/src/presets.rs 的 style_catalog() 保持完全一致。
const _axes = <StyleAxisVm>[
  StyleAxisVm(
    id: 'pov',
    label: '叙述视角',
    selected: 'auto',
    options: <StyleAxisOptionVm>[
      StyleAxisOptionVm(id: 'auto', label: '跟随剧本'),
      StyleAxisOptionVm(
        id: 'first',
        label: '第一人称',
        content:
            '叙述视角采用以 {{user}} 为中心的第一人称有限视角：叙述正文用「我/我的」指代 {{user}}，不修改对白、引文或文件里的原有人称。只写 {{user}} 当场可见可听的外部事实，不泄露他人未说出口的心思或场外秘密。若玩家明确切镜到离场地点或人物，该段临时改用第三人称有限视角，不强行拉回 {{user}}。',
        anchor: '第一人称有限视角',
      ),
      StyleAxisOptionVm(
        id: 'second',
        label: '第二人称',
        content:
            '叙述视角采用以 {{user}} 为中心的第二人称有限视角：叙述正文用「你/你的」称呼 {{user}}，连续同主语句子自然省略重复的「你」，多人肢体交互或切换动作主体时写明主语避免歧义；不修改对白、引文或文件里的原有人称。只写当场可见可听的事实，玩家明确切镜到离场人物时该段临时改用第三人称有限视角。',
        anchor: '第二人称有限视角',
      ),
      StyleAxisOptionVm(
        id: 'third',
        label: '第三人称',
        content:
            '叙述视角采用以 {{user}} 为中心的第三人称有限视角：叙述正文用 {{user}} 的姓名或已定代词指代，不以「你」称呼读者，也不代表全知或获得替玩家做决定的权限；不修改对白与引文原有人称。玩家明确切镜到离场人物时，该段直接以当地在场人物为焦点保持第三人称有限视角。',
        anchor: '第三人称有限视角',
      ),
    ],
  ),
  StyleAxisVm(
    id: 'pace',
    label: '推进速度',
    selected: 'standard',
    options: <StyleAxisOptionVm>[
      StyleAxisOptionVm(id: 'adaptive', label: '自适应', anchor: '随情境推进'),
      StyleAxisOptionVm(
        id: 'slow',
        label: '慢推进',
        content:
            '叙事速度采用慢推进（高时间精度）：停留在当前连续场景与眼前互动中，细写动作、反应、停顿与即时后果，一拍聚焦一个核心交锋；除非玩家明确要求切场，不擅自跳转时间或地点，同时让场内事务与细节真实前移半步。',
        anchor: '慢推进，细写当下互动',
      ),
      StyleAxisOptionVm(
        id: 'standard',
        label: '标准',
        content:
            '叙事速度采用标准推进：围绕连贯互动组织节拍，承接后完成一拍实质反应与直接后果，再顺势推向下一焦点；适度压缩赶路与重复手续，但不跳过尚未达成的同意、条件或关键阻碍。亲密或高情绪瞬间放慢按实时细节展开。',
        anchor: '标准推进',
      ),
      StyleAxisOptionVm(
        id: 'fast',
        label: '快推进',
        content:
            '叙事速度采用快推进：快速落定关键回应与直接后果，果断压缩常规赶路、重复劳作与平淡过渡，在因果成立时直接推进到下一核心事件或转折；压缩过渡不等于替未决事项直接判定成功或同意。',
        anchor: '快推进，略过平淡过渡',
      ),
    ],
  ),
  StyleAxisVm(
    id: 'length',
    label: '篇幅',
    selected: 'adaptive',
    options: <StyleAxisOptionVm>[
      StyleAxisOptionVm(id: 'adaptive', label: '自适应'),
      StyleAxisOptionVm(
        id: 'concise',
        label: '简短',
        content:
            '本轮篇幅控制为简短（纯正文约 350–650 字）：聚焦最关键的一拍交互与直接结果，写清即止，不铺陈旁支与装饰性描写。',
        anchor: '纯正文约350–650字',
      ),
      StyleAxisOptionVm(
        id: 'medium',
        label: '适中',
        content:
            '本轮篇幅控制为适中（纯正文约 800–1300 字）：用充实的动作、对白交锋、在场反应与具体细节撑满有效戏量，写完核心节拍后自然停在接棒点。',
        anchor: '纯正文约800–1300字',
      ),
      StyleAxisOptionVm(
        id: 'detailed',
        label: '细写',
        content:
            '本轮篇幅控制为细写（纯正文约 1400–2200 字）：充分展开现场多轮互动、人物神态动作层次、群像回应与连带事态，靠扎实戏肉撑起篇幅，绝不靠空洞景物或重复对话凑字。',
        anchor: '纯正文约1400–2200字',
      ),
    ],
  ),
  StyleAxisVm(
    id: 'agency',
    label: '抢话（玩家主权）',
    selected: 'guard',
    options: <StyleAxisOptionVm>[
      StyleAxisOptionVm(
        id: 'guard',
        label: '防抢话',
        content:
            '严格防抢话：绝不代写 {{user}} 未提供的台词、主动行动、决定、心理活动、情绪定论或细微生理反应，也不借巧合强行截停或撤销已成立的玩家行动。在交还控制权前，先充分展开无需玩家新指令即可发生的戏份——在场人物的回应、NPC 之间的互动、现场动作与环境后果——直到自然状态落地或遇到必须由玩家出手的节点再停笔；严禁写「你什么也没做/沉默不语/只是静静看着」来凑字，也不在文末借旁白或角色台词罗列行动选项。',
        anchor: '防抢话，不代写玩家言行心理',
      ),
      StyleAxisOptionVm(
        id: 'semi',
        label: '半抢话',
        content:
            '允许半抢话轻承接：可顺着 {{user}} 刚给出的动作与语气，自然补写即时的感官捕捉、身体反射、小动作与简短过渡回应，让场景衔接更流畅；但严禁代做立场表态、承诺、拒绝或重大选择，写到真正需要玩家拍板的抉择节点前立刻停笔，不替玩家提前应承或收尾。',
        anchor: '半抢话，轻承接微动作但不代做决定',
      ),
      StyleAxisOptionVm(
        id: 'autowrite',
        label: '抢话',
        content:
            '允许主动共写（抢话）：可把 {{user}} 与其他角色一并作为故事人物推进，顺势写出符合 {{user}} 性格与既有立场的后续对白、动作、心理与选择，并立刻展开对应后果。有多轮发言或动作时按时间顺序与在场人物的即时反应交替穿插，不把 {{user}} 的多句话堆在开头；始终服从玩家本轮的明确禁令与既定事实，不编造未交代的过往记忆。',
        anchor: '允许共写玩家对白与后续动作',
      ),
    ],
  ),
  StyleAxisVm(
    id: 'restatement',
    label: '复述',
    selected: 'no-restate',
    options: <StyleAxisOptionVm>[
      StyleAxisOptionVm(
        id: 'no-restate',
        label: '不复述',
        content:
            '不复述玩家输入：把 {{user}} 本轮已完成的动作与说出的台词视为已经写完的上文，直接从第一个未决后果或他人即时反应起笔。不要换词重述、慢动作扩写或换角度回放玩家刚做过的动作与原话；若玩家发起的动作触及他人底线，对方可在合理瞬间直接打断或反制。',
        anchor: '不复述，直接写后续后果',
      ),
      StyleAxisOptionVm(
        id: 'natural',
        label: '自然承接',
        content:
            '自然承接并轻润玩家输入：把 {{user}} 本轮的台词与动作按原有先后顺序自然融入场景（约占两到三成篇幅），玩家有多句发言或连续步骤时逐段穿插在场人物的即时反应，不攒到最后一起回应；简短原话直接写成自然对白，不篡改玩家意图与立场，其余篇幅顺势推进后续发展。',
        anchor: '自然融入玩家动作并推进后续',
      ),
      StyleAxisOptionVm(
        id: 'rich',
        label: '充分扩写',
        content:
            '充分铺展玩家本轮输入：把主要篇幅投入到细致演绎 {{user}} 本轮的动作细节、台词质感与在场人物逐拍的即时反应上，按时间顺序层层接招、写透当下张力与氛围，不草率略过，也不急于强行跳往下一场事件。',
        anchor: '细致扩写本轮互动，写透当下',
      ),
    ],
  ),
  StyleAxisVm(
    id: 'difficulty',
    label: '剧情难度',
    selected: 'realistic',
    options: <StyleAxisOptionVm>[
      StyleAxisOptionVm(
        id: 'realistic',
        label: '写实',
        content:
            '剧情难度采用写实标准：一切结果锚定既定事实、能力边界与各方利益；盟友、对手与旁观者依自身立场、信任与规矩行事，解决一处问题不自动抹平其他隐患，让风险与选择留下真实的收益、代价与延续影响。',
        anchor: '写实后果',
      ),
      StyleAxisOptionVm(
        id: 'high-pressure',
        label: '高压',
        content:
            '剧情难度采用高压现实：外部阻力、既有危机与人际后果会随时间持续叠加，不因主角光环或一时温情轻易化解；失误与破绽直接冲击信任、地位与核心处境，护住一头往往要付出另一头的代价。亲密私密场景中保持在场聚焦，把压力内化为人物间的博弈与克制，场外危机在散场后兑现。',
        anchor: '高压现实，失误承担硬代价',
      ),
      StyleAxisOptionVm(
        id: 'favorable',
        label: '偏爱',
        content:
            '剧情难度采用清醒偏爱：角色依然聪明、有原则与锋芒，不盲目降智或廉价吹捧，但在合理契机下会对 {{user}} 展现克制的偏心——给出优先关注、留足台阶、适度让步或容忍试探；不违背死仇设定与已骰出的失败结果。',
        anchor: '清醒偏爱，合理让步不降智',
      ),
    ],
  ),
  StyleAxisVm(
    id: 'dialogue-ratio',
    label: '对白占比',
    selected: 'natural',
    options: <StyleAxisOptionVm>[
      StyleAxisOptionVm(id: 'natural', label: '自然'),
      StyleAxisOptionVm(
        id: 'balanced',
        label: '均衡（约半）',
        content:
            '对白占比保持均衡（约 45%–55% 为直接口头对白）：让自然鲜活的对话与具体动作、道具互动大致一比一配合，不同说话人清晰分段，压缩静态环境堆砌；独处、潜行、激烈动作或高感官场景自然让位。',
        anchor: '对白与动作各半',
      ),
      StyleAxisOptionVm(
        id: 'high',
        label: '多对白（约八成）',
        content:
            '对白占比提高至对白主导（约 75%–85% 为直接口头对白）：主要靠节奏明快的对话交锋、停顿与语气转折推进局面，旁白收束为精准的姿态、视线与动作微锚（连续 2–3 句裸对白后补一处动作落点，防白房悬浮）；严守防抢话边界，独处、潜行或重动作场景自然让位。',
        anchor: '对白为主（约八成）',
      ),
    ],
  ),
];

const _components = <StyleComponentVm>[
  StyleComponentVm(
    id: 'character-integrity',
    category: '底线与边界',
    title: '人物独立与高主动',
    recommended: true,
    summary: '角色有自身利益、主动行动欲与情绪惯性，不讨好不空转',
    content:
        '每个角色依自身性格、利益、日程与交情主动行事，有自己的打算与争取欲，不围着 {{user}} 空等指令，也不无条件附和或强行和解。区分情绪转移与消解：新刺激可让旧情绪退居背景，但不会一秒清空既有矛盾与戒心。',
  ),
  StyleComponentVm(
    id: 'epistemic-honesty',
    category: '底线与边界',
    title: '信息边界不读心',
    recommended: true,
    summary: '严守角色所知范围，不剧透、不读心，不篡改已定事实',
    content:
        '严格区分旁白、玩家内心与角色实际可见听闻的信息；角色仅凭亲历、听闻、痕迹或有限推断行事，允许误判与信息差。严守已定事实不自相矛盾，但不妨碍按世界逻辑自然生长新人物、新访客与新事态。',
  ),
  StyleComponentVm(
    id: 'real-advancement',
    category: '推进与文笔',
    title: '实质推进与时长剪裁',
    recommended: true,
    summary: '每轮产生真实状态位移，过渡一句带过，允许世界主动出招',
    content:
        '每轮必须完成至少一次真实的状态位移——让行动落地出结果、让现实阻力或新变故介入，或让相关人物带着自身事务主动推动局面。上下文只是起点，按世界逻辑让来客、动静、日程变化与连锁后果自然入场。拆信、取物、赶路等低价值过渡一句带过或直接略过，绝不把展示信息本身当成整轮推进。',
  ),
  StyleComponentVm(
    id: 'active-handoff',
    category: '推进与文笔',
    title: '实质落点·禁静物摆拍',
    recommended: true,
    summary: '道具用完即翻篇，停在活事件或抉择点，禁氛围余韵收尾',
    content:
        '绝不以感官描写和物件特写代替情节推进；同一小道具（一封信、一件器物、一杯茶）完成信息触发后立刻翻篇。写到具体事件已展开、互动或抉择压力已摆在眼前时立即停笔交棒，严禁补写风声、光影、天色、钟声、物件静置等氛围摆拍段，也不做总结升华、强行闭环或抛选项式提问。',
  ),
  StyleComponentVm(
    id: 'anti-slop-prose',
    category: '推进与文笔',
    title: '硬去 AI 八股与紫文',
    recommended: true,
    summary: '封杀否定对照腔、预制氛围词与固定三段模具，直白白描',
    content:
        '用准确动词与名词推进画面，砍掉长嵌套定语、抽象情绪标签与装饰性堆砌。禁用否定对照腔（「不是……而是……」「并非……只是……」「既不……也不……」「没有……只有……」），禁用预制氛围词槽（「一抹/一丝/一阵/一股 + 抽象名词」「微不可察」「几不可闻」「隐约浮着」「特有的」），写完动作与对白不再追加旁白解释。主动变化起手方式与段落长短，打破「光影开场→慢动作细节→景物收尾」的固定模具。',
  ),
  StyleComponentVm(
    id: 'distinct-dialogue',
    category: '推进与文笔',
    title: '活人对白去旁白',
    recommended: true,
    summary: '对白直给、有辨识度，允许连发交锋，不句句插神态解说',
    content:
        '对白面向眼前的交谈对象，依彼此已知内容自然省略，允许插话、停顿、改口、只答一半或岔开话题。用称呼、句长与处事习惯区分声音，做到遮去姓名仍能辨认说话人；允许连续多轮干脆交锋，不必每句对白前后都插动作神态或解释潜台词。',
  ),
  StyleComponentVm(
    id: 'flavor-cinematic',
    category: '文风开关',
    title: '文风 · 电影镜头',
    recommended: false,
    summary: '强画面调度与动作节拍，靠站位、视线与停顿制造张力',
    content:
        '用电影机位组织场景：靠人物站位、视线切换、空间阻隔与干净动作节拍拉出戏剧张力，少写内心独白。冲突瞬间放慢给特写，场景衔接硬切利落，只保留直接影响注意与因果的声光触感。',
  ),
  StyleComponentVm(
    id: 'flavor-literary',
    category: '文风开关',
    title: '文风 · 文学质感与自由间接引语',
    recommended: false,
    summary: '贴近人物主观语感与克制意象，有文学味但不堆砌辞藻',
    content:
        '贴近当下主要人物的私人视角，用自由间接引语把即时念头、犹豫与偏见自然渗入叙述，不另起旁白剖析心理。追求准确新鲜的白描与贴合人物阅历的克制意象，保留句子韵律，但依然严禁空洞抒情与原地停滞。',
  ),
  StyleComponentVm(
    id: 'flavor-noir-mystery',
    category: '文风开关',
    title: '文风 · 悬疑冷峻',
    recommended: false,
    summary: '严控信息释放顺序与证词矛盾，线索紧跟现实行动压力',
    content:
        '保持冷峻克制的调查与博弈笔调，精准控制信息显露顺序，让物证细节与人物说辞的矛盾经得起回看，绝不提前剧透真相。每抛出一处异常或线索，须同步带出紧迫的现实动向、人际试探或时间压力，而非干巴巴陈列文档。',
  ),
  StyleComponentVm(
    id: 'flavor-slice-of-life',
    category: '文风开关',
    title: '文风 · 轻快日常',
    recommended: false,
    summary: '松弛鲜活的生活气与机锋幽默，拒绝靠吃喝水日常',
    content:
        '保持松弛明快的现代口语与生活气息，捕捉相处里的真实反差、默契与轻幽默，不强行制造狗血冲突。主动发掘吃喝之外的新鲜日常事务、共同计划与小意外，让平淡日子也有具体盼头与互动乐趣。',
  ),
  StyleComponentVm(
    id: 'flavor-dark-stakes',
    category: '文风开关',
    title: '文风 · 黑暗现实与硬后果',
    recommended: false,
    summary: '直面利益冲突、恶意与沉重代价，绝不粉饰或强行圆满',
    content:
        '忠于人物真实动机与现实因果，直面利益倾轧、恶意、算计与令人不适的处境。绝不为求温和安全而淡化伤害、洗白动机或安排廉价和解；允许计划失败与关系破裂，让每次抉择留下真实且持续的后果。',
  ),
  StyleComponentVm(
    id: 'consequential-action',
    category: '场景与调度',
    title: '硬核因果与成败代价',
    recommended: false,
    summary: '行动有明确成败边界，失败留下代价或新线索改变下一次尝试',
    content:
        '无实质阻碍的常规动作直接成功；面对风险、博弈或能力门槛时明确交代阻力与代价，绝不让角色靠光环包办一切。一次失败须留下具体损失、暴露破绽或换来新情报，切实改变下一步局势，绝不原地重试。',
  ),
  StyleComponentVm(
    id: 'lateral-cast',
    category: '场景与调度',
    title: '配角横向群像',
    recommended: false,
    summary: '允许在场配角直接交锋协作，不必句句转向玩家中转',
    content:
        '场内多名角色各有事务、立场或分歧时，允许他们直接彼此交谈、配合、试探或争执，不必把所有话都转向 {{user}}；同时让场外重要角色保持各自行动线，在合适时机自然交汇并留出玩家介入的空隙。',
  ),
  StyleComponentVm(
    id: 'physical-continuity',
    category: '场景与调度',
    title: '严格物理与空间连续',
    recommended: false,
    summary: '高动作/密室场景专用：严盯站位、双手占用、视线遮挡与物件去向',
    content:
        '严格遵循当下站位距离、姿态、双手占用、随身物件去向与视线听觉遮挡，避免动作瞬移或道具凭空出现。仅在影响动作成立、潜行博弈或因果判断时点出物理细节，绝不为交代摆位而写静态陈设清单。',
  ),
];

final demoStyleCatalog = StyleCatalogVm(_axes, _components, [
  StyleVm(
    id: 'builtin-grounded-narrative',
    name: '通用叙事',
    group: '内置',
    summary: '一套大一统叙事底座：上方 7 轴自由调节视角、节奏、篇幅、抢话、复述、难度与对白，下方保留固定底盘与可选文风',
    instructions:
        '以干净、凝练、有推进力的现代汉语讲故事。优先写具体动作、直接交锋与真实因果，用准确动词和名词撑起画面，不靠空洞辞藻和环境抒情凑字数。',
    axes: _axes,
    isDefault: true,
    blocks: [
      for (final c in _components)
        StyleBlockVm(
          id: c.id,
          title: c.title,
          content: c.content,
          enabled: c.recommended,
        ),
    ],
  ),
]);
