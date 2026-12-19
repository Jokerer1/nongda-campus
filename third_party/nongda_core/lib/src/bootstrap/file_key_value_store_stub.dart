import '../contracts/host_ports.dart';

class FileKeyValueStore implements KeyValueStore {
  FileKeyValueStore({required Object file, Duration flushDebounce = Duration.zero}) {
    throw UnsupportedError('FileKeyValueStore is not supported on Web.');
  }

  factory FileKeyValueStore.defaultLocation({String? home}) {
    throw UnsupportedError('FileKeyValueStore is not supported on Web.');
  }

  @override
  Future<String?> getString(String key) =>
      throw UnsupportedError('FileKeyValueStore is not supported on Web.');

  @override
  Future<void> setString(String key, String value) =>
      throw UnsupportedError('FileKeyValueStore is not supported on Web.');

  @override
  Future<void> remove(String key) =>
      throw UnsupportedError('FileKeyValueStore is not supported on Web.');
}
