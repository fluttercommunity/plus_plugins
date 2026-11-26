import 'dart:async';

import 'package:battery_plus/src/battery_plus_linux.dart';
import 'package:battery_plus_platform_interface/battery_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:upower/upower.dart';

import 'battery_plus_linux_test.mocks.dart';

@GenerateMocks([UPowerClient, UPowerDevice])
void main() {
  test('registered instance', () {
    BatteryPlusLinuxPlugin.registerWith();
    expect(BatteryPlatform.instance, isA<BatteryPlusLinuxPlugin>());
  });
  test('battery level', () async {
    final battery = BatteryPlusLinuxPlugin();
    battery.createClient = () {
      return createMockClient(percentage: 56.78);
    };
    expect(battery.batteryLevel, completion(equals(57)));
  });

  test('battery state', () async {
    final battery = BatteryPlusLinuxPlugin();
    battery.createClient = () {
      return createMockClient(state: UPowerDeviceState.charging);
    };
    expect(battery.batteryState, completion(BatteryState.charging));
  });

  test('battery state closes the client', () async {
    late MockUPowerClient client;
    final battery = BatteryPlusLinuxPlugin();
    battery.createClient = () {
      client = createMockClient(state: UPowerDeviceState.charging);
      return client;
    };
    await battery.batteryState;
    verify(client.close()).called(1);
  });

  test('battery state changes', () {
    final battery = BatteryPlusLinuxPlugin();
    battery.createClient = () {
      final client = createMockClient(state: UPowerDeviceState.charging);
      final device = client.displayDevice;
      when(device.propertiesChanged).thenAnswer((_) {
        when(device.state).thenReturn(UPowerDeviceState.fullyCharged);
        return Stream.value(['State']);
      });
      return client;
    };
    expect(battery.onBatteryStateChanged.isBroadcast, isTrue);
    expect(battery.onBatteryStateChanged,
        emitsInOrder([BatteryState.charging, BatteryState.full]));
  });

  test('canceling the last listener closes the client', () async {
    final clients = <MockUPowerClient>[];
    final propertiesChanged = StreamController<List<String>>.broadcast();
    addTearDown(propertiesChanged.close);
    final battery = BatteryPlusLinuxPlugin();
    battery.createClient = () {
      final client = createMockClient(state: UPowerDeviceState.charging);
      final device = client.displayDevice;
      when(device.propertiesChanged)
          .thenAnswer((_) => propertiesChanged.stream);
      clients.add(client);
      return client;
    };

    final events = <BatteryState>[];
    final subscription = battery.onBatteryStateChanged.listen(events.add);
    await pumpEventQueue();
    expect(events, [BatteryState.charging]);
    expect(propertiesChanged.hasListener, isTrue);

    final closed = Completer<void>();
    when(clients.single.close()).thenAnswer((_) {
      closed.complete();
      return Future<void>.value();
    });
    await subscription.cancel();
    await closed.future;

    expect(propertiesChanged.hasListener, isFalse);
    expect(clients, hasLength(1));
    verify(clients.single.close()).called(1);
  });

  test('canceling while connecting closes the client once it connects',
      () async {
    final clients = <MockUPowerClient>[];
    final connects = <Completer<void>>[];
    final battery = BatteryPlusLinuxPlugin();
    battery.createClient = () {
      final client = createMockClient(state: UPowerDeviceState.charging);
      final device = client.displayDevice;
      when(device.propertiesChanged)
          .thenAnswer((_) => Stream<List<String>>.empty());
      final connect = Completer<void>();
      when(client.connect()).thenAnswer((_) => connect.future);
      when(client.close()).thenAnswer((_) async {});
      clients.add(client);
      connects.add(connect);
      return client;
    };

    final errors = <Object>[];
    await runZonedGuarded(() async {
      final firstSubscription = battery.onBatteryStateChanged.listen((_) {});
      await firstSubscription.cancel();
      final secondSubscription = battery.onBatteryStateChanged.listen((_) {});
      for (final connect in connects) {
        connect.complete();
      }
      await pumpEventQueue();
      await secondSubscription.cancel();
      await pumpEventQueue();
    }, (error, stack) => errors.add(error));

    expect(errors, isEmpty);
    expect(clients, hasLength(2));
    verify(clients[0].close()).called(1);
    verify(clients[1].close()).called(1);
  });

  test('a listener subscribing after a cancel receives the current state',
      () async {
    final battery = BatteryPlusLinuxPlugin();
    battery.createClient = () {
      final client = createMockClient(state: UPowerDeviceState.charging);
      final device = client.displayDevice;
      when(device.propertiesChanged)
          .thenAnswer((_) => Stream<List<String>>.empty());
      return client;
    };

    final firstSubscription = battery.onBatteryStateChanged.listen((_) {});
    await pumpEventQueue();
    await firstSubscription.cancel();

    final events = <BatteryState>[];
    final secondSubscription = battery.onBatteryStateChanged.listen(events.add);
    await pumpEventQueue();
    expect(events, [BatteryState.charging]);
    await secondSubscription.cancel();
  });
}

MockUPowerClient createMockClient({
  double? percentage,
  UPowerDeviceState? state,
}) {
  final device = MockUPowerDevice();
  if (percentage != null) {
    when(device.percentage).thenReturn(percentage);
  }
  if (state != null) {
    when(device.state).thenReturn(state);
  }

  final client = MockUPowerClient();
  when(client.displayDevice).thenReturn(device);
  return client;
}
