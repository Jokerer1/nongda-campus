import 'dart:io';

import '../contracts/host_ports.dart';

/// 凭据来源，按优先级从高到低排列。
///
/// 命中第一个非空来源即返回；全部落空时返回 `null`，由调用方决定
/// 是提示用户还是进入"仅使用已持久化 Cookie"的降级模式。
enum CredentialSource {
  /// `--username` / `--password` 启动参数。
  cli,

  /// `NONGDA_USERNAME` / `NONGDA_PASSWORD` 环境变量。
  environment,

  /// 系统 Keyring（macOS Keychain / Windows Credential Manager / Secret Service）。
  keyring,
}

/// 一次凭据解析结果，带来源标记便于日志与排错。
class ResolvedCredentials {
  const ResolvedCredentials(this.credentials, this.source);

  final CampusCredentials credentials;
  final CredentialSource source;

  @override
  String toString() =>
      'ResolvedCredentials(source: ${source.name}, user: '
      '${credentials.username})';
}

/// 从系统 Keyring 读取凭据的最小抽象。
///
/// 默认实现返回 `null`（视为"当前平台无可用 Keyring"）。接入
/// `libsecret` / `security` / `cmdkey` 只需实现此接口并注入。
abstract class KeyringReader {
  Future<CampusCredentials?> read();
}

/// 不做任何事的 Keyring 读取器。
class NoopKeyringReader implements KeyringReader {
  const NoopKeyringReader();

  @override
  Future<CampusCredentials?> read() async => null;
}

/// 通过子进程调用读取 Keyring。
///
/// 覆盖三平台：
/// - macOS：`security find-generic-password`
/// - Linux：`secret-tool lookup`
/// - Windows：暂不支持（返回 `null`），可后续补 `cmdkey`
class CommandKeyringReader implements KeyringReader {
  const CommandKeyringReader({
    this.service = 'nongda',
    this.account = 'default',
  });

  final String service;
  final String account;

  @override
  Future<CampusCredentials?> read() async {
    if (!Platform.isMacOS && !Platform.isLinux) return null;
    final platforms = _commands();
    if (platforms == null) return null;

    try {
      final user = await _run(platforms.username);
      final password = await _run(platforms.password);
      if (user == null || password == null) return null;
      final credentials = CampusCredentials(username: user, password: password);
      return credentials.isValid ? credentials : null;
    } on ProcessException {
      return null;
    }
  }

  ({List<String> username, List<String> password})? _commands() {
    if (Platform.isMacOS) {
      return (
        username: <String>[
          'security', 'find-generic-password', '-s', '$service.user',
          '-a', account, '-w',
        ],
        password: <String>[
          'security', 'find-generic-password', '-s', '$service.password',
          '-a', account, '-w',
        ],
      );
    }
    return (
      username: <String>[
        'secret-tool', 'lookup', 'service', service, 'key', 'username',
      ],
      password: <String>[
        'secret-tool', 'lookup', 'service', service, 'key', 'password',
      ],
    );
  }

  Future<String?> _run(List<String> command) async {
    final result = await Process.run(command.first, command.sublist(1));
    if (result.exitCode != 0) return null;
    final out = (result.stdout as String).trim();
    return out.isEmpty ? null : out;
  }
}

/// 按 `CLI → 环境变量 → Keyring` 分级回退解析凭据。
class TieredCredentialSource {
  TieredCredentialSource({
    this.cli,
    this.environment,
    KeyringReader? keyring,
  }) : _keyring = keyring ?? const NoopKeyringReader();

  /// 直接从命令行传入的凭据（可为空）。
  final CampusCredentials? cli;

  /// 环境变量快照，默认读取当前进程环境。
  final Map<String, String>? environment;

  final KeyringReader _keyring;

  static const String envUsernameKey = 'NONGDA_USERNAME';
  static const String envPasswordKey = 'NONGDA_PASSWORD';

  /// 依次尝试各来源，返回首个可用凭据。
  Future<ResolvedCredentials?> resolve() async {
    final fromCli = cli;
    if (fromCli != null && fromCli.isValid) {
      return ResolvedCredentials(fromCli, CredentialSource.cli);
    }

    final env = environment ?? Platform.environment;
    final envUser = env[envUsernameKey];
    final envPass = env[envPasswordKey];
    if (envUser != null &&
        envUser.trim().isNotEmpty &&
        envPass != null &&
        envPass.isNotEmpty) {
      return ResolvedCredentials(
        CampusCredentials(username: envUser.trim(), password: envPass),
        CredentialSource.environment,
      );
    }

    final fromKeyring = await _keyring.read();
    if (fromKeyring != null && fromKeyring.isValid) {
      return ResolvedCredentials(fromKeyring, CredentialSource.keyring);
    }

    return null;
  }
}

/// 只读 [CredentialStore]：对外提供凭据，但拒绝任何写入。
///
/// CLI / 长驻服务场景的强约束——凭据来自启动参数、环境变量或 Keyring，
/// **绝不能落到 `FileKeyValueStore` 的 session.json 里**。把它注入
/// [CampusSessionManager] 后：
/// - `ensureAuthenticated()` 能拿到凭据做静默登录；
/// - SDK 内部 `saveCredentials(...)` 调用会被静默忽略（不抛错，
///   以免登录成功后因"存不了密码"而整体失败）；
/// - `clearSession(clearCredentials: true)` 同样是空操作。
class ReadOnlyCredentialStore implements CredentialStore {
  ReadOnlyCredentialStore(this._credentials);

  final CampusCredentials? _credentials;

  @override
  Future<CampusCredentials?> readCredentials() async => _credentials;

  @override
  Future<void> saveCredentials(CampusCredentials credentials) async {
    // 有意为之的空实现：凭据不得写入本地存储。
  }

  @override
  Future<void> clearCredentials() async {
    // 内存中持有的凭据由宿主管理，此处不处理。
  }
}
