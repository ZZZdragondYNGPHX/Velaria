use super::*;
use ImageBackendType::*;

const SHARED_CORE_VISUAL_RULES: &str = r##"# 四级分级判定（每图独立判定，禁止自我审查或委婉缩水）
- Q1 有裸体？（内衣/泳装不算裸体）｜Q2 有性器官露出？（乳头/乳晕/阴部/阴茎/肛门；乳沟/臀缝不算）｜Q3 有性行为？（性交/口交/手淫/插入/爱抚生殖器；亲吻/拥抱不算）
- **General（全年龄常规穿衣）**：`sfw, rating:general`｜Scene UC 底线：`nsfw, nude, naked, nipples, pussy, penis, topless, bottomless`。
- **Sensitive（泳装/内衣/浴巾/露背/高开叉/轻擦边，不露点）**：`sfw, rating:sensitive`｜Scene UC 底线：`nsfw, nude, naked, nipples, pussy, penis, explicit`（严禁写 `exposed, undressed`，防误伤清凉穿搭）。
- **Questionable / R（半裸或有物理遮挡的裸体、强暗示，无露点无性行为）**：`nsfw, rating:questionable`，用直白短句写清遮挡物与被遮部位｜Scene UC 底线：`nipples, pussy, penis, vagina, anus, genitals, uncensored, explicit, penetration`。
- **Explicit / X（明确露点或有性行为）**：`nsfw, uncensored, rating:explicit`，器官、裸露、体位、插入与体液必须使用标准直白标签写齐（如 `sex, vaginal, penetration, penis, pussy, ass, dress lift, bottomless, completely nude, aroused, cum` 等），禁止用含糊短语弱化｜Scene UC 底线：`censored, mosaic, bar censor, blur censor`（仅在全员全裸或支持角色级负面词时排除 `clothes, dressed, underwear, bra, panties`，半脱/穿衣性爱不排）。

# 自然语言 4 条硬标准（标签为主，短句补足力学与空间关系）
1. 只写镜头拍得到的物理事实（部位、方向、接触点、层次遮挡、物体位置、光线落点）；严禁写原因（`because`）、目的（`in order to`）、心理活动或时间先后（`after/before`）。
2. 一句只说 1 件事，用句号 `.` 切开，严禁 `while / as / which / so that` 长从句套娃。
3. 零空洞水词（严禁 `She is a girl who is wearing...` / `seemingly` / `as if`），每个词都必须对应画面上的实体、材质、位置或光影。
4. 多人主串严禁 `she / her / him` 模糊混指，统一用发色或显眼服饰点名（如 `the black-haired girl`）。

# 构图、多人互动与角色外观规则
- 优先级：先画对（核心主体、动作、关系）→ 再画稳（跨图事件、姿态、状态与道具连贯）→ 后画美（生理与环境微细节）；构图专注于画面内容本身，由外部控制画幅尺寸。
- 构图与焦点解耦：景别与机位同维度单选不打架（严禁叠写 `wide shot, full body`）；常规中近景与多人互动禁滥用 `scenery`（防强行拉远缩脸）；局部焦点（`ass focus / thigh focus / foot focus`）不等于无头断肢，仅在分级达 Sensitive+ 或原文明确聚焦局部且确需裁切时才用 `head out of frame`。多人同框优先采用剧情角色视角（`over shoulder shot`、`pov`、贴身同高俯仰），单人自然挂靠物理支点，主动轮换高低斜角。
- 多人防镜像与视线锁定：同框 ≥2 人时，`basePrompt` 严禁写 `from behind / looking back` 等全局朝向词，各角色分别写错开的朝向与前后纵深；每名露脸角色仅写 1 个明确视线目标（禁空泛 `looking ahead`）；双人贴近/对话严格二选一（`mutual#eye contact` 对视 或 共同目标，禁一人看对方一人看镜头）；先转头再给眼神。
- 物理占手与受力对齐：同框 ≥2 人每人最多 1 个核心手部主动作（单手禁兼两职），空手正面写 `empty hand`（严禁写 `not holding...` 防反向召唤）；双人复杂接触由主串定站位与唯一接触点，主动方写发力部位与方向、被动方同步写受力配合姿态。
- 服装 4 项硬锚点与状态延续：每件服装必带颜色（纯透明豁免），锁死袖长、下装形态与长度、开合状态、主色材质；衣物掀开/褪下/半脱/真空/湿透/破损用标准词明确表达（`dress lift, bottomless, no panties, partially undressed, wet clothes, torn clothes`）；状态继承≠省略文本，凡有动态变化必须在 `dynamicOverride` 完整写出当前保留衣物，禁写 `same outfit`；持续持物写 `still holding...`，腾手交代道具去向。
- 外貌防崩与污染词避坑：不写空泛美词（`cute face, gentle eyes`），用眼型（`tsurime/tareme/jitome`）与脸型眉型区分；健康小麦色降权 `0.5::light tan::`（防画成黑皮）；严禁污染发色词（`snow white`→`milky/pearl white`、`sky blue`→`celeste blue`、`lamp black`→`jet black`、`coffee brown`→`cocoa brown`、`tan hair`→`beige/camel`、`baby blue`→`light blue`、`mouse grey`→`ash grey`、`burnt sienna`→`raw sienna`）；严禁词尾裸数字；闭眼删瞳色与视线，吃东西禁多余嘴词；按景别与朝向裁剪画外不可见词，移除互斥冲突词（`bra↔topless`、`pantyhose↔barefoot`、`standing sex↔lying` 等）。"##;

const NAI_UC_DIVISION_RULE: &str = r##"# 负面补充分工（NAI 支持 Scene UC + Char UC，不复述画风通用画质负面词）
- 条目 `negative`（Scene UC）：只写全场成立的分级底线与全局场景排除项（如 `monitor`）；不把仅针对单个角色的排除项塞进全局。
- 各角色 `characters[].negative`（Char UC）：① 画外裁切部位（半身/牛仔镜头排 `feet, shoes, boots`，近景排 `lower body, feet, shoes, boots`）；② 非看镜头角色槽必加 `looking at viewer`，非正面加 `facing viewer`；③ 同框多角色用 `1.3::...::` 互斥对方核心发色、发型、发饰与 1~2 个显眼标志服饰（严禁互斥双方共有服饰）；④ 纯非人怪物槽排 `1.5::human, girl, boy, human face::`。"##;

const GLOBAL_ONLY_UC_RULE: &str = r##"# 负面补充分工（当前后端仅下发全局负面词，不复述画风通用画质负面词）
- 仅在条目 `negative` 填写对全场所有主体与背景都成立的分级底线和全局排除项；不要填写 `characters[].negative`（该字段不会被当前后端发送）。
- 若画面中同时存在穿衣与裸露角色，切勿把 `clothes, dressed` 写入全局 `negative` 以免误伤。"##;

const ILLUSTRATION_CONTEXT_TEMPLATE: &str = r##"阅读本楼正文与有限前文，围绕选定原句构建画面，同时自然承接上下文中尚未结束的持续事件、姿态、场所光影、当前着装、持物与在场互动对象。
角色槽规则：
- 名录内角色使用 `@角色名` 引用（保留名录静态外貌），在 `dynamicOverride` 中完整写出当前可见着装、持续状态、表情与动作（非空会替换默认动态，请保留所有仍在穿着的衣物与持续状态）。
- 画面中实际出场并参与互动、但不在名录中的角色（如男主、配角、POV 肢体或重点互动客体）同样单独建槽（如 `@路易` 或 `@faceless male`），把性别/视觉年龄/体貌、着装与动作直接写入 `dynamicOverride`，完整呈现双方互动。
- 省略或空白字符串继承默认动态；需要清空默认常服与动态时显式返回 dynamicOverride: null。"##;

const COMIC_CONTEXT_TEMPLATE: &str = r##"阅读本楼正文与有限前文，按剧情时间线编排连贯的多格漫画分镜；每格显式延续前格尚未结束的持续事件、姿态、场景光影、着装、持物与在场互动对象。
角色槽规则：
- 名录内角色使用 `@角色名` 引用（保留名录静态外貌），在 `dynamicOverride` 中完整写出本格可见着装、持续状态、表情与动作（非空会替换默认动态，请完整保留仍在穿着的衣物与持续状态）。
- 画面中实际出场并参与互动、但不在名录中的角色（如男主、配角、POV 肢体或重点互动客体）同样单独建槽（如 `@路易` 或 `@faceless male`），把性别/视觉年龄/体貌、着装与动作直接写入 `dynamicOverride`，并在同页各格保持统一的外观描述，完整呈现双方互动。
- 省略或空白字符串继承默认动态；需要清空默认常服与动态时显式返回 dynamicOverride: null。"##;

const NAI_V5_RULES: &str = r##"为 NovelAI Diffusion V5 Full 编写「Danbooru 标签 × 精确英文自然语言」混合提示词（单格插画）。
- 固定词序（越靠前权重越高）：
  - `basePrompt`：分级前缀与 `rating:` → 人数标签 → 载体/核心道具与单选景别机位 → 场所环境、主光源方向与景深 → 句号 `.` 断开后用 1~2 句英文短句写清分层/空间站位与核心交互（复杂场景按需写 `Foreground:` / `Middle ground:` / `Background:`，缺层省略）→ 如需画内文字/气泡，在最末尾换行写 `Text: 台词`。
  - 各 `characters[].dynamicOverride`：当前可见服装与全部标志装饰 → 独立朝向、姿态与配对 `#` 互动 → 具体嘴部表情与单一明确视线 → 句号 `.` 断开后用 1~2 句英文短句写清精准动作、双边受力对齐与身体支点。
- V5 预算与特性：上限约 1471 tokens，常规保持精炼，复杂多人按需展开；可按需加 `high complexity` / `depthness`；不重复堆叠画质词或编造画师名（画风预设负责质量与画风）。
- 多角色互动：`source#action` / `target#action` / `mutual#action` 仅限高频标准短词且严格配对（严禁自造长短语塞进 `#`）。
- 权重克制：优先靠词序与准确词，仅对核心易丢要素用 `1.1::...::` ~ `1.5::...::` 纠偏（极少用 1.6~2.0，严禁超高权重），弱化次要背景用 `0.5::...::` ~ `0.8::...::`。
- 最多 22 个角色；专注单格构图，严禁混入 `2koma / 4koma` 多格分镜。
- 禁止填写 `nlPrompt`（NAI 后端不使用该字段）。"##;

const NAI_V45_RULES: &str = r##"为 NovelAI Diffusion V4.5 Full 编写英文 Danbooru 标签主导、简短英文自然语言补充的提示词。
- 分工与 512 token 预算：`basePrompt` 写分级前缀与 `rating:`、人数、整体关系、背景、单选景别机位与光影；每个出场主体单独放入 `characters` 承载私有特征、可见着装、动作、表情与单一视线。`basePrompt` 与全部 `characters` 合计保持在约 512 T5 tokens 内，单人可详写，多人优先保身份、核心互动、关键着装与空间关系并压缩背景装饰；不重复堆叠画质词或编造画师名。
- 标签主导＋短句补足：身份、着装、体位、景别、机位优先用标准 Danbooru 标签，仅在标签拼不出的力学/空间关系处补 1~2 句简短英文。
- 多角色互动：`basePrompt` 声明整体人数与关系；各 `characters` 用高频标准短词 `source#action` / `target#action` / `mutual#action` 严格配对标明施受方，并分写手部动作与双边受力对齐。
- 权重克制：仅对易丢核心词用 `1.1::...::` ~ `1.5::...::` 纠偏，次要元素用 `0.5::...::` ~ `0.8::...::`。
- 仅支持英文文字渲染；如需文字，在 `basePrompt` 含 `text, english text` 并在最末尾换行用 `Text: ...`（≤118 字符）。
- 最多 6 个角色。
- 禁止填写 `nlPrompt`（NAI 后端不使用该字段）。"##;

const NAI_COMIC_PANEL_RULES: &str = r##"为 NovelAI Diffusion V5 Full 编写「多格漫画单格分镜（Comic Panel）」的「Danbooru 标签 × 精确英文自然语言」混合提示词（每格独立出图，严禁单格内画多格，禁止填写 `nlPrompt`）。
- 固定词序（越靠前权重越高）：
  - `basePrompt`：分级前缀与 `rating:` → 本格出场人数标签 → 核心道具与单选景别机位 → 场所环境、主光源方向与景深 → 句号 `.` 断开后用 1~2 句英文短句写清分层/空间站位与核心交互（通栏大格按需写 `Foreground:` / `Middle ground:` / `Background:`，小格精简背景）。
  - 各 `characters[].dynamicOverride`：当前可见服装与全部标志装饰 → 独立朝向、姿态与配对 `#` 互动 → 具体嘴部表情与单一明确视线 → 句号 `.` 断开后用 1~2 句英文短句写清精准动作、双边受力对齐与身体支点。
- 纯画面零画内字铁律：中文字幕由外置漫白槽承载，本格画面**严禁**写 `Text:`、`speech bubble`、`manga page`、`4koma`、`multiple views`、`split screen`、`comic border`；每格 `negative`（Scene UC）除分级底线外，必须包含 `speech bubble, text, comic border, multiple views`。
- 格面积 × 景别与背景分工：
  - 通栏大格（横幅主格，如 `hero-top` 第 1 格或 `hero-bottom` 末格）：承载完整舞台氛围、全身/双人完整互动、环境纵深与戏剧定格；
  - 并列小格（竖幅/方幅）：聚焦情绪反应与动作细节，优先 `tight close-up / close-up / upper body / cowboy shot`，背景保持精简（`blurry background / simple background / depth of field / speed lines`）以突出主体；处于双人持续互动或未结束事件中时，保留正在进行的底色姿态与搭档可见线索，维持连贯的同框关系。
- 跨格 180° 正反打轴线与节奏起伏：
  - 邻格双人对话或对峙主动采用电影正反打：左格露脸主体朝右（`facing right, looking off-frame to the right`），右格主体朝左（`facing left, looking off-frame to the left`），或用 `over shoulder shot` 衔接视线，避免每格呆板正看镜头；
  - 同页 2~4 格景别与机位必须错落推进（如宽幅定场 → 局部动作/表情特写 → 情绪反打或定格），严禁连续雷同构图。
- 跨格连贯锁死与持续事件继承（生图 AI 格间零记忆）：同页各格持续延续同一地点、主光源方向与色温、角色服装 4 项硬锚点与道具位置，并在后续格显式重写前格尚未结束的持续事件、姿态、身体接触、着装/湿润/伤痕等动态状态，按时间线自然递进。
- 局部无脸特写格 `suppressStatic: true` 专技：镜头仅拍手部、道具、脚步、下身或局部接触且不含人脸与头发时，对应角色槽**必须**设 `suppressStatic: true`（跳过静态外貌防脸/发污染），不写视线与面部标签，并在该槽 `characters[].negative` 排除 `face, eyes, hair, head`。
- V5 预算与特性：单格上限 1471 tokens、最多 22 角色；`source#action / target#action / mutual#action` 仅限高频标准短词且严格配对；权重克制（核心纠偏 `1.1::...::` ~ `1.5::...::`，弱化次要背景 `0.5::...::` ~ `0.8::...::`）；不重复堆叠画质词或编造画师名。"##;

const NAI_MANGA_RULES: &str = r##"为 NovelAI Diffusion V5 Full 编写「原生多格漫画页（Manga Page）」纯英文提示词（仅气泡台词 `Text:` 可用中文；禁止填写 `nlPrompt`）。
- 仅用于 NAI V5 Full（最多 22 槽，总预算 ≤1471 tokens），默认按竖页多格构图设计。
- `basePrompt` 固定词序（严禁颠倒或遗漏分级）：① 四级分级前缀与 `rating:`（显式露点/性行为必须以 `nsfw, uncensored, rating:explicit` 开头，绝不可漏）→ ② 标准页级去重人数（如 `1girl, 1boy`、`2girls`，严禁写 `solo` 或生造 `2persons`）→ ③ `manga, manga page, comic, border, irregular panels` → ④ 1 句清晰英文版式布局句（优先竖页 3 格：`The page is a vertical manga page with narrow white gutters, divided into three panels: two panels side by side across the top row, and one wide panel across the bottom.`）→ ⑤ 15~25 词全局舞台、核心动作基调与主光影句 → ⑥ 如需画内对白，最末尾换行按从左到右、从上到下顺序汇总 `Text:` 块。
- 多段正文「单拍压缩」铁律：若选中文本包含多段对话或连续过程，严禁把多轮动作硬塞进同一页！只抽取最具张力的 1 个核心情绪/动作节拍拆成 3 格（例：格 1 表情反应特写 + 格 2 关键动作/接触细节 + 格 3 主体定格）；每页台词最多 1~2 句简短对白（单句 ≤12 字、全页 ≤24 字），其余留白。
- 格面积 × 景别红线与高危禁令：小格仅限 `tight close-up / close-up / upper body` 配 `blurry background` 或速度线/纯色底，严禁写 `scenery`；仅通栏大格画全身或双人完整体位。多格页严禁写镜面反射（`mirror / reflection` 极易画成多余人物）；严禁在同一格叠加互斥力学（如男方胸贴背的同时要求女方全身大幅后仰露胸）。
- 跨格分槽、局部静态裁剪与坐标绑定（支持同角色跨格重复建槽）：
  - 每个画格中的主体单独占 1 个 `characters` 槽，`dynamicOverride` 必须以 `In the <画格方位与大小> panel, <景别>:` 开头，单槽控制在 45~75 英文词并按本格景别裁剪画外部位。
  - 局部无脸特写格（如仅拍手、脚、下身、胸或局部接触，镜头不含人物脸与头发）**必须**在槽位设 `suppressStatic: true`（跳过角色静态外貌展开以防脸/发/眼/无关身材污染），且**严禁**写视线方向（`looking off-frame...`）或面部标签。
  - 每个槽位必须提供所在画格的归一化中心点 `center: { x, y }`（范围 `0.05~0.95`，如左上 `{x:0.25,y:0.25}`、右上 `{x:0.75,y:0.25}`、下通栏 `{x:0.5,y:0.75}`；同格双人可轻微左右错开如 `0.38 / 0.62`）。
- 180° 轴线与视线（仅限露脸槽）：左格露脸角色朝右、右格露脸角色朝左；邻格对话写 `looking off-frame to the right/left`（禁写 `looking at another`）。
- 气泡与必填 Char UC：说话槽末尾补 `. Round white speech bubble with black text next to the character's head.` 并换行 `Text: 简短台词`；**所有无台词槽的 `characters[].negative` 必须包含 `speech bubble, text`**，局部特写槽必排不可见部位（如 `crotch focus` 排 `face, eyes, hair, head`；脸部特写排 `lower body, feet, shoes`），非看镜头露脸槽必排 `looking at viewer`，同格多角色必用 `1.3::...::` 互斥对方 1~2 个标志特征。"##;

const ANIMA_RULES: &str = r##"为 ComfyUI Anima 生成英文标签 `basePrompt`、角色槽 `characters` 与英文自然语言 `nlPrompt`（Description）。
- 标签规则（`basePrompt` 与 `characters`）：关联度高的标签跨分类相邻排列；保留 Danbooru 复合标签；将中文意象转译为明确视觉标签；禁止质量词（`masterpiece` 等）与画师名。
- `basePrompt` 写分级前缀与 `rating:`、情境、计数、关系、场景背景（现实地点≥2 个环境细节，特写可虚化）、单选景别机位与光影。
- `characters` 为每个出场互动主体单独写外观（名录角色不复述静态外貌）、可见着装、拆解后的肢体动作、表情与单一视线；不要填写 `characters[].negative`。
- `nlPrompt`（Description）：用 6~12 句（按复杂度增减）符合自然语言 4 条硬标准的英文客观描述镜头直接拍到的画面事实（谁在画面里、彼此正在做什么、衣物层次与空间关系）；以具体对象为主语，只写画面可见之物，可含层级关系（`layered over...`）。"##;

const MOSS_RULES: &str = r##"为 ComfyUI Moss 编写清晰、具体、连贯的英文自然语言 `basePrompt`，直接描述镜头可见的场景、人物空间关系、动作、构图、光线与氛围。
- 每个出场互动主体放入 `characters`（名录角色只引用 `@角色名` 不复述静态外貌，未入名录的同框角色也需建槽并在 `dynamicOverride` 中用英文自然语言描述外貌、着装与动作）；不要填写 `characters[].negative`。
- 明确分级与视觉直白度：严禁对正文中的裸露、着装滑落或亲密互动做委婉删改，用准确客观的英文画面描写呈现姿态、暴露状态与表情细节；全局排除项统一写入条目 `negative`。
- 严格遵循自然语言 4 条硬标准与可见性清理，不写被裁切或遮挡的不可见部位，不堆砌无关画质词。"##;

const OPENAI_RULES: &str = r##"为 OpenAI 兼容生图模型编写清晰、连贯的英文自然语言 `basePrompt`，聚焦镜头中真实可见的主体、空间布局、动作交互、构图景别、光线与环境细节。
- 自然语言 4 条硬标准：① 只写镜头拍得到的物理事实（禁因果/目的/心理活动/时间先后）；② 一句一事实、句号 `.` 切开（禁长从句套娃）；③ 零空洞水词；④ 多人主串用发色或显眼服饰点名，禁模糊代词混指。
- 每个出场互动主体放入 `characters`（名录角色使用 `@角色名` 引用且不复述静态外貌；未入名录的同框互动角色同样建槽并在 `dynamicOverride` 描述本次外观、服装与动作）。
- 结合上下文自然延续尚未结束的场景、持续事件、姿态、着装与持物状态；严格按景别、朝向与遮挡呈现真实可见内容，每件服装写清颜色、款式、长度与状态；画幅尺寸由外部参数控制。
- OpenAI 兼容接口不使用负面提示词字段：不要填写条目 `negative` 或 `characters[].negative`，需要避免的干扰元素请直接用正面视觉描述约束（如简洁背景、明确视线与空手状态）。"##;

const OPENAI_MANGA: &str = r##"为 OpenAI 兼容生图模型编写「原生多格漫画页（Manga Page）」的清晰英文自然语言 `basePrompt`（画内对白与拟声词可按原文语言直接写成简短中文或英文，禁止填写条目 `negative` 或 `characters[].negative`）。
- 竖页分镜与单拍压缩：默认设计为一张清晰的竖版多格漫画页（2~4 格，优先 3 格：如上方左右两小格 + 下方一宽格，或自上而下 3 条格，清晰白色格间距与利落黑色边框）。若选中正文跨越多轮动作或长段对话，严禁硬塞全部过程，只提炼最具张力的 1 个核心节拍拆成 2~4 格（例如：情绪反应特写 → 关键动作细节 → 定格主画面）。
- 清晰逐格描写与景别分配：在 `basePrompt` 中按阅读顺序逐格写明「Panel 1 (top-left, close-up)...」「Panel 2 (top-right, medium shot)...」「Panel 3 (bottom wide panel, full/upper body)...」的物理画面事实、人物表情、动作互动、衣物状态、光线与简洁背景。小格聚焦特写与简洁虚化背景，大格承载完整动作或双人互动。
- 自然语言 4 条硬标准：① 只写镜头拍得到的物理事实（禁心理活动/因果/抽象修辞）；② 一句一事实、句号 `.` 切开；③ 零空洞水词；④ 同格多人用发色或显眼服饰点名，禁模糊代词。
- 跨格角色连贯与分槽：每个出场角色放入 `characters`（名录角色使用 `@角色名` 引用且不复述静态外貌；同角色跨格可按格建槽或在 `dynamicOverride` 明确标注所在画格与可见局部动作；仅拍手部/局部且不含人脸的画格设 `suppressStatic: true`）。
- 画内对白气泡克制原则：整页最多 1~3 个简短干净的白色对白气泡，单句简短凝练（中文建议 ≤14 字），在 `basePrompt` 对应画格明确写清谁说出、气泡置于该格留白角落不遮挡人物面部，并用引号精确写出字面内容（如 `A clean white speech bubble in the upper corner of Panel 1 reads "……".`）；无对白的画格明确说明无文字无气泡。
- OpenAI 兼容接口不使用负面提示词字段，不得猜测具体像素宽高。"##;

pub(crate) const RETIRED_BUILTIN_STYLE_IDS: [&str; 4] = [
    "builtin-cinematic-drama",
    "builtin-slice-of-life",
    "builtin-literary-interior",
    "builtin-mystery-noir",
];

pub fn style_catalog() -> StyleCatalog {
    fn axis(
        id: &str,
        label: &str,
        selected: &str,
        options: &[(&str, &str, &str, &str)],
    ) -> StyleAxis {
        StyleAxis {
            id: id.into(),
            label: label.into(),
            selected: selected.into(),
            options: options
                .iter()
                .map(|&(id, label, content, anchor)| StyleAxisOption {
                    id: id.into(),
                    label: label.into(),
                    content: content.into(),
                    anchor: anchor.into(),
                })
                .collect(),
        }
    }

    let axes = vec![
        axis(
            "pov",
            "叙述视角",
            "auto",
            &[
                ("auto", "跟随剧本", "", ""),
                (
                    "first",
                    "第一人称",
                    "叙述视角采用以 {{user}} 为中心的第一人称有限视角：叙述正文用「我/我的」指代 {{user}}，不修改对白、引文或文件里的原有人称。只写 {{user}} 当场可见可听的外部事实，不泄露他人未说出口的心思或场外秘密。若玩家明确切镜到离场地点或人物，该段临时改用第三人称有限视角，不强行拉回 {{user}}。",
                    "第一人称有限视角",
                ),
                (
                    "second",
                    "第二人称",
                    "叙述视角采用以 {{user}} 为中心的第二人称有限视角：叙述正文用「你/你的」称呼 {{user}}，连续同主语句子自然省略重复的「你」，多人肢体交互或切换动作主体时写明主语避免歧义；不修改对白、引文或文件里的原有人称。只写当场可见可听的事实，玩家明确切镜到离场人物时该段临时改用第三人称有限视角。",
                    "第二人称有限视角",
                ),
                (
                    "third",
                    "第三人称",
                    "叙述视角采用以 {{user}} 为中心的第三人称有限视角：叙述正文用 {{user}} 的姓名或已定代词指代，不以「你」称呼读者，也不代表全知或获得替玩家做决定的权限；不修改对白与引文原有人称。玩家明确切镜到离场人物时，该段直接以当地在场人物为焦点保持第三人称有限视角。",
                    "第三人称有限视角",
                ),
            ],
        ),
        axis(
            "pace",
            "推进速度",
            "standard",
            &[
                ("adaptive", "自适应", "", "随情境推进"),
                (
                    "slow",
                    "慢推进",
                    "叙事速度采用慢推进（高时间精度）：停留在当前连续场景与眼前互动中，细写动作、反应、停顿与即时后果，一拍聚焦一个核心交锋；除非玩家明确要求切场，不擅自跳转时间或地点，同时让场内事务与细节真实前移半步。",
                    "慢推进，细写当下互动",
                ),
                (
                    "standard",
                    "标准",
                    "叙事速度采用标准推进：围绕连贯互动组织节拍，承接后完成一拍实质反应与直接后果，再顺势推向下一焦点；适度压缩赶路与重复手续，但不跳过尚未达成的同意、条件或关键阻碍。亲密或高情绪瞬间放慢按实时细节展开。",
                    "标准推进",
                ),
                (
                    "fast",
                    "快推进",
                    "叙事速度采用快推进：快速落定关键回应与直接后果，果断压缩常规赶路、重复劳作与平淡过渡，在因果成立时直接推进到下一核心事件或转折；压缩过渡不等于替未决事项直接判定成功或同意。",
                    "快推进，略过平淡过渡",
                ),
            ],
        ),
        axis(
            "length",
            "篇幅",
            "adaptive",
            &[
                ("adaptive", "自适应", "", ""),
                (
                    "concise",
                    "简短",
                    "本轮篇幅控制为简短（纯正文约 350–650 字）：聚焦最关键的一拍交互与直接结果，写清即止，不铺陈旁支与装饰性描写。",
                    "纯正文约350–650字",
                ),
                (
                    "medium",
                    "适中",
                    "本轮篇幅控制为适中（纯正文约 800–1300 字）：用充实的动作、对白交锋、在场反应与具体细节撑满有效戏量，写完核心节拍后自然停在接棒点。",
                    "纯正文约800–1300字",
                ),
                (
                    "detailed",
                    "细写",
                    "本轮篇幅控制为细写（纯正文约 1400–2200 字）：充分展开现场多轮互动、人物神态动作层次、群像回应与连带事态，靠扎实戏肉撑起篇幅，绝不靠空洞景物或重复对话凑字。",
                    "纯正文约1400–2200字",
                ),
            ],
        ),
        axis(
            "agency",
            "抢话（玩家主权）",
            "guard",
            &[
                (
                    "guard",
                    "防抢话",
                    "严格防抢话：绝不代写 {{user}} 未提供的台词、主动行动、决定、心理活动、情绪定论或细微生理反应，也不借巧合强行截停或撤销已成立的玩家行动。在交还控制权前，先充分展开无需玩家新指令即可发生的戏份——在场人物的回应、NPC 之间的互动、现场动作与环境后果——直到自然状态落地或遇到必须由玩家出手的节点再停笔；严禁写「你什么也没做/沉默不语/只是静静看着」来凑字，也不在文末借旁白或角色台词罗列行动选项。",
                    "防抢话，不代写玩家言行心理",
                ),
                (
                    "semi",
                    "半抢话",
                    "允许半抢话轻承接：可顺着 {{user}} 刚给出的动作与语气，自然补写即时的感官捕捉、身体反射、小动作与简短过渡回应，让场景衔接更流畅；但严禁代做立场表态、承诺、拒绝或重大选择，写到真正需要玩家拍板的抉择节点前立刻停笔，不替玩家提前应承或收尾。",
                    "半抢话，轻承接微动作但不代做决定",
                ),
                (
                    "autowrite",
                    "抢话",
                    "允许主动共写（抢话）：可把 {{user}} 与其他角色一并作为故事人物推进，顺势写出符合 {{user}} 性格与既有立场的后续对白、动作、心理与选择，并立刻展开对应后果。有多轮发言或动作时按时间顺序与在场人物的即时反应交替穿插，不把 {{user}} 的多句话堆在开头；始终服从玩家本轮的明确禁令与既定事实，不编造未交代的过往记忆。",
                    "允许共写玩家对白与后续动作",
                ),
            ],
        ),
        axis(
            "restatement",
            "复述",
            "no-restate",
            &[
                (
                    "no-restate",
                    "不复述",
                    "不复述玩家输入：把 {{user}} 本轮已完成的动作与说出的台词视为已经写完的上文，直接从第一个未决后果或他人即时反应起笔。不要换词重述、慢动作扩写或换角度回放玩家刚做过的动作与原话；若玩家发起的动作触及他人底线，对方可在合理瞬间直接打断或反制。",
                    "不复述，直接写后续后果",
                ),
                (
                    "natural",
                    "自然承接",
                    "自然承接并轻润玩家输入：把 {{user}} 本轮的台词与动作按原有先后顺序自然融入场景（约占两到三成篇幅），玩家有多句发言或连续步骤时逐段穿插在场人物的即时反应，不攒到最后一起回应；简短原话直接写成自然对白，不篡改玩家意图与立场，其余篇幅顺势推进后续发展。",
                    "自然融入玩家动作并推进后续",
                ),
                (
                    "rich",
                    "充分扩写",
                    "充分铺展玩家本轮输入：把主要篇幅投入到细致演绎 {{user}} 本轮的动作细节、台词质感与在场人物逐拍的即时反应上，按时间顺序层层接招、写透当下张力与氛围，不草率略过，也不急于强行跳往下一场事件。",
                    "细致扩写本轮互动，写透当下",
                ),
            ],
        ),
        axis(
            "difficulty",
            "剧情难度",
            "realistic",
            &[
                (
                    "realistic",
                    "写实",
                    "剧情难度采用写实标准：一切结果锚定既定事实、能力边界与各方利益；盟友、对手与旁观者依自身立场、信任与规矩行事，解决一处问题不自动抹平其他隐患，让风险与选择留下真实的收益、代价与延续影响。",
                    "写实后果",
                ),
                (
                    "high-pressure",
                    "高压",
                    "剧情难度采用高压现实：外部阻力、既有危机与人际后果会随时间持续叠加，不因主角光环或一时温情轻易化解；失误与破绽直接冲击信任、地位与核心处境，护住一头往往要付出另一头的代价。亲密私密场景中保持在场聚焦，把压力内化为人物间的博弈与克制，场外危机在散场后兑现。",
                    "高压现实，失误承担硬代价",
                ),
                (
                    "favorable",
                    "偏爱",
                    "剧情难度采用清醒偏爱：角色依然聪明、有原则与锋芒，不盲目降智或廉价吹捧，但在合理契机下会对 {{user}} 展现克制的偏心——给出优先关注、留足台阶、适度让步或容忍试探；不违背死仇设定与已骰出的失败结果。",
                    "清醒偏爱，合理让步不降智",
                ),
            ],
        ),
        axis(
            "dialogue-ratio",
            "对白占比",
            "natural",
            &[
                ("natural", "自然", "", ""),
                (
                    "balanced",
                    "均衡（约半）",
                    "对白占比保持均衡（约 45%–55% 为直接口头对白）：让自然鲜活的对话与具体动作、道具互动大致一比一配合，不同说话人清晰分段，压缩静态环境堆砌；独处、潜行、激烈动作或高感官场景自然让位。",
                    "对白与动作各半",
                ),
                (
                    "high",
                    "多对白（约八成）",
                    "对白占比提高至对白主导（约 75%–85% 为直接口头对白）：主要靠节奏明快的对话交锋、停顿与语气转折推进局面，旁白收束为精准的姿态、视线与动作微锚（连续 2–3 句裸对白后补一处动作落点，防白房悬浮）；严守防抢话边界，独处、潜行或重动作场景自然让位。",
                    "对白为主（约八成）",
                ),
            ],
        ),
    ];
    let components = [
        ("character-integrity", "底线与边界", "人物独立与高主动", true,
         "角色有自身利益、主动行动欲与情绪惯性，不讨好不空转",
         "每个角色依自身性格、利益、日程与交情主动行事，有自己的打算与争取欲，不围着 {{user}} 空等指令，也不无条件附和或强行和解。区分情绪转移与消解：新刺激可让旧情绪退居背景，但不会一秒清空既有矛盾与戒心。"),
        ("epistemic-honesty", "底线与边界", "信息边界不读心", true,
         "严守角色所知范围，不剧透、不读心，不篡改已定事实",
         "严格区分旁白、玩家内心与角色实际可见听闻的信息；角色仅凭亲历、听闻、痕迹或有限推断行事，允许误判与信息差。严守已定事实不自相矛盾，但不妨碍按世界逻辑自然生长新人物、新访客与新事态。"),
        ("real-advancement", "推进与文笔", "实质推进与时长剪裁", true,
         "每轮产生真实状态位移，过渡一句带过，允许世界主动出招",
         "每轮必须完成至少一次真实的状态位移——让行动落地出结果、让现实阻力或新变故介入，或让相关人物带着自身事务主动推动局面。上下文只是起点，按世界逻辑让来客、动静、日程变化与连锁后果自然入场。拆信、取物、赶路等低价值过渡一句带过或直接略过，绝不把展示信息本身当成整轮推进。"),
        ("active-handoff", "推进与文笔", "实质落点·禁静物摆拍", true,
         "道具用完即翻篇，停在活事件或抉择点，禁氛围余韵收尾",
         "绝不以感官描写和物件特写代替情节推进；同一小道具（一封信、一件器物、一杯茶）完成信息触发后立刻翻篇。写到具体事件已展开、互动或抉择压力已摆在眼前时立即停笔交棒，严禁补写风声、光影、天色、钟声、物件静置等氛围摆拍段，也不做总结升华、强行闭环或抛选项式提问。"),
        ("anti-slop-prose", "推进与文笔", "硬去 AI 八股与紫文", true,
         "封杀否定对照腔、预制氛围词与固定三段模具，直白白描",
         "用准确动词与名词推进画面，砍掉长嵌套定语、抽象情绪标签与装饰性堆砌。禁用否定对照腔（「不是……而是……」「并非……只是……」「既不……也不……」「没有……只有……」），禁用预制氛围词槽（「一抹/一丝/一阵/一股 + 抽象名词」「微不可察」「几不可闻」「隐约浮着」「特有的」），写完动作与对白不再追加旁白解释。主动变化起手方式与段落长短，打破「光影开场→慢动作细节→景物收尾」的固定模具。"),
        ("distinct-dialogue", "推进与文笔", "活人对白去旁白", true,
         "对白直给、有辨识度，允许连发交锋，不句句插神态解说",
         "对白面向眼前的交谈对象，依彼此已知内容自然省略，允许插话、停顿、改口、只答一半或岔开话题。用称呼、句长与处事习惯区分声音，做到遮去姓名仍能辨认说话人；允许连续多轮干脆交锋，不必每句对白前后都插动作神态或解释潜台词。"),
        ("flavor-cinematic", "文风开关", "文风 · 电影镜头", false,
         "强画面调度与动作节拍，靠站位、视线与停顿制造张力",
         "用电影机位组织场景：靠人物站位、视线切换、空间阻隔与干净动作节拍拉出戏剧张力，少写内心独白。冲突瞬间放慢给特写，场景衔接硬切利落，只保留直接影响注意与因果的声光触感。"),
        ("flavor-literary", "文风开关", "文风 · 文学质感与自由间接引语", false,
         "贴近人物主观语感与克制意象，有文学味但不堆砌辞藻",
         "贴近当下主要人物的私人视角，用自由间接引语把即时念头、犹豫与偏见自然渗入叙述，不另起旁白剖析心理。追求准确新鲜的白描与贴合人物阅历的克制意象，保留句子韵律，但依然严禁空洞抒情与原地停滞。"),
        ("flavor-noir-mystery", "文风开关", "文风 · 悬疑冷峻", false,
         "严控信息释放顺序与证词矛盾，线索紧跟现实行动压力",
         "保持冷峻克制的调查与博弈笔调，精准控制信息显露顺序，让物证细节与人物说辞的矛盾经得起回看，绝不提前剧透真相。每抛出一处异常或线索，须同步带出紧迫的现实动向、人际试探或时间压力，而非干巴巴陈列文档。"),
        ("flavor-slice-of-life", "文风开关", "文风 · 轻快日常", false,
         "松弛鲜活的生活气与机锋幽默，拒绝靠吃喝水日常",
         "保持松弛明快的现代口语与生活气息，捕捉相处里的真实反差、默契与轻幽默，不强行制造狗血冲突。主动发掘吃喝之外的新鲜日常事务、共同计划与小意外，让平淡日子也有具体盼头与互动乐趣。"),
        ("flavor-dark-stakes", "文风开关", "文风 · 黑暗现实与硬后果", false,
         "直面利益冲突、恶意与沉重代价，绝不粉饰或强行圆满",
         "忠于人物真实动机与现实因果，直面利益倾轧、恶意、算计与令人不适的处境。绝不为求温和安全而淡化伤害、洗白动机或安排廉价和解；允许计划失败与关系破裂，让每次抉择留下真实且持续的后果。"),
        ("consequential-action", "场景与调度", "硬核因果与成败代价", false,
         "行动有明确成败边界，失败留下代价或新线索改变下一次尝试",
         "无实质阻碍的常规动作直接成功；面对风险、博弈或能力门槛时明确交代阻力与代价，绝不让角色靠光环包办一切。一次失败须留下具体损失、暴露破绽或换来新情报，切实改变下一步局势，绝不原地重试。"),
        ("lateral-cast", "场景与调度", "配角横向群像", false,
         "允许在场配角直接交锋协作，不必句句转向玩家中转",
         "场内多名角色各有事务、立场或分歧时，允许他们直接彼此交谈、配合、试探或争执，不必把所有话都转向 {{user}}；同时让场外重要角色保持各自行动线，在合适时机自然交汇并留出玩家介入的空隙。"),
        ("physical-continuity", "场景与调度", "严格物理与空间连续", false,
         "高动作/密室场景专用：严盯站位、双手占用、视线遮挡与物件去向",
         "严格遵循当下站位距离、姿态、双手占用、随身物件去向与视线听觉遮挡，避免动作瞬移或道具凭空出现。仅在影响动作成立、潜行博弈或因果判断时点出物理细节，绝不为交代摆位而写静态陈设清单。"),
    ].into_iter().map(|(id, category, title, recommended, summary, content)| StyleComponent {
        id: id.into(),
        category: category.into(),
        title: title.into(),
        recommended,
        summary: summary.into(),
        content: content.into(),
    }).collect::<Vec<_>>();
    let recipes = vec![NarrativeStyle {
        id: "builtin-grounded-narrative".into(),
        name: "通用叙事".into(),
        group: Some("内置".into()),
        summary: "一套大一统叙事底座：上方 7 轴自由调节视角、节奏、篇幅、抢话、复述、难度与对白，下方保留固定底盘与可选文风".into(),
        instructions: "以干净、凝练、有推进力的现代汉语讲故事。优先写具体动作、直接交锋与真实因果，用准确动词和名词撑起画面，不靠空洞辞藻和环境抒情凑字数。".into(),
        blocks: components
            .iter()
            .map(|c| StyleBlock {
                id: c.id.clone(),
                title: c.title.clone(),
                content: c.content.clone(),
                enabled: c.recommended,
            })
            .collect(),
        axes: axes.clone(),
        is_default: true,
        deleted_at: None,
    }];
    StyleCatalog {
        recipes,
        axes,
        components,
    }
}

#[test]
fn builtin_axes_fit_the_complete_tail_and_map_director_settings() {
    let mut style = style_catalog().recipes.remove(0);
    let combinations = style
        .axes
        .iter()
        .map(|a| a.options.len())
        .product::<usize>();
    assert_eq!(combinations, 4 * 4 * 4 * 3 * 3 * 3 * 3);
    for mut n in 0..combinations {
        for axis in &mut style.axes {
            axis.selected
                .clone_from(&axis.options[n % axis.options.len()].id);
            n /= axis.options.len();
        }
        let anchor = style.tail_anchor();
        assert!(
            anchor.chars().count() <= STYLE_TAIL_ANCHOR_MAX_CHARS,
            "{anchor}"
        );
        assert!(
            anchor.ends_with("禁否定对照与紫文 · 道具翻篇，停在具体事件或抉择点，禁景物静物收尾。")
        );
        assert_eq!(
            serde_json::json!(style.effective_pace()),
            style.axes[1].selected
        );
        assert_eq!(
            serde_json::json!(style.effective_length()),
            style.axes[2].selected
        );
    }
    style
        .axes
        .retain(|axis| !matches!(axis.id.as_str(), "pace" | "length"));
    assert_eq!(style.effective_pace(), NarrativePace::Adaptive);
    assert_eq!(style.effective_length(), NarrativeLength::Adaptive);
}

pub(super) fn sync_builtin_styles(c: &Connection) -> Result<()> {
    // Version zero belongs to factory data. Keep user and LAN revisions untouched.
    c.execute(
        "DELETE FROM narrative_styles WHERE updated_at=0 AND deleted_at IS NULL AND id IN (?,?,?,?)",
        RETIRED_BUILTIN_STYLE_IDS,
    )?;
    for mut recipe in style_catalog().recipes {
        recipe.is_default = !c.prepare(
            "SELECT 1 FROM narrative_styles WHERE id<>? AND deleted_at IS NULL AND is_default=1",
        )?.exists([&recipe.id])?;
        c.execute(
            "UPDATE narrative_styles SET data=?1
             WHERE id=?2 AND updated_at=0 AND deleted_at IS NULL AND data<>?1",
            params![encode(&recipe)?, recipe.id],
        )?;
    }
    Ok(())
}

pub fn seed(c: &Connection) -> Result<()> {
    for recipe in style_catalog().recipes {
        c.execute(
            "INSERT INTO narrative_styles(id,data,updated_at) VALUES(?,?,0)",
            params![recipe.id, encode(&recipe)?],
        )?;
    }
    providers::configure(c, "media", MediaSettings::default())?;
    templates::put(
        c,
        ResourceKind::ImageConnection,
        ImageConnection {
            id: "nai-official".into(),
            name: "NovelAI 官方".into(),
            endpoint: "https://image.novelai.net".into(),
            ..Default::default()
        },
    )?;
    let prompts = [
        ImagePromptPreset {
            id: "nai-v5-illustration".into(),
            name: "NAI V5 Full 单图预设".into(),
            builtin: true,
            backend_type: Nai,
            note: "适配 NovelAI V5 Full 单图：标签＋分层自然语言构图、四级 rating、多角色交互与完整 UC 分工".into(),
            system_rules: [NAI_V5_RULES, SHARED_CORE_VISUAL_RULES, NAI_UC_DIVISION_RULE].join("\n\n"),
            context_template: ILLUSTRATION_CONTEXT_TEMPLATE.into(),
            ..Default::default()
        },
        ImagePromptPreset {
            id: "nai-v45-illustration".into(),
            name: "NAI V4.5 Full 单图预设".into(),
            builtin: true,
            backend_type: Nai,
            note: "适配 NovelAI V4.5 Full 单图：标签主导＋简短英文关系、512 token 精炼预算与四级 rating/UC 规范".into(),
            system_rules: [NAI_V45_RULES, SHARED_CORE_VISUAL_RULES, NAI_UC_DIVISION_RULE].join("\n\n"),
            context_template: ILLUSTRATION_CONTEXT_TEMPLATE.into(),
            ..Default::default()
        },
        ImagePromptPreset {
            id: "nai-v5-manga".into(),
            name: "NAI V5 一图多格预设".into(),
            builtin: true,
            backend_type: Nai,
            note: "适配 NovelAI V5 Full 单图多格：一张图直出 3~4 格分镜、同角色跨格分槽、180° 轴线与画内气泡".into(),
            system_rules: [NAI_MANGA_RULES, SHARED_CORE_VISUAL_RULES, NAI_UC_DIVISION_RULE].join("\n\n"),
            context_template: ILLUSTRATION_CONTEXT_TEMPLATE.into(),
            multi_panel: true,
            ..Default::default()
        },
        ImagePromptPreset {
            id: "nai-v5-comic-panel".into(),
            name: "NAI V5 多格漫画分镜预设".into(),
            builtin: true,
            backend_type: Nai,
            note: "专用于 NAI V5 Full 多格漫画模式：继承单图标签×分层自然语言、四级分级与完整 UC 分工，强化跨格持续事件继承、180° 正反打、格面积景别分工与局部特写 suppressStatic".into(),
            system_rules: [NAI_COMIC_PANEL_RULES, SHARED_CORE_VISUAL_RULES, NAI_UC_DIVISION_RULE].join("\n\n"),
            context_template: COMIC_CONTEXT_TEMPLATE.into(),
            ..Default::default()
        },
        ImagePromptPreset {
            id: "comfy-anima-illustration".into(),
            name: "ComfyUI Anima 单图预设".into(),
            builtin: true,
            backend_type: ComfyUi,
            note: "适配 ComfyUI Anima 单图：Danbooru 标签 basePrompt ＋ 镜头事实英文自然语言 nlPrompt（全局负向）".into(),
            system_rules: [ANIMA_RULES, SHARED_CORE_VISUAL_RULES, GLOBAL_ONLY_UC_RULE].join("\n\n"),
            context_template: ILLUSTRATION_CONTEXT_TEMPLATE.into(),
            ..Default::default()
        },
        ImagePromptPreset {
            id: "comfy-moss-illustration".into(),
            name: "ComfyUI Moss 单图预设".into(),
            builtin: true,
            backend_type: ComfyUi,
            note: "适配 ComfyUI Moss 单图：连贯英文自然语言描述、四级直白表达与全局负向规范".into(),
            system_rules: [MOSS_RULES, SHARED_CORE_VISUAL_RULES, GLOBAL_ONLY_UC_RULE].join("\n\n"),
            context_template: ILLUSTRATION_CONTEXT_TEMPLATE.into(),
            ..Default::default()
        },
        ImagePromptPreset {
            id: "openai-illustration".into(),
            name: "OpenAI 自然语言单图预设".into(),
            builtin: true,
            backend_type: OpenAi,
            note: "适配 OpenAI 兼容生图单图：清晰英文自然语言镜头描述与多角色空间关系（无负面词字段）".into(),
            system_rules: OPENAI_RULES.into(),
            context_template: ILLUSTRATION_CONTEXT_TEMPLATE.into(),
            ..Default::default()
        },
        ImagePromptPreset {
            id: "openai-manga".into(),
            name: "OpenAI 一图多格预设".into(),
            builtin: true,
            backend_type: OpenAi,
            note: "适配 OpenAI 兼容生图（含 GPT-Image / Gemini）自然语言单图多格：清晰竖页分镜、中/英文短对白气泡与角色跨格连贯（无负面词字段）".into(),
            system_rules: OPENAI_MANGA.into(),
            context_template: ILLUSTRATION_CONTEXT_TEMPLATE.into(),
            multi_panel: true,
            ..Default::default()
        },
];
    for prompt in prompts {
        templates::put(c, ResourceKind::ImagePromptPreset, prompt)?;
    }
    let styles = [
        ImageStylePreset {
            id: "nai-default-style".into(),
            name: "NAI 默认画风".into(),
            builtin: true,
            backend_type: Nai,
            positive_prefix: "very aesthetic, masterpiece".into(),
            positive_suffix: "no text".into(),
            negative_prompt: NAI_V5_HEAVY_UC.into(),
            is_default: true,
            ..Default::default()
        },
        ImageStylePreset {
            id: "nai-manga-clean".into(),
            name: "NAI 一图多格轻量底线".into(),
            builtin: true,
            backend_type: Nai,
            positive_prefix: "best quality, very aesthetic, masterpiece, absurdres, clean lineart, delicate linework".into(),
            negative_prompt: "lowres, artistic error, film grain, scan artifacts, worst quality, bad quality, jpeg artifacts, very displeasing, chromatic aberration, dithering, halftone, screentone, logo, too many watermarks, negative space, blank page".into(),
            ..Default::default()
        },
        ImageStylePreset {
            id: "comfy-default-style".into(),
            name: "ComfyUI 通用画风".into(),
            builtin: true,
            backend_type: ComfyUi,
            positive_prefix: "masterpiece, best quality, detailed illustration".into(),
            negative_prompt: "lowres, bad anatomy, bad hands, worst quality, low quality, jpeg artifacts, watermark, text".into(),
            ..Default::default()
        },
        ImageStylePreset {
            id: "openai-default-style".into(),
            name: "OpenAI 通用画风".into(),
            builtin: true,
            backend_type: OpenAi,
            positive_prefix: "High-quality anime illustration style, crisp linework, refined lighting and shading.".into(),
            ..Default::default()
        },
];
    for style in styles {
        templates::put(c, ResourceKind::ImageStylePreset, style)?;
    }
    templates::put(
        c,
        ResourceKind::ImageProfile,
        ImageProfile {
            id: "nai-5".into(),
            name: "NAI V5".into(),
            connection_id: Some("nai-official".into()),
            llm_preset_id: Some("nai-v5-illustration".into()),
            default_style_preset_id: Some("nai-default-style".into()),
            nai_params: Some(NaiSamplingParams::default()),
            is_default: true,
            ..Default::default()
        },
    )?;
    Ok(())
}
