# 构建、打包与验收指南

以下命令均从仓库根目录执行。Velaria 将全部构建产物、依赖缓存与临时数据放在同级外置目录 `../VelariaBuild`（可通过 `VELARIA_BUILD` 覆盖），保持源码树纯净。

## 环境变量

```sh
export VELARIA_BUILD="$(cd .. && pwd)/VelariaBuild"
export CARGO_TARGET_DIR="$VELARIA_BUILD/backend-target"
```

## Rust 调试缓存

开发与测试构建默认保留回溯文件名、行号和增量编译。需要在调试器中查看局部变量时，可单次运行 `CARGO_PROFILE_DEV_DEBUG=full cargo build` 或 `CARGO_PROFILE_TEST_DEBUG=full cargo test`。

Linux 下可选用用户级定时器。服务单元默认使用 `%h/Projects/VelariaBuild`，其中 `%h` 由 systemd 解析为当前用户主目录。若 `VELARIA_BUILD` 位于其他位置，在启用前将已安装单元中的 `ConditionPathExists` 和 `WorkingDirectory` 改为实际路径。

```bash
install -Dm644 scripts/rust/trim_debug_cache.py "$VELARIA_BUILD/tools/trim_debug_cache.py"
install -Dm644 -t "$HOME/.config/systemd/user" scripts/rust/velaria-debug-cache.{service,timer}

# 自定义构建目录时，先调整上面安装的 .service 文件
systemctl --user daemon-reload
systemctl --user enable --now velaria-debug-cache.timer
```

每小时合计检查后端、前端、Android、工作树和主仓默认 `target` 下的 Cargo 调试中间文件。构建或测试占用时跳过本轮。

- 超过 20 GiB 时，先按写入时间从旧到新清理增量缓存，降至阈值即停。
- 仍超限时，按目标平台从旧到新成组清理至少一小时未写入的 `.fingerprint`、`build`、`deps` 和 `examples`。下次构建该目标时需要重新编译依赖。
- 保留调试目录顶层程序与库、Release、下载依赖和模拟器数据。

```sh
python3 -I -B "$VELARIA_BUILD/tools/trim_debug_cache.py" "$VELARIA_BUILD"  # 仅预览
journalctl --user -u velaria-debug-cache.service -n 20
systemctl --user disable --now velaria-debug-cache.timer  # 停用
```

## 全量自动化验证

### 1. Rust 后端

```sh
export CARGO_TARGET_DIR="${VELARIA_BUILD:-$(cd .. && pwd)/VelariaBuild}/backend-target"
cargo build -p native-adapter -p headless-cli
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
cargo fmt --check
```

交叉编译检查（需安装对应 Rust target，配置 MinGW 与 Android NDK 工具链）：

```sh
cargo check --workspace --target x86_64-pc-windows-gnu
cargo check --workspace --target aarch64-linux-android
```

### 2. 本机契约与 Dart SDK

```sh
export CARGO_TARGET_DIR="${VELARIA_BUILD:-$(cd .. && pwd)/VelariaBuild}/backend-target"
cargo run --locked -p api --example schema | diff -u sdk/schema/api-v1.json -
python3 sdk/tools/generate_dart.py --check
(cd sdk/dart && dart pub get --enforce-lockfile && dart analyze && VELARIA_NATIVE_LIBRARY="$CARGO_TARGET_DIR/debug/libnative_adapter.so" dart test)
```

### 3. Flutter 前端

```sh
source scripts/app/env.sh
(cd app && flutter pub get --enforce-lockfile && flutter analyze && flutter test)
bash scripts/app/verify.sh  # Linux 桌面集成测试
```

## 平台运行与发行打包

### Linux 桌面

```sh
bash scripts/app/native.sh             # 构建匹配当前源码的 libnative_adapter.so
bash scripts/app/run.sh                # 启动桌面应用
bash scripts/app/build-linux.sh        # 生成可搬移 Release 归档至 VelariaBuild/frontend/releases
```

互动卡和插件面板可选用系统 `webkit2gtk-4.1`。宿主按需加载 `libwebkit2gtk-4.1.so.0`，构建时无需其开发包。缺库时应用可启动，面板显示结构化预览。安装运行库后可用 `bash scripts/app/verify.sh integration_test/desktop_webview_test.dart` 验证真实 WebView。

### Windows 桌面

在 Windows x64 环境（Flutter Windows 工具链 + Visual Studio C++ 桌面组件 + Rust MSVC + NuGet CLI + Python 3.11+）下执行：

```powershell
.\scripts\app\build-windows.ps1 -Release -Verify
```

构建脚本用 NuGet 获取固定版本的 `Microsoft.Web.WebView2`，通过 `VELARIA_WEBVIEW2_SDK_DIR` 指向 SDK 并静态链接 `WebView2LoaderStatic.lib`。发行包不捆绑浏览器运行时。系统缺少 WebView2 Runtime 或直接构建时未配置 SDK，会显示结构化预览。

GitHub Actions 发行配置见 [windows-release.yml](../.github/workflows/windows-release.yml)。

### Android

```sh
bash scripts/app/build-android.sh --debug
bash scripts/app/build-android.sh --release
bash scripts/app/sign-android-release.sh <构建目录> <发行密钥库> [别名]
```

默认使用 API 24、NDK r28c 与 16 KB ELF LOAD 对齐，并按 [package_android_notices.py](../scripts/app/package_android_notices.py) 自动附带 `docs/licenses/` 第三方许可。

## 更多模块细节

- [Rust 后端运行说明](../crates/README.md)
- [本机契约同步流程](../sdk/README.md)
- [Flutter 客户端目录与脚本说明](../app/README.md)
