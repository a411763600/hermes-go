import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'chat_controller.dart';
import 'chat_view.dart';
import 'web_api.dart';

/// The original website remains mounted when Flutter is in front. This keeps
/// cookie state in the platform's single WebView, with no cookie export.
class ServerView extends StatefulWidget {
  const ServerView({
    super.key,
    required this.endpoint,
    required this.onConnected,
  });
  final Uri endpoint;
  final Future<void> Function() onConnected;
  @override
  State<ServerView> createState() => _ServerViewState();
}

class _ServerViewState extends State<ServerView> with WidgetsBindingObserver {
  late final WebViewController _page;
  late final WebApi _api;
  late final ChatController _chat;
  bool _web = true;
  bool _ready = false;
  bool _connecting = true;
  bool _started = false;
  bool _switching = false;
  bool _remembered = false;
  bool _leftApp = false;
  bool _blocked = false;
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
      _chat = ChatController(_api, widget.endpoint.authority);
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
            if (mounted && request.isMainFrame) {
              setState(() => _warning = '预览版仅支持同一站点内的页面，请使用 WebUI 自带的密码登录。');
            }
            return NavigationDecision.prevent;
          },
          onPageStarted: _startedLoading,
          onPageFinished: _finishedLoading,
          onWebResourceError: (error) {
            if (error.isForMainFrame == true && mounted) {
              _blocked = true;
              _failed('无法加载服务器。请检查地址、网络和 HTTPS 证书。');
            }
          },
        ),
      );
      if (mounted) await _reconnect();
    } catch (_) {
      if (mounted) _failed('WebView 初始化失败，请更新 Android 系统 WebView。');
    }
  }

  void _startTimeout() {
    _deadline?.cancel();
    _deadline = Timer(const Duration(seconds: 35), () {
      if (mounted && _connecting) _failed('连接时间过长，请检查地址和网络后再试。');
    });
  }

  Future<void> _reconnect() async {
    _startTimeout();
    setState(() {
      _web = true;
      _ready = false;
      _connecting = true;
      _warning = null;
    });
    try {
      await _page.loadRequest(widget.endpoint);
    } catch (_) {
      if (mounted) _failed('地址无法打开，请检查服务器是否在线。');
    }
  }

  void _startedLoading(String url) {
    if (!mounted) return;
    _generation++;
    _blocked = !sameOrigin(widget.endpoint, url);
    _chat.suspend();
    _api.reset();
    if (_blocked) {
      _failed('页面离开了已配置的服务器地址。');
      return;
    }
    _startTimeout();
    setState(() {
      _connecting = true;
      _warning = null;
      _ready = false;
    });
  }

  Future<void> _finishedLoading(String url) async {
    final generation = _generation;
    if (!mounted || _blocked || !sameOrigin(widget.endpoint, url)) return;
    try {
      final info = await _api.attach();
      if (!mounted || _generation != generation) return;
      _deadline?.cancel();
      if (info['login'] == true) {
        _chat.clearIdentity();
        setState(() {
          _web = true;
          _ready = false;
          _connecting = false;
          _warning = null;
        });
        return;
      }
      if (info['ready'] != true) {
        _failed('未识别出 Hermes WebUI，请确认这是 WebUI 的首页地址。');
        return;
      }
      if (!_remembered) unawaited(widget.onConnected());
      final native = !_remembered || !_web;
      _remembered = true;
      setState(() {
        _connecting = false;
        _ready = true;
        _warning = null;
      });
      if (native) {
        await _showChat(initial: true);
      }
    } catch (e) {
      if (mounted && generation == _generation) _failed(e.toString());
    }
  }

  void _expired() {
    if (!mounted) return;
    _chat.clearIdentity();
    _remembered = false;
    _failed('登录已过期，请重新连接。');
  }

  void _failed(String message) {
    _deadline?.cancel();
    setState(() {
      _web = true;
      _warning = message;
      _ready = false;
      _connecting = false;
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
        setState(() => _warning = e.toString());
      }
    } finally {
      if (mounted) setState(() => _switching = false);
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
      if (mounted && generation == _generation) _failed(e.toString());
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  void _exit() => Navigator.of(context).pop();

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
