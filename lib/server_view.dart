import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart'
    show AndroidSslAuthError;

import 'chat_controller.dart';
import 'chat_view.dart';
import 'web_api.dart';

enum _PageState {
  opening,
  loading,
  login,
  ready,
  networkError,
  tlsError,
  httpError,
  unknownPage,
  webViewError,
  signedOut,
}

/// The original website remains mounted when Flutter is in front. This keeps
/// cookie state in the platform's single WebView, with no cookie export.
class ServerView extends StatefulWidget {
  const ServerView({
    super.key,
    required this.endpoint,
    required this.onConnected,
    this.onNativeLogin,
  });
  final Uri endpoint;
  final Future<void> Function() onConnected;
  final VoidCallback? onNativeLogin;
  @override
  State<ServerView> createState() => _ServerViewState();
}

class _ServerViewState extends State<ServerView> with WidgetsBindingObserver {
  late final WebViewController _page;
  late final WebApi _api;
  late final ChatController _chat;
  bool _web = true;
  _PageState _state = _PageState.opening;
  Uri? _document;
  bool get _ready => _state == _PageState.ready;
  bool get _connecting =>
      _state == _PageState.opening || _state == _PageState.loading;
  bool get _blocked => !_connecting && !_ready && _state != _PageState.login;
  bool _started = false;
  bool _switching = false;
  bool _remembered = false;
  bool _leftApp = false;
  String? _warning;
  String? _previousWebId;
  int _generation = 0;
  Timer? _deadline;
  String? _initError;

  @override
  void initState() {
    super.initState();
    try {
      _page = WebViewController();
      _api = WebApi(_page, widget.endpoint, _expired);
      _chat = ChatController(
        _api,
        widget.endpoint.authority,
        endpoint: widget.endpoint,
      );
      _started = true;
      WidgetsBinding.instance.addObserver(this);
      unawaited(_configure());
    } catch (_) {
      _initError = '请先安装或更新 Android 系统 WebView。';
    }
  }

  @override
  void dispose() {
    _deadline?.cancel();
    _generation++;
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      _chat.dispose();
      _api.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _leftApp = true;
    if (state == AppLifecycleState.resumed && _leftApp) {
      _leftApp = false;
      if (_ready && !_web && !_chat.busy) unawaited(_chat.refresh());
    }
  }

  Future<void> _configure() async {
    try {
      await _page.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _page.addJavaScriptChannel(
        'HermesGoChannel',
        onMessageReceived: _api.receive,
      );
      await _page.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (sameOrigin(widget.endpoint, request.url)) {
              return NavigationDecision.navigate;
            }
            if (mounted && request.isMainFrame && !_blocked) {
              const message = '仅支持同一站点内的页面，请使用 WebUI 自带的密码登录。';
              if (_connecting) {
                _failed(message);
              } else {
                setState(() => _warning = message);
              }
            }
            return NavigationDecision.prevent;
          },
          onPageStarted: _startedLoading,
          onPageFinished: _finishedLoading,
          onWebResourceError: _resourceFailed,
          onHttpError: _httpFailed,
          onSslAuthError: (error) {
            unawaited(error.cancel());
            final details = error.platform;
            if (details is AndroidSslAuthError &&
                _isDocument(Uri.tryParse(details.url))) {
              _failed('WebView 无法验证服务器证书，请核对域名、有效期和证书链。', _PageState.tlsError);
            }
          },
        ),
      );
      if (mounted) await _reconnect();
    } catch (_) {
      if (mounted) _failed('WebView 初始化失败，请更新 Android 系统 WebView。');
    }
  }

  // Android also reports HTTP and certificate failures for subresources.
  // Never mistake a missing icon or a blocked third-party script for a
  // failed navigation.
  bool _isDocument(Uri? uri) =>
      uri != null && uri.removeFragment() == _document;

  void _httpFailed(HttpResponseError error) {
    if (!_isDocument(error.request?.uri)) return;
    final status = error.response?.statusCode ?? 0;
    final message = switch (status) {
      401 || 403 => '服务器拒绝访问（HTTP $status），请检查登录方式和访问权限。',
      404 => '未找到页面（HTTP 404），请核对 WebUI 的首页路径。',
      429 => '服务器请求过多（HTTP 429），请稍后再试。',
      >= 500 => '服务器或网关异常（HTTP $status），请检查 WebUI 服务。',
      _ => '服务器无法打开此页面，请核对 WebUI 地址。',
    };
    _failed(message, _PageState.httpError);
  }

  void _resourceFailed(WebResourceError error) {
    if (error.isForMainFrame != true) return;
    if (error.description.contains('ERR_CLEARTEXT_NOT_PERMITTED')) {
      _failed('Android 禁止明文 HTTP 连接，请使用 HTTPS 地址。');
      return;
    }
    final (message, state) = switch (error.errorType) {
      WebResourceErrorType.failedSslHandshake => (
        'HTTPS 握手失败，请检查服务器证书和 TLS 配置。',
        _PageState.tlsError,
      ),
      WebResourceErrorType.hostLookup => (
        '无法解析服务器名称，请检查域名和 DNS。',
        _PageState.networkError,
      ),
      WebResourceErrorType.connect => (
        '无法连接服务器，请检查网络、地址和端口。',
        _PageState.networkError,
      ),
      WebResourceErrorType.timeout => (
        '连接服务器超时，请检查网络后重试。',
        _PageState.networkError,
      ),
      WebResourceErrorType.redirectLoop => (
        '页面重复跳转，请检查 WebUI 的反向代理配置。',
        _PageState.httpError,
      ),
      WebResourceErrorType.authentication ||
      WebResourceErrorType.proxyAuthentication => (
        '服务器或代理要求身份验证，请检查访问权限。',
        _PageState.httpError,
      ),
      _ => ('WebView 无法加载页面，请检查地址和网络后重试。', _PageState.webViewError),
    };
    _failed(message, state);
  }

  void _startTimeout() {
    _deadline?.cancel();
    _deadline = Timer(const Duration(seconds: 35), () {
      if (mounted && _connecting) {
        _failed('页面加载超时，请检查网络和 WebUI 服务后重试。');
      }
    });
  }

  Future<void> _reconnect() async {
    final generation = ++_generation;
    _chat.suspend();
    _api.reset();
    _document = widget.endpoint;
    _startTimeout();
    setState(() {
      _web = true;
      _state = _PageState.opening;
      _switching = false;
      _warning = null;
    });
    try {
      await _page.loadRequest(widget.endpoint);
    } catch (_) {
      if (generation == _generation) _failed('地址无法打开，请检查服务器是否在线。');
    }
  }

  void _startedLoading(String url) {
    if (!mounted) return;
    if (!sameOrigin(widget.endpoint, url)) {
      _failed('页面离开了已配置的服务器地址。');
      return;
    }
    _generation++;
    _document = Uri.parse(url).removeFragment();
    _chat.suspend();
    _api.reset();
    _startTimeout();
    setState(() {
      _state = _PageState.loading;
      _switching = false;
      _warning = null;
    });
  }

  Future<void> _finishedLoading(String url) async {
    final generation = _generation;
    if (!mounted ||
        _state != _PageState.loading ||
        !sameOrigin(widget.endpoint, url)) {
      return;
    }
    try {
      final info = await _api.attach();
      if (!mounted ||
          _generation != generation ||
          _state != _PageState.loading) {
        return;
      }
      _deadline?.cancel();
      if (info['login'] == true) {
        _chat.clearIdentity();
        _remembered = false;
        setState(() {
          _web = true;
          _state = _PageState.login;
          _warning = null;
        });
        return;
      }
      if (info['ready'] != true) {
        _failed('未识别出 Hermes WebUI，请确认这是 WebUI 的首页地址。', _PageState.unknownPage);
        return;
      }
      if (!_remembered) unawaited(widget.onConnected());
      final native = !_remembered || !_web;
      _remembered = true;
      setState(() {
        _state = _PageState.ready;
        _warning = null;
      });
      if (native) {
        await _showChat(initial: true);
      }
    } catch (e) {
      if (generation == _generation) {
        _failed(e is String ? e : 'WebUI 连接失败，请重新加载页面。');
      }
    }
  }

  void _expired() {
    if (!mounted) return;
    _chat.clearIdentity();
    _remembered = false;
    _failed('登录已过期，请重新连接。', _PageState.signedOut);
  }

  void _failed(String message, [_PageState state = _PageState.webViewError]) {
    if (!mounted || _blocked) return;
    // Android may deliver onPageFinished after a fatal main-frame error,
    // including while a previous probe is still waiting for its reply.
    _generation++;
    _deadline?.cancel();
    _chat.suspend();
    _api.reset();
    setState(() {
      _web = true;
      _warning = message;
      _switching = false;
      _state = state;
    });
  }

  Future<void> _showWeb() async {
    if (_switching || !_ready) return;
    if (_chat.busy) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请等待当前请求完成后再切换。')));
      return;
    }
    _switching = true;
    _chat.suspend();
    final id = _chat.activeId;
    final generation = _generation;
    _previousWebId = null;
    setState(() {
      _web = true;
      _warning = null;
    });
    try {
      final before = await _api.call('probe');
      if (!mounted || _generation != generation) return;
      _previousWebId = before['sessionId'] as String?;
      if (before['ready'] != true) {
        _expired();
        return;
      }
      if (id != null) {
        final result = await _api.call('open', {'sessionId': id});
        if (!mounted || _generation != generation) return;
        if (result['opened'] == true) {
          _previousWebId = id;
        } else {
          setState(() => _warning = '保留了网页原有内容，请在 WebUI 中选择目标对话。');
        }
      }
    } catch (e) {
      if (mounted && _generation == generation) {
        setState(() => _warning = e is String ? e : '网页切换失败，请刷新页面。');
      }
    } finally {
      if (mounted && _generation == generation) {
        setState(() => _switching = false);
      }
    }
  }

  Future<void> _showChat({bool initial = false}) async {
    if (!_ready || _switching) return;
    final generation = _generation;
    _switching = true;
    try {
      final info = initial ? null : await _api.call('probe');
      if (!mounted || generation != _generation) return;
      if (info != null && info['ready'] != true) {
        _expired();
        return;
      }
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() {
        _web = false;
        _warning = null;
      });
      await _chat.refreshSessions();
      if (!mounted || generation != _generation || _web) return;
      final current = info?['sessionId'] as String?;
      final id = current != null && current != _previousWebId
          ? current
          : _chat.activeId;
      if (id != null && _chat.sessions.any((s) => s.id == id)) {
        await _chat.selectSession(id);
      } else if (id != null) {
        _chat.newChat();
      }
    } catch (e) {
      if (generation == _generation) {
        _failed(e is String ? e : '无法恢复聊天，请重新加载页面。');
      }
    } finally {
      if (mounted && _generation == generation) {
        setState(() => _switching = false);
      }
    }
  }

  void _exit() => Navigator.of(context).pop();

  Future<void> _diagnostics() {
    final transport = switch (_state) {
      _PageState.tlsError => '验证失败',
      _ when widget.endpoint.scheme == 'http' => 'HTTP 未加密',
      _ => '系统预检通过',
    };
    final webui = switch (_state) {
      _PageState.ready || _PageState.login || _PageState.signedOut => '已识别',
      _PageState.unknownPage => '未识别',
      _ when _connecting => '检查中',
      _ => '未完成',
    };
    final login = switch (_state) {
      _PageState.ready => '已登录或无需登录',
      _PageState.login => '需要登录',
      _PageState.signedOut => '登录已过期',
      _ => '待确认',
    };
    Widget item(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Text(label),
          const SizedBox(width: 12),
          Expanded(child: Text(value, textAlign: TextAlign.end)),
        ],
      ),
    );
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('连接诊断'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            item('网络连接', _state == _PageState.networkError ? '连接失败' : '预检通过'),
            item('证书验证', transport),
            item('WebUI 识别', webui),
            item('登录状态', login),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_initError != null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(_initError!)),
      );
    }
    return PopScope(
      canPop: !_web || !_ready,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _web && _ready) unawaited(_showChat());
      },
      child: IndexedStack(
        index: _web ? 1 : 0,
        children: [
          ExcludeFocus(
            excluding: _web,
            child: ChatView(
              chat: _chat,
              active: !_web,
              onOpenWeb: _showWeb,
              onConnections: _exit,
            ),
          ),
          ExcludeFocus(
            excluding: !_web,
            child: Scaffold(
              appBar: AppBar(
                leading: IconButton(
                  tooltip: _ready ? '返回聊天' : '返回连接页',
                  onPressed: _switching
                      ? null
                      : _ready
                      ? () => _showChat()
                      : _exit,
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Hermes WebUI',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      widget.endpoint.authority,
                      style: const TextStyle(fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
                actions: [
                  if (_ready)
                    TextButton(
                      onPressed: _switching ? null : () => _showChat(),
                      child: const Text('回到聊天'),
                    ),
                  IconButton(
                    tooltip: '连接诊断',
                    onPressed: _diagnostics,
                    icon: const Icon(Icons.info_outline_rounded),
                  ),
                  IconButton(
                    tooltip: '重新连接',
                    onPressed: _reconnect,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              body: SafeArea(
                child: Column(
                  children: [
                    if (_connecting || _switching)
                      const LinearProgressIndicator(minHeight: 2),
                    if (_state == _PageState.login &&
                        widget.onNativeLogin != null)
                      TextButton.icon(
                        onPressed: widget.onNativeLogin,
                        icon: const Icon(Icons.lock_outline_rounded, size: 18),
                        label: const Text('在 App 内登录并选择是否记住密码'),
                      ),
                    if (_warning != null)
                      Material(
                        color: Theme.of(context).colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _warning!,
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onErrorContainer,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: _ready
                                    ? () => setState(() => _warning = null)
                                    : _reconnect,
                                child: Text(_ready ? '关闭' : '重试'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    Expanded(child: WebViewWidget(controller: _page)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
