import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:dbus/dbus.dart';
import 'package:meta/meta.dart';
import 'package:nm/nm.dart';

// Used internally
// ignore_for_file: public_member_api_docs

@visibleForTesting
typedef NetworkManagerClientFactory = NetworkManagerClient Function();

@visibleForTesting
typedef LinuxConnectivityReader = Future<List<ConnectivityResult>> Function();

/// The Linux implementation of ConnectivityPlatform.
class ConnectivityPlusLinuxPlugin extends ConnectivityPlatform {
  /// Register this dart class as the platform implementation for linux
  static void registerWith() {
    ConnectivityPlatform.instance = ConnectivityPlusLinuxPlugin();
  }

  /// Checks the connection status of the device.
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async {
    final client = createClient();
    try {
      await client.connect();
      return _getConnectivity(client);
    } on DBusServiceUnknownException {
      return readSystemConnectivity();
    } finally {
      await client.close();
    }
  }

  _NetworkManagerClientSession? _clientSession;
  StreamController<List<ConnectivityResult>>? _controller;
  Timer? _systemConnectivityPollTimer;
  List<ConnectivityResult>? _lastSystemConnectivity;
  bool _checkingSystemConnectivity = false;

  /// Returns a Stream of ConnectivityResults changes.
  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged {
    _controller ??= StreamController<List<ConnectivityResult>>.broadcast(
      onListen: _startListenConnectivity,
      onCancel: _stopListenConnectivity,
    );
    return _controller!.stream;
  }

  List<ConnectivityResult> _getConnectivity(NetworkManagerClient client) {
    final List<ConnectivityResult> results = [];
    if (client.connectivity == NetworkManagerConnectivityState.none) {
      results.add(ConnectivityResult.none);
    } else {
      if (client.primaryConnectionType.contains('wireless')) {
        results.add(ConnectivityResult.wifi);
      }
      if (client.primaryConnectionType.contains('ethernet')) {
        results.add(ConnectivityResult.ethernet);
      }
      if (client.primaryConnectionType.contains('vpn')) {
        results.add(ConnectivityResult.vpn);
      }
      if (client.primaryConnectionType.contains('bluetooth')) {
        results.add(ConnectivityResult.bluetooth);
      }
      if (client.primaryConnectionType.contains('mobile')) {
        results.add(ConnectivityResult.mobile);
      }
      // Assuming 'other' is a catch-all for unspecified types
      if (results.isEmpty) {
        results.add(ConnectivityResult.other);
      }
    }
    return results;
  }

  Future<void> _startListenConnectivity() async {
    final session =
        _clientSession ??= _NetworkManagerClientSession(createClient());
    try {
      await session.connected;

      if (!identical(_clientSession, session)) {
        return;
      }

      final client = session.client;
      _addConnectivity(client);
      session.propertiesChangedSubscription =
          client.propertiesChanged.listen((properties) {
        if (identical(_clientSession, session) &&
            properties.contains('Connectivity')) {
          _addConnectivity(client);
        }
      });
    } on DBusServiceUnknownException {
      if (identical(_clientSession, session)) {
        _clientSession = null;
        await _emitSystemConnectivity();
        _systemConnectivityPollTimer ??= Timer.periodic(
          const Duration(seconds: 3),
          (_) => _emitSystemConnectivity(),
        );
      }
      await session.close();
    } catch (_) {
      if (identical(_clientSession, session)) {
        _clientSession = null;
      }
      await session.close();
      rethrow;
    }
  }

  void _addConnectivity(NetworkManagerClient client) {
    _controller!.add(_getConnectivity(client));
  }

  Future<void> _stopListenConnectivity() async {
    _systemConnectivityPollTimer?.cancel();
    _systemConnectivityPollTimer = null;
    _lastSystemConnectivity = null;
    final session = _clientSession;
    _clientSession = null;
    await session?.close();
  }

  Future<void> _emitSystemConnectivity() async {
    if (_checkingSystemConnectivity || !(_controller?.hasListener ?? false)) {
      return;
    }
    _checkingSystemConnectivity = true;
    try {
      final current = await readSystemConnectivity();
      final previous = _lastSystemConnectivity;
      if (previous == null || !_sameConnectivity(previous, current)) {
        _lastSystemConnectivity = current;
        _controller?.add(current);
      }
    } finally {
      _checkingSystemConnectivity = false;
    }
  }

  bool _sameConnectivity(
    List<ConnectivityResult> first,
    List<ConnectivityResult> second,
  ) {
    if (first.length != second.length) return false;
    for (var i = 0; i < first.length; i++) {
      if (first[i] != second[i]) return false;
    }
    return true;
  }

  @visibleForTesting
  // ignore: prefer_function_declarations_over_variables
  NetworkManagerClientFactory createClient = () => NetworkManagerClient();

  @visibleForTesting
  LinuxConnectivityReader readSystemConnectivity =
      _readConnectivityFromSystem;
}

Future<List<ConnectivityResult>> _readConnectivityFromSystem() async {
  final routes = <({String interface, int metric})>[];

  try {
    final lines = await File('/proc/net/route').readAsLines();
    for (final line in lines.skip(1)) {
      final fields = line.trim().split(RegExp(r'\s+'));
      if (fields.length < 8 || fields[1] != '00000000') continue;
      final flags = int.tryParse(fields[3], radix: 16);
      final metric = int.tryParse(fields[6]);
      if (flags != null && flags & 1 != 0 && metric != null) {
        routes.add((interface: fields[0], metric: metric));
      }
    }
  } on FileSystemException {
    // IPv6 routes may still be available on systems without procfs IPv4 data.
  }

  try {
    final lines = await File('/proc/net/ipv6_route').readAsLines();
    for (final line in lines) {
      final fields = line.trim().split(RegExp(r'\s+'));
      if (fields.length < 10 ||
          !RegExp(r'^0{32}$').hasMatch(fields[0]) ||
          fields[1] != '00') {
        continue;
      }
      final metric = int.tryParse(fields[5], radix: 16);
      final flags = int.tryParse(fields[8], radix: 16);
      if (metric != null && flags != null && flags & 1 != 0) {
        routes.add((interface: fields[9], metric: metric));
      }
    }
  } on FileSystemException {
    // Return any usable IPv4 route found above.
  }

  routes.sort((a, b) => a.metric.compareTo(b.metric));
  final results = <ConnectivityResult>[];
  for (final route in routes) {
    final result = await _getInterfaceConnectivity(route.interface);
    if (!results.contains(result)) results.add(result);
  }
  return results.isEmpty ? [ConnectivityResult.none] : results;
}

Future<ConnectivityResult> _getInterfaceConnectivity(String name) async {
  if (['tun', 'tap', 'wg', 'tailscale', 'zt', 'utun']
      .any((prefix) => name.startsWith(prefix))) {
    return ConnectivityResult.vpn;
  }
  if (['bnep', 'bt', 'pan'].any((prefix) => name.startsWith(prefix))) {
    return ConnectivityResult.bluetooth;
  }
  if (['wwan', 'wwp', 'rmnet', 'pdp', 'ccmni', 'ppp']
      .any((prefix) => name.startsWith(prefix))) {
    return ConnectivityResult.mobile;
  }
  if (await Directory('/sys/class/net/$name/wireless').exists()) {
    return ConnectivityResult.wifi;
  }
  return ConnectivityResult.ethernet;
}

class _NetworkManagerClientSession {
  _NetworkManagerClientSession(this.client) : connected = client.connect();

  final NetworkManagerClient client;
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
