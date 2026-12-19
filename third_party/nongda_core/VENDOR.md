# nongda_core 来源与同步记录

本目录是 **vendored 源码**（直接拷贝进本仓库，不是 git submodule，目录内没有 `.git`），由根仓库 `pubspec.yaml` 以 `path: third_party/nongda_core` 依赖：

```yaml
nongda_core:
  path: third_party/nongda_core
```

## 上游

- 上游仓库：<https://github.com/SoilZhu/chilleast_core>
- 上游项目：自在东湖（ChillEast），<https://github.com/SoilZhu/ChillEast>
- 许可证：MIT，`Copyright (c) 2026 SoilZhu`（完整文本见本目录 `LICENSE`；根仓库 `NOTICE` 也包含该声明）
- 本地包名/入口：`nongda_core` / `lib/nongda_core.dart`

## 当前锁定快照

| 项 | 值 |
|---|---|
| 本地版本（`pubspec.yaml`） | `0.2.0` |
| 文件数（根仓库 git 跟踪） | 104 |
| 导入/锁定日期 | 2026-12-18 |
| 根仓库 commit | `71b60b3`（`1.7.29–1.7.43 工作区快照：功能补齐、核心改名、版权与下载优化`，2026-12-18 02:13:24 +0800） |
| 上游 commit | 未记录（导入时未保留；后续补） |

## 本地相对上游的已知改动

- 包名与路径由 `chilleast_core` 改为 `nongda_core`，入口文件 `lib/chilleast_core.dart` → `lib/nongda_core.dart`，相关 `import`、环境变量名和内部字符串一并替换。
- 其余业务/接口改动以根仓库 `git log -- third_party/nongda_core` 为准；未单独维护 patch 文件。
- `LICENSE` 未改，保留 `Copyright (c) 2026 SoilZhu` 与 MIT 全文。

## 同步上游时

1. 先在独立目录拉取上游，确定要同步到的上游 commit，并把它记回上表。
2. 用 `git diff --no-index` 对比本目录与上游源码，人工判断本地改名与业务改动的去留，不要整包覆盖。
3. 更新后运行 `flutter analyze` / 相关测试，确认根仓库 `git status` 只包含预期文件。
