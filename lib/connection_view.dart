import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'certificate.dart';
import 'certificate_panel.dart';
import 'chat_controller.dart';
import 'chat_view.dart';
import 'login_store.dart';
import 'private_api.dart';
import 'private_session.dart';
import 'server_view.dart';

enum _Stage { network, certificate, webui, login }

enum _Confirmation { visual, publicFile }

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
  final _password = TextEditingController();
  _Stage _stage = _Stage.network;
  bool _busy = true;
  bool _useWebView = false;
  bool _hidePassword = true;
  bool _remember = false;
  bool _auto = false;
  bool _savedPassword = false;
  bool _attemptedAuto = false;
  VerifiedServer? _system;
  String? _certificate;
  late final _store = LoginStore(endpoint);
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
      }, systemTrusted: (server) => _system = server);
      if (!mounted) return;
      if (verified == null) {
        final system = _system;
        if (system != null && await _store.hasPassword()) {
          if (mounted) await _open(system);
          return;
        }
        if (!mounted) return;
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

  Future<void> _verify(CertificateReview review, _Confirmation method) async {
    // Only an explicit action on the exact certificate currently displayed
    // may start verification. A late callback must not accept a new leaf.
    if (!mounted || review != _review || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      if (method == _Confirmation.publicFile) {
        final bytes = await connectionChannel.invokeMethod<Uint8List>(
          'certificate',
        );
        if (!mounted) return;
        if (bytes == null) {
          setState(() => _busy = false);
          return;
        }
        if (!matchesPublicFile(bytes, review.hash)) {
          throw '证书文件不匹配。请选择服务器提供的单张公开证书（PEM 或 DER）。';
        }
      }
      // Reconnect with a private trust store. Check the host, dates and
      // selected leaf before persisting the pin or starting authentication.
      final server = await VerifiedServer.verify(
        endpoint,
        review.leaf,
        review.hash,
      );
      if (!mounted || review != _review) return;
      if (review.changed) await _store.remove();
      await CertificateStore.save(endpoint, review.hash);
      if (!mounted) return;
      await _open(server, justConfirmed: true);
    } on PlatformException {
      _fail('无法读取文件，请选择小于 32 KB 的公开证书。');
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _nativeLogin() async {
    if (!_useWebView || _system == null) return;
    setState(() {
      _useWebView = false;
      _busy = true;
    });
    try {
      await _open(_system!);
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _open(
    VerifiedServer server, {
    bool justConfirmed = false,
  }) async {
    _certificate = server.certificateId;
    setState(() {
      _review = null;
      _stage = _Stage.webui;
    });
    final session = _session = PrivateSession(server, _expired);
    final needsLogin = await session.needsLogin();
    if (!mounted) return;
    if (needsLogin) {
      _remember = _auto = _savedPassword = false;
      if (!justConfirmed) {
        try {
          final stored = await _store.read(server.certificateId);
          if (!mounted) return;
          if (stored != null) {
            _password.text = stored.password;
            _remember = _savedPassword = true;
            _auto = stored.auto;
          }
        } catch (_) {
          if (!mounted) return;
          _error = '已保存的密码无法用于当前证书或设备，请重新登录。';
        }
      }
      setState(() {
        _stage = _Stage.login;
        _busy = false;
        _hidePassword = true;
      });
      if (_auto && !_attemptedAuto) {
        _attemptedAuto = true;
        await _login(automatic: true);
      }
    } else {
      _showChat(session);
    }
  }

  Future<void> _forgetPassword() async {
    if (_busy) return;
    try {
      await _store.remove();
      if (!mounted) return;
      setState(() {
        _remember = _auto = _savedPassword = false;
        _password.clear();
      });
    } catch (_) {
      _fail('无法清除密码，请在系统设置中清除应用数据。');
    }
  }

  Future<void> _login({bool automatic = false}) async {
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
    final password = _password.text;
    _password.clear();
    try {
      await session.signIn(password);
      if (!mounted || session != _session) return;
      try {
        if (_remember && !automatic) {
          await _store.save(_certificate!, password, _auto);
        } else if (!_remember && _savedPassword) {
          await _store.remove();
        }
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('已登录，但无法更新本机保存的密码。')));
        }
      }
      if (mounted) _showChat(session);
    } catch (e) {
      if (automatic) {
        _auto = false;
        if (e is String && e.startsWith('密码不正确')) {
          try {
            await _store.remove();
            _savedPassword = false;
          } catch (_) {}
        }
      }
      _fail(e);
    }
  }

  void _showChat(PrivateSession session) {
    final api = _api = PrivateApi(session.request);
    final chat = ChatController(api, endpoint.authority, endpoint: endpoint);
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
      await connectionChannel.invokeMethod<void>(
        'browser',
        endpoint.toString(),
      );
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
      return ServerView(
        endpoint: endpoint,
        onConnected: widget.onConnected,
        onNativeLogin: _system == null ? null : _nativeLogin,
      );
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
        title: Text(
          review != null ? 'Hermes Go' : endpoint.authority,
          style: const TextStyle(fontSize: 16),
        ),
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
                  if (review != null)
                    CertificatePanel(
                      endpoint: endpoint,
                      fingerprint: review.hash,
                      validUntil: review.leaf.endValidity,
                      changed: review.changed,
                      busy: _busy,
                      error: _error,
                      onConfirm: () => _verify(review, _Confirmation.visual),
                      onImport: () => _verify(review, _Confirmation.publicFile),
                    )
                  else ...[
                    if (login) ...[
                      const Text(
                        '使用 WebUI 网页密码登录。勾选后，密码将由 Android 密钥库加密保存在此设备上。',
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
                        autofillHints: null,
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
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('记住密码'),
                        value: _remember,
                        onChanged: _busy
                            ? null
                            : (enabled) {
                                setState(() {
                                  _remember = enabled == true;
                                  if (!_remember) _auto = false;
                                });
                              },
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('下次自动登录'),
                        value: _auto,
                        onChanged: _busy
                            ? null
                            : (enabled) {
                                setState(() {
                                  _auto = enabled == true;
                                  if (_auto) _remember = true;
                                });
                              },
                      ),
                      if (_savedPassword)
                        TextButton(
                          onPressed: _busy ? null : _forgetPassword,
                          child: const Text('删除已保存的密码'),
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
                          onPressed: login ? _login : _start,
                          child: Text(login ? '登录' : '重新连接'),
                        ),
                      ),
                  ],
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
