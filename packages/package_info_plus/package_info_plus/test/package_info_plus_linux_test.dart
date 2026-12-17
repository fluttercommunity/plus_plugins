@TestOn('linux')
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:package_info_plus_platform_interface/package_info_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('registered instance', () {
    PackageInfoPlusLinuxPlugin.registerWith();
    expect(PackageInfoPlatform.instance, isA<PackageInfoPlusLinuxPlugin>());
  });

  group('version.json from the asset bundle', () {
    // The test runner binary has no data/flutter_assets folder next to it,
    // so the plugin has to fall back to the asset bundle.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    void mockAssets(String? versionJson) {
      messenger.setMockMessageHandler('flutter/assets', (message) async {
        final key = utf8.decode(message!.buffer.asUint8List());
        if (key != 'version.json' || versionJson == null) {
          return null;
        }
        return ByteData.sublistView(utf8.encode(versionJson));
      });
    }

    tearDown(() {
      messenger.setMockMessageHandler('flutter/assets', null);
      rootBundle.evict('version.json');
    });

    test('is used when the file is not next to the executable', () async {
      mockAssets(
        '{"app_name":"my_app","version":"1.2.3",'
        '"build_number":"4","package_name":"com.example.my_app"}',
      );

      final info = await PackageInfoPlusLinuxPlugin().getAll();

      expect(info.appName, 'my_app');
      expect(info.version, '1.2.3');
      expect(info.buildNumber, '4');
      expect(info.packageName, 'com.example.my_app');
    });

    test('returns empty values when the asset is missing', () async {
      mockAssets(null);

      final info = await PackageInfoPlusLinuxPlugin().getAll();

      expect(info.appName, '');
      expect(info.version, '');
      expect(info.buildNumber, '');
      expect(info.packageName, '');
    });
  });
}
