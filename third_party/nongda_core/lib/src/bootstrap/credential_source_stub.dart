import '../contracts/host_ports.dart';

enum CredentialSource {
  cli,
  environment,
  keyring,
}

class ResolvedCredentials {
  const ResolvedCredentials(this.credentials, this.source);

  final CampusCredentials credentials;
  final CredentialSource source;
}

abstract class KeyringReader {
  Future<CampusCredentials?> read();
}

class NoopKeyringReader implements KeyringReader {
  const NoopKeyringReader();

  @override
  Future<CampusCredentials?> read() async => null;
}

class CommandKeyringReader implements KeyringReader {
  const CommandKeyringReader({
    this.service = 'nongda',
    this.account = 'default',
  });

  final String service;
  final String account;

  @override
  Future<CampusCredentials?> read() async => null;
}

class TieredCredentialSource {
  TieredCredentialSource({
    String? username,
    String? password,
    Map<String, String>? environment,
    KeyringReader keyringReader = const NoopKeyringReader(),
  }) {
    throw UnsupportedError('TieredCredentialSource is not supported on Web.');
  }

  Future<ResolvedCredentials?> resolve() =>
      throw UnsupportedError('TieredCredentialSource is not supported on Web.');
}

class ReadOnlyCredentialStore implements CredentialStore {
  ReadOnlyCredentialStore(TieredCredentialSource source) {
    throw UnsupportedError('ReadOnlyCredentialStore is not supported on Web.');
  }

  @override
  Future<CampusCredentials?> readCredentials() =>
      throw UnsupportedError('ReadOnlyCredentialStore is not supported on Web.');

  @override
  Future<void> saveCredentials(CampusCredentials credentials) =>
      throw UnsupportedError('ReadOnlyCredentialStore is not supported on Web.');

  @override
  Future<void> clearCredentials() =>
      throw UnsupportedError('ReadOnlyCredentialStore is not supported on Web.');
}
