import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'certificate.dart';
import 'chat_controller.dart';
import 'private_api.dart';

/// A separate, in-memory login for a certificate verified by the user.
/// No redirects, cross-origin requests, browser cookies, or saved passwords.
class PrivateSession {
  PrivateSession(VerifiedServer verified, this.onExpired)
    : _base = verified.endpoint,
      _client = verified.createClient();

  final Uri _base;
  final HttpClient _client;
  final void Function() onExpired;
  final Map<String, Cookie> _cookies = {};
  static const _limit = Duration(seconds: 18);
  String? _csrf;
  bool _closed = false;
  bool _authenticated = false;

  Future<bool> needsLogin() async {
    final info = await _json('api/auth/status');
    if (info['auth_enabled'] is! bool || info['logged_in'] is! bool) {
      throw '未识别出 Hermes WebUI，请检查首页地址。';
    }
    if (info['auth_enabled'] == true && info['logged_in'] != true) {
      if (info['password_auth_enabled'] == false) {
        throw '此服务器没有启用密码登录，请在浏览器中使用其他登录方式。';
      }
      return true;
    }
    await _loadConfig(auth: info['auth_enabled']);
    return false;
  }

  Future<void> signIn(String password) async {
    final reply = await _json('api/auth/login', {'password': password});
    if (reply['ok'] != true) throw 'WebUI 未接受登录，请检查密码。';
    if (_cookies.isEmpty) throw '服务器未返回登录凭据，请检查 WebUI 配置。';
    await _loadConfig(auth: true);
  }

  Future<void> _loadConfig({required bool auth}) async {
    final html = await _read(await _send('', null), 4 * 1024 * 1024);
    final config = RegExp(r'window\.__HERMES_CONFIG__\s*=\s*\{([^}]+)\}')
        .firstMatch(html)?[1];
    if (config == null) throw '未找到 Hermes WebUI 首页配置，请检查地址或服务版本。';
    _csrf = RegExp(r'"?csrfToken"?\s*:\s*"([a-zA-Z0-9._~+/=-]+)"')
        .firstMatch(config)?[1];
    if (auth && _csrf == null) throw '缺少 WebUI 安全令牌，请检查登录状态或服务版本。';
    _authenticated = true;
  }

  Future<String> _read(HttpClientResponse response, int maxBytes) async {
    Future<String> read() async {
      final out = StringBuffer();
      await for (final text in response.transform(utf8.decoder)) {
        if (out.length + text.length > maxBytes) throw 'WebUI 响应过大，请检查地址。';
        out.write(text);
      }
      return out.toString();
    }

    try {
      return await read().timeout(_limit);
    } on TimeoutException {
      throw '读取 WebUI 响应超时，请检查网络后重试。';
    } on Exception {
      throw '无法读取 WebUI 响应，请检查服务器。';
    }
  }

  Future<Json> _json(String path, [Json? body]) async {
    final text = await _read(await _send(path, body), 128 * 1024);
    try {
      final data = jsonDecode(text);
      if (data is Json) return data;
    } on FormatException {
      // Keep server response bodies and cookie data out of diagnostics.
    }
    throw '未识别出 Hermes WebUI 的登录接口，请检查地址。';
  }

  Future<HttpClientResponse> request(String path, Json? body) {
    if (!_authenticated ||
        !path.startsWith('api/') ||
        path.startsWith('api/auth/')) {
      throw '请先连接 Hermes WebUI。';
    }
    return _send(path, body);
  }

  Future<HttpClientResponse> _send(String path, Json? body) async {
    if (_closed) throw '已断开服务器连接。';
    final target = _base.resolve(path);
    if (target.origin != _base.origin ||
        target.userInfo.isNotEmpty ||
        !target.path.startsWith(_base.path) ||
        target.hasFragment) {
      throw '请求地址与已验证的服务器不一致。';
    }
    final login = path == 'api/auth/login';
    try {
      final req = await _client
          .openUrl(body == null ? 'GET' : 'POST', target)
          .timeout(_limit);
      req.followRedirects = false;
      req.cookies.addAll(_cookies.values);
      if (path.startsWith('api/chat/stream?')) {
        req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      }
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.headers.set('Origin', _base.origin);
        if (_csrf != null && !login) {
          req.headers.set('X-Hermes-CSRF-Token', _csrf!);
        }
        if (body is PrivateChatBody) {
          req.headers.set('Idempotency-Key', body.idempotencyKey);
        }
        if (body is VoiceBody) {
          req.headers.set(
            HttpHeaders.contentTypeHeader,
            'multipart/form-data; boundary=${VoiceBody.boundary}',
          );
        }
        final bytes = body is VoiceBody
            ? body.encode()
            : utf8.encode(jsonEncode(body));
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(
        body is VoiceBody ? const Duration(seconds: 120) : _limit,
        onTimeout: () {
          req.abort();
          throw TimeoutException('HTTP');
        },
      );
      final code = res.statusCode;
      if (_closed || code < 200 || code >= 300) {
        await res.listen(null).cancel();
        if (_closed) throw '已断开服务器连接。';
        if (login && code == 401) throw '密码不正确，请输入 WebUI 网页登录密码。';
        if (code == 429) throw '请求过于频繁，请稍后重试。';
        if (code == 401 || (code >= 300 && code < 400)) {
          if (_authenticated) {
            _authenticated = false;
            onExpired();
            throw '登录状态已失效，请重新连接。';
          }
          throw 'WebUI 返回未授权或跳转，请填写服务器的最终首页地址。';
        }
        if (code == 403) throw 'WebUI 拒绝操作，请检查登录状态和权限。';
        if (code == 404) throw '找不到 WebUI 接口，请检查地址和服务器版本。';
        throw 'WebUI 请求失败（HTTP $code）。';
      }
      for (final cookie in res.cookies) {
        if (cookie.domain != null &&
            cookie.domain!.toLowerCase() != _base.host) {
          continue;
        }
        if (cookie.path != null && !target.path.startsWith(cookie.path!)) {
          continue;
        }
        if ((cookie.maxAge ?? 1) <= 0 ||
            (cookie.expires?.isBefore(DateTime.now()) ?? false)) {
          _cookies.remove(cookie.name);
        } else {
          _cookies[cookie.name] = Cookie(cookie.name, cookie.value);
        }
      }
      return res;
    } on TlsException {
      throw '服务器证书验证失败，请返回连接页重新核对。';
    } on TimeoutException {
      if (path == 'api/chat/start') throw '发送超时，请先刷新会话确认，避免重复发送。';
      throw login ? '登录响应超时，请检查服务器。' : '等待 WebUI 响应超时，请检查网络。';
    } on Exception {
      throw '连接已中断，请检查网络后刷新。';
    }
  }

  void dispose() {
    _closed = true;
    _client.close(force: true);
    _cookies.clear();
    _csrf = null;
  }
}
