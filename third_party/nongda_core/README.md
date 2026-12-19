# nongda_core

农大校园的核心业务与协议层 SDK，纯 Dart，湖南农业大学校园系统解析逻辑。

## 结构

- `lib/src/auth`：登录、会话、CIMS 与门户身份
- `lib/src/bootstrap`：API 组装与凭据来源
- `lib/src/contracts`、`models`、`parsers`、`services`：各业务网关
- `lib/src/server`：可选的服务器代理网关
- `lib/src/utils`：学期等工具

## 使用

```yaml
dependencies:
  nongda_core:
    path: third_party/nongda_core
```

```dart
import 'package:nongda_core/nongda_core.dart';
```