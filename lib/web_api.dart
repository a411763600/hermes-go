import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'chat_controller.dart';

/// Only a server address is persisted. Cookies and the page's CSRF token
/// remain inside WebView. Only requests initiated by the app have a waiter.
class WebApi implements HermesApi {
  WebApi(this.page, this.server, this.onSignedOut);
  final WebViewController page;
  final Uri server;
  final void Function() onSignedOut;
  final _events = StreamController<Json>.broadcast();
  final _pending = <String, Completer<Json>>{};
  int _sequence = 0;
  bool _closed = false;
  bool _attached = false;

  @override
  Stream<Json> get events => _events.stream;

  Future<Json> attach() async {
    final source = await rootBundle.loadString('assets/hermes_bridge.js');
    if (_closed) throw '连接已关闭';
    await page.runJavaScript(
      'if (location.origin === ${jsonEncode(server.origin)}) {\n$source\n}',
    );
    _attached = true;
    return call('probe');
  }

  @override
  Future<Json> call(String op, [Json args = const {}]) async {
    if (!_attached || _closed) throw '请等待 WebUI 加载完成。';
    final id = (++_sequence).toString();
    final payload = jsonEncode({'id': id, 'op': op, 'args': args});
    final result = Completer<Json>();
    _pending[id] = result;
    final origin = jsonEncode(server.origin);
    final script =
        'if (location.origin === $origin && window.HermesGo) { window.HermesGo.request($payload); }';
    unawaited(
      page.runJavaScript(script).catchError((Object _) {
        _pending.remove(id)?.completeError('无法连接网页，请重新加载。');
      }),
    );
    try {
      return await result.future.timeout(
        const Duration(seconds: 23),
        onTimeout: () => throw 'WebUI 响应超时，请刷新后再试。',
      );
    } finally {
      _pending.remove(id);
    }
  }

  void receive(JavaScriptMessage message) {
    if (_closed || !_attached) return;
    final dynamic decoded;
    try {
      decoded = jsonDecode(message.message);
    } on FormatException {
      return;
    }
    if (decoded is! Json) return;
    final event = decoded['event'];
    if (event != null) {
      if (!const {'delta', 'done', 'error', 'status'}.contains(event) ||
          decoded['streamId'] is! String ||
          decoded['text'] is! String ||
          (decoded['sessionId'] != null && decoded['sessionId'] is! String)) {
        return;
      }
      _events.add(decoded);
    } else {
      final waiter = _pending.remove(decoded['id']);
      if (waiter == null) return;
      final data = decoded['data'];
      if (decoded['ok'] == true && data is Json) {
        waiter.complete(data);
      } else {
        waiter.completeError(
          decoded['error'] is String ? decoded['error'] : '网页返回格式异常',
        );
      }
    }
    if (decoded['login'] == true && decoded['ok'] != true) onSignedOut();
  }

  void reset() {
    _attached = false;
    for (final waiter in _pending.values) {
      waiter.completeError('页面已重新加载，请刷新会话。');
    }
    _pending.clear();
  }

  void dispose() {
    _closed = true;
    reset();
    _events.close();
  }
}

/// Plain HTTP is allowed only on explicitly supplied local, LAN or tailnet hosts.
Uri parseServer(String value) {
  var input = value.trim();
  if (input.isEmpty) throw '请输入你的 Hermes WebUI 地址';
  if (!input.contains('://')) input = 'https://$input';
  final uri = Uri.tryParse(input);
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      uri.hasQuery ||
      uri.port <= 0 ||
      uri.port > 65535 ||
      uri.host.contains('%') ||
      input.contains(RegExp(r'[\s\\]'))) {
    throw '请填写完整的 WebUI 地址，不要包含密码、参数或登录令牌';
  }
  final host = uri.host;
  if (uri.scheme == 'http') {
    final parts = host.split('.').map(int.tryParse).toList();
    final ipv4 =
        parts.length == 4 &&
        parts.every((p) => p != null && p >= 0 && p <= 255);
    final lan =
        ipv4 &&
        (parts[0] == 10 ||
            parts[0] == 127 ||
            (parts[0] == 172 && parts[1]! >= 16 && parts[1]! <= 31) ||
            (parts[0] == 192 && parts[1] == 168) ||
            (parts[0] == 100 && parts[1]! >= 64 && parts[1]! <= 127));
    if (!lan &&
        host != 'localhost' &&
        host != '::1' &&
        !host.endsWith('.local') &&
        !host.endsWith('.ts.net')) {
      throw '远程地址请使用 HTTPS。局域网可使用本地 IP 和端口。';
    }
  }
  return uri.replace(path: uri.path.endsWith('/') ? uri.path : '${uri.path}/');
}

bool sameOrigin(Uri server, String target) {
  final url = Uri.tryParse(target);
  return url != null &&
      url.hasAuthority &&
      url.userInfo.isEmpty &&
      url.scheme == server.scheme &&
      url.host == server.host &&
      url.port == server.port;
}
