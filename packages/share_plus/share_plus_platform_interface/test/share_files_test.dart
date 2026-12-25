// Copyright 2019 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file_io/cross_file_io.dart';
import 'package:cross_file_platform_interface/cross_file_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:share_plus_platform_interface/method_channel/method_channel_share.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final bytes = Uint8List.fromList([1, 2, 3]);

  late Directory tempDirectory;
  late List<String> paths;
  late List<String> mimeTypes;

  setUp(() {
    tempDirectory = Directory.systemTemp.createTempSync('share_plus_test');
    PathProviderPlatform.instance = _FakePathProvider(tempDirectory.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannelShare.channel, (call) async {
          final arguments = call.arguments as Map<Object?, Object?>;
          paths = (arguments['paths']! as List).cast<String>();
          mimeTypes = (arguments['mimeTypes']! as List).cast<String>();
          return null;
        });
  });

  tearDown(() => tempDirectory.deleteSync(recursive: true));

  Future<void> share(
    XFile file, {
    String? nameOverride,
    String? mimeTypeOverride,
  }) {
    return MethodChannelShare().share(
      ShareParams(
        files: [file],
        fileNameOverrides: nameOverride == null ? null : [nameOverride],
        mimeTypeOverrides: [mimeTypeOverride],
      ),
    );
  }

  test('a file on the file system is shared from its own path', () async {
    CrossFilePlatform.instance = CrossFileIO();
    final path = '${tempDirectory.path}/picture.png';
    final file = await FileSystemXFile(path).writeAsBytes(bytes);

    await share(file, nameOverride: 'ignored.txt');

    expect(paths, [path]);
    expect(mimeTypes, ['image/png']);
  });

  group('a file in scoped storage', () {
    void useScopedFile({String? name}) =>
        CrossFilePlatform.instance = _FakeCrossFile(name, bytes);

    final file = Uri.parse('content://provider/1').toString();

    test('is copied to the temporary directory under its own name', () async {
      useScopedFile(name: 'picture.png');

      await share(XFile.scopedStorage(uri: file));

      expect(paths.single, startsWith(tempDirectory.path));
      expect(paths.single, endsWith('/picture.png'));
      expect(File(paths.single).readAsBytesSync(), bytes);
      expect(mimeTypes, ['image/png']);
    });

    test('takes the overridden name', () async {
      useScopedFile(name: 'picture.png');

      await share(XFile.scopedStorage(uri: file), nameOverride: 'notes.txt');

      expect(paths.single, endsWith('/notes.txt'));
      expect(mimeTypes, ['text/plain']);
    });

    test('without a name gets one with the extension of its type', () async {
      useScopedFile();

      await share(
        XFile.scopedStorage(uri: file),
        mimeTypeOverride: 'image/png',
      );

      expect(paths.single, endsWith('.png'));
      expect(mimeTypes, ['image/png']);
    });

    test('without a name or type is shared as binary data', () async {
      useScopedFile();

      await share(XFile.scopedStorage(uri: file));

      expect(paths.single, endsWith('.bin'));
      expect(mimeTypes, ['application/octet-stream']);
    });

    test('can not escape the temporary directory through its name', () async {
      useScopedFile(name: '../../picture.png');

      await share(XFile.scopedStorage(uri: file));

      final copy = File(paths.single);
      expect(copy.parent.parent.path, tempDirectory.path);
      expect(paths.single, endsWith('/picture.png'));
    });
  });
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.temporaryPath);

  final String temporaryPath;

  @override
  Future<String?> getTemporaryPath() async => temporaryPath;
}

/// Serves every scoped storage file as [bytes] named [name].
final class _FakeCrossFile extends CrossFilePlatform {
  _FakeCrossFile(this.name, this.bytes);

  final String? name;
  final Uint8List bytes;

  @override
  PlatformScopedStorageXFile createPlatformScopedStorageXFile(
    PlatformScopedStorageXFileCreationParams params,
  ) => _FakeScopedFile(params, name, bytes);
}

final class _FakeScopedFile extends PlatformScopedStorageXFile {
  _FakeScopedFile(super.params, this._name, this._bytes)
    : super.implementation();

  final String? _name;
  final Uint8List _bytes;

  @override
  Future<bool> canRead() async => true;

  @override
  Future<bool> exists() async => true;

  @override
  Future<DateTime?> lastModified() async => null;

  @override
  Future<int?> length() async => _bytes.length;

  @override
  Future<String?> name() async => _name;

  @override
  Stream<Uint8List> openRead([int? start, int? end]) =>
      Stream.value(Uint8List.sublistView(_bytes, start ?? 0, end));

  @override
  Future<Uint8List> readAsBytes() async => _bytes;

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async =>
      encoding.decode(_bytes);
}
