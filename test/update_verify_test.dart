import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/update_service.dart';

void main() {
  const emptyHash =
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
  const abcHash =
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
  const quickBrownFoxHash =
      'd7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592';
  const paddingBoundaryHash =
      '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1';

  group('UpdateService.isValidSha256Hex', () {
    test('接受 64 位小写 / 大写十六进制', () {
      expect(UpdateService.isValidSha256Hex(emptyHash), isTrue);
      expect(UpdateService.isValidSha256Hex(emptyHash.toUpperCase()), isTrue);
      expect(UpdateService.isValidSha256Hex('0' * 64), isTrue);
      expect(UpdateService.isValidSha256Hex('f' * 64), isTrue);
    });

    test('空值、空白、长度不对一律非法', () {
      expect(UpdateService.isValidSha256Hex(''), isFalse);
      expect(UpdateService.isValidSha256Hex('   '), isFalse);
      expect(UpdateService.isValidSha256Hex('0' * 63), isFalse);
      expect(UpdateService.isValidSha256Hex('0' * 65), isFalse);
      expect(UpdateService.isValidSha256Hex(' $emptyHash'), isFalse);
      expect(UpdateService.isValidSha256Hex('$emptyHash '), isFalse);
    });

    test('非十六进制字符、0x 前缀、非字符串内容文本非法', () {
      expect(UpdateService.isValidSha256Hex('g' * 64), isFalse);
      expect(UpdateService.isValidSha256Hex('0x${'0' * 62}'), isFalse);
      expect(UpdateService.isValidSha256Hex('ab'), isFalse);
      expect(UpdateService.isValidSha256Hex('sha256:$emptyHash'), isFalse);
    });
  });

  group('VersionInfo.isValidSha256', () {
    Map<String, dynamic> gh({Object? sha}) => <String, dynamic>{
          'versionName': '9.9.9',
          'versionCode': 999999,
          'downloadUrl': 'https://example.invalid/nongda.apk',
          'size': 123,
          'sha256': sha,
          'notes': const <String>[],
        };

    test('缺 sha256 时解析不抛异常，isValidSha256=false', () {
      final info = UpdateService.versionInfoFromGithub(gh());
      expect(info.sha256, '');
      expect(info.isValidSha256, isFalse);
    });

    test('空字符串 / null / 非法格式都不能通过', () {
      expect(
        UpdateService.versionInfoFromGithub(gh(sha: '')).isValidSha256,
        isFalse,
      );
      expect(
        UpdateService.versionInfoFromGithub(gh(sha: null)).isValidSha256,
        isFalse,
      );
      expect(
        UpdateService.versionInfoFromGithub(gh(sha: 'AB')).isValidSha256,
        isFalse,
      );
      expect(
        UpdateService.versionInfoFromGithub(gh(sha: 'z' * 64)).isValidSha256,
        isFalse,
      );
    });

    test('合法大写哈希解析后转小写并通过', () {
      final info = UpdateService.versionInfoFromGithub(
        gh(sha: abcHash.toUpperCase()),
      );
      expect(info.sha256, abcHash);
      expect(info.isValidSha256, isTrue);
    });

    test('VersionInfo.fromJson 兼容扁平结构与 data 包裹结构', () {
      final flat = VersionInfo.fromJson(<String, dynamic>{
        'hasUpdate': true,
        'versionName': '9.9.9',
        'versionCode': 999999,
        'sha256': emptyHash.toUpperCase(),
        'apkUrl': 'https://example.invalid/nongda.apk',
      });
      expect(flat.sha256, emptyHash);
      expect(flat.isValidSha256, isTrue);

      final wrapped = VersionInfo.fromJson(<String, dynamic>{
        'ok': true,
        'data': <String, dynamic>{
          'hasUpdate': true,
          'sha256': '',
          'apkUrl': 'https://example.invalid/nongda.apk',
        },
      });
      expect(wrapped.isValidSha256, isFalse);
    });
  });

  group('UpdateService.sha256HexFromBytes（纯 Dart SHA-256）', () {
    test('空输入', () {
      expect(UpdateService.sha256HexFromBytes(const <int>[]), emptyHash);
    });

    test('"abc"', () {
      expect(
        UpdateService.sha256HexFromBytes(utf8.encode('abc')),
        abcHash,
      );
    });

    test('"The quick brown fox jumps over the lazy dog"', () {
      expect(
        UpdateService.sha256HexFromBytes(
          utf8.encode('The quick brown fox jumps over the lazy dog'),
        ),
        quickBrownFoxHash,
      );
    });

    test('56 字节输入（补齐需要跨 64 字节块）', () {
      expect(
        UpdateService.sha256HexFromBytes(
          utf8.encode('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'),
        ),
        paddingBoundaryHash,
      );
    });

  });

  group('UpdateService.verifyApkSha256', () {
    test('expected 为空 / 非 64 位 hex 时直接 false（不跳过校验）', () async {
      expect(await UpdateService.verifyApkSha256('', ''), isFalse);
      expect(
        await UpdateService.verifyApkSha256('L:/not/exist.apk', 'AB'),
        isFalse,
      );
      expect(
        await UpdateService.verifyApkSha256('L:/not/exist.apk', ''),
        isFalse,
      );
    });

    test('expected 合法但文件不存在时返回 false', () async {
      expect(
        await UpdateService.verifyApkSha256(
          'L:/definitely/not/existing/nongda_update_verify_test.apk',
          emptyHash,
        ),
        isFalse,
      );
    });
  });
}
