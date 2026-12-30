import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'chat_controller.dart';

/// The WebView keeps cookies and CSRF state. The synchronous return value
/// covers dispatch only. Results and stream events use the native channel.
class WebApi implements HermesApi {
  WebApi(WebViewController page, this.server, this.onSignedOut)
    : _evaluate = page.runJavaScriptReturningResult,
      _loadBridge = (() => rootBundle.loadString('assets/hermes_bridge.js'));

  WebApi.withExecutor(
    this._evaluate,
    this._loadBridge,
    this.server,
    this.onSignedOut,
  );

  final Future<Object> Function(String) _evaluate;
  final Future<String> Function() _loadBridge;
  final Uri server;
  final void Function() onSignedOut;
  final _events = StreamController<Json>.broadcast(sync: true);
  final _pending = <String, Completer<Json>>{};
  final _images = <String, BytesBuilder>{};
  Future<Json>? _attaching;
  ({String id, String stream})? _watch;
  int _generation = 0;
  int _sequence = 0;
  bool _closed = false;
  bool _attached = false;

  static const _reloaded = '页面已重新加载，请刷新会话。';
  static const _signedOut = '登录已过期，请在 WebUI 重新登录。';

  @override
  Stream<Json> get events => _events.stream;

  Future<Json> attach() {
    if (_closed) return Future.error('连接已关闭。');
    return _attaching ??= _attach(_generation);
  }

  Future<Json> _attach(int generation) async {
    try {
      if (!_attached) {
        final String source;
        try {
          source = await _loadBridge().timeout(const Duration(seconds: 4));
        } catch (_) {
          throw '无法加载应用内的 WebUI 连接组件，请重新安装应用。';
        }
        if (generation != _generation) throw _reloaded;
        // A callable channel object alone doesn't prove that Dart can receive
        // its replies. Require a page-local round trip before invoking probe.
        await _exchange('attach', const {}, source: source);
        if (generation != _generation) throw _reloaded;
      }
      final info = await _exchange('probe', const {});
      if (generation != _generation) throw _reloaded;
      _attached = info['ready'] == true;
      return info;
    } finally {
      if (generation == _generation) _attaching = null;
    }
  }

  @override
  Future<Json> call(String op, [Json args = const {}]) async {
    if (_closed || !_attached) throw '请等待 WebUI 加载完成。';
    return _exchange(op, args);
  }

  // Android's JavaScript evaluator serializes strings with quotes. Numeric
  // codes avoid that ambiguity and do not return page data or request bodies.
  String _script(Json request, String? source) {
    final action = source != null
        ? '''
    window.__hermesGoPage = $_generation;
    channel.postMessage(JSON.stringify({id: request.id, ok: true, data: {}}));
'''
        : '''
    if (window.__hermesGoPage !== $_generation) return 5;
    const pending = bridge.request(request);
    if (!pending || typeof pending.then !== 'function') return 4;
    pending.catch(() => channel.postMessage(JSON.stringify({id: request.id, ok: false})));
''';
    return '''
(() => {
  if (window !== window.top || location.origin !== ${jsonEncode(server.origin)}) return 1;
  const channel = window.HermesGoChannel;
  if (!channel || typeof channel.postMessage !== 'function') return 2;
  const request = ${jsonEncode(request)};
  try {
    ${source ?? ''}
    const bridge = window.HermesGo;
    if (!bridge || typeof bridge.request !== 'function') return 3;
    $action
    return 0;
  } catch (_) { return 4; }
})()
''';
  }

  Future<Object> _dispatch(String script) async {
    final Object code;
    try {
      code = await _evaluate(script);
    } catch (_) {
      // Platform errors may include the entire script. Keep those local.
      throw '无法执行网页操作，请检查 Android 系统 WebView 并重新加载。';
    }
    if (code == 0) return code;
    throw switch (code) {
      1 => '当前页面与配置的服务器来源不一致，请检查跳转地址。',
      2 => 'WebView 消息通道不可用，请重新加载页面。',
      3 => 'WebUI 连接组件未成功注入，请更新 Android 系统 WebView。',
      4 => '网页未确认接收操作，请先刷新页面核对状态。',
      5 => _reloaded,
      _ => 'WebView 未返回执行结果，请检查系统 WebView 版本并重新加载。',
    };
  }

  Future<Json> _exchange(String op, Json args, {String? source}) async {
    final generation = _generation;
    final id = '$generation-${++_sequence}';
    final script = _script({'id': id, 'op': op, 'args': args}, source);
    final reply = Completer<Json>();
    _pending[id] = reply;
    if (op == 'media') _images[id] = BytesBuilder(copy: false);
    if (op == 'watch') {
      _watch = (id: id, stream: args['streamId'] as String);
    } else if (op == 'unwatch' &&
        (args['streamId'] == null || args['streamId'] == _watch?.stream)) {
      _watch = null;
    }
    // The JS HTTP timeout is 18s. Local acknowledgements require no server.
    final seconds = switch (op) {
      'attach' || 'watch' || 'unwatch' => 4,
      'transcribe' || 'upload' => 125,
      'open' => 25,
      _ => 21,
    };
    try {
      // A postMessage may be delivered before evaluateJavascript returns.
      // Wait for both signals without dispatching a second request.
      final results =
          await Future.wait<Object>([
            reply.future,
            _dispatch(script),
          ], eagerError: true).timeout(
            Duration(seconds: seconds),
            onTimeout: () => throw _timeout(op),
          );
      if (generation != _generation) throw _reloaded;
      final frame = results.first as Json;
      final data = frame['data'];
      if (frame['ok'] == true && data is Json) {
        if (op == 'media') {
          final image = _images[id]!;
          if (image.isEmpty || image.length != data['length']) throw '图片数据不完整。';
          return {'bytes': image.takeBytes()};
        }
        return data;
      }
      if (frame['login'] == true) {
        reset();
        onSignedOut();
        throw _signedOut;
      }
      if (frame['timeout'] == true) throw _timeout(op);
      throw _failure(op, frame['error']);
    } catch (_) {
      if (_watch?.id == id) _watch = null;
      rethrow;
    } finally {
      _pending.remove(id);
      _images.remove(id);
    }
  }

  static String _timeout(String op) => switch (op) {
    'attach' => 'WebView 消息通道未回应，请重新加载页面。',
    'probe' => '检查 WebUI 登录状态超时，请确认服务器可以访问。',
    'list' => '获取会话列表超时，请刷新列表。',
    'load' => '加载会话内容超时，请刷新会话。',
    'new' => '新建对话超时，请先刷新列表确认是否已创建。',
    'send' => '发送超时，无法确认消息是否送达。请先刷新会话，避免重复发送。',
    'watch' => '接收回复超时，任务可能仍在执行，请刷新会话。',
    'unwatch' => '断开回复监听超时，请刷新页面。',
    'stop' => '停止生成超时，请刷新会话确认任务状态。',
    'open' => '打开网页会话超时，请在 WebUI 中选择目标对话。',
    _ => '网页响应超时，请重新加载页面。',
  };

  // Never echo arbitrary WebView or server errors into UI diagnostics.
  static String _failure(String op, Object? error) {
    const known = {
      '服务返回的数据格式不受支持，请打开 WebUI 查看。',
      '页面与服务地址不一致，请检查 WebUI 入口。',
      '服务器拒绝了当前操作，请检查登录与权限。',
      '会话或任务状态已改变，请先刷新会话。',
      '未找到会话或接口，请检查 WebUI 版本和地址。',
      '无法确认消息是否已发送，请先刷新会话，避免重复发送。',
      '当前会话已切换，无法停止先前的回复。',
      '请先连接 Hermes WebUI。',
    };
    if (error is String && known.contains(error)) return error;
    if (op == 'send') return '无法确认消息是否已发送，请先刷新会话。';
    return 'WebUI 未能完成请求，请检查页面和服务器连接。';
  }

  void receive(JavaScriptMessage message) {
    if (_closed) return;
    final dynamic frame;
    try {
      frame = jsonDecode(message.message);
    } on FormatException {
      return;
    }
    if (frame is! Json) return;
    final mediaId = frame['mediaId'];
    if (mediaId != null) {
      final image = _images[mediaId];
      final waiter = _pending[mediaId];
      if (image == null || waiter == null || waiter.isCompleted) return;
      try {
        final part = frame['part'];
        if (part is! String || part.length > 45000) {
          throw const FormatException();
        }
        final bytes = base64Decode(part);
        if (image.length + bytes.length > imageByteLimit) {
          throw const FormatException();
        }
        image.add(bytes);
      } on FormatException {
        waiter.completeError('图片数据异常。');
      }
      return;
    }
    final event = frame['event'];
    if (event == null) {
      final waiter = _pending[frame['id']];
      if (waiter != null && !waiter.isCompleted) waiter.complete(frame);
      return;
    }
    final watch = _watch;
    if (!_attached ||
        watch == null ||
        frame['watchId'] != watch.id ||
        frame['streamId'] != watch.stream ||
        !const {
          'delta',
          'activity',
          'done',
          'error',
          'status',
        }.contains(event) ||
        frame['text'] is! String ||
        (frame['sessionId'] != null && frame['sessionId'] is! String)) {
      return;
    }
    if (event == 'done' || event == 'error') _watch = null;
    if (event == 'error' && frame['login'] == true) {
      reset();
      onSignedOut();
      return;
    }
    if (event == 'error') {
      frame['text'] = '回复中断，请刷新会话核对结果。';
    }
    _events.add(frame);
  }

  void reset() {
    _generation++;
    _attaching = null;
    _attached = false;
    _watch = null;
    for (final waiter in _pending.values) {
      if (!waiter.isCompleted) waiter.completeError(_reloaded);
    }
    _pending.clear();
    _images.clear();
  }

  void dispose() {
    if (_closed) return;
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
