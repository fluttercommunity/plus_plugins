// Copyright 2019, the Chromium project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus_example/memory_file.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Can launch share', (WidgetTester tester) async {
    final params = ShareParams(text: 'message', subject: 'title');
    // Check isNotNull because we cannot wait for ShareResult
    expect(SharePlus.instance.share(params), isNotNull);
  });

  testWidgets('Can launch shareUri', (WidgetTester tester) async {
    final params = ShareParams(uri: Uri.parse('https://example.com'));
    // Check isNotNull because we cannot wait for ShareResult
    expect(SharePlus.instance.share(params), isNotNull);
  }, skip: !Platform.isAndroid && !Platform.isIOS);

  testWidgets('Can share a file created from bytes', (
    WidgetTester tester,
  ) async {
    final bytes = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
    final file = await createMemoryFile(bytes, name: 'image.jpg');

    final params = ShareParams(files: [file], text: 'message');
    expect(SharePlus.instance.share(params), isNotNull);
  });

  testWidgets('Can create two files with the same name', (
    WidgetTester tester,
  ) async {
    final first = await createMemoryFile(
      Uint8List.fromList([1]),
      name: 'a.txt',
    );
    final second = await createMemoryFile(
      Uint8List.fromList([2]),
      name: '../a.txt',
    );

    expect(await first.readAsBytes(), [1]);
    expect(await second.readAsBytes(), [2]);
    expect(await second.name(), 'a.txt');

    final root = (await getTemporaryDirectory()).path;
    final path = File.fromUri(Uri.parse(second.uri)).resolveSymbolicLinksSync();
    expect(path, startsWith(Directory(root).resolveSymbolicLinksSync()));
  });
}
