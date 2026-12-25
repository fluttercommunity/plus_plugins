// Copyright 2019 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart' show visibleForTesting;
import 'package:mime/mime.dart' show extensionFromMime, lookupMimeType;
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// Plugin for summoning a platform share sheet.
class MethodChannelShare extends SharePlatform {
  /// [MethodChannel] used to communicate with the platform side.
  @visibleForTesting
  static const MethodChannel channel = MethodChannel(
    'dev.fluttercommunity.plus/share',
  );

  @override
  Future<ShareResult> share(ShareParams params) async {
    final paramsMap = await _toPlatformMap(params);
    final result =
        await channel.invokeMethod<String>('share', paramsMap) ??
        'dev.fluttercommunity.plus/share/unavailable';

    return ShareResult(result, _statusFromResult(result));
  }

  Future<Map<String, dynamic>> _toPlatformMap(ShareParams params) async {
    assert(
      params.text != null ||
          params.uri != null ||
          (params.files != null && params.files!.isNotEmpty),
      'At least one of text, uri or files must be provided',
    );

    final map = <String, dynamic>{
      if (params.text != null) 'text': params.text,
      if (params.subject != null) 'subject': params.subject,
      if (params.title != null) 'title': params.title,
      if (params.uri != null) 'uri': params.uri.toString(),
    };

    if (params.sharePositionOrigin != null) {
      map['originX'] = params.sharePositionOrigin!.left;
      map['originY'] = params.sharePositionOrigin!.top;
      map['originWidth'] = params.sharePositionOrigin!.width;
      map['originHeight'] = params.sharePositionOrigin!.height;
    }

    if (params.files != null) {
      final paths = await _getPaths(params);
      assert(paths.every((path) => path.isNotEmpty));

      final mimeTypes = [
        for (final (index, path) in paths.indexed)
          params.mimeTypeOverrides?.elementAt(index) ?? _mimeTypeForPath(path),
      ];
      assert(mimeTypes.every((element) => element.isNotEmpty));

      map['paths'] = paths;
      map['mimeTypes'] = mimeTypes;
    }

    if (params.excludedCupertinoActivities != null &&
        params.excludedCupertinoActivities!.isNotEmpty) {
      final excludedActivityTypes = params.excludedCupertinoActivities!
          .map((e) => e.value)
          .toList();
      map['excludedCupertinoActivities'] = excludedActivityTypes;
    }

    return map;
  }

  /// Returns a path on the file system for [file].
  ///
  /// A file without one, such as a resource in scoped storage, is copied under
  /// TemporaryDirectory. The system will automatically delete files in this
  /// TemporaryDirectory as disk space is needed elsewhere on the device
  Future<String> _getPath(
    XFile file, {
    String? nameOverride,
    String? mimeTypeOverride,
  }) async {
    if (file is FileSystemXFile) {
      return file.path;
    }

    final tempRoot = (await getTemporaryDirectory()).path;

    //By having a UUID v4 folder wrapping the file
    //This path generation algorithm will not only minimize the risk of name collision but also ensure that the filename
    //is not ridiculously long such that some platforms might not show the extension but ellipses
    //which the user needs
    //
    //More importantly it allows us to use real filenames when available
    final tempSubfolderPath = "$tempRoot/${const Uuid().v4()}";
    await Directory(tempSubfolderPath).create(recursive: true);

    //Per Issue [#3032](https://github.com/fluttercommunity/plus_plugins/issues/3032): use overridden name when available.
    //Per Issue [#1548](https://github.com/fluttercommunity/plus_plugins/issues/1548): attempt to use XFile.name when available
    final filename =
        nameOverride ??
        await _baseName(file) ??
        _generateFilename(mimeTypeOverride);

    final path = "$tempSubfolderPath/$filename";

    //Write the file to FS
    await File(path).writeAsBytes(await file.readAsBytes());

    return path;
  }

  /// A wrapper of [MethodChannelShare._getPath] for multiple files.
  Future<List<String>> _getPaths(ShareParams params) {
    return Future.wait([
      for (final (index, file) in params.files!.indexed)
        _getPath(
          file,
          nameOverride: params.fileNameOverrides?.elementAt(index),
          mimeTypeOverride: params.mimeTypeOverrides?.elementAt(index),
        ),
    ]);
  }

  /// Returns the name of [file] without directories, or null if it has none.
  ///
  /// The name may come from another app, which could use directories to write
  /// outside of the temporary folder.
  static Future<String?> _baseName(XFile file) async {
    final name = (await file.name())?.split(RegExp(r'[/\\]')).last;
    return name == null || name.isEmpty ? null : name;
  }

  static String _generateFilename(String? mimeType) {
    final extension = mimeType == null ? null : extensionFromMime(mimeType);
    return "${const Uuid().v1().substring(10)}.${extension ?? 'bin'}";
  }

  static String _mimeTypeForPath(String path) {
    return lookupMimeType(path) ?? 'application/octet-stream';
  }

  static ShareResultStatus _statusFromResult(String result) {
    switch (result) {
      case '':
        return ShareResultStatus.dismissed;
      case 'dev.fluttercommunity.plus/share/unavailable':
        return ShareResultStatus.unavailable;
      default:
        return ShareResultStatus.success;
    }
  }
}
