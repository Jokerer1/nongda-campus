import 'package:nongda_core/nongda_core.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 把 `nongda_core` 的 [KeyValueStore] 端口接到系统加密存储上。
///
/// 存的是会话 cookie（含 TGC），属于高敏感数据，因此不用 SharedPreferences
/// 明文落盘，走 Android Keystore 加密的 EncryptedSharedPreferences。
class SecureKeyValueStore implements KeyValueStore {
  SecureKeyValueStore([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> getString(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      // 密钥失效（恢复出厂/重装/换机）时按"无会话"处理，逼用户重新登录。
      return null;
    }
  }

  @override
  Future<void> setString(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> remove(String key) => _storage.delete(key: key);
}
