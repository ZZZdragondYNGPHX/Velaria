# 工作区入口

使用简体中文。唯一架构与契约总纲见 [新生架构总纲](docs/REBORN_ARCHITECTURE.md)，构建与插件手册见 [文档目录](docs/README.md)。

- 不考虑旧格式/旧数据库兼容，不兼容 SillyTavern 角色卡导入，所有实现以纯净、简洁、可维护为最高准则。
- 构建与缓存统一放在同级外置目录 `../VelariaBuild`（后端 `CARGO_TARGET_DIR="$(cd .. && pwd)/VelariaBuild/backend-target"`，前端先 `source scripts/app/env.sh`）。
- 严格区分主控与实施职责，所有改动须通过最小有效编译与测试验证，并经独立只读审查官复核。
