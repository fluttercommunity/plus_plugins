import 'dart:async';

import 'package:battery_plus_platform_interface/battery_plus_platform_interface.dart';
import 'package:meta/meta.dart';
import 'package:upower/upower.dart';

extension _ToBatteryState on UPowerDeviceState {
  BatteryState toBatteryState() {
    switch (this) {
      case UPowerDeviceState.charging:
        return BatteryState.charging;

      case UPowerDeviceState.discharging:
      case UPowerDeviceState.pendingDischarge:
        return BatteryState.discharging;

      case UPowerDeviceState.fullyCharged:
        return BatteryState.full;

      case UPowerDeviceState.pendingCharge:
        return BatteryState.connectedNotCharging;

      default:
        return BatteryState.unknown;
    }
  }
}

///
@visibleForTesting
typedef UPowerClientFactory = UPowerClient Function();

/// The Linux implementation of BatteryPlatform.
class BatteryPlusLinuxPlugin extends BatteryPlatform {
  /// Register this dart class as the platform implementation for linux
  static void registerWith() {
    BatteryPlatform.instance = BatteryPlusLinuxPlugin();
  }

  /// Returns the current battery level in percent.
  @override
  Future<int> get batteryLevel {
    final client = createClient();
    return client
        .connect()
        .then((_) => client.displayDevice.percentage.round())
        .whenComplete(() => client.close());
  }

  /// Returns the current battery state.
  @override
  Future<BatteryState> get batteryState {
    final client = createClient();
    return client
        .connect()
        .then((_) => client.displayDevice.state.toBatteryState())
        .whenComplete(() => client.close());
  }

  /// Fires whenever the battery state changes.
  @override
  Stream<BatteryState> get onBatteryStateChanged {
    _stateController ??= StreamController<BatteryState>.broadcast(
      onListen: _startListenState,
      onCancel: _stopListenState,
    );
    return _stateController!.stream;
  }

  _UPowerClientSession? _stateSession;
  StreamController<BatteryState>? _stateController;

  @visibleForTesting
  // ignore: public_member_api_docs, prefer_function_declarations_over_variables
  UPowerClientFactory createClient = () => UPowerClient();

  void _addState(UPowerDeviceState value) {
    _stateController!.add(value.toBatteryState());
  }

  Future<void> _startListenState() async {
    final session = _stateSession ??= _UPowerClientSession(createClient());
    try {
      await session.connected;

      if (!identical(_stateSession, session)) {
        return;
      }

      final device = session.client.displayDevice;
      _addState(device.state);
      session.propertiesChangedSubscription = device.propertiesChanged.listen((
        properties,
      ) {
        if (identical(_stateSession, session) && properties.contains('State')) {
          _addState(device.state);
        }
      });
    } catch (_) {
      if (identical(_stateSession, session)) {
        _stateSession = null;
      }
      await session.close();
      rethrow;
    }
  }

  Future<void> _stopListenState() async {
    final session = _stateSession;
    _stateSession = null;
    await session?.close();
  }
}

class _UPowerClientSession {
  _UPowerClientSession(this.client) : connected = client.connect();

  final UPowerClient client;
  final Future<void> connected;
  StreamSubscription<List<String>>? propertiesChangedSubscription;

  Future<void>? _closeFuture;

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    try {
      await connected;
    } catch (_) {
      // Connection errors are reported by the listener setup.
    }
    try {
      await propertiesChangedSubscription?.cancel();
    } finally {
      await client.close();
    }
  }
}
