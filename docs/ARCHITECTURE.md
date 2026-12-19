# 农大校园 App 架构边界规则

> 适用范围：仓库根目录（Flutter 校园 App，包名 `nongda`，SDK 包 `nongda_core`）。
> 规则由 `tools/arch_rules.dart` 实现，`tools/check_boundaries.dart`（命令行/CI）与 `test/architecture_test.dart`（测试）共用同一套逻辑。

## 一、四个插线板

业务功能不再互相直接 `import`，统一通过下面四个「插线板」接线：

| # | 插线板 | 位置 | 职责 |
|---|--------|------|------|
| ① | WebView 站点配置表 | `lib/core/site_registry.dart` | 登记所有经 WebView 打开的站点（标题、入口 URL、登录态标志、注入 CSS/UA、zoom 等）。业务页只按 `id` 取 `SiteConfig`，不再各自内联参数；`url == null` 表示运行时才能确定（缴费换票、校园卡带 openid）。 |
| ② | 功能入口表 | `lib/core/feature_registry.dart` | 登记服务页/首页各功能入口（图标、标题、`builder`、`key`/`aliases`、`FeatureGroup.study/life`）。`services_page.dart` 只遍历入口表，不再逐个 import 各 feature 页面。该文件是组合根，允许 import 各 feature。 |
| ③ | 校园数据网关 | `third_party/nongda_core` | 纯 Dart 校园服务 SDK。页面只 import 顶层导出 `package:nongda_core/nongda_core.dart`（其内部再 `export 'src/...'`）。当前 `lib/` 下 42 个文件使用该顶层导出。 |
| ④ | 待办/提醒板 | `lib/core/todo_board.dart` | 跨功能待办与提醒的统一登记板（其他 feature 通过 `CampusScope.of(ctx).todoBoard` 投递待办/提醒，不直接依赖 `lib/features/todo/`）。底层仍是 `TodoStore` + `nongda/alarm` 通道，存储 key 与 JSON 结构不变。 |

## 二、依赖方向规则

```
lib/features/<x>/  ──►  lib/core/  lib/theme/  lib/widgets/  lib/features/<x>/   ✅
lib/features/<x>/  ──►  lib/features/<y>/  (x ≠ y)                              ❌ 除非白名单登记
lib/features/<x>/  ──►  package:nongda/core/registry（插线板）                    ✅
lib/features/<x>/  ──►  package:nongda_core/nongda_core.dart（顶层导出）           ✅
lib/features/<x>/  ──►  package:nongda_core/src/...（内部实现）                    ❌ 永远禁止
```

1. **`lib/features/<x>/` 只能 import**：`lib/core/`、`lib/theme/`、`lib/widgets/`、`lib/features/<x>/` 自己的文件（含 `part`/`part of`），以及外部包（`package:flutter/...`、`package:nongda_core/nongda_core.dart`）。
2. **跨功能 import 须登记白名单**：`lib/features/<x>/` 引用 `lib/features/<y>/`（x ≠ y）时，必须在 `tools/architecture_allow.dart` 的 `kCrossFeatureAllow` 登记 `'x -> y'`，并加注释写明用途与「待清理」。不区分 `import` 与 `export`，也不区分 `package:nongda/features/...` 与相对路径 `../<y>/...`；条件 import 的备选 URI 同样检查。
3. **白名单只放行单向的一对**：登记 `'home -> todo'` 不放行 `todo -> home`。
4. **业务代码只能使用 `nongda_core` 顶层导出**：`package:nongda_core/src/...`（以及相对路径落入 `third_party/nongda_core/lib/src/...`）一律违规，没有任何白名单可登记。
5. **组合根例外**：`lib/core/feature_registry.dart` 是唯一登记各 feature 的入口表，因此允许它 import 各 feature；其余 `lib/core/` 文件仍不应反向依赖 feature。
6. 四个插线板本身（`site_registry.dart`、`feature_registry.dart`、`todo_board.dart`）、`lib/app.dart`、`lib/main.dart` 属于装配层，不在 `features/<x>/` 规则约束内。

### 现有白名单（14 对，17 处命中，均标「待清理」）

| 源 → 目标 | 命中行数 | 涉及文件 | 用途 |
|-----------|---------:|----------|------|
| bus → webapp | 1 | `lib/features/bus/campus_bus_h5_page.dart` | 复用 `WebAppPage` |
| finpay → webapp | 1 | `lib/features/finpay/finpay_page.dart` | 复用 `WebAppPage` |
| sam → webapp | 1 | `lib/features/sam/sam_page.dart` | 复用 `WebAppPage` |
| sports → webapp | 1 | `lib/features/sports/sports_page.dart` | 复用 `WebAppPage` |
| wallet → webapp | 1 | `lib/features/wallet/campus_card_web_page.dart` | 复用 `WebAppPage` |
| home → electricity / scores / library / wallet | 各 1 | `lib/features/home/home_page.dart` | 首页快捷入口 |
| home → timetable / todo | 各 2 | `lib/features/home/home_page.dart`、`lib/features/home/home_shell.dart` | 首页/底部导航路由 |
| home → profile / services | 各 1 | `lib/features/home/home_shell.dart` | 底部「我的」「服务」 |
| notices → timetable | 1 | `lib/features/notices/notices_page.dart` | 复用 `course_reminder_scheduler` |
| profile → timetable | 1 | `lib/features/profile/profile_page.dart` | 跳转课表页 |

> 说明：`services → 各 feature` 原先由 `services_page.dart` 逐个 import 各页面，现改为遍历 `FeatureRegistry`（插线板 ②），当前扫描已无该组跨功能 import，故不在白名单中。清理某对后请从 `tools/architecture_allow.dart` 删除对应条目。

## 三、检查器怎么跑

```powershell
# 仓库根目录
cd <repo>
dart run tools\check_boundaries.dart   # 0 = 无未登记违规；1 = 有违规
flutter test test\architecture_test.dart
flutter analyze
```

- 输出格式：先给计数（扫描文件数 / 白名单条目数 / 未登记违规数按 `cross-feature`、`core-src` 分类），再逐条输出 `文件:行: [kind] 说明`；全部合规时不打印命中行，退出码 0。
- 接入 CI / 发布门：在 `flutter analyze` 之后追加 `dart run tools/check_boundaries.dart`，非 0 退出即阻断。
- 基线（2026-12-19）：扫描 `lib/**/*.dart` 共 97 个文件；登记前原始违规 17 条（cross-feature=17、core-src=0）；登记后未登记违规 0 条。
- 新增违规（未登记的跨功能 import，或任意 `nongda_core/src/` 引用）→ 检查器退出码 1、`architecture_test.dart` 失败。

## 四、新功能 checklist

新建 feature 时按顺序：

1. **建目录与骨架**：`lib/features/<x>/` 下建 `models/`（数据模型）、`api/`（取数/调用 `nongda_core` 网关或 `lib/core/`）、`<x>_page.dart`（UI 入口）。
2. **只依赖允许的层**：只 import `lib/core/`、`lib/theme/`、`lib/widgets/` 与本目录文件；取数走 `package:nongda_core/nongda_core.dart` 顶层导出，禁止 `nongda_core/src/`。
3. **插线板登记**：
   - 新功能入口 → 在 `lib/core/feature_registry.dart` 登记 `FeatureEntry`（图标、标题、builder、key/aliases、分组）；
   - 新 WebView 站点 → 在 `lib/core/site_registry.dart` 登记 `SiteConfig`（id、标题、url、登录态/CSS/UA），业务页按 id 取用；
   - 跨功能投递待办/提醒 → 走 `lib/core/todo_board.dart`，不要把 `features/todo/` 的 import 带进新功能。
4. **确需跨功能依赖**：先在 `tools/architecture_allow.dart` 增加 `'<x> -> <y>'` 并注释用途与「待清理」，评审后再用；否则改走 `lib/core/` 提供的接口。
5. **fixture 测试**：在 `test/` 为解析器/模型/状态逻辑补 fixture 测试（不依赖真实登录/网络）。
6. **收尾验收**：`flutter analyze`（必须 `No issues found`）→ `flutter test test/architecture_test.dart` → `flutter test` → `dart run tools/check_boundaries.dart`。
