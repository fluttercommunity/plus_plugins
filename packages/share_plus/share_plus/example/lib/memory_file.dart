import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:cross_file_web/cross_file_web_safe.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';

/// Creates a file named [name] that holds [bytes], so they can be shared.
Future<XFile> createMemoryFile(Uint8List bytes, {required String name}) async {
  if (kIsWeb) {
    return ScopedStorageXFile.fromCreationParams(
      WebScopedStorageXFileCreationParams.fromBytes(bytes, fileName: name),
    );
  }

  // A folder of its own keeps files with the same name apart.
  final root = await getTemporaryDirectory();
  await root.create(recursive: true);
  final folder = await root.createTemp();
  final baseName = name.split(RegExp(r'[/\\]')).last;
  final file = File('${folder.path}/$baseName');
  await file.writeAsBytes(bytes);
  return XFile.fileSystem(path: file.path);
}
