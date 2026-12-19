import 'package:nongda_core/nongda_core.dart';

/// 把登录凭据存进系统密钥库（Android Keystore 加密的 [KeyValueStore]）。
///
/// 用户的取舍：接受密码落在设备上，换取冷启动后自动重登 ——
/// 否则报修（bxpt）与问卷这类要走 CAS service ticket 的子系统，
/// 每次进程重启都会因为「凭据只在内存」而抛「登录状态已失效」。
class SecureCredentialStore implements CredentialStore {
  SecureCredentialStore(this._store);

  final KeyValueStore _store;

  static const _kUser = 'nongda.credential.username';
  static const _kPass = 'nongda.credential.password';

  @override
  Future<CampusCredentials?> readCredentials() async {
    final user = await _store.getString(_kUser);
    final pass = await _store.getString(_kPass);
    if (user == null || pass == null) return null;
    final credentials = CampusCredentials(username: user, password: pass);
    return credentials.isValid ? credentials : null;
  }

  @override
  Future<void> saveCredentials(CampusCredentials credentials) async {
    await _store.setString(_kUser, credentials.username);
    await _store.setString(_kPass, credentials.password);
  }

  @override
  Future<void> clearCredentials() async {
    await _store.remove(_kUser);
    await _store.remove(_kPass);
  }
}
