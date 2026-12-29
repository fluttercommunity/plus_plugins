// Copyright 2026 The Flutter Community Plus Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

/// Returns the path to a temporary directory on IO platforms.
Future<String> getTempDirectoryPath() {
  throw UnsupportedError('Temporary files are not supported on this platform.');
}

/// Writes [bytes] to a file at [directoryPath]/[fileName], creating
/// [directoryPath] recursively on IO platforms.
Future<String> writeTempFile({
  required String directoryPath,
  required String fileName,
  required List<int> bytes,
}) {
  throw UnsupportedError('Temporary files are not supported on this platform.');
}
