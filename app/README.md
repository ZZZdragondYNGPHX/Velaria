# Velaria Flutter 客户端

面向 Linux、Windows 与 Android 的跨平台应用，经 [Dart SDK](../sdk/dart/README.md) 加载真实 Rust 本机库（`native-adapter`）。设计原则见 [新生架构总纲](../docs/REBORN_ARCHITECTURE.md)。

## 页面结构（三域导航）

| 目录 | 职责 |
|---|---|
| `lib/app/` | 应用外壳、三域导航、桌面退出守卫（`didRequestAppExit`）、主题与异常恢复 |
| `lib/design/` | 暖绒纸页（浅色）/ 暗场剧幕（深色）视觉 Token 与排版体系 |
| `lib/pages/stage/` | 舞台：书页+轻气泡阅读流、无损重刷、划词改写、原位插画、首句即播 TTS 与逐句扫光、分支书签与微前端面板 |
| `lib/pages/library/` | 资源库：剧本书架、全屏 3-Pane 剧本创作工作台（五节点大纲/六类轨道/世界日历/独立实时预览/AI 字段锁共创/0-Token 体检/临时试演）、玩家身份、个人素材库与 30 天回收站 |
| `lib/pages/settings/` | 设置：模型方案、凭据库、媒体参数、本地/WebDAV 快照、局域网 E2E 同步、聚合插件管理、撤销历史、安全模式与按需诊断 |
| `lib/state/` | `AppController`、原生网关桥接（`NativeVelariaGateway`）、流式任务队列与音频调度 |
| `lib/widgets/` | 通用组件与 `engines/` WebView 沙箱桥（剧本的 `story`、`state`、`data` 与插件的 `dispatch`、`kv`） |
| `lib/platform/` | 桌面与移动平台通道（文件选择器、安全窗口、Android 前台保活与崩溃日志） |

## 本地运行与验收

构建产物与数据默认位于外置 `../VelariaBuild/frontend`。从仓库根目录加载环境变量：

```sh
source scripts/app/env.sh
```

常用命令：

```sh
bash scripts/app/native.sh        # 编译当前源码对应的 libnative_adapter.so
bash scripts/app/run.sh           # 构建并启动 Linux 桌面端
(cd app && flutter analyze)   # 静态分析
(cd app && flutter test)      # 全量 Widget 与原生联调测试
```

## 互动面板

工作台宽屏右栏可切换「AI 共创」与「实时预览」，窄屏使用抽屉。经典阅读支持内联互动卡与展开面板，沉浸模式由剧本界面接管舞台。桌面单槽在弹窗期间自动隐藏。三端的剧情增量、动作回执及同源媒体接口见 [剧本与插件开发手册](../docs/PLUGIN_SDK.md)。

Linux 按需加载可选的 `webkit2gtk-4.1`。Windows 构建脚本通过 NuGet 获取 `Microsoft.Web.WebView2` 并静态链接 Loader，运行时使用系统 WebView2 Runtime。桌面缺库时回退到结构化预览。Android 使用系统 WebView。

## 平台打包

- **Linux**：`bash scripts/app/build-linux.sh`，产物输出至 `VelariaBuild/frontend/releases`，自动附带 `docs/licenses/`。
- **Windows**：在 Windows x64 环境运行 `scripts/app/build-windows.ps1 -Release -Verify`，或手动触发 [Windows Release 工作流](../.github/workflows/windows-release.yml)。
- **Android**：`bash scripts/app/build-android.sh --release`，完成后使用 `scripts/app/sign-android-release.sh` 签名；默认开启前台保活服务、`allowBackup="false"` 与 16 KB 对齐。

完整跨平台环境要求与验证矩阵见 [构建与验收指南](../docs/BUILDING.md)。
