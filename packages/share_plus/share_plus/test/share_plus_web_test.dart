@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:cross_file_web/cross_file_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:share_plus/src/share_plus_web.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:web/web.dart';

import 'url_launcher_mock.dart';

void main() {
  final bytes = Uint8List.fromList([1, 2, 3]);

  setUpAll(() => CrossFileWeb.registerWith(webPluginRegistrar));

  XFile xFile({String? name, String type = ''}) {
    final parts = [bytes.toJS].toJS;
    return ScopedStorageXFile.fromCreationParams(
      WebScopedStorageXFileCreationParams.fromBlob(
        name == null
            ? Blob(parts, BlobPropertyBag(type: type))
            : File(parts, name, FilePropertyBag(type: type)),
      ),
    );
  }

  group('shared files', () {
    Future<File> sharedFile(ShareParams params) async {
      final data = await SharePlusWebPlugin(
        MockUrlLauncherPlatform(),
      ).prepareData(params);
      return data.files.toDart.single;
    }

    test('keep the bytes, name and type of a file', () async {
      final file = await sharedFile(
        ShareParams(
          files: [xFile(name: 'notes.txt', type: 'text/markdown')],
        ),
      );

      expect(
        (await file.arrayBuffer().toDart).toDart.asUint8List(),
        orderedEquals(bytes),
      );
      expect(file.name, 'notes.txt');
      expect(file.type, 'text/markdown');
    });

    test('derive the type from the name when the file has none', () async {
      final file = await sharedFile(
        ShareParams(files: [xFile(name: 'picture.png')]),
      );

      expect(file.type, 'image/png');
    });

    test('take the overridden name and type', () async {
      final file = await sharedFile(
        ShareParams(
          files: [xFile(name: 'notes.txt', type: 'text/plain')],
          fileNameOverrides: ['readme.md'],
          mimeTypeOverrides: ['text/markdown'],
        ),
      );

      expect(file.name, 'readme.md');
      expect(file.type, 'text/markdown');
    });

    test('derive the type from the overridden name', () async {
      final file = await sharedFile(
        ShareParams(files: [xFile()], fileNameOverrides: ['table.csv']),
      );

      expect(file.type, 'text/csv');
    });

    test('derive the type from the own name when the overridden one has no '
        'extension', () async {
      final file = await sharedFile(
        ShareParams(
          files: [xFile(name: 'table.csv')],
          fileNameOverrides: ['table'],
        ),
      );

      expect(file.type, 'text/csv');
    });

    test('accept a blob without a name or type', () async {
      final file = await sharedFile(ShareParams(files: [xFile()]));

      expect(file.name, isEmpty);
      expect(file.type, 'application/octet-stream');
    });
  });

  group('download fallback', () {
    Future<List<String>> downloadedNames(ShareParams params) async {
      final names = <String>[];
      // Records the click instead of letting the browser start a download.
      final prototype = globalContext
          .getProperty<JSObject>('HTMLAnchorElement'.toJS)
          .getProperty<JSObject>('prototype'.toJS);
      prototype['click'] = ((HTMLAnchorElement anchor) {
        names.add(anchor.download);
      }).toJSCaptureThis;
      addTearDown(() => prototype.delete('click'.toJS));

      final navigator = JSObject()
        ..['canShare'] = ((ShareData data) => false).toJS;
      await SharePlusWebPlugin(
        MockUrlLauncherPlatform(),
        debugNavigator: navigator as Navigator,
      ).share(params);
      return names;
    }

    test('names each download after its file', () async {
      expect(
        await downloadedNames(ShareParams(files: [xFile(name: 'notes.txt')])),
        ['notes.txt'],
      );
    });

    test('takes the overridden names', () async {
      expect(
        await downloadedNames(
          ShareParams(files: [xFile()], fileNameOverrides: ['notes.txt']),
        ),
        ['notes.txt'],
      );
    });
  });
}
