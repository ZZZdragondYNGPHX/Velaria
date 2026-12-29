# Velaria

Velaria 是面向 Linux、Windows 和 Android 的互动叙事与剧本创作工具。Rust 内核管理世界、存档和模型调用，Flutter 客户端提供舞台、资源库和设置三个入口。

## 核心特性

- **舞台**支持书页与气泡阅读、划词改写、插画和朗读。分支与书签共享历史，重生成可保留原走向。导演台支持开拍前预审、导演耳麦、事件弧和局势时钟。
- **资源库**提供剧本编辑、HTML 预览、本地体检与临时试演。演员、世界、风格、技艺和玩家身份可跨作品复用。
- **设置**集中管理 OpenAI Chat / Responses、Anthropic、Gemini 和 Ollama 等模型连接、媒体服务与扩展。支持本地或 WebDAV 快照备份，可用口令加密。局域网设备间可直接进行端到端加密增量同步。

**ChronoWeave 认知图谱**记录事实、证据、知情途径与角色态度。严格视角按角色裁剪召回内容，保留人物之间的信息差。提示词冻结稳定前缀，将本轮变化放在末尾，以 95% KV Cache 复用为目标。实际命中率取决于模型服务和对话内容。

## 游戏卡与插件

- **`.vela` 游戏卡**（`velaria-scenario-v2`）是自包含 ZIP，可携带剧本、演员、世界、轨道、`ui.html`、`data/*.json` 和在 Boa 沙箱中运行的 `hooks/*.js`。玩法可用零 Token 原子提交更新世界与存档。设置 `stageMode: "immersive"` 后，自定义界面可接管单机全舞台，通过 `Velaria.story` 接收增量剧情。可选远程图床由 `mediaOrigins` 声明，宿主通过同源代理加载并独立缓存。
- **`.velaplugin` 插件**（`velaria-plugin-v2`）可提供界面面板、生命周期 Hook、快捷动作和模型槽位。安全模式默认开启，请仅为可信内容关闭。

内置示例见 [重生高中之我的大脑有AI.vela](samples/重生高中之我的大脑有AI.vela)，界面扩展示例见 [extension-story-stats.json](samples/extension-story-stats.json)。

## 目录结构

```text
Velaria/
├── Cargo.toml            # Rust Workspace（根目录）
├── Cargo.lock
├── rust-toolchain.toml
├── flutter_rust_bridge.yaml
├── app/                  # Flutter 客户端（Linux / Windows / Android）
├── crates/               # domain / api / storage / ai / runtime / cli / native
├── sdk/                  # schema/api-v1.json、dart/ 与 tools/generate_dart.py
├── scripts/              # rust/ 与 app/ 构建、打包、验收脚本
├── docs/                 # 架构总纲、构建指南、插件与创作者 SDK 手册、第三方许可证
├── samples/              # 内置自包含剧本样例与示例扩展包
└── .github/workflows/    # Windows 发行流水线
```

## 快速开始

以下命令从仓库根目录运行，构建目录为同级的 `../VelariaBuild`。详细环境准备与跨平台打包见 [构建与验收指南](docs/BUILDING.md)。

```sh
# 1. 构建 Rust 原生动态库并运行后端全量测试
export CARGO_TARGET_DIR="$(cd .. && pwd)/VelariaBuild/backend-target"
cargo test --workspace
cargo build -p native-adapter -p headless-cli

# 2. 运行 Flutter 前端（Linux 桌面）
bash scripts/app/run.sh

# 3. 校验剧本或插件包（story-cli）
cargo run -p headless-cli -- check samples/重生高中之我的大脑有AI.vela --json
```

## 文档导航

- [文档总目录](docs/README.md)
- [新生架构总纲](docs/REBORN_ARCHITECTURE.md)
- [构建、打包与验收指南](docs/BUILDING.md)
- [剧本与插件开发手册（SDK）](docs/PLUGIN_SDK.md)
- [Rust 内核](crates/README.md) · [本机契约与 Dart SDK](sdk/README.md) · [Flutter 前端](app/README.md)

## 许可证

Velaria 采用 [PolyForm Noncommercial License 1.0.0](LICENSE)，允许在许可条款规定的非商业用途范围内使用、修改和分发。第三方组件适用各自的[许可证与声明](docs/licenses/)。
