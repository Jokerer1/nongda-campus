# 上游来源与衍生说明

- 上游项目：自在东湖（ChillEast），<https://github.com/SoilZhu/ChillEast>，MIT License，Copyright (c) 2026 SoilZhu。
- 核心 SDK 上游：chilleast_core，<https://github.com/SoilZhu/chilleast_core>，MIT License；本仓库 vendor 在 `third_party/nongda_core`，包名与内部引用改为 `nongda_core`（见该目录 `VENDOR.md`）。
- 本仓库基于 ChillEast 二次开发。早期版本直接基于上游代码修改；公开仓库是整理脱敏后的单次提交，不包含上游或本地私有 Git 历史，上游完整历史请见上游仓库。
- 商标边界：MIT 仅授权源代码，不授予使用 ChillEast / 自在东湖 的名称、Logo、标识或域名的权利。本仓库使用自己的项目名「农大校园」与包名 `com.joker.nongda`。

## 本仓库相对上游的主要公开变更

- 1.7.45：安全与隐私加固（release 关闭 WebView 调试、`allowBackup=false`、明文 HTTP 默认关闭 + 域名白名单、遥测 / 崩溃日志去学号姓名、移除客户端硬编码 appKey 等）。
- 1.7.46：自建服务端（更新 / 反馈 / 统计）、`/nongda/download/` 下载别名、充值授权地址由服务端下发。
- 1.7.47：下载源顺序调整（自建别名 → GitHub → 代理兜底）。
- 1.7.48：架构整理（`SiteConfig` / `FeatureEntry` / `TodoBoard` 注册表、`WebAppPage.site` 收口、架构边界检查与文档）。
- 1.7.49：「校园地图」入口更名为「宝宝巴士」。
- 其余差异与功能列表以本仓库代码和 `lib/features/profile/changelog_page.dart` 的更新记录为准。

## 免责

本项目为第三方客户端，不是湖南农业大学官方应用；学校系统接口或页面变更可能导致部分功能失效。
