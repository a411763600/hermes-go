import 'dart:convert';

import 'package:flutter/services.dart';

import 'certificate.dart';

const connectionChannel = MethodChannel('hermes_go/connection');

/// Only the launch hint is consulted before a successful TLS handshake.
/// The encrypted record is scoped to a full WebUI URL and certificate.
class LoginStore {
  LoginStore(this.endpoint);
  final Uri endpoint;
  Future<T?> _call<T>(String action, [Map<String, Object> data = const {}]) {
    if (endpoint.scheme != 'https' ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw StateError('Password storage requires an HTTPS endpoint');
    }
    return connectionChannel.invokeMethod<T>('vault', {
      'action': action,
      'scope': fingerprint(utf8.encode(endpoint.toString())),
      ...data,
    });
  }

  Future<bool> autoLaunch() async => await _call<bool>('auto') == true;
  Future<bool> hasPassword() async => await _call<bool>('has') == true;

  Future<({String password, bool auto})?> read(String cert) async {
    final data = await _call<Map>('read', {'certificate': cert});
    if (data == null) return null;
    return (password: data['password'] as String, auto: data['auto'] == true);
  }

  Future<void> save(String cert, String password, bool auto) =>
      _call('save', {'certificate': cert, 'password': password, 'auto': auto});
  Future<void> remove() => _call('remove');
  static Future<void> clear() =>
      connectionChannel.invokeMethod('vault', {'action': 'clear'});
}
