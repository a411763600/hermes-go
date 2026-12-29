import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'certificate.dart';
import 'chat_controller.dart';
import 'chat_view.dart';
import 'private_api.dart';
import 'private_session.dart';
import 'server_view.dart';

const _android = MethodChannel('hermes_go/connection');

enum _Stage { network, certificate, webui, login }

class ConnectionView extends StatefulWidget {
  const ConnectionView({
    super.key,
    required this.endpoint,
    required this.onConnected,
  });
  final Uri endpoint;
  final Future<void> Function() onConnected;

  @override
  State<ConnectionView> createState() => _ConnectionViewState();
}

class _ConnectionViewState extends State<ConnectionView>
    with WidgetsBindingObserver {
  final _hash = TextEditingController();
  final _password = TextEditingController();
  _Stage _stage = _Stage.network;
  bool _busy = true;
  bool _useWebView = false;
  bool _hidePassword = true;
  bool _background = false;
  String? _error;
  CertificateReview? _review;
  PrivateSession? _session;
  PrivateApi? _api;
  ChatController? _chat;

  Uri get endpoint => widget.endpoint;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  void _disconnect() {
    _chat?.dispose();
    _api?.dispose();
    _session?.dispose();
    _chat = null;
    _api = null;
    _session = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disconnect();
    _password.dispose();
    _hash.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _background = true;
    if (state == AppLifecycleState.resumed && _background) {
      _background = false;
      final chat = _chat;
      if (chat != null && !chat.busy) unawaited(chat.refresh());
    }
  }

  void _fail(Object e) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = switch (e) {
        String message => message,
        TlsException() => 'HTTPS 验证失败。请核对证书中的域名或 IP、有效期和服务器配置。',
        SocketException() => '无法连接服务器，请检查网络、地址和端口。',
        TimeoutException() =>
          _stage == _Stage.network ? '连接服务器超时，请检查网络和端口。' : 'HTTPS 验证超时，请检查网络。',
        _ => '无法完成连接，请检查服务器和本机存储后重试。',
      };
    });
  }

  Future<void> _start() async {
    _disconnect();
    _hash.clear();
    _password.clear();
    setState(() {
      _stage = _Stage.network;
      _busy = true;
      _error = null;
      _review = null;
    });
    try {
      final saved = endpoint.scheme == 'https'
          ? await CertificateStore.read(endpoint)
          : null;
      if (!mounted) return;
      final verified = await inspectServer(endpoint, saved, () {
        if (mounted) setState(() => _stage = _Stage.certificate);
      });
      if (!mounted) return;
      if (verified == null) {
        setState(() => _useWebView = true);
        return;
      }
      await _open(verified);
    } on CertificateReview catch (review) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _review = review;
      });
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _verify({bool file = false}) async {
    final review = _review;
    if (review == null || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      if (file) {
        final bytes = await _android.invokeMethod<Uint8List>('certificate');
        if (!mounted) return;
        if (bytes == null) {
          setState(() => _busy = false);
          return;
        }
        if (!matchesPublicFile(bytes, review.hash)) {
          throw '证书文件不匹配。请选择服务器提供的单张公开证书（PEM 或 DER）。';
        }
      } else if (!matchesFingerprint(_hash.text, review.hash)) {
        _hash.clear();
        throw '指纹不匹配，请向服务器管理员核实后再试。';
      }
      final server = await VerifiedServer.verify(
        endpoint,
        review.leaf,
        review.hash,
      );
      if (!mounted) return;
      await CertificateStore.save(endpoint, review.hash);
      if (!mounted) return;
      _hash.clear();
      await _open(server);
    } on PlatformException {
      _fail('无法读取文件，请选择小于 32 KB 的公开证书。');
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _open(VerifiedServer server) async {
    setState(() {
      _review = null;
      _stage = _Stage.webui;
    });
    final session = _session = PrivateSession(server, _expired);
    final needsLogin = await session.needsLogin();
    if (!mounted) return;
    if (needsLogin) {
      setState(() {
        _stage = _Stage.login;
        _busy = false;
        _hidePassword = true;
      });
    } else {
      _showChat(session);
    }
  }

  Future<void> _login() async {
    if (_busy) return;
    if (_password.text.isEmpty) {
      _fail('请输入 WebUI 网页登录密码。');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _busy = true;
      _hidePassword = true;
    });
    final session = _session!;
    try {
      final result = session.signIn(_password.text);
      _password.clear();
      await result;
      if (mounted) _showChat(session);
    } catch (e) {
      _fail(e);
    }
  }

  void _showChat(PrivateSession session) {
    final api = _api = PrivateApi(session.request);
    final chat = ChatController(api, endpoint.authority);
    setState(() {
      _chat = chat;
      _busy = false;
    });
    unawaited(widget.onConnected());
    unawaited(chat.refreshSessions());
  }

  void _expired() {
    if (!mounted) return;
    _disconnect();
    setState(() {
      _stage = _Stage.webui;
      _error = '登录已过期，请重新连接。';
      _busy = false;
    });
  }

  Future<void> _browser() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('在浏览器打开 WebUI？'),
        content: Text(
          '浏览器会单独验证 ${endpoint.authority} 的证书，可能需要重新登录。应用不会传递密码或登录状态。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('打开浏览器'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _android.invokeMethod<void>('browser', endpoint.toString());
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('未找到可用的浏览器。')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_useWebView) {
      return ServerView(endpoint: endpoint, onConnected: widget.onConnected);
    }
    final chat = _chat;
    if (chat != null) {
      return ChatView(
        chat: chat,
        onOpenWeb: _browser,
        onConnections: () => Navigator.pop(context),
      );
    }
    final c = Theme.of(context).colorScheme;
    final review = _review;
    final login = _stage == _Stage.login;
    return Scaffold(
      appBar: AppBar(
        title: Text(endpoint.authority, style: const TextStyle(fontSize: 16)),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    review != null
                        ? '核对服务器证书'
                        : login
                        ? '登录 Hermes WebUI'
                        : '连接诊断',
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 16),
                  _Diagnostics(
                    stage: _stage,
                    busy: _busy,
                    error: _error != null,
                  ),
                  const SizedBox(height: 20),
                  if (review != null) ...[
                    if (review.changed)
                      Text(
                        '服务器证书已更换',
                        style: TextStyle(
                          color: c.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    Text(
                      '请从服务器管理端获取完整 SHA-256 指纹或公开证书。只会信任当前地址和端口。',
                      style: TextStyle(height: 1.5, color: c.onSurfaceVariant),
                    ),
                    const SizedBox(height: 12),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: c.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '当前证书  ·  有效期至 ${review.leaf.endValidity.toLocal().toString().split(' ').first}',
                              style: TextStyle(
                                fontSize: 12,
                                color: c.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              formatFingerprint(review.hash),
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 13,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _hash,
                      enabled: !_busy,
                      enableSuggestions: false,
                      autocorrect: false,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _verify(),
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: '粘贴管理端的 SHA-256 指纹',
                      ),
                    ),
                  ] else if (login) ...[
                    const Text(
                      '请输入你在网页上使用的登录密码。密码不会保存到本机。',
                      style: TextStyle(height: 1.55),
                    ),
                    const SizedBox(height: 18),
                    TextField(
                      controller: _password,
                      enabled: !_busy,
                      obscureText: _hidePassword,
                      autocorrect: false,
                      enableSuggestions: false,
                      enableIMEPersonalizedLearning: false,
                      keyboardType: TextInputType.visiblePassword,
                      onSubmitted: (_) => _login(),
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        labelText: '网页登录密码',
                        suffixIcon: IconButton(
                          tooltip: _hidePassword ? '显示密码' : '隐藏密码',
                          icon: Icon(
                            _hidePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () =>
                              setState(() => _hidePassword = !_hidePassword),
                        ),
                      ),
                    ),
                  ],
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        _error!,
                        style: TextStyle(height: 1.5, color: c.error),
                      ),
                    ),
                  const SizedBox(height: 14),
                  if (_busy)
                    const LinearProgressIndicator(minHeight: 2)
                  else
                    SizedBox(
                      height: 50,
                      child: FilledButton(
                        onPressed: review != null
                            ? () => _verify()
                            : login
                            ? _login
                            : _start,
                        child: Text(
                          review != null
                              ? '导入并连接'
                              : login
                              ? '登录'
                              : '重新连接',
                        ),
                      ),
                    ),
                  if (review != null)
                    TextButton.icon(
                      onPressed: _busy ? null : () => _verify(file: true),
                      icon: const Icon(Icons.file_open_outlined, size: 18),
                      label: const Text('从文件导入证书'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Diagnostics extends StatelessWidget {
  const _Diagnostics({
    required this.stage,
    required this.busy,
    required this.error,
  });
  final _Stage stage;
  final bool busy;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget item(_Stage step, String name) {
      final done = step.index < stage.index;
      final here = step == stage;
      final color = done
          ? colors.primary
          : here && error
          ? colors.error
          : colors.onSurfaceVariant;
      final status = done
          ? '已通过'
          : !here
          ? '未检查'
          : error
          ? '未通过'
          : busy
          ? '检查中'
          : step == _Stage.login
          ? '待登录'
          : '待核对';
      return Semantics(
        label: '$name，$status',
        excludeSemantics: true,
        child: Row(
          children: [
            Icon(
              done
                  ? Icons.check_circle_rounded
                  : here && error
                  ? Icons.error_outline
                  : here
                  ? Icons.pending_outlined
                  : Icons.circle_outlined,
              size: 16,
              color: color,
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(name, style: TextStyle(color: color, fontSize: 13)),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Row(
          children: [
            Expanded(child: item(_Stage.network, '网络连接')),
            Expanded(child: item(_Stage.certificate, '证书验证')),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: item(_Stage.webui, 'WebUI 识别')),
            Expanded(child: item(_Stage.login, '登录状态')),
          ],
        ),
      ],
    );
  }
}
