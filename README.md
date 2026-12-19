# 农大校园

湖南农业大学第三方校园客户端（Flutter，Android 优先）。个人开发，非官方，与学校官方无关。

> 本项目基于 [自在东湖 ChillEast](https://github.com/SoilZhu/ChillEast)（MIT License，Copyright (c) 2026 SoilZhu）二次开发，在原项目基础上修改与扩展，并以 MIT 协议开源。上游项目的名称、Logo、标识与域名不在 MIT 授权范围内（见上游 TRADEMARK.md）；本项目名称为「农大校园 / com.joker.nongda」。

## 功能

- 统一身份认证登录（芯盾 CIMS，RSA 加密后本机直连学校 SSO）
- 课表、成绩、考试、作业、通知、空教室、图书馆座位
- 校园卡：付款码、充值、流水；电费充值
- 体育馆预约、教学评价、校园网充值、宝宝巴士（实时公交 / 校园地图）
- 待办与课程提醒、更新检查、反馈与崩溃上报

## 下载

- 下载页（自建镜像 + GitHub 备用）：https://fufubot.xyz/dl/nongda/
- GitHub Releases：https://github.com/Jokerer1/nongda-downloads/releases

仅提供 `arm64-v8a` APK（minSdk 24 / targetSdk 36）。

## 构建

需要 Flutter 3.50+（stable）与 Android SDK（platform 36 / build-tools 36）。

> Windows 上工程路径不要包含非 ASCII 字符（Dart AOT 的已知限制）；`android/gradle.properties` 里的 `android.overridePathCheck=true` 只关闭 AGP 的告警，不能解决根本问题。

```bash
flutter pub get
flutter build apk --debug        # 没有签名配置时用 debug 签名
```

release 构建需要自行创建（且不要提交）`android/key.properties`：`storeFile`、`storePassword`、`keyAlias`、`keyPassword`：

```bash
flutter build apk --release --target-platform android-arm64
```

产物在 `build/app/outputs/flutter-apk/`。

## 结构

```
lib/                       应用代码（core/ 注册表与控制器，features/ 各功能）
third_party/nongda_core    业务 SDK（纯 Dart，vendored；源自 chilleast_core）
tools/                     架构边界检查、pub 代理脚本
docs/                      架构说明与接口契约
test/                      flutter test 用例
```

> 服务端实现不随本仓库公开；接口契约见 docs/更新与反馈_接口契约.md，可按契约自行实现。

## 凭据与隐私

- 学号、密码只在内存中使用，进程结束即消失；密码在本机用学校下发的 RSA 公钥加密后直连 `sso.hunau.edu.cn`，不经过第三方服务器。
- 会话 cookie 使用系统密钥库（Android Keystore）加密后保存在本机；退出登录即清空。
- 更新检查、反馈、崩溃与匿名事件统计走作者自建服务 `fufubot.xyz/nongda`，仅用于排障与版本统计，不包含学号、姓名、密码等登录凭据。自建部署时请修改服务地址（见 `docs/更新与反馈_接口契约.md`）。
- release 构建关闭 WebView 调试、关闭明文 HTTP（仅保留必要域名白名单）、`allowBackup=false`。

## 关于 third_party/nongda_core

业务 SDK 在 `third_party/nongda_core`，纯 Dart 实现，源自上游 [chilleast_core](https://github.com/SoilZhu/chilleast_core)（MIT License，Copyright (c) 2026 SoilZhu）；包名与内部引用已改为 `nongda_core`。完整许可文本见 `third_party/nongda_core/LICENSE`，改名说明见 `third_party/nongda_core/VENDOR.md`。

## 已知限制

- 只支持密码登录（RSA）。学校若启用国密 SM2，SDK 会明确报 `cims_sm2_unsupported` 而不是静默失败。
- 触发二次验证（MFA）时无法登录。
- 课表首次同步要逐周请求（默认 20 周），耗时十几秒。
- 同一格有单双周交替的两门课时，两个色块会重叠。
- 部分学校站点通过应用内 WebView 打开，可能随学校页面改版失效。
- 目前只维护 Android 版（arm64-v8a）。

## 许可

- 根目录 [LICENSE](LICENSE)：MIT License（Copyright (c) 2026 SoilZhu / ChillEast；Copyright (c) 2026 Jokerer1，modifications）。
- 第三方组件与来源见 [NOTICE](NOTICE)，上游二次开发说明见 [docs/UPSTREAM.md](docs/UPSTREAM.md)。

## 致谢

- 自在东湖（ChillEast）与 chilleast_core 作者 [@SoilZhu](https://github.com/SoilZhu)
- Flutter 社区与各开源依赖包的作者
