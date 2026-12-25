// Copyright 2019 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file_io/cross_file_io.dart';
import 'package:cross_file_platform_interface/cross_file_platform_interface.dart';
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
    void useScopedFile({String? name, Stream<Uint8List> Function()? read}) =>
        CrossFilePlatform.instance = _FakeCrossFile(
          name,
          read ?? () => Stream.value(bytes),
        );

    List<File> copiedFiles() =>
        tempDirectory.listSync(recursive: true).whereType<File>().toList();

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

    for (final directories in ['../../', r'..\..\']) {
      test('loses the directories "$directories" of its names', () async {
        useScopedFile(name: '${directories}picture.png');

        await share(XFile.scopedStorage(uri: file));
        expect(File(paths.single).parent.parent.path, tempDirectory.path);
        expect(paths.single, endsWith('/picture.png'));

        await share(
          XFile.scopedStorage(uri: file),
          nameOverride: '${directories}notes.txt',
        );
        expect(File(paths.single).parent.parent.path, tempDirectory.path);
        expect(paths.single, endsWith('/notes.txt'));
      });
    }

    for (final name in ['.', '..']) {
      test('gets a generated name in place of "$name"', () async {
        useScopedFile(name: name);

        await share(XFile.scopedStorage(uri: file), nameOverride: name);

        expect(File(paths.single).parent.parent.path, tempDirectory.path);
        expect(paths.single, endsWith('.bin'));
      });
    }

    test('is written while it is read, one file at a time', () async {
      var openFiles = 0;
      useScopedFile(
        name: 'data.bin',
        read: () async* {
          expect(++openFiles, 1);
          yield bytes;
          expect(copiedFiles().last.lengthSync(), greaterThan(0));
          yield bytes;
          openFiles--;
        },
      );

      await MethodChannelShare().share(
        ShareParams(
          files: [
            XFile.scopedStorage(uri: file),
            XFile.scopedStorage(uri: file),
          ],
        ),
      );

      expect(paths.toSet(), hasLength(2));
      for (final path in paths) {
        expect(File(path).readAsBytesSync(), [...bytes, ...bytes]);
      }
    });

    test('leaves nothing behind when a copy fails', () async {
      var reads = 0;
      useScopedFile(
        name: 'data.bin',
        read: () async* {
          yield bytes;
          if (++reads == 2) throw const FileSystemException('unreadable');
        },
      );

      await expectLater(
        MethodChannelShare().share(
          ShareParams(
            files: [
              XFile.scopedStorage(uri: file),
              XFile.scopedStorage(uri: file),
            ],
          ),
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(tempDirectory.listSync(), isEmpty);
    });
  });
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.temporaryPath);

  final String temporaryPath;

  @override
  Future<String?> getTemporaryPath() async => temporaryPath;
}

/// Serves every scoped storage file as the bytes of [read] named [name].
final class _FakeCrossFile extends CrossFilePlatform {
  _FakeCrossFile(this.name, this.read);

  final String? name;
  final Stream<Uint8List> Function() read;

  @override
  PlatformScopedStorageXFile createPlatformScopedStorageXFile(
    PlatformScopedStorageXFileCreationParams params,
  ) => _FakeScopedFile(params, name, read);
}

final class _FakeScopedFile extends PlatformScopedStorageXFile {
  _FakeScopedFile(super.params, this._name, this._read)
    : super.implementation();

  final String? _name;
  final Stream<Uint8List> Function() _read;

  @override
  Future<bool> canRead() async => true;

  @override
  Future<bool> exists() async => true;

  @override
  Future<DateTime?> lastModified() async => null;

  @override
  Future<int?> length() async => null;

  @override
  Future<String?> name() async => _name;

  @override
  Stream<Uint8List> openRead([int? start, int? end]) => _read();

  @override
  Future<Uint8List> readAsBytes() async {
    final builder = BytesBuilder();
    await _read().forEach(builder.add);
    return builder.takeBytes();
  }

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async =>
      encoding.decode(await readAsBytes());
}
