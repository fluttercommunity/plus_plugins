// Copyright 2026 The Flutter Community Plus Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Returns the path to the system temporary directory.
Future<String> getTempDirectoryPath() async {
  return (await getTemporaryDirectory()).path;
}

/// Writes [bytes] to a file at [directoryPath]/[fileName], creating
/// [directoryPath] recursively.
Future<String> writeTempFile({
  required String directoryPath,
  required String fileName,
  required List<int> bytes,
}) async {
  await Directory(directoryPath).create(recursive: true);
  final path = '$directoryPath/$fileName';
  await File(path).writeAsBytes(bytes);
  return path;
}
